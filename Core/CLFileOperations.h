//
//  CLFileOperations.h
//  Cleaner 1.0 — Real iOS accessible-scope file manager engine (Filza / MT inspired).
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CLFileSortMode) {
    CLFileSortName = 0,
    CLFileSortSize,
    CLFileSortDate,
    CLFileSortType,
};

@interface CLFileEntry : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *path;
@property (nonatomic) BOOL isDirectory;
@property (nonatomic) BOOL isSymlink;
@property (nonatomic) unsigned long long size;
@property (nonatomic, strong, nullable) NSDate *modifiedDate;
@property (nonatomic, copy) NSString *permissionsText;
@property (nonatomic) uid_t ownerID;
@property (nonatomic) gid_t groupID;
@property (nonatomic, copy) NSString *fileTypeLabel;
@property (nonatomic) BOOL readable;
@property (nonatomic) BOOL writable;
@end

@interface CLFileHistoryEntry : NSObject
@property (nonatomic, copy) NSString *action;
@property (nonatomic, copy) NSString *sourcePath;
@property (nonatomic, copy, nullable) NSString *destinationPath;
@property (nonatomic, strong) NSDate *timestamp;
@property (nonatomic) BOOL success;
@property (nonatomic, copy, nullable) NSString *detail;
@end

// Accessible root shortcuts: @[@{@"title": ..., @"path": ..., @"icon": ...}]
NSArray<NSDictionary<NSString *, NSString *> *> *cl_file_accessible_roots(void);

// Directory listing with grant retry, stat metadata, optional search filter, and sort.
NSArray<CLFileEntry *> *_Nullable cl_file_list_directory(NSString *dir,
                                                         CLFileSortMode sortMode,
                                                         BOOL ascending,
                                                         NSString *_Nullable searchQuery,
                                                         NSString *_Nullable *_Nullable errorText);

// Metadata for a single file or directory.
CLFileEntry *_Nullable cl_file_stat_entry(NSString *path, NSString *_Nullable *_Nullable errorText);

// File & directory mutations (all safety-checked and recorded to operation history).
BOOL cl_file_create_directory(NSString *dirPath, NSString *_Nullable *_Nullable errorText);
BOOL cl_file_rename(NSString *srcPath, NSString *newName, NSString *_Nullable *_Nullable errorText);
BOOL cl_file_copy(NSArray<NSString *> *srcPaths, NSString *dstDir, NSString *_Nullable *_Nullable errorText);
BOOL cl_file_move(NSArray<NSString *> *srcPaths, NSString *dstDir, NSString *_Nullable *_Nullable errorText);
BOOL cl_file_delete(NSArray<NSString *> *paths, NSString *_Nullable *_Nullable errorText);

// Text reading/writing for preview & editor.
NSString *_Nullable cl_file_read_text(NSString *path, NSUInteger maxBytes, BOOL *_Nullable truncatedOut, NSString *_Nullable *_Nullable errorText);
BOOL cl_file_write_text(NSString *path, NSString *text, NSString *_Nullable *_Nullable errorText);

// Real ZIP archive creation & extraction using zlib (-lz).
BOOL cl_file_compress_zip(NSArray<NSString *> *srcPaths, NSString *zipPath, NSString *_Nullable *_Nullable errorText);
BOOL cl_file_extract_zip(NSString *zipPath, NSString *dstDir, NSString *_Nullable *_Nullable errorText);

// Operation history (most recent first).
NSArray<CLFileHistoryEntry *> *cl_file_operation_history(void);
void cl_file_record_history(NSString *action, NSString *sourcePath, NSString *_Nullable destinationPath, BOOL success, NSString *_Nullable detail);

NS_ASSUME_NONNULL_END
