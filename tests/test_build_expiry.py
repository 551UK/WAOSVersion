"""Exercise the actual expiry installer against Objective-C fixture classes on macOS."""
from pathlib import Path
import subprocess, tempfile
r = Path(__file__).resolve().parents[1]
s = (r/'Tweak.m').read_text()
code = s[s.index('static void ignoreServerExpiry('):s.index('// The app executable imports WASystemVersion')]
ctor = s.split('__attribute__((constructor))',1)[1]
assert ctor.index('if (!settings || !anyHook) return;') < ctor.index('installBuildExpiryHooks();') < ctor.index('if (!anyLegacyHook) { atomic_store(&waProfileStatus,WAProfileNoHooks); return; }')
pre = r'''
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "WASettings.h"
#include "StatusDiagnostics.h"
#include <assert.h>
#include <string.h>
static NSDictionary *settings;
static BOOL hookEnabled(NSString *key) { return WAHookEnabled(settings,key); }
static int setters;
static void originalSetter(id self,SEL cmd) { setters++; }
static BOOL originalGetter(id self,SEL cmd) { return YES; }
'''
main = r'''
int main(int argc,char **argv) { @autoreleasepool {
    int mask=atoi(argv[1]), mode=atoi(argv[2]);
    NSArray *names=@[@"WhatsAppAppDelegate",@"WARootViewControllerInitializationManager",@"WARootViewController"];
    SEL setter=sel_registerName("setBuildExpiredByServer"),getter=sel_registerName("isBuildExpired");
    Class parent=objc_allocateClassPair(NSObject.class,"ExpiryParent",0);
    class_addMethod(parent,sel_registerName("expireBuild"),(IMP)originalSetter,"v@:");
    class_addMethod(parent,setter,(IMP)originalSetter,"v@:");
    class_addMethod(parent,getter,(IMP)originalGetter,"B@:");
    objc_registerClassPair(parent);
    for (NSString *name in names) {
        if (mode==1 && [name isEqual:names[0]]) continue; // missing class
        Class cls=objc_allocateClassPair(parent,name.UTF8String,0);
        // mode 0 inherits methods: replacements must not mutate the superclass.
        if (mode==2) {
            class_addMethod(cls,setter,(IMP)originalSetter,"i@:");
            class_addMethod(cls,getter,(IMP)originalGetter,"@@:");
        }
        objc_registerClassPair(cls);
    }
    NSMutableDictionary *d=[NSMutableDictionary dictionary];
    NSArray *keys=WABuildExpiryHookKeys();
    for (NSUInteger i=0;i<4;i++) {
        assert(!WAHookEnabled(@{},keys[i]));
        d[keys[i]]=@((mask>>i)&1);
    }
    d[@"HookDelegateExpiredRead"]=@((mask>>4)&1);
    d[@"HookRootExpireAction"]=@((mask>>5)&1);
    settings=mode==3?nil:d;
    waDiagEnabled=true;
    installBuildExpiryHooks();
    NSString *targets[]={names[0],names[1],names[1],names[2]};
    for (int i=0;i<4;i++) {
        Class cls=NSClassFromString(targets[i]);
        if (!cls) continue;
        SEL sel=i<2?setter:getter;
        IMP imp=class_getMethodImplementation(cls,sel);
        BOOL active=mode!=2 && mode!=3 && ((mask>>i)&1);
        if (i<2) {
            setters=0; ((void(*)(id,SEL))imp)(nil,sel);
            assert(setters==!active);
        } else assert(((BOOL(*)(id,SEL))imp)(nil,sel)==!active);
    }
    if (mode==1 && (mask&1)) assert(atomic_load(&waExpiryInstallState[0])==WAExpiryClassMissing);
    if (mode==2 && (mask&1)) assert(atomic_load(&waExpiryInstallState[0])==WAExpirySignatureMismatch);
    if (mode==0 && (mask&1)) assert(atomic_load(&waExpiryInstallState[0])==WAExpiryInstalled);
    Class delegate=NSClassFromString(names[0]);
    if (delegate && mode!=2) {
        IMP get=class_getMethodImplementation(delegate,getter);
        assert(((BOOL(*)(id,SEL))get)(nil,getter)==!(mode!=3 && (mask&16)));
    }
    SEL expire=sel_registerName("expireBuild");
    IMP action=class_getMethodImplementation(NSClassFromString(names[2]),expire);
    setters=0; ((void(*)(id,SEL))action)(nil,expire);
    assert(setters==!(mode!=3 && (mask&32)));
    assert(class_getMethodImplementation(parent,setter)==(IMP)originalSetter);
    assert(class_getMethodImplementation(parent,getter)==(IMP)originalGetter);
} return 0; }
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'expiry.m'; exe=Path(d)/'expiry'
    p.write_text(pre+code+main)
    subprocess.run(['clang','-framework','Foundation','-I'+str(r),str(p),'-o',str(exe)],check=True)
    for mode in range(4):
        for mask in range(64):
            subprocess.run([str(exe),str(mask),str(mode)],check=True)
print('Build expiry: 64 combinations, missing classes, incompatible signatures, nil settings and inherited-method isolation PASS')

