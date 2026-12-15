#import <Foundation/Foundation.h>
#import <TargetConditionals.h>
#if TARGET_OS_IPHONE
#include <roothide.h>
#else
// Host-only Foundation policy tests.
#define jbroot(path) (path)
#endif
// Separate from the CFPreferences domain: cfprefsd must not overwrite this file.
#define WA_SETTINGS_PATH jbroot(@"/var/mobile/Library/Preferences/uk.local.waosversion.settings.plist")
static inline NSDictionary *WAReadSettings(void) {
    return [NSDictionary dictionaryWithContentsOfFile:WA_SETTINGS_PATH];
}
#define WA_PROFILE_PATH jbroot(@"/Library/Application Support/WAOSVersion/Profile.plist")
// Never construct a path from an arbitrary bundle identifier.
static inline NSString *WAStatusPath(NSString *identifier) {
    if ([identifier isEqual:@"net.whatsapp.WhatsApp"])
        return jbroot(@"/var/mobile/Library/Preferences/uk.local.waosversion.status.plist");
    if ([identifier isEqual:@"net.whatsapp.WhatsAppSMB"])
        return jbroot(@"/var/mobile/Library/Preferences/uk.local.waosversion.business.status.plist");
    return nil;
}
static inline NSString *WAStatusGeneration(NSDictionary *settings) {
    id value=settings[@"StatusGeneration"];
    return [value isKindOfClass:NSString.class] && [value length]>0 && [value length]<=64 ? value : @"legacy";
}
static inline NSString *WAProcessSettingsPath(void) {
    return WA_SETTINGS_PATH;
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
static inline BOOL WASettingBool(NSDictionary *settings, NSString *key) {
    id value=settings[key];
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}

// Automatic matching is opt-in; explicit choices survive upgrades.
static inline BOOL WADeviceMatchingEnabled(NSDictionary *settings) {
    return [settings isKindOfClass:NSDictionary.class] && WASettingBool(settings,@"DeviceSpecificVersion");
}
// Exact hardware identifiers only. Unknown hardware has no automatic target.
static inline NSDictionary *WADeviceFirmware(NSDictionary *profile, NSString *machine) {
    if (![profile isKindOfClass:NSDictionary.class] || ![machine isKindOfClass:NSString.class] || !machine.length) return nil;
    id groups=profile[@"DeviceFirmware"];
    if (![groups isKindOfClass:NSArray.class]) return nil;
    for (id item in groups) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        id models=item[@"Models"];
        if ([models isKindOfClass:NSArray.class] && [models containsObject:machine]) return item;
    }
    return nil;
}

// Manual overrides are saved as a single pair; malformed stored values fail closed.
static inline BOOL WAFirmwarePairValid(id pair) {
    if (![pair isKindOfClass:NSDictionary.class]) return NO;
    id v=pair[@"ProductVersion"], b=pair[@"ProductBuildVersion"];
    if (![v isKindOfClass:NSString.class] || ![b isKindOfClass:NSString.class]) return NO;
    return [v rangeOfString:@"^[1-9][0-9]{0,2}\\.[0-9]{1,3}(\\.[0-9]{1,3})?\\z" options:NSRegularExpressionSearch].location!=NSNotFound &&
        [b rangeOfString:@"^[0-9]{2}[A-Z][0-9]{1,5}[a-z]?\\z" options:NSRegularExpressionSearch].location!=NSNotFound;
}
static inline NSDictionary *WAManualFirmware(NSDictionary *settings, NSDictionary *bundled) {
    id custom=settings[@"ManualFirmware"];
    if (custom) return WAFirmwarePairValid(custom) ? custom : nil;
    return WAFirmwarePairValid(bundled) ? bundled : nil;
}
static inline NSDictionary *WALatestSignedFirmware(id response, NSString *model) {
    if (![response isKindOfClass:NSDictionary.class] || ![response[@"identifier"] isEqual:model] ||
        ![response[@"firmwares"] isKindOfClass:NSArray.class]) return nil;
    NSDictionary *best=nil;
    for (id item in response[@"firmwares"]) {
        if (![item isKindOfClass:NSDictionary.class] || ![item[@"signed"] isKindOfClass:NSNumber.class] || ![item[@"signed"] boolValue]) continue;
        id v=item[@"version"],b=item[@"buildid"];
        if (!v || !b) continue;
        NSDictionary *pair=@{@"ProductVersion":v,@"ProductBuildVersion":b};
        if (!WAFirmwarePairValid(pair) || [b rangeOfString:@"[a-z]$" options:NSRegularExpressionSearch].location!=NSNotFound) continue;
        if (!best || [v compare:best[@"ProductVersion"] options:NSNumericSearch]==NSOrderedDescending) best=pair;
    }
    return best;
}

