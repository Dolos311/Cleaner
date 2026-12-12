//
//  CLZip.m
//  Cleaner
//
//  Lightweight zlib-based ZIP compression and safe extraction (no external deps).
//  GPL-3.0-or-later.
//

#import "CLZip.h"
#import "WQAccess.h"
#import "WQAccessSafety.h"
#import <zlib.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>

static inline uint16_t cl_le16(const uint8_t *p) { return (uint16_t)p[0] | ((uint16_t)p[1] << 8); }
static inline uint32_t cl_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static inline void cl_put16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)(v & 0xff); p[1] = (uint8_t)((v >> 8) & 0xff); }
static inline void cl_put32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v & 0xff);
    p[1] = (uint8_t)((v >> 8) & 0xff);
    p[2] = (uint8_t)((v >> 16) & 0xff);
    p[3] = (uint8_t)((v >> 24) & 0xff);
}

static BOOL cl_safe_zip_relative_path(NSString *rawName, BOOL *isDirOut, NSString **cleanOut)
{
    if (!rawName.length || [rawName rangeOfString:@"\0"].location != NSNotFound) return NO;
    BOOL isDir = [rawName hasSuffix:@"/"];
    NSString *trimmed = isDir ? [rawName substringToIndex:rawName.length - 1] : rawName;
    if ([trimmed hasPrefix:@"/"] || [trimmed hasPrefix:@"\\"]) return NO;
    NSArray<NSString *> *parts = [trimmed componentsSeparatedByString:@"/"];
    NSMutableArray<NSString *> *safeParts = [NSMutableArray new];
    for (NSString *part in parts) {
        if (!part.length || [part isEqualToString:@"."]) continue;
        if ([part isEqualToString:@".."]) return NO;
        [safeParts addObject:part];
    }
    if (!safeParts.count) {
        if (isDir) { *isDirOut = YES; *cleanOut = @""; return YES; }
        return NO;
    }
    *isDirOut = isDir;
    *cleanOut = [safeParts componentsJoinedByString:@"/"];
    return YES;
}

static BOOL cl_ensure_dir_tree(NSString *dirPath, NSString **errorText)
{
    struct stat st = {0};
    if (wq_stat(dirPath, &st)) {
        if (S_ISDIR(st.st_mode)) return YES;
        if (errorText) *errorText = @"目标路径被非目录文件占用";
        return NO;
    }
    NSString *parent = dirPath.stringByDeletingLastPathComponent;
    if (parent.length > 1 && ![parent isEqualToString:dirPath]) {
        if (!cl_ensure_dir_tree(parent, errorText)) return NO;
    }
    return wq_create_dir(dirPath, errorText);
}

