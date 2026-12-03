#import <Foundation/Foundation.h>
#import "WASettings.h"
#include <assert.h>
int main(void) {
    @autoreleasepool {
        assert([WASettingsPathForDocuments(WADocumentsDirectoryForContainer(@"/tmp/example")) isEqualToString:@"/tmp/example/Documents/WAOSVersion/settings.plist"]);
        assert(!WASettingsPathForDocuments(nil));
        assert(!WADocumentsDirectoryForContainer(@""));
        NSString *tmp=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSString *path=WASettingsPathForDocuments(WADocumentsDirectoryForContainer(tmp));
        NSError *error=nil;
        assert(!WAReadSettingsAtPath(path,&error) && error);
        assert([NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL]);
        NSDictionary *sample=@{@"IncludeBusiness":@YES,@"HookDeviceVersion":@NO,@"WAOSVersionProfile":@{@"ProductVersion":@"16.3"}};
        assert([sample writeToFile:path atomically:YES]);
        assert([WAReadSettingsAtPath(path,NULL) isEqualToDictionary:sample]);
        assert([@"not a plist" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
        error=nil;
        assert(!WAReadSettingsAtPath(path,&error) && error);
        [NSFileManager.defaultManager removeItemAtPath:tmp error:NULL];
        assert(!WADeviceMatchingEnabled(@{}));
        assert(WADeviceMatchingEnabled(@{@"DeviceSpecificVersion":@YES}));
        assert(!WADeviceMatchingEnabled(@{@"DeviceSpecificVersion":@NO}));
        assert(!WADeviceMatchingEnabled(nil));
        assert(!WADeviceMatchingEnabled(@{@"DeviceSpecificVersion":@"invalid"}));
        NSDictionary *sampleFirmware=@{@"Models":@[@"iPhone12,1",@"iPhone15,3"],@"ProductVersion":@"27.2.1",@"ProductBuildVersion":@"24B156"};
        NSDictionary *sampleProfile=@{@"DeviceFirmware":@[sampleFirmware]};
        assert([WADeviceFirmware(sampleProfile,@"iPhone12,1") isEqual:sampleFirmware]);
        assert([WADeviceFirmware(sampleProfile,@"iPhone15,3") isEqual:sampleFirmware]);
        assert(!WADeviceFirmware(sampleProfile,@"iPhone999,1"));
        assert(!WADeviceFirmware(sampleProfile,nil));
        NSDictionary *manual=@{@"ProductVersion":@"28.0",@"ProductBuildVersion":@"25A123"};
        assert(WAFirmwarePairValid(manual));
        assert(!WAFirmwarePairValid((@{@"ProductVersion":@"28.0\n",@"ProductBuildVersion":@"25A123"})));
        assert(!WAFirmwarePairValid((@{@"ProductVersion":@"28.0",@"ProductBuildVersion":@"25A123\n"})));
        assert([WAManualFirmware(@{@"ManualFirmware":manual},sampleFirmware) isEqual:manual]);
        assert([WAManualFirmware(@{},sampleFirmware) isEqual:sampleFirmware]);
        assert(!WAManualFirmware(@{@"ManualFirmware":@{@"ProductVersion":@"28.0"}},sampleFirmware));
        NSDictionary *response=@{@"identifier":@"iPhone15,3",@"firmwares":@[
            @{@"version":@"28.0",@"buildid":@"25A123",@"signed":@YES},
            @{@"version":@"28.1",@"buildid":@"25B100",@"signed":@NO},
            @{@"version":@"27.9",@"buildid":@"24J100",@"signed":@YES},
            @{@"version":@"29.0",@"buildid":@"26A999a",@"signed":@YES}
        ]};
        assert([WALatestSignedFirmware(response,@"iPhone15,3") isEqual:manual]);
        assert(!WALatestSignedFirmware(response,@"iPhone12,1"));
        NSDictionary *legacy=@{@"LoggingEnabled":@YES,@"HookCFStream":@YES,@"Enabled":@YES,
                                @"IncludeBusiness":@YES,@"HookDeviceVersion":@NO,@"ManualFirmware":manual,
                                @"DeviceSpecificVersion":@NO,@"UnknownKey":@YES};
        NSDictionary *clean=WAActiveSettings(legacy);
        assert(([clean isEqualToDictionary:@{@"IncludeBusiness":@YES,@"HookDeviceVersion":@NO,
                                             @"ManualFirmware":manual,@"DeviceSpecificVersion":@NO}]));
        assert(!WAActiveSettings(nil));
        assert([WAActiveSettings(@{}) count]==0);
        assert([WAStatusGeneration(@{}) isEqual:@"legacy"]);
        NSDictionary *session=@{@"StatusDiagnostics":@YES,@"StatusGeneration":@"session-a"};
        assert([WAActiveSettings(session) isEqual:session]);
        assert([WAStatusGeneration(session) isEqual:@"session-a"]);
        assert([WAStatusPathForDocuments(@"/tmp/Documents") isEqual:@"/tmp/Documents/WAOSVersion/hook-status.plist"]);
        NSMutableDictionary *off=[NSMutableDictionary new];
        for (NSString *key in WAHookKeys()) off[key]=@NO;
        for (NSString *key in WAHookKeys()) {
            assert(!WAHookEnabled(nil,key));
            assert(!WAHookEnabled(off,key));
            assert(WAHookEnabled(@{},key)==(![key isEqual:@"HookHideUpdateBanner"] && ![key isEqual:@"HookExpiryWarning"] && ![WAAdditionalExpiryKeys() containsObject:key] && ![[[WAExperimentalReportingKeys() arrayByAddingObjectsFromArray:WABuildExpiryHookKeys()] arrayByAddingObjectsFromArray:WADeprecationImportKeys()] containsObject:key]));
            assert(WAHookEnabled(@{key:@YES},key));
            assert(!WAHookEnabled(@{key:@"invalid"},key));
        }
        assert(WAPrimaryHookKeys().count==28 && WASecondaryHookKeys().count==17);
        NSMutableDictionary *choices=[NSMutableDictionary dictionary];
        for (NSString *key in WAHookKeys()) choices[key]=@NO;
        choices[@"HookPayloadVersion"]=@YES;
        choices[@"IncludeBusiness"]=@YES;
        assert(WASecondaryEnabledCount(choices)==0);
        for (NSString *key in WASecondaryHookKeys()) choices[key]=@YES;
        assert(WASecondaryEnabledCount(choices)==17);
        assert(![WAHookKeys() containsObject:@"HookSysctlByName"]);
        assert(![WAActiveSettings(@{@"HookSysctlByName":@YES}) objectForKey:@"HookSysctlByName"]);
        assert(WAHookEnabled(choices,@"HookPayloadVersion"));
        assert(!WAHookEnabled(choices,@"HookPayloadBuild"));
        choices[@"HookSysctl"]=@NO;
        assert(WASecondaryEnabledCount(choices)==16);
        for (NSString *key in WADeprecationImportKeys()) {
            assert(!WAHookEnabled(@{},key));
            assert([WAPrimaryHookKeys() containsObject:key]);
            assert(!WAHookEnabled(choices,key));
        }
        assert(!WAHookEnabled(choices,@"HookRootBuildExpired"));
        for (NSString *key in WASecondaryHookKeys()) choices[key]=@NO;
        assert(WASecondaryEnabledCount(choices)==0);
        assert(WAHookEnabled(choices,@"HookPayloadVersion"));
        assert([choices[@"IncludeBusiness"] boolValue]);
        assert([WAPrimaryHookKeys() containsObject:@"HookNamedSupportVersion"]);
        for (NSString *key in WABuildExpiryHookKeys()) {
            assert([WAPrimaryHookKeys() containsObject:key]);
            assert(![WASecondaryHookKeys() containsObject:key]);
            assert(!WAHookEnabled(choices,key));
        }
        puts("Real Objective-C preference semantics and secondary group: PASS");
    }
    return 0;
}