// A valid settings dictionary may use default-ON keys. Missing/unreadable settings
// must NEVER turn disabled hooks back on. Changes require an app relaunch.
static inline NSArray *WAOptionalKeys(void) {
    return @[@"HookMetaVersion",@"HookVersionFormatter",@"HookFOALoggedOut",@"HookFOAProperties"];
}
static inline NSArray *WAExperimentalReportingKeys(void) {
    return [@[@"HookNamedProductVersion",@"HookNamedOSBuild",@"HookNamedSupportVersion",@"HookInternalVersionImport"] arrayByAddingObjectsFromArray:WAOptionalKeys()];
}
static inline NSArray *WABuildExpiryHookKeys(void) {
    return @[@"HookDelegateServerExpiry",@"HookInitializationServerExpiry",@"HookInitializationBuildExpired",@"HookRootBuildExpired"];
}
static inline NSArray *WADeprecationImportKeys(void) {
    return @[@"HookPlatformDeprecatedImport",@"HookDeprecationNagsImport",@"HookDeprecationCutoffDateImport",@"HookDeprecationCutoffPassedImport"];
}
static inline NSArray *WAAdditionalExpiryKeys(void) {
    return @[@"HookStoredExpiryDate",@"HookAppExpiryDate",@"HookDelegateExpiredRead",@"HookRootExpireAction",@"HookUpdateAlert"];
}
static inline NSArray *WANoticeKeys(void) {
    return @[@"HookExpiryScreen"];
}
static inline NSArray *WAExtraLocalKeys(void) {
    return @[@"HookNumericVersion",@"HookVersionFile",@"HookVersionURL",@"HookVersionFopen",@"HookVersionStream"];
}
static inline NSArray *WALocalKeys(void) {
    return [@[@"HookDeviceVersion",@"HookProcessVersion",@"HookNamedProductVersion",
              @"HookNamedOSBuild",@"HookNamedSupportVersion"] arrayByAddingObjectsFromArray:WAExtraLocalKeys()];
}
static inline BOOL WASectionEnabled(NSDictionary *settings, NSString *section) {
    if (![settings isKindOfClass:NSDictionary.class]) return NO;
    return !settings[section] || WASettingBool(settings,section);
}
static inline BOOL WAHookSelected(NSDictionary *settings, NSString *key) {
    if (![settings isKindOfClass:NSDictionary.class]) return NO;
    id value=settings[key];
    if (value) return [value isKindOfClass:NSNumber.class] && [value boolValue];
    return ![WANoticeKeys() containsObject:key] &&
           ![key isEqual:@"HookLegacyCamera"] &&
           ![key isEqual:@"HookHideUpdateBanner"] &&
           ![key isEqual:@"HookExpiryWarning"] &&
           ![WAAdditionalExpiryKeys() containsObject:key] &&
           ![WABuildExpiryHookKeys() containsObject:key] &&
           ![WADeprecationImportKeys() containsObject:key];
}
// Preferences display saved choices. Installers and diagnostics use effective choices.
static inline BOOL WAHookEnabled(NSDictionary *settings, NSString *key) {
    if ([key isEqual:@"HookLegacyCamera"]) return WAHookSelected(settings,key);
    NSString *section=[WALocalKeys() containsObject:key] ? @"LocalEnabled" : @"ApplicationEnabled";
    return WASectionEnabled(settings,section) && WAHookSelected(settings,key);
}
static inline NSArray *WADeprecationHookKeys(void) {
    return @[@"HookPlatformDeprecated",@"HookDeprecationNags",@"HookDeprecationCutoffDate",@"HookDeprecationCutoffPassed"];
}
static inline NSArray *WAOriginalHookKeys(void) {
    return @[@"HookDeviceVersion",@"HookProcessVersion",@"HookPayloadVersion",@"HookPayloadBuild",@"HookWAInternalVersion"];
}

