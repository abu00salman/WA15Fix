// WA15Fix - WFLog.m
// SPDX-License-Identifier: MIT

#import "WFLog.h"

#include <os/log.h>
#include <stdio.h>

static os_log_t sLog;
static dispatch_queue_t sQueue;
static FILE *sFile;
static NSString *sDir;
static BOOL sToFile;

NSString *WFLogDirectory(void) {
    return sDir;
}

void WFLogStart(BOOL toFile) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sLog = os_log_create("com.abu00salman.wa15fix", "tweak");
        sQueue = dispatch_queue_create("com.abu00salman.wa15fix.log", DISPATCH_QUEUE_SERIAL);
        sToFile = toFile;

        NSArray<NSString *> *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
        if (caches.count == 0) return;
        sDir = [caches.firstObject stringByAppendingPathComponent:@"WA15Fix"];
        // Only our own new folder is created. Nothing else in the container is touched.
        [[NSFileManager defaultManager] createDirectoryAtPath:sDir withIntermediateDirectories:YES attributes:nil error:nil];
        if (!toFile) return;

        dispatch_sync(sQueue, ^{
            NSString *path = [sDir stringByAppendingPathComponent:@"WA15Fix.log"];
            NSString *prev = [sDir stringByAppendingPathComponent:@"WA15Fix.previous.log"];
            NSFileManager *fm = [NSFileManager defaultManager];
            if ([fm fileExistsAtPath:path]) {
                [fm removeItemAtPath:prev error:nil];
                [fm moveItemAtPath:path toPath:prev error:nil];
            }
            sFile = fopen(path.fileSystemRepresentation, "w");
        });
    });
}

void WFLog(NSString *format, ...) {
    if (!format) return;
    va_list ap;
    va_start(ap, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:ap];
    va_end(ap);

    if (sLog) {
        os_log(sLog, "[WA15Fix] %{public}s", msg.UTF8String ?: "");
    }
    if (!sToFile || !sQueue) return;

    NSDate *now = [NSDate date];
    dispatch_async(sQueue, ^{
        if (!sFile) return;
        static NSDateFormatter *fmt;
        if (!fmt) {
            fmt = [NSDateFormatter new];
            fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
            fmt.dateFormat = @"HH:mm:ss.SSS";
        }
        fprintf(sFile, "%s %s\n", [fmt stringFromDate:now].UTF8String ?: "", msg.UTF8String ?: "");
        fflush(sFile);
    });
}

void WFLogWriteSideFile(NSString *name, NSString *contents) {
    if (!sDir || !name || !contents || !sQueue) return;
    NSString *path = [sDir stringByAppendingPathComponent:name.lastPathComponent];
    dispatch_async(sQueue, ^{
        [contents writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
}
