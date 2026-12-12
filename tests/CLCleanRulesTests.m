//
//  CLCleanRulesTests.m
//  Cleaner host tests for Safe-mode classification, whitelist, and ZIP safety.
//

#import <Foundation/Foundation.h>
#import <assert.h>
#import "CLCleanRules.h"
#import "CLZip.h"

static void test_classification(void)
{
    assert(cl_classify_relative_path(@"Library/Caches/com.example/thumb.jpg", NO, NO, YES) == CLDataCategorySafeCache);
    assert(cl_classify_relative_path(@"tmp/session.tmp", NO, NO, YES) == CLDataCategoryTempFile);

    // Databases, chat history, account configs, user files, symlinks, and unknown paths must be protected.
    assert(!cl_category_is_deletable(cl_classify_relative_path(@"Library/Caches/com.example/store.sqlite", NO, NO, YES)));
    assert(!cl_category_is_deletable(cl_classify_relative_path(@"Library/Caches/chat_msg_backup/data.bin", NO, NO, YES)));
    assert(!cl_category_is_deletable(cl_classify_relative_path(@"Library/Preferences/com.example.plist", NO, NO, YES)));
    assert(!cl_category_is_deletable(cl_classify_relative_path(@"Documents/invoice.pdf", NO, NO, YES)));
    assert(!cl_category_is_deletable(cl_classify_relative_path(@"Library/Caches/evil_link", NO, YES, NO)));
    assert(!cl_category_is_deletable(cl_classify_relative_path(@"Library/CustomData/blob.dat", NO, NO, YES)));
}

static void test_whitelist(void)
{
    NSString *bid = @"com.example.test.whitelist";
    cl_whitelist_set_trusted(bid, YES);
    assert(cl_whitelist_contains(bid));
    cl_whitelist_set_trusted(bid, NO);
    assert(!cl_whitelist_contains(bid));
}

static void test_zip_roundtrip(void)
{
    NSString *base = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSString *srcDir = [base stringByAppendingPathComponent:@"src"];
    NSString *outDir = [base stringByAppendingPathComponent:@"out"];
    NSString *zipPath = [base stringByAppendingPathComponent:@"test.zip"];
    NSFileManager *fm = NSFileManager.defaultManager;
    assert([fm createDirectoryAtPath:srcDir withIntermediateDirectories:YES attributes:nil error:nil]);
    NSData *payload = [@"Cleaner 1.0 ZIP test" dataUsingEncoding:NSUTF8StringEncoding];
    assert([payload writeToFile:[srcDir stringByAppendingPathComponent:@"hello.txt"] atomically:YES]);

    NSString *err = nil;
    assert(cl_zip_items(@[srcDir], zipPath, &err));
    NSUInteger count = 0;
    assert(cl_unzip_file(zipPath, outDir, &count, &err));
    assert(count == 1);
    NSData *roundtrip = [NSData dataWithContentsOfFile:[outDir stringByAppendingPathComponent:@"src/hello.txt"]];
    assert([roundtrip isEqualToData:payload]);

    [fm removeItemAtPath:base error:nil];
}

int main(void)
{
    @autoreleasepool {
        test_classification();
        test_whitelist();
        test_zip_roundtrip();
        printf("CLCleanRulesTests: PASS\n");
    }
    return 0;
}