static inline NSArray *WALegacyHookKeys(void) {
    return [[[WAOriginalHookKeys() arrayByAddingObjectsFromArray:WAExperimentalReportingKeys()] arrayByAddingObject:@"HookHTTPUserAgent"] arrayByAddingObjectsFromArray:WAExtraLocalKeys()];
}
static inline NSArray *WAHookKeys(void) {
    return [[[[[WALegacyHookKeys() arrayByAddingObjectsFromArray:WADeprecationHookKeys()] arrayByAddingObjectsFromArray:WABuildExpiryHookKeys()] arrayByAddingObjectsFromArray:WADeprecationImportKeys()] arrayByAddingObjectsFromArray:[WAAdditionalExpiryKeys() arrayByAddingObjectsFromArray:@[@"HookHideUpdateBanner",@"HookExpiryWarning",@"HookLegacyCamera"]]] arrayByAddingObjectsFromArray:WANoticeKeys()];
}

// A truncated plist containing only profile or diagnostic metadata is not a configuration.
static inline BOOL WAHasHookConfiguration(NSDictionary *settings) {
    if (![settings isKindOfClass:NSDictionary.class]) return NO;
    for (NSString *key in WAHookKeys())
        if ([settings[key] isKindOfClass:NSNumber.class]) return YES;
    return NO;
}

static inline NSArray *WAApplicationKeys(void) {
    NSMutableArray *keys=[NSMutableArray arrayWithArray:WAHookKeys()];
    [keys removeObjectsInArray:WALocalKeys()];
    [keys removeObject:@"HookLegacyCamera"];
    return [NSArray arrayWithArray:keys];
}

// Fresh-install defaults are explicit in DefaultSettings.plist. Keep the legacy
// missing-key policy above so upgrades preserve existing effective choices.
static inline NSArray *WAPrimaryHookKeys(void) {
    return [[[[@[@"HookPayloadVersion",@"HookPayloadBuild",@"HookProcessVersion",@"HookNamedOSBuild",@"HookNamedSupportVersion",@"HookNamedProductVersion",@"HookInternalVersionImport",@"HookWAInternalVersion",@"HookDeviceVersion",@"HookHTTPUserAgent",@"HookInitializationBuildExpired",@"HookRootBuildExpired",@"HookInitializationServerExpiry",@"HookDelegateServerExpiry",@"HookStoredExpiryDate",@"HookAppExpiryDate",@"HookDelegateExpiredRead",@"HookRootExpireAction",@"HookHideUpdateBanner",@"HookExpiryWarning",@"HookUpdateAlert",@"HookPlatformDeprecatedImport",@"HookPlatformDeprecated",@"HookDeprecationCutoffPassedImport",@"HookDeprecationCutoffPassed",@"HookDeprecationCutoffDateImport",@"HookDeprecationCutoffDate",@"HookDeprecationNagsImport",@"HookDeprecationNags"] arrayByAddingObjectsFromArray:WAOptionalKeys()] arrayByAddingObject:@"HookLegacyCamera"] arrayByAddingObjectsFromArray:WANoticeKeys()] arrayByAddingObjectsFromArray:WAExtraLocalKeys()];
}
// Persist only currently supported controls; preserve explicit values and fail-closed validation.
static inline NSDictionary *WAActiveSettings(NSDictionary *settings) {
    if (![settings isKindOfClass:NSDictionary.class]) return nil;
    NSMutableDictionary *active=[NSMutableDictionary dictionary];
    NSArray *keys=[WAHookKeys() arrayByAddingObjectsFromArray:@[@"LocalEnabled",@"ApplicationEnabled",@"IncludeBusiness",@"DeviceSpecificVersion",@"ManualFirmware",@"StatusDiagnostics",@"StatusGeneration"]];
    for (NSString *key in keys) {
        id value=settings[key];
        if (value) active[key]=value;
    }
    return active;
}