BOOL cl_unzip_file(NSString *zipPath, NSString *destDir,
                   NSUInteger *extractedCountOut, NSString **errorText)
{
    if (extractedCountOut) *extractedCountOut = 0;
    if (!zipPath.length || !destDir.length) {
        if (errorText) *errorText = @"无效的压缩包或目标路径";
        return NO;
    }
    if (wq_is_backup_storage_path(destDir)) {
        if (errorText) *errorText = @"不允许向备份目录解压";
        return NO;
    }
    static const NSUInteger kMaxZipRead = 128u * 1024u * 1024u;
    NSData *zipData = wq_read(zipPath, kMaxZipRead + 1, errorText);
    if (!zipData) return NO;
    if (zipData.length > kMaxZipRead) {
        if (errorText) *errorText = @"压缩包超过 128 MB 安全读取上限";
        return NO;
    }

    const uint8_t *bytes = zipData.bytes;
    size_t len = zipData.length;
    if (len < 22) {
        if (errorText) *errorText = @"无效的 ZIP 文件（文件过小）";
        return NO;
    }

    // Locate End of Central Directory (0x06054b50)
    size_t searchStart = len > 65557 ? len - 65557 : 0;
    size_t eocdOffset = SIZE_MAX;
    for (size_t i = len - 22; ; i--) {
        if (bytes[i] == 0x50 && bytes[i + 1] == 0x4b && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06) {
            eocdOffset = i;
            break;
        }
        if (i <= searchStart) break;
    }
    if (eocdOffset == SIZE_MAX) {
        if (errorText) *errorText = @"未找到 ZIP 中央目录记录";
        return NO;
    }

    uint16_t entryCount = cl_le16(bytes + eocdOffset + 10);
    uint32_t cdSize = cl_le32(bytes + eocdOffset + 12);
    uint32_t cdOffset = cl_le32(bytes + eocdOffset + 16);
    if ((uint64_t)cdOffset + (uint64_t)cdSize > len) {
        if (errorText) *errorText = @"ZIP 中央目录越界或已损坏";
        return NO;
    }

    if (!cl_ensure_dir_tree(destDir, errorText)) return NO;

    static const uint64_t kMaxTotalUncompressed = 512ULL * 1024ULL * 1024ULL;
    uint64_t totalUncompressed = 0;
    NSUInteger extracted = 0;
    size_t cursor = cdOffset;

    for (uint16_t idx = 0; idx < entryCount; idx++) {
        if (cursor + 46 > (size_t)cdOffset + cdSize) {
            if (errorText) *errorText = @"ZIP 中央目录条目损坏";
            return NO;
        }
        if (cl_le32(bytes + cursor) != 0x02014b50u) {
            if (errorText) *errorText = @"ZIP 条目签名无效";
            return NO;
        }
        uint16_t method = cl_le16(bytes + cursor + 10);
        uint32_t crcExpected = cl_le32(bytes + cursor + 16);
        uint32_t compSize = cl_le32(bytes + cursor + 20);
        uint32_t uncompSize = cl_le32(bytes + cursor + 24);
        uint16_t nameLen = cl_le16(bytes + cursor + 28);
        uint16_t extraLen = cl_le16(bytes + cursor + 30);
        uint16_t commentLen = cl_le16(bytes + cursor + 32);
        uint32_t extAttr = cl_le32(bytes + cursor + 38);
        uint32_t localOffset = cl_le32(bytes + cursor + 42);

        if (cursor + 46 + nameLen + extraLen + commentLen > (size_t)cdOffset + cdSize) {
            if (errorText) *errorText = @"ZIP 条目元数据越界";
            return NO;
        }
        NSString *rawName = [[NSString alloc] initWithBytes:bytes + cursor + 46 length:nameLen encoding:NSUTF8StringEncoding];
        cursor += 46 + nameLen + extraLen + commentLen;
        if (!rawName) continue;

        // Skip Unix symlinks stored in ZIP external attributes
        uint16_t unixMode = (uint16_t)(extAttr >> 16);
        if ((unixMode & S_IFMT) == S_IFLNK) continue;

        BOOL isDir = NO;
        NSString *rel = nil;
        if (!cl_safe_zip_relative_path(rawName, &isDir, &rel)) {
            if (errorText) *errorText = [NSString stringWithFormat:@"检测到不安全路径：%@", rawName];
            return NO;
        }
        if (!rel.length) continue;

        NSString *targetPath = [destDir stringByAppendingPathComponent:rel];
        if (isDir) {
            if (!cl_ensure_dir_tree(targetPath, errorText)) return NO;
            continue;
        }

        if ((uint64_t)uncompSize > kMaxTotalUncompressed || totalUncompressed + uncompSize > kMaxTotalUncompressed) {
            if (errorText) *errorText = @"解压总大小超过 512 MB 安全上限";
            return NO;
        }
        totalUncompressed += uncompSize;

        if ((uint64_t)localOffset + 30 > len || cl_le32(bytes + localOffset) != 0x04034b50u) {
            if (errorText) *errorText = @"ZIP 本地文件头损坏";
            return NO;
        }
        uint16_t lNameLen = cl_le16(bytes + localOffset + 26);
        uint16_t lExtraLen = cl_le16(bytes + localOffset + 28);
        uint64_t dataOffset = (uint64_t)localOffset + 30 + lNameLen + lExtraLen;
        if (dataOffset + compSize > len) {
            if (errorText) *errorText = @"ZIP 数据段越界";
            return NO;
        }

        NSData *outData = nil;
        if (method == 0) {
            if (compSize != uncompSize) {
                if (errorText) *errorText = @"ZIP 存储条目大小不匹配";
                return NO;
            }
            outData = [NSData dataWithBytes:bytes + dataOffset length:uncompSize];
        } else if (method == 8) {
            NSMutableData *buf = [NSMutableData dataWithLength:uncompSize];
            z_stream zs = {0};
            zs.next_in = (Bytef *)(bytes + dataOffset);
            zs.avail_in = (uInt)compSize;
            zs.next_out = (Bytef *)buf.mutableBytes;
            zs.avail_out = (uInt)uncompSize;
            if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) {
                if (errorText) *errorText = @"无法初始化 zlib 解压器";
                return NO;
            }
            int rc = inflate(&zs, Z_FINISH);
            uLong outLen = zs.total_out;
            inflateEnd(&zs);
            if (rc != Z_STREAM_END || outLen != uncompSize) {
                if (errorText) *errorText = [NSString stringWithFormat:@"解压 %@ 失败", rel];
                return NO;
            }
            outData = buf;
        } else {
            if (errorText) *errorText = [NSString stringWithFormat:@"不支持的压缩算法 (%u): %@", method, rel];
            return NO;
        }

        uLong actualCRC = crc32(0L, Z_NULL, 0);
        if (outData.length > 0) {
            actualCRC = crc32(actualCRC, outData.bytes, (uInt)outData.length);
        }
        if ((uint32_t)actualCRC != crcExpected) {
            if (errorText) *errorText = [NSString stringWithFormat:@"CRC 校验失败：%@", rel];
            return NO;
        }

        if (!cl_ensure_dir_tree(targetPath.stringByDeletingLastPathComponent, errorText)) return NO;
        struct stat existSt = {0};
        if (wq_stat(targetPath, &existSt)) {
            if (!wq_write(targetPath, outData, errorText)) return NO;
        } else {
            if (!wq_create_file(targetPath, outData, errorText)) return NO;
        }
        extracted++;
    }

    if (extractedCountOut) *extractedCountOut = extracted;
    return YES;
}

