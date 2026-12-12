//
//  CLFileOperations.m
//  Cleaner 1.0 — Real iOS accessible-scope file manager engine (Filza / MT inspired).
//

#import "CLFileOperations.h"
#import "CLGrant.h"
#import "CLSafety.h"
#import <dirent.h>
#import <errno.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>
#import <zlib.h>

@implementation CLFileEntry
@end

@implementation CLFileHistoryEntry
@end

static NSMutableArray<CLFileHistoryEntry *> *gFileHistory = nil;
static NSObject *gFileHistoryLock = nil;

static void CLInitHistoryIfNeeded(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gFileHistory = [NSMutableArray new];
        gFileHistoryLock = [NSObject new];
    });
}

void cl_file_record_history(NSString *action, NSString *sourcePath, NSString *destinationPath, BOOL success, NSString *detail)
{
    CLInitHistoryIfNeeded();
    CLFileHistoryEntry *entry = [CLFileHistoryEntry new];
    entry.action = action ?: @"操作";
    entry.sourcePath = sourcePath ?: @"";
    entry.destinationPath = destinationPath;
    entry.timestamp = [NSDate date];
    entry.success = success;
    entry.detail = detail;
    @synchronized (gFileHistoryLock) {
        [gFileHistory insertObject:entry atIndex:0];
        if (gFileHistory.count > 100) {
            [gFileHistory removeLastObject];
        }
    }
}

NSArray<CLFileHistoryEntry *> *cl_file_operation_history(void)
{
    CLInitHistoryIfNeeded();
    @synchronized (gFileHistoryLock) {
        return [gFileHistory copy];
    }
}

NSArray<NSDictionary<NSString *, NSString *> *> *cl_file_accessible_roots(void)
{
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject ?: NSHomeDirectory();
    return @[
        @{@"title": @"媒体目录", @"path": @"/private/var/mobile/Media", @"icon": @"photo.on.rectangle"},
        @{@"title": @"应用容器", @"path": @"/private/var/mobile/Containers/Data/Application", @"icon": @"app.dashed"},
        @{@"title": @"共享容器", @"path": @"/private/var/mobile/Containers/Shared/AppGroup", @"icon": @"square.stack.3d.up"},
        @{@"title": @"Mobile 主目录", @"path": @"/private/var/mobile", @"icon": @"internaldrive"},
        @{@"title": @"应用文档", @"path": docs, @"icon": @"folder.fill"},
    ];
}

static NSString *CLPermissionsString(mode_t mode)
{
    char buf[11];
    buf[0] = S_ISDIR(mode) ? 'd' : (S_ISLNK(mode) ? 'l' : '-');
    buf[1] = (mode & S_IRUSR) ? 'r' : '-';
    buf[2] = (mode & S_IWUSR) ? 'w' : '-';
    buf[3] = (mode & S_IXUSR) ? 'x' : '-';
    buf[4] = (mode & S_IRGRP) ? 'r' : '-';
    buf[5] = (mode & S_IWGRP) ? 'w' : '-';
    buf[6] = (mode & S_IXGRP) ? 'x' : '-';
    buf[7] = (mode & S_IROTH) ? 'r' : '-';
    buf[8] = (mode & S_IWOTH) ? 'w' : '-';
    buf[9] = (mode & S_IXOTH) ? 'x' : '-';
    buf[10] = '\0';
    return [NSString stringWithUTF8String:buf];
}

