//
//  CLZip.h
//  Cleaner
//
//  Lightweight zlib-based ZIP compression and safe extraction (no external deps).
//  GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Safely extracts `zipPath` into `destDir`. Rejects path traversal ("..",
// leading "/"), symlinks, and oversized entries. Returns number of extracted files.
BOOL cl_unzip_file(NSString *zipPath, NSString *destDir,
                   NSUInteger *_Nullable extractedCountOut,
                   NSString *_Nullable *_Nullable errorText);

// Compresses one or more file/folder paths into `destZipPath`.
BOOL cl_zip_items(NSArray<NSString *> *paths, NSString *destZipPath,
                  NSString *_Nullable *_Nullable errorText);

NS_ASSUME_NONNULL_END