typedef struct {
    NSString *relPath;
    uint32_t crc;
    uint32_t compSize;
    uint32_t uncompSize;
    uint32_t localOffset;
    uint16_t method;
    BOOL isDir;
} CLZipRecord;

static BOOL cl_collect_zip_entries(NSString *path, NSString *relPrefix,
                                   NSMutableArray<NSDictionary *> *out, NSString **errorText)
{
    struct stat st = {0};
    if (!wq_stat(path, &st)) {
        if (errorText) *errorText = [NSString stringWithFormat:@"无法读取 %@", path.lastPathComponent];
        return NO;
    }
    if (S_ISLNK(st.st_mode)) return YES; // Skip symlinks safely
    if (S_ISREG(st.st_mode)) {
        [out addObject:@{ @"path": path, @"rel": relPrefix, @"dir": @NO }];
        return YES;
    }
    if (S_ISDIR(st.st_mode)) {
        NSString *dirRel = [relPrefix stringByAppendingString:@"/"];
        [out addObject:@{ @"path": path, @"rel": dirRel, @"dir": @YES }];
        NSArray<NSString *> *children = wq_list(path, errorText);
        if (!children) return NO;
        for (NSString *name in children) {
            if (!cl_collect_zip_entries([path stringByAppendingPathComponent:name],
                                        [relPrefix stringByAppendingPathComponent:name],
                                        out, errorText)) {
                return NO;
            }
        }
        return YES;
    }
    return YES;
}

