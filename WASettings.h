#import <Foundation/Foundation.h>
// Separate from the CFPreferences domain: cfprefsd must not overwrite this file.
#define WA_SETTINGS_PATH @"/var/mobile/Library/Preferences/uk.local.waosversion.settings.plist"
static inline NSDictionary *WAReadSettings(void) {
    return [NSDictionary dictionaryWithContentsOfFile:WA_SETTINGS_PATH];
}
// WhatsApp reads a verified copy within its own data container, not the
// external Settings file. Never fall back to implicit defaults on read failure.
#define WA_PROFILE_PATH @"/var/jb/Library/Application Support/WAOSVersion/Profile.plist"
static inline NSString *WADocumentsDirectoryForContainer(NSString *home) {
    if (![home isKindOfClass:NSString.class] || !home.length) return nil;
    return [home stringByAppendingPathComponent:@"Documents"];
}
static inline NSString *WASettingsPathForDocuments(NSString *documents) {
    if (![documents isKindOfClass:NSString.class] || !documents.length) return nil;
    return [documents stringByAppendingPathComponent:@"WAOSVersion/settings.plist"];
}
static inline NSString *WAProcessDocumentsDirectory(void) {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
}
static inline NSString *WAProcessSettingsPath(void) {
    return WASettingsPathForDocuments(WAProcessDocumentsDirectory());
}
static inline NSDictionary *WAReadSettingsAtPath(NSString *path, NSError **error) {
    if (!path.length) {
        if (error) *error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:nil];
        return nil;
    }
    NSData *data=[NSData dataWithContentsOfFile:path options:0 error:error];
    if (!data) return nil;
    id value=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:error];
    if (![value isKindOfClass:NSDictionary.class]) {
        if (error && value) *error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
        return nil;
    }
    return value;
}
static inline NSDictionary *WAReadProcessSettings(void) {
    return WAReadSettingsAtPath(WAProcessSettingsPath(),NULL);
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
    return @[@"HookDeviceVersion",@"HookProcessVersionString",@"HookProcessVersion",@"HookSysctl",@"HookCFParser",@"HookFoundationParser",@"HookOpen",@"HookOpenNoCancel",@"HookOpenAt",@"HookFopen",@"HookCFStream",@"HookDataFile",@"HookDataURL",@"HookDictionaryFile",@"HookDictionaryURL",@"HookDataFileOptions",@"HookDataURLOptions",@"HookPayloadVersion",@"HookPayloadBuild",@"HookWAInternalVersion",@"HookDailyOSBuild",@"HookDictionaryInitFile",@"HookDictionaryURLError",@"HookNamedSysctl"];
}
