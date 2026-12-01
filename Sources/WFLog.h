// WA15Fix - WFLog.h
// Diagnostic log. Only tweak-internal facts are written (hook names, versions,
// counters). Never messages, contacts, phone numbers, keys or other user data.
//
// SPDX-License-Identifier: MIT

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

// Opens Library/Caches/WA15Fix/ inside the WhatsApp container (creating only
// that new folder). The previous log is kept as WA15Fix.previous.log.
void WFLogStart(BOOL toFile);

void WFLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

// Writes a whole file into the WA15Fix cache folder (used for the discovery report).
void WFLogWriteSideFile(NSString *name, NSString *contents);

// Directory used by the tweak, or nil if unavailable.
NSString *WFLogDirectory(void);

#ifdef __cplusplus
}
#endif