static NSString *CLFileTypeLabel(NSString *name, BOOL isDir, BOOL isLink)
{
    if (isLink) return @"符号链接";
    if (isDir) return @"文件夹";
    NSString *ext = name.pathExtension.lowercaseString;
    if (!ext.length) return @"文件";
    if ([@[@"txt", @"md", @"log", @"csv", @"ini", @"conf", @"cfg", @"sh", @"py", @"js", @"ts", @"m", @"h", @"swift", @"c", @"cpp"] containsObject:ext]) {
        return @"文本";
    }
    if ([@[@"json", @"xml", @"plist", @"yaml", @"yml"] containsObject:ext]) return @"配置";
    if ([@[@"png", @"jpg", @"jpeg", @"gif", @"webp", @"heic", @"bmp", @"tiff"] containsObject:ext]) return @"图片";
    if ([@[@"mp4", @"mov", @"m4v", @"avi", @"mkv"] containsObject:ext]) return @"视频";
    if ([@[@"mp3", @"m4a", @"wav", @"aac", @"flac"] containsObject:ext]) return @"音频";
    if ([@[@"zip", @"tar", @"gz", @"bz2", @"7z", @"rar", @"ipa"] containsObject:ext]) return @"压缩包";
    if ([@[@"sqlite", @"sqlite3", @"db", @"realm"] containsObject:ext]) return @"数据库";
    if ([ext isEqualToString:@"pdf"]) return @"PDF";
    return ext.uppercaseString;
}

static CLFileEntry *CLMakeEntry(NSString *path, NSString *name, const struct stat *lst)
{
    CLFileEntry *e = [CLFileEntry new];
    e.name = name;
    e.path = path;
    e.isSymlink = S_ISLNK(lst->st_mode);
    struct stat effective = *lst;
    if (e.isSymlink) {
        struct stat target;
        if (stat(path.fileSystemRepresentation, &target) == 0) effective = target;
    }
    e.isDirectory = S_ISDIR(effective.st_mode);
    e.size = e.isDirectory ? 0 : (unsigned long long)effective.st_size;
    e.modifiedDate = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)effective.st_mtimespec.tv_sec];
    e.permissionsText = CLPermissionsString(lst->st_mode);
    e.ownerID = lst->st_uid;
    e.groupID = lst->st_gid;
    e.fileTypeLabel = CLFileTypeLabel(name, e.isDirectory, e.isSymlink);
    e.readable = access(path.fileSystemRepresentation, R_OK) == 0;
    e.writable = access(path.fileSystemRepresentation, W_OK) == 0;
    return e;
}

CLFileEntry *cl_file_stat_entry(NSString *path, NSString **errorText)
{
    if (!path.length) {
        if (errorText) *errorText = @"路径为空";
        return nil;
    }
    struct stat st;
    if (!cl_stat(path, &st)) {
        if (errorText) *errorText = cl_permission_hint(path, NO) ?: cl_errno(errno);
        return nil;
    }
    return CLMakeEntry(path, path.lastPathComponent, &st);
}

