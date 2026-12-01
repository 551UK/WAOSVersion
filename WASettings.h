#import <Foundation/Foundation.h>
// Separate from the CFPreferences domain: cfprefsd must not overwrite this file.
#define WA_SETTINGS_PATH @"/var/mobile/Library/Preferences/uk.local.waosversion.settings.plist"
static inline NSDictionary *WAReadSettings(void) {
    return [NSDictionary dictionaryWithContentsOfFile:WA_SETTINGS_PATH];
}
static inline BOOL WASettingBool(NSDictionary *settings, NSString *key) {
    id value=settings[key];
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}
