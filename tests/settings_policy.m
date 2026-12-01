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
        NSDictionary *sample=@{@"LoggingEnabled":@YES,@"HookDeviceVersion":@NO,@"WAOSVersionProfile":@{@"ProductVersion":@"16.3"}};
        assert([sample writeToFile:path atomically:YES]);
        assert([WAReadSettingsAtPath(path,NULL) isEqualToDictionary:sample]);
        assert([@"not a plist" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
        error=nil;
        assert(!WAReadSettingsAtPath(path,&error) && error);
        [NSFileManager.defaultManager removeItemAtPath:tmp error:NULL];
        assert(WADeviceMatchingEnabled(@{}));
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
        NSMutableDictionary *off=[NSMutableDictionary new];
        for (NSString *key in WAHookKeys()) off[key]=@NO;
        for (NSString *key in WAHookKeys()) {
            assert(!WAHookEnabled(nil,key));
            assert(!WAHookEnabled(off,key));
            assert(WAHookEnabled(@{},key));
            assert(WAHookEnabled(@{key:@YES},key));
            assert(!WAHookEnabled(@{key:@"invalid"},key));
        }
        puts("Real Objective-C preference semantics: PASS");
    }
    return 0;
}
