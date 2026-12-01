#import <Foundation/Foundation.h>
// Separate from the CFPreferences domain: cfprefsd must not overwrite this file.
#define WA_SETTINGS_PATH @"/var/mobile/Library/Preferences/uk.local.waosversion.settings.plist"
static inline NSDictionary *WAReadSettings(void) {
    return [NSDictionary dictionaryWithContentsOfFile:WA_SETTINGS_PATH];
}
// WhatsApp reads a verified copy within its own data container, not the
// external Settings file. Never fall back to implicit defaults on read failure.
static inline NSString *WAContainerSettingsPath(NSString *home) {
    if (![home isKindOfClass:NSString.class] || !home.length) return nil;
    return [home stringByAppendingPathComponent:@"Library/Preferences/uk.local.waosversion.settings.plist"];
}
static inline NSDictionary *WAReadProcessSettings(void) {
    NSString *path=WAContainerSettingsPath(NSHomeDirectory());
    return path ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
}
static inline BOOL WASettingBool(NSDictionary *settings, NSString *key) {
    id value=settings[key];
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}

// A valid settings dictionary may use default-ON keys. Missing/unreadable settings
// must NEVER turn disabled hooks back on. Changes require an app relaunch.
static inline BOOL WAHookEnabled(NSDictionary *settings, NSString *key) {
    id value=settings[key];
    return [settings isKindOfClass:NSDictionary.class] && (!value || ([value isKindOfClass:NSNumber.class] && [value boolValue]));
}
static inline NSArray *WAHookKeys(void) {
    return @[@"HookDeviceVersion",@"HookProcessVersionString",@"HookProcessVersion",@"HookSysctlByName",@"HookSysctl",@"HookCFParser",@"HookFoundationParser",@"HookOpen",@"HookOpenNoCancel",@"HookOpenAt",@"HookFopen",@"HookCFStream",@"HookDataFile",@"HookDataURL",@"HookDictionaryFile",@"HookDictionaryURL",@"HookDataFileOptions",@"HookDataURLOptions",@"HookPayloadVersion",@"HookPayloadBuild"];
}
