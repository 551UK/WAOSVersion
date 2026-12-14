"""Compile the production callbacks and exercise real method replacement on fixtures."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
source=(root/'Tweak.m').read_text()
callbacks=source[source.index('static NSString *(*originalFormatter)'):source.index('static void installOptionalReporting')]
program=r'''
#import "HTTPUserAgent.h"
#import <objc/runtime.h>
#include <assert.h>
static unsigned calls;
static void optionalSeen(unsigned bit) { calls|=bit; }
static BOOL enabled=YES;
static NSString *version=@"27.2.1";
static NSOperatingSystemVersion actual={16,3,1};
static NSString *fallback(NSOperatingSystemVersion input) { return @"other"; }
@interface Fixture:NSObject
+ (id)agent:(id)value;
- (id)agent;
- (NSInteger)number;
@end
@implementation Fixture
+ (id)agent:(id)value { return value; }
- (id)agent { return @"WhatsApp/2 iOS/16.3 Device/iPhone"; }
- (NSInteger)number { return 7; }
@end
@interface QPWhatsAppOSVersionFilter:NSObject
- (BOOL)version:(id)minimum isSmallerThanOrEqualTo:(id)current;
@end
@implementation QPWhatsAppOSVersionFilter
- (BOOL)version:(id)minimum isSmallerThanOrEqualTo:(id)current { return [minimum isEqual:current]; }
@end
''' + callbacks + r'''
int main(void) { @autoreleasepool {
    originalFormatter=fallback;
    assert([formatInstalledVersion(actual) isEqual:version]);
    assert([formatInstalledVersion((NSOperatingSystemVersion){16,4,0}) isEqual:@"other"]);
    installAgentMethod(@"Fixture",@"agent:",YES,4u);
    installAgentMethod(@"Fixture",@"agent",NO,4u);
    installAgentMethod(@"Fixture",@"number",NO,4u);
    installAgentMethod(@"UnknownFixture",@"agent",NO,4u);
    assert([[Fixture new] number]==7);
    assert([[[Fixture new] agent] isEqual:@"WhatsApp/2 iOS/27.2.1 Device/iPhone"]);
    assert([[Fixture agent:@"[FBAN/WA;FBSV/16.3;X/2]"] isEqual:@"[FBAN/WA;FBSV/27.2.1;X/2]"]);
    assert([[Fixture agent:@"[FBAN/WA;FBSV/16.3.1]"] isEqual:@"[FBAN/WA;FBSV/27.2.1]"]);
    for (id value in @[@"[FBAN/WA;FBSV/16.4]",@"[FBAN/WA;FBSV/16.3;FBSV/16.3]",@"unknown",@7])
        assert([Fixture agent:value]==value);
    assert(![Fixture agent:nil]);
    installPromotionVersion();
    QPWhatsAppOSVersionFilter *filter=[QPWhatsAppOSVersionFilter new];
    assert([filter version:version isSmallerThanOrEqualTo:@"16.3"]);
    assert(![filter version:version isSmallerThanOrEqualTo:@"15.2"]);
    assert(calls==(2u|4u|(1u<<14)));
    enabled=NO;
    assert(![filter version:version isSmallerThanOrEqualTo:@"16.3"]);
    assert([[[Fixture new] agent] isEqual:@"WhatsApp/2 iOS/16.3 Device/iPhone"]);
} return 0; }
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'optional.m'
    p.write_text(program)
    subprocess.run(['clang','-fblocks','-fobjc-arc','-framework','Foundation','-I'+str(root),str(p),'-o',d+'/optional'],check=True)
    subprocess.run([d+'/optional'],check=True)
