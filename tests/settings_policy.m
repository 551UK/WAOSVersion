#import <Foundation/Foundation.h>
#import "WASettings.h"
#include <assert.h>
int main(void) {
    @autoreleasepool {
        assert([WAContainerSettingsPath(@"/tmp/example") isEqualToString:@"/tmp/example/Library/Preferences/uk.local.waosversion.settings.plist"]);
        assert(!WAContainerSettingsPath(nil));
        assert(!WAContainerSettingsPath(@""));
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
