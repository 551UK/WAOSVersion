"""Test the four OS-deprecation switches against the actual installer with mocked symbols."""
from pathlib import Path
import subprocess,tempfile,plistlib
r=Path(__file__).resolve().parents[1]
s=(r/'Tweak.m').read_text()
keys=["HookPlatformDeprecated","HookDeprecationNags","HookDeprecationCutoffDate","HookDeprecationCutoffPassed"]
names=["WAIsPlatformDeprecated","WAShouldShowPlatformDeprecationNags","WADeprecatedPlatformCutOffDate","WAIsAfterDeprecatedPlatformCutoffDate"]
assert all(k in s for k in keys)
items=plistlib.loads((r/'prefs/Resources/Hooks.plist').read_bytes())['items']
# UI priority order is tested in test_hook_switches.py; symbol ABI order remains fixed here.
visible=[i['key'] for i in items if i.get('key') in keys]
assert len(visible)==len(keys) and set(visible)==set(keys)
assert all(next(i for i in items if i.get('key')==k)['waSubtitle']==n for k,n in zip(keys,names))
ctor=s.split('__attribute__((constructor))',1)[1]
assert ctor.index('if (!settings || !anyHook) return;') < ctor.index('installDeprecationHooks();') < ctor.index('if (!anyLegacyHook) return;') < ctor.index('NSDictionary *profile=')
start=s.index('static BOOL deprecationFalse(')
end=s.index('// Private build-expiry methods',start)
code=s[start:end]
# The symbol resolver is replaced by a recording mock, preserving the actual installer.
a=code.index('static void *deprecationTarget(')
b=code.index('static void installDeprecationHooks(',a)
pre=r'''
#import <Foundation/Foundation.h>
#import "WASettings.h"
#include <assert.h>
#include <string.h>
static NSDictionary *settings;
static int counts[4];
static int mapping[4]={0,1,2,3};
static int tokens[4];
static BOOL hookEnabled(NSString *key) { return WAHookEnabled(settings,key); }
static void *deprecationTarget(const char *name) {
    const char *names[]={"WAIsPlatformDeprecated","WAShouldShowPlatformDeprecationNags","WADeprecatedPlatformCutOffDate","WAIsAfterDeprecatedPlatformCutoffDate"};
    for(int i=0;i<4;i++) if(!strcmp(name,names[i])) return mapping[i]<0?NULL:&tokens[mapping[i]];
    return NULL;
}
static void fakeHook(void *target,void *replacement,void **original) {
    int i=(int)((int *)target-tokens); assert(i>=0 && i<4);
    counts[i]++; *original=target;
    if (i==2) assert([((NSDate *(*)(void))replacement)() timeIntervalSinceNow]>0);
    else assert(!((BOOL(*)(void))replacement)());
}
static void (*hookFunction)(void *,void *,void **)=fakeHook;
'''
main=r'''
static void run(unsigned mask) {
    NSMutableDictionary *d=[NSMutableDictionary dictionary];
    NSArray *keys=WADeprecationHookKeys();
    for(unsigned i=0;i<4;i++) d[keys[i]]=@((mask>>i)&1);
    settings=d; memset(counts,0,sizeof(counts)); installDeprecationHooks();
}
int main(void) { @autoreleasepool {
    assert(WADeprecationHookKeys().count==4);
    for(unsigned mask=0;mask<16;mask++) {
        run(mask);
        for(unsigned i=0;i<4;i++) assert(counts[i]==((mask>>i)&1));
    }
    mapping[1]=0;
    for(unsigned mask=0;mask<16;mask++) {
        run(mask); assert(counts[0]==!!(mask&3)); assert(counts[1]==0);
        assert(counts[2]==!!(mask&4)); assert(counts[3]==!!(mask&8));
    }
    mapping[0]=-1; mapping[1]=-1; run(15); assert(counts[0]==0 && counts[1]==0 && counts[2]==1 && counts[3]==1);
    mapping[0]=2; run(15); assert(counts[2]==0 && counts[3]==1);
    settings=nil; memset(counts,0,sizeof(counts)); installDeprecationHooks();
    for(int i=0;i<4;i++) assert(counts[i]==0);
    puts("OS deprecation: all 16 switch combinations, aliases, missing symbols and ABI conflicts PASS");
} return 0; }
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'deprecation.m'; exe=Path(d)/'deprecation'
    p.write_text(pre+code[:a]+code[b:]+main)
    subprocess.run(['clang','-fblocks','-framework','Foundation','-I'+str(r),str(p),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
