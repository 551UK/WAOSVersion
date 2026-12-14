"""Run the real formatter, callback and installer with a mocked import table."""
from pathlib import Path
import subprocess, tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'Tweak.m').read_text()
start = source.index('static BOOL useWhatsAppAgent')
end = source.index('static void *deprecationImportTarget(const char *name) {', start)
harness = r'''
#import <Foundation/Foundation.h>
#import "HTTPUserAgent.h"
#include "Rebind.h"
#include <assert.h>
#include <string.h>
static BOOL enabled=YES, selected=YES, facebook=NO;
static NSOperatingSystemVersion actual={16,3,0};
static NSString *version=@"27.2.1";
static NSString *sample=@"WhatsApp/2.26.46.74 iOS/16.3 Device/iPhone_14_Pro_Max";
static unsigned calls, bindings;
static NSString *original(void) { calls++; return sample; }
static NSString *(*originalHTTPUserAgent)(void);
static void *target=(void *)original;
typedef struct { const char *dli_fname; } Dl_info;
static const char *image="/App/Frameworks/SharedModules.framework/SharedModules";
static BOOL hookEnabled(NSString *key) {
    if ([key isEqual:@"HookFacebookHTTP"]) return facebook;
    assert([key isEqualToString:@"HookHTTPUserAgent"]); return selected;
}
#define RTLD_DEFAULT NULL
static void *dlsym(void *handle, const char *name) {
    assert(!strcmp(name,"WABuildHTTPUserAgentString")); return target;
}
static int dladdr(void *p, Dl_info *info) { info->dli_fname=image; return image!=NULL; }
static void *replacement;
int wa_rebind_symbols(struct wa_rebinding *b, size_t n) {
    assert(n==1 && !strcmp(b[0].name,"WABuildHTTPUserAgentString"));
    replacement=b[0].replacement; bindings++; return 0;
}
'''
harness += source[source.index('static BOOL matchesInstalledOS'):source.index('static void installReportField')]
harness += source[source.index('static id adjustedFields(id agent, BOOL whatsapp, BOOL facebook) {'):source.index('static void installAgentMethod')]
harness += source[start:end]
harness += r'''
static void check(NSString *input, NSString *want) {
    NSString *result=WAHTTPUserAgentWithVersion(input,version);
    assert(result==want || [result isEqualToString:want]);
}
int main(void) { @autoreleasepool {
    check(sample,@"WhatsApp/2.26.46.74 iOS/27.2.1 Device/iPhone_14_Pro_Max");
    check(@"WhatsApp/2.26.46.74 beta iOS/16.3.1 Device/iPhone_14_Pro_Max extra",
          @"WhatsApp/2.26.46.74 beta iOS/27.2.1 Device/iPhone_14_Pro_Max extra");
    check(@"WhatsApp/2.26 iOS/16.3",@"WhatsApp/2.26 iOS/27.2.1");
    for (NSString *unknown in @[@"",@"WhatsApp/2.26 Device/iPhone",@"Safari/1 iOS/16.3",
        @"WhatsApp/2.26 iOS/16.3beta Device/iPhone",@"WhatsApp/2.26 iOS/16.3.1.2",
        @"WhatsApp/2.26 iOS/16.3 iOS/17.0",@"WhatsApp/2.26 Android/16.3"])
        check(unknown,unknown);
    check(@"WhatsApp/2 IOS/16.3 Device/iPhone",@"WhatsApp/2 IOS/27.2.1 Device/iPhone");
    check(@"WhatsAppBusiness/2 IOS/16.3 Device/iPhone",@"WhatsAppBusiness/2 IOS/27.2.1 Device/iPhone");
    check(@"WhatsAppSMB/2 iOS/16.3 Device/iPhone",@"WhatsAppSMB/2 iOS/27.2.1 Device/iPhone");
    NSString *mixed=@"WhatsApp/2 IOS/16.3 iOS/15.1 Device/iPhone";
    check(mixed,mixed);
    check(nil,nil);
    assert((id)WAHTTPUserAgentWithVersion((id)@42,version)==(id)@42);
    for (NSString *bad in @[@"",@"27.2.1\n",@"27.2 Device/fake",@"27",@"0.1"])
        assert(WAHTTPUserAgentWithVersion(sample,bad)==sample);
    assert(WAHTTPUserAgentWithVersion(sample,nil)==sample);
    selected=NO; installHTTPUserAgent(); assert(!bindings);
    selected=YES; enabled=NO; installHTTPUserAgent(); assert(!bindings);
    enabled=YES; version=nil; installHTTPUserAgent(); assert(!bindings);
    version=@"27.2.1"; target=NULL; installHTTPUserAgent(); assert(!bindings);
    target=(void *)reportedHTTPUserAgent; installHTTPUserAgent(); assert(!bindings);
    target=(void *)original; image=NULL; installHTTPUserAgent(); assert(!bindings);
    image="/unrelated.dylib"; installHTTPUserAgent(); assert(!bindings);
    image="/App/Frameworks/SharedModules.framework/SharedModules";
    installHTTPUserAgent(); assert(bindings==1 && replacement==(void *)reportedHTTPUserAgent);
    assert([reportedHTTPUserAgent() isEqualToString:@"WhatsApp/2.26.46.74 iOS/27.2.1 Device/iPhone_14_Pro_Max"]);
    assert(calls==1);
    enabled=NO; assert(reportedHTTPUserAgent()==sample && calls==2);
    enabled=YES; version=@"28.0";
    assert([reportedHTTPUserAgent() isEqualToString:@"WhatsApp/2.26.46.74 iOS/28.0 Device/iPhone_14_Pro_Max"]);
    sample=nil; assert(reportedHTTPUserAgent()==nil);
    enabled=YES; version=@"18.7.2";
    sample=@"[FBAN/WA;FBSV/16.3]";
    assert(reportedHTTPUserAgent()==sample);
    selected=NO; facebook=YES; installHTTPUserAgent();
    assert([reportedHTTPUserAgent() isEqual:@"[FBAN/WA;FBSV/18.7.2]"]);
    sample=@"WhatsApp/2 iOS/16.3 Device/iPhone";
    assert(reportedHTTPUserAgent()==sample);
    sample=@"WhatsApp/2.25 IOS/16.3 Device/iPhone [FBAN/WA;FBSV/16.3;FBLC/en_GB]";
    assert([reportedHTTPUserAgent() isEqual:@"WhatsApp/2.25 IOS/16.3 Device/iPhone [FBAN/WA;FBSV/18.7.2;FBLC/en_GB]"]);
    selected=YES; facebook=NO; installHTTPUserAgent();
    assert([reportedHTTPUserAgent() isEqual:@"WhatsApp/2.25 IOS/18.7.2 Device/iPhone [FBAN/WA;FBSV/16.3;FBLC/en_GB]"]);
    facebook=YES; installHTTPUserAgent();
    assert([reportedHTTPUserAgent() isEqual:@"WhatsApp/2.25 IOS/18.7.2 Device/iPhone [FBAN/WA;FBSV/18.7.2;FBLC/en_GB]"]);
    originalHTTPUserAgent=NULL; assert(reportedHTTPUserAgent()==nil);
    puts("HTTP user-agent OS-only formatting, passthrough and installation gates: PASS");
} }
'''
with tempfile.TemporaryDirectory() as tmp:
    src=Path(tmp)/'http.m'; exe=Path(tmp)/'http'
    src.write_text(harness)
    subprocess.run(['clang','-fno-objc-arc','-framework','Foundation','-I',str(root),str(src),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