BOOL cl_zip_items(NSArray<NSString *> *paths, NSString *destZipPath, NSString **errorText)
{
    if (!paths.count || !destZipPath.length) {
        if (errorText) *errorText = @"没有可压缩的项目";
        return NO;
    }
    if (wq_is_backup_storage_path(destZipPath)) {
        if (errorText) *errorText = @"不允许向备份目录写入";
        return NO;
    }
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray new];
    for (NSString *p in paths) {
        if (!cl_collect_zip_entries(p, p.lastPathComponent, entries, errorText)) return NO;
    }

    NSString *tmpZip = [NSTemporaryDirectory() stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"CLZip-%@.zip", NSUUID.UUID.UUIDString]];
    int fd = open(tmpZip.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) {
        if (errorText) *errorText = @"无法创建临时压缩文件";
        return NO;
    }

    NSMutableArray<NSValue *> *records = [NSMutableArray new];
    NSMutableArray<NSString *> *relNames = [NSMutableArray new];
    uint32_t offset = 0;
    BOOL ok = YES;

    for (NSDictionary *entry in entries) {
        NSString *rel = entry[@"rel"];
        BOOL isDir = [entry[@"dir"] boolValue];
        NSData *nameData = [rel dataUsingEncoding:NSUTF8StringEncoding];
        if (!nameData.length || nameData.length > UINT16_MAX) continue;

        NSData *raw = nil;
        NSData *compData = nil;
        uint16_t method = 0;
        uint32_t crc = 0;
        uint32_t uncompSize = 0;

        if (!isDir) {
            raw = wq_read(entry[@"path"], 64u * 1024u * 1024u, errorText);
            if (!raw) { ok = NO; break; }
            uncompSize = (uint32_t)raw.length;
            crc = (uint32_t)crc32(0L, raw.bytes, (uInt)raw.length);
            if (raw.length > 0) {
                z_stream zs = {0};
                if (deflateInit2(&zs, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) == Z_OK) {
                    uLong bound = deflateBound(&zs, (uLong)raw.length);
                    NSMutableData *buf = [NSMutableData dataWithLength:bound];
                    zs.next_in = (Bytef *)raw.bytes;
                    zs.avail_in = (uInt)raw.length;
                    zs.next_out = (Bytef *)buf.mutableBytes;
                    zs.avail_out = (uInt)bound;
                    if (deflate(&zs, Z_FINISH) == Z_STREAM_END && zs.total_out < raw.length) {
                        buf.length = zs.total_out;
                        compData = buf;
                        method = 8;
                    }
                    deflateEnd(&zs);
                }
            }
            if (!compData) { compData = raw; method = 0; }
        } else {
            compData = [NSData data];
        }

        uint8_t lfh[30] = {0};
        cl_put32(lfh, 0x04034b50u);
        cl_put16(lfh + 4, 20);
        cl_put16(lfh + 6, 0x0800); // UTF-8
        cl_put16(lfh + 8, method);
        cl_put32(lfh + 14, crc);
        cl_put32(lfh + 18, (uint32_t)compData.length);
        cl_put32(lfh + 22, uncompSize);
        cl_put16(lfh + 26, (uint16_t)nameData.length);

        if (write(fd, lfh, 30) != 30 ||
            write(fd, nameData.bytes, nameData.length) != (ssize_t)nameData.length ||
            (compData.length > 0 && write(fd, compData.bytes, compData.length) != (ssize_t)compData.length)) {
            ok = NO;
            if (errorText) *errorText = @"写入压缩数据失败";
            break;
        }

        CLZipRecord rec = {
            .relPath = nil,
            .crc = crc,
            .compSize = (uint32_t)compData.length,
            .uncompSize = uncompSize,
            .localOffset = offset,
            .method = method,
            .isDir = isDir,
        };
        [records addObject:[NSValue valueWithBytes:&rec objCType:@encode(CLZipRecord)]];
        [relNames addObject:rel];
        offset += 30 + (uint32_t)nameData.length + (uint32_t)compData.length;
    }

    uint32_t cdStart = offset;
    uint32_t cdSize = 0;
    if (ok) {
        for (NSUInteger i = 0; i < records.count; i++) {
            CLZipRecord rec;
            [records[i] getValue:&rec];
            NSData *nameData = [relNames[i] dataUsingEncoding:NSUTF8StringEncoding];
            uint8_t cdfh[46] = {0};
            cl_put32(cdfh, 0x02014b50u);
            cl_put16(cdfh + 4, 20);
            cl_put16(cdfh + 6, 20);
            cl_put16(cdfh + 8, 0x0800);
            cl_put16(cdfh + 10, rec.method);
            cl_put32(cdfh + 16, rec.crc);
            cl_put32(cdfh + 20, rec.compSize);
            cl_put32(cdfh + 24, rec.uncompSize);
            cl_put16(cdfh + 28, (uint16_t)nameData.length);
            cl_put32(cdfh + 38, rec.isDir ? 0x10u : 0u);
            cl_put32(cdfh + 42, rec.localOffset);
            if (write(fd, cdfh, 46) != 46 ||
                write(fd, nameData.bytes, nameData.length) != (ssize_t)nameData.length) {
                ok = NO;
                if (errorText) *errorText = @"写入 ZIP 中央目录失败";
                break;
            }
            cdSize += 46 + (uint32_t)nameData.length;
        }
    }
    if (ok) {
        uint8_t eocd[22] = {0};
        cl_put32(eocd, 0x06054b50u);
        cl_put16(eocd + 8, (uint16_t)records.count);
        cl_put16(eocd + 10, (uint16_t)records.count);
        cl_put32(eocd + 12, cdSize);
        cl_put32(eocd + 16, cdStart);
        if (write(fd, eocd, 22) != 22) {
            ok = NO;
            if (errorText) *errorText = @"写入 ZIP 结束标记失败";
        }
    }
    close(fd);

    if (ok) {
        struct stat st = {0};
        if (wq_stat(destZipPath, &st)) {
            ok = wq_write_from_file(destZipPath, tmpZip, errorText);
        } else {
            ok = wq_create_file_from(destZipPath, tmpZip, errorText);
        }
    }
    [NSFileManager.defaultManager removeItemAtPath:tmpZip error:nil];
    return ok;
}