NSArray<CLFileEntry *> *cl_file_list_directory(NSString *dir,
                                               CLFileSortMode sortMode,
                                               BOOL ascending,
                                               NSString *searchQuery,
                                               NSString **errorText)
{
    if (!dir.length) {
        if (errorText) *errorText = @"目录路径为空";
        return nil;
    }
    cl_grant(dir);
    NSString *listErr = nil;
    NSArray<NSString *> *names = cl_list(dir, &listErr);
    if (!names) {
        if (errorText) *errorText = listErr ?: cl_permission_hint(dir, NO) ?: @"无法读取目录";
        return nil;
    }

    NSString *q = [searchQuery stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    NSMutableArray<CLFileEntry *> *entries = [NSMutableArray arrayWithCapacity:names.count];
    for (NSString *name in names) {
        if (q.length && ![name.lowercaseString containsString:q]) continue;
        NSString *full = [dir stringByAppendingPathComponent:name];
        struct stat lst;
        if (lstat(full.fileSystemRepresentation, &lst) != 0) {
            if (!cl_stat(full, &lst)) {
                CLFileEntry *fallback = [CLFileEntry new];
                fallback.name = name;
                fallback.path = full;
                fallback.fileTypeLabel = @"受限";
                fallback.permissionsText = @"----------";
                [entries addObject:fallback];
                continue;
            }
        }
        [entries addObject:CLMakeEntry(full, name, &lst)];
    }

    [entries sortUsingComparator:^NSComparisonResult(CLFileEntry *a, CLFileEntry *b) {
        if (a.isDirectory != b.isDirectory) {
            return a.isDirectory ? NSOrderedAscending : NSOrderedDescending;
        }
        NSComparisonResult cmp = NSOrderedSame;
        switch (sortMode) {
            case CLFileSortName:
                cmp = [a.name localizedStandardCompare:b.name];
                break;
            case CLFileSortSize:
                if (a.size < b.size) cmp = NSOrderedAscending;
                else if (a.size > b.size) cmp = NSOrderedDescending;
                else cmp = [a.name localizedStandardCompare:b.name];
                break;
            case CLFileSortDate: {
                NSTimeInterval ta = a.modifiedDate.timeIntervalSince1970;
                NSTimeInterval tb = b.modifiedDate.timeIntervalSince1970;
                if (ta < tb) cmp = NSOrderedAscending;
                else if (ta > tb) cmp = NSOrderedDescending;
                else cmp = [a.name localizedStandardCompare:b.name];
                break;
            }
            case CLFileSortType:
                cmp = [a.fileTypeLabel localizedStandardCompare:b.fileTypeLabel];
                if (cmp == NSOrderedSame) cmp = [a.name localizedStandardCompare:b.name];
                break;
        }
        return ascending ? cmp : -cmp;
    }];

    return entries;
}

static BOOL CLPathIsProtectedSystemRoot(NSString *path)
{
    NSString *canon = CLCanonicalVarPath(path);
    NSArray<NSString *> *protectedRoots = @[
        @"/", @"/private", @"/private/var", @"/private/var/mobile",
        @"/private/var/mobile/Containers", @"/private/var/mobile/Containers/Data",
        @"/private/var/mobile/Containers/Data/Application",
        @"/private/var/mobile/Containers/Shared",
        @"/private/var/mobile/Containers/Shared/AppGroup",
        @"/private/var/mobile/Library", @"/private/var/mobile/Media",
        @"/System", @"/usr", @"/bin", @"/sbin", @"/etc", @"/Library", @"/Applications"
    ];
    return [protectedRoots containsObject:canon];
}

BOOL cl_file_create_directory(NSString *dirPath, NSString **errorText)
{
    if (!dirPath.length || !CLAbsolutePathGrammar(CLCanonicalVarPath(dirPath))) {
        if (errorText) *errorText = @"无效的文件夹路径";
        return NO;
    }
    NSString *parent = dirPath.stringByDeletingLastPathComponent;
    cl_grant(parent);
    NSError *err = nil;
    BOOL ok = [NSFileManager.defaultManager createDirectoryAtPath:dirPath withIntermediateDirectories:NO attributes:nil error:&err];
    if (!ok && errorText) {
        *errorText = cl_permission_hint(parent, YES) ?: err.localizedDescription;
    }
    cl_file_record_history(@"新建文件夹", dirPath, nil, ok, ok ? nil : (errorText ? *errorText : err.localizedDescription));
    return ok;
}

BOOL cl_file_rename(NSString *srcPath, NSString *newName, NSString **errorText)
{
    NSString *trimmed = [newName stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length || [trimmed containsString:@"/"] || [trimmed isEqualToString:@"."] || [trimmed isEqualToString:@".."]) {
        if (errorText) *errorText = @"名称无效";
        return NO;
    }
    if (CLPathIsProtectedSystemRoot(srcPath)) {
        if (errorText) *errorText = @"受保护的系统目录不允许重命名";
        return NO;
    }
    NSString *dstPath = [srcPath.stringByDeletingLastPathComponent stringByAppendingPathComponent:trimmed];
    if ([NSFileManager.defaultManager fileExistsAtPath:dstPath]) {
        if (errorText) *errorText = @"目标名称已存在";
        return NO;
    }
    cl_grant(srcPath.stringByDeletingLastPathComponent);
    NSError *err = nil;
    BOOL ok = [NSFileManager.defaultManager moveItemAtPath:srcPath toPath:dstPath error:&err];
    if (!ok && errorText) {
        *errorText = cl_permission_hint(srcPath, YES) ?: err.localizedDescription;
    }
    cl_file_record_history(@"重命名", srcPath, dstPath, ok, ok ? nil : (errorText ? *errorText : err.localizedDescription));
    return ok;
}

BOOL cl_file_copy(NSArray<NSString *> *srcPaths, NSString *dstDir, NSString **errorText)
{
    if (!srcPaths.count || !dstDir.length) {
        if (errorText) *errorText = @"参数不完整";
        return NO;
    }
    cl_grant(dstDir);
    BOOL allOk = YES;
    NSString *firstErr = nil;
    for (NSString *src in srcPaths) {
        cl_grant(src);
        NSString *name = src.lastPathComponent;
        NSString *dst = [dstDir stringByAppendingPathComponent:name];
        if ([dst isEqualToString:src] || [dst hasPrefix:[src stringByAppendingString:@"/"]]) {
            allOk = NO;
            firstErr = firstErr ?: @"不能复制到自身或子目录中";
            cl_file_record_history(@"复制", src, dst, NO, @"不能复制到自身或子目录中");
            continue;
        }
        if ([NSFileManager.defaultManager fileExistsAtPath:dst]) {
            NSString *stem = name.stringByDeletingPathExtension;
            NSString *ext = name.pathExtension;
            NSString *altName = ext.length ? [NSString stringWithFormat:@"%@ 副本.%@", stem, ext] : [NSString stringWithFormat:@"%@ 副本", name];
            dst = [dstDir stringByAppendingPathComponent:altName];
        }
        NSError *err = nil;
        BOOL ok = [NSFileManager.defaultManager copyItemAtPath:src toPath:dst error:&err];
        if (!ok) {
            allOk = NO;
            NSString *hint = cl_permission_hint(dstDir, YES) ?: cl_permission_hint(src, NO) ?: err.localizedDescription;
            firstErr = firstErr ?: hint;
            cl_file_record_history(@"复制", src, dst, NO, hint);
        } else {
            cl_file_record_history(@"复制", src, dst, YES, nil);
        }
    }
    if (!allOk && errorText) *errorText = firstErr;
    return allOk;
}

BOOL cl_file_move(NSArray<NSString *> *srcPaths, NSString *dstDir, NSString **errorText)
{
    if (!srcPaths.count || !dstDir.length) {
        if (errorText) *errorText = @"参数不完整";
        return NO;
    }
    cl_grant(dstDir);
    BOOL allOk = YES;
    NSString *firstErr = nil;
    for (NSString *src in srcPaths) {
        if (CLPathIsProtectedSystemRoot(src)) {
            allOk = NO;
            firstErr = firstErr ?: @"受保护的系统目录不允许移动";
            cl_file_record_history(@"移动", src, dstDir, NO, @"受保护目录");
            continue;
        }
        cl_grant(src.stringByDeletingLastPathComponent);
        NSString *dst = [dstDir stringByAppendingPathComponent:src.lastPathComponent];
        if ([dst isEqualToString:src] || [dst hasPrefix:[src stringByAppendingString:@"/"]]) {
            allOk = NO;
            firstErr = firstErr ?: @"不能移动到自身或子目录中";
            cl_file_record_history(@"移动", src, dst, NO, @"不能移动到自身或子目录中");
            continue;
        }
        NSError *err = nil;
        BOOL ok = [NSFileManager.defaultManager moveItemAtPath:src toPath:dst error:&err];
        if (!ok) {
            allOk = NO;
            NSString *hint = cl_permission_hint(dstDir, YES) ?: cl_permission_hint(src, YES) ?: err.localizedDescription;
            firstErr = firstErr ?: hint;
            cl_file_record_history(@"移动", src, dst, NO, hint);
        } else {
            cl_file_record_history(@"移动", src, dst, YES, nil);
        }
    }
    if (!allOk && errorText) *errorText = firstErr;
    return allOk;
}

BOOL cl_file_delete(NSArray<NSString *> *paths, NSString **errorText)
{
    if (!paths.count) return YES;
    BOOL allOk = YES;
    NSString *firstErr = nil;
    for (NSString *path in paths) {
        if (!CLAbsolutePathGrammar(CLCanonicalVarPath(path)) || CLPathIsProtectedSystemRoot(path)) {
            allOk = NO;
            firstErr = firstErr ?: @"受保护的系统根目录不允许删除";
            cl_file_record_history(@"删除", path, nil, NO, @"受保护根目录");
            continue;
        }
        if (!CLSafetyHasNoSymlinkAncestry(path.stringByDeletingLastPathComponent, NO)) {
            allOk = NO;
            firstErr = firstErr ?: @"路径包含符号链接祖先，已拒绝删除";
            cl_file_record_history(@"删除", path, nil, NO, @"符号链接祖先拒绝");
            continue;
        }
        cl_grant(path.stringByDeletingLastPathComponent);
        NSError *err = nil;
        BOOL ok = [NSFileManager.defaultManager removeItemAtPath:path error:&err];
        if (!ok) {
            allOk = NO;
            NSString *hint = cl_permission_hint(path, YES) ?: err.localizedDescription;
            firstErr = firstErr ?: hint;
            cl_file_record_history(@"删除", path, nil, NO, hint);
        } else {
            cl_file_record_history(@"删除", path, nil, YES, nil);
        }
    }
    if (!allOk && errorText) *errorText = firstErr;
    return allOk;
}

NSString *cl_file_read_text(NSString *path, NSUInteger maxBytes, BOOL *truncatedOut, NSString **errorText)
{
    if (!path.length) {
        if (errorText) *errorText = @"文件路径为空";
        return nil;
    }
    struct stat st;
    if (!cl_stat(path, &st)) {
        if (errorText) *errorText = cl_permission_hint(path, NO) ?: cl_errno(errno);
        return nil;
    }
    NSUInteger limit = maxBytes ?: (1024 * 1024);
    if (truncatedOut) *truncatedOut = ((unsigned long long)st.st_size > limit);
    NSString *readErr = nil;
    NSData *data = cl_read(path, limit, &readErr);
    if (!data) {
        if (errorText) *errorText = readErr ?: @"读取失败";
        return nil;
    }
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text) text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    if (!text) {
        if (errorText) *errorText = @"非文本文件（无法以 UTF-8 解码）";
        return nil;
    }
    return text;
}

