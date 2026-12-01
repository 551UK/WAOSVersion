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

// Missing hook preferences mean ON. Changes take effect on the next app launch.
static inline BOOL WAHookEnabled(NSDictionary *settings, NSString *key) {
    id value=settings[key];
    return !value || ([value isKindOfClass:NSNumber.class] && [value boolValue]);
}
static inline NSArray *WAHookKeys(void) {
    return @[@"HookDeviceVersion",@"HookProcessVersionString",@"HookProcessVersion",@"HookSysctlByName",@"HookSysctl",@"HookCFParser",@"HookFoundationParser",@"HookOpen",@"HookOpenNoCancel",@"HookOpenAt",@"HookFopen",@"HookCFStream",@"HookDataFile",@"HookDataURL",@"HookDictionaryFile",@"HookDictionaryURL",@"HookDataFileOptions",@"HookDataURLOptions",@"HookPayloadVersion",@"HookPayloadBuild"];
}