BOOL cl_file_write_text(NSString *path, NSString *text, NSString **errorText)
{
    if (!path.length) {
        if (errorText) *errorText = @"文件路径为空";
        return NO;
    }
    cl_grant(path.stringByDeletingLastPathComponent);
    NSError *err = nil;
    BOOL ok = [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&err];
    if (!ok && errorText) {
        *errorText = cl_permission_hint(path, YES) ?: err.localizedDescription;
    }
    cl_file_record_history(@"编辑保存", path, nil, ok, ok ? nil : (errorText ? *errorText : err.localizedDescription));
    return ok;
}

#pragma mark - Minimal Standard PKZIP via zlib (-lz)

static void CLWriteLE16(NSMutableData *d, uint16_t v)
{
    uint8_t b[2] = { (uint8_t)(v & 0xff), (uint8_t)((v >> 8) & 0xff) };
    [d appendBytes:b length:2];
}

static void CLWriteLE32(NSMutableData *d, uint32_t v)
{
    uint8_t b[4] = {
        (uint8_t)(v & 0xff), (uint8_t)((v >> 8) & 0xff),
        (uint8_t)((v >> 16) & 0xff), (uint8_t)((v >> 24) & 0xff)
    };
    [d appendBytes:b length:4];
}

static uint16_t CLReadLE16(const uint8_t *p)
{
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static uint32_t CLReadLE32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static NSData *CLDeflateRaw(NSData *src, uint16_t *methodOut)
{
    if (!src.length) {
        *methodOut = 0;
        return [NSData data];
    }
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    if (deflateInit2(&strm, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
        *methodOut = 0;
        return src;
    }
    NSMutableData *out = [NSMutableData dataWithLength:deflateBound(&strm, (uLong)src.length)];
    strm.next_in = (Bytef *)src.bytes;
    strm.avail_in = (uInt)src.length;
    strm.next_out = (Bytef *)out.mutableBytes;
    strm.avail_out = (uInt)out.length;
    int rc = deflate(&strm, Z_FINISH);
    uLong totalOut = strm.total_out;
    deflateEnd(&strm);
    if (rc != Z_STREAM_END || totalOut >= src.length) {
        *methodOut = 0;
        return src;
    }
    out.length = totalOut;
    *methodOut = 8;
    return out;
}

static NSData *CLInflateRaw(const uint8_t *bytes, uint32_t compSize, uint32_t uncompSize)
{
    if (uncompSize == 0) return [NSData data];
    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    if (inflateInit2(&strm, -MAX_WBITS) != Z_OK) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:uncompSize];
    strm.next_in = (Bytef *)bytes;
    strm.avail_in = compSize;
    strm.next_out = (Bytef *)out.mutableBytes;
    strm.avail_out = uncompSize;
    int rc = inflate(&strm, Z_FINISH);
    uLong total = strm.total_out;
    inflateEnd(&strm);
    if (rc != Z_STREAM_END && rc != Z_OK) return nil;
    out.length = total;
    return out;
}

static void CLCollectZipEntries(NSString *basePath, NSString *relPrefix, NSMutableArray<NSDictionary *> *entries)
{
    struct stat st;
    if (lstat(basePath.fileSystemRepresentation, &st) != 0) return;
    if (S_ISLNK(st.st_mode)) return;
    if (S_ISDIR(st.st_mode)) {
        NSString *dirEntry = [relPrefix hasSuffix:@"/"] ? relPrefix : [relPrefix stringByAppendingString:@"/"];
        [entries addObject:@{@"rel": dirEntry, @"path": basePath, @"isDir": @YES}];
        NSArray<NSString *> *children = cl_list(basePath, nil);
        for (NSString *child in children) {
            CLCollectZipEntries([basePath stringByAppendingPathComponent:child],
                                [dirEntry stringByAppendingString:child],
                                entries);
        }
    } else if (S_ISREG(st.st_mode)) {
        [entries addObject:@{@"rel": relPrefix, @"path": basePath, @"isDir": @NO}];
    }
}

BOOL cl_file_compress_zip(NSArray<NSString *> *srcPaths, NSString *zipPath, NSString **errorText)
{
    if (!srcPaths.count || !zipPath.length) {
        if (errorText) *errorText = @"压缩参数无效";
        return NO;
    }
    NSMutableArray<NSDictionary *> *items = [NSMutableArray new];
    for (NSString *src in srcPaths) {
        cl_grant(src);
        CLCollectZipEntries(src, src.lastPathComponent, items);
    }
    if (!items.count) {
        if (errorText) *errorText = @"没有可压缩的文件";
        return NO;
    }

    NSMutableData *archive = [NSMutableData new];
    NSMutableData *centralDir = [NSMutableData new];
    uint16_t count = 0;

    for (NSDictionary *item in items) {
        NSString *rel = item[@"rel"];
        NSString *path = item[@"path"];
        BOOL isDir = [item[@"isDir"] boolValue];
        NSData *nameData = [rel dataUsingEncoding:NSUTF8StringEncoding];
        if (!nameData.length || nameData.length > 0xffff) continue;

        NSData *raw = isDir ? [NSData data] : (cl_read(path, 0, nil) ?: [NSData data]);
        uint32_t crc = raw.length ? (uint32_t)crc32(0L, (const Bytef *)raw.bytes, (uInt)raw.length) : 0;
        uint16_t method = 0;
        NSData *payload = isDir ? raw : CLDeflateRaw(raw, &method);

        uint32_t localOffset = (uint32_t)archive.length;
        // Local file header
        CLWriteLE32(archive, 0x04034b50);
        CLWriteLE16(archive, 20);
        CLWriteLE16(archive, 0x0800); // UTF-8
        CLWriteLE16(archive, method);
        CLWriteLE16(archive, 0);
        CLWriteLE16(archive, 0);
        CLWriteLE32(archive, crc);
        CLWriteLE32(archive, (uint32_t)payload.length);
        CLWriteLE32(archive, (uint32_t)raw.length);
        CLWriteLE16(archive, (uint16_t)nameData.length);
        CLWriteLE16(archive, 0);
        [archive appendData:nameData];
        [archive appendData:payload];

        // Central directory header
        CLWriteLE32(centralDir, 0x02014b50);
        CLWriteLE16(centralDir, 20);
        CLWriteLE16(centralDir, 20);
        CLWriteLE16(centralDir, 0x0800);
        CLWriteLE16(centralDir, method);
        CLWriteLE16(centralDir, 0);
        CLWriteLE16(centralDir, 0);
        CLWriteLE32(centralDir, crc);
        CLWriteLE32(centralDir, (uint32_t)payload.length);
        CLWriteLE32(centralDir, (uint32_t)raw.length);
        CLWriteLE16(centralDir, (uint16_t)nameData.length);
        CLWriteLE16(centralDir, 0);
        CLWriteLE16(centralDir, 0);
        CLWriteLE16(centralDir, 0);
        CLWriteLE16(centralDir, 0);
        CLWriteLE32(centralDir, isDir ? 0x10 : 0);
        CLWriteLE32(centralDir, localOffset);
        [centralDir appendData:nameData];
        count++;
    }

    uint32_t cdOffset = (uint32_t)archive.length;
    [archive appendData:centralDir];
    // End of central directory
    CLWriteLE32(archive, 0x06054b50);
    CLWriteLE16(archive, 0);
    CLWriteLE16(archive, 0);
    CLWriteLE16(archive, count);
    CLWriteLE16(archive, count);
    CLWriteLE32(archive, (uint32_t)centralDir.length);
    CLWriteLE32(archive, cdOffset);
    CLWriteLE16(archive, 0);

    cl_grant(zipPath.stringByDeletingLastPathComponent);
    NSError *err = nil;
    BOOL ok = [archive writeToFile:zipPath options:NSDataWritingAtomic error:&err];
    if (!ok && errorText) *errorText = cl_permission_hint(zipPath, YES) ?: err.localizedDescription;
    cl_file_record_history(@"压缩", srcPaths.firstObject ?: @"", zipPath, ok, ok ? nil : (errorText ? *errorText : err.localizedDescription));
    return ok;
}

BOOL cl_file_extract_zip(NSString *zipPath, NSString *dstDir, NSString **errorText)
{
    NSString *readErr = nil;
    NSData *data = cl_read(zipPath, 0, &readErr);
    if (!data || data.length < 22) {
        if (errorText) *errorText = readErr ?: @"无效的 ZIP 文件";
        return NO;
    }

    const uint8_t *bytes = (const uint8_t *)data.bytes;
    NSUInteger len = data.length;
    NSInteger eocdOffset = -1;
    NSUInteger minSearch = len > 65557 ? len - 65557 : 0;
    for (NSInteger i = (NSInteger)len - 22; i >= (NSInteger)minSearch; i--) {
        if (CLReadLE32(bytes + i) == 0x06054b50) {
            eocdOffset = i;
            break;
        }
    }
    if (eocdOffset < 0) {
        if (errorText) *errorText = @"未找到 ZIP 中央目录";
        return NO;
    }

    uint16_t entryCount = CLReadLE16(bytes + eocdOffset + 10);
    uint32_t cdOffset = CLReadLE32(bytes + eocdOffset + 16);
    if (cdOffset >= len) {
        if (errorText) *errorText = @"ZIP 中央目录偏移越界";
        return NO;
    }

    cl_grant(dstDir);
    [NSFileManager.defaultManager createDirectoryAtPath:dstDir withIntermediateDirectories:YES attributes:nil error:nil];

    NSUInteger cursor = cdOffset;
    NSString *canonDst = [CLCanonicalVarPath(dstDir) stringByStandardizingPath];
    for (uint16_t idx = 0; idx < entryCount; idx++) {
        if (cursor + 46 > len || CLReadLE32(bytes + cursor) != 0x02014b50) break;
        uint16_t method = CLReadLE16(bytes + cursor + 10);
        uint32_t compSize = CLReadLE32(bytes + cursor + 20);
        uint32_t uncompSize = CLReadLE32(bytes + cursor + 24);
        uint16_t nameLen = CLReadLE16(bytes + cursor + 28);
        uint16_t extraLen = CLReadLE16(bytes + cursor + 30);
        uint16_t commentLen = CLReadLE16(bytes + cursor + 32);
        uint32_t localOffset = CLReadLE32(bytes + cursor + 42);
        if (cursor + 46 + nameLen > len) break;

        NSString *rel = [[NSString alloc] initWithBytes:bytes + cursor + 46 length:nameLen encoding:NSUTF8StringEncoding];
        cursor += 46 + nameLen + extraLen + commentLen;
        if (!rel.length || [rel hasPrefix:@"/"] || [rel containsString:@".."]) continue;

        NSString *targetPath = [[canonDst stringByAppendingPathComponent:rel] stringByStandardizingPath];
        if (![targetPath hasPrefix:[canonDst stringByAppendingString:@"/"]] && ![targetPath isEqualToString:canonDst]) {
            continue; // Zip-slip protection
        }

        if ([rel hasSuffix:@"/"]) {
            [NSFileManager.defaultManager createDirectoryAtPath:targetPath withIntermediateDirectories:YES attributes:nil error:nil];
            continue;
        }

        if (localOffset + 30 > len || CLReadLE32(bytes + localOffset) != 0x04034b50) continue;
        uint16_t lNameLen = CLReadLE16(bytes + localOffset + 26);
        uint16_t lExtraLen = CLReadLE16(bytes + localOffset + 28);
        NSUInteger dataStart = (NSUInteger)localOffset + 30 + lNameLen + lExtraLen;
        if (dataStart + compSize > len) continue;

        NSData *outData = nil;
        if (method == 0) {
            outData = [NSData dataWithBytes:bytes + dataStart length:compSize];
        } else if (method == 8) {
            outData = CLInflateRaw(bytes + dataStart, compSize, uncompSize);
        } else {
            continue;
        }
        if (!outData) continue;

        [NSFileManager.defaultManager createDirectoryAtPath:targetPath.stringByDeletingLastPathComponent
                                withIntermediateDirectories:YES attributes:nil error:nil];
        if (![outData writeToFile:targetPath atomically:YES]) {
            if (errorText) *errorText = cl_permission_hint(targetPath, YES) ?: @"解压写入失败";
            cl_file_record_history(@"解压", zipPath, dstDir, NO, errorText ? *errorText : @"写入失败");
            return NO;
        }
    }

    cl_file_record_history(@"解压", zipPath, dstDir, YES, nil);
    return YES;
}
