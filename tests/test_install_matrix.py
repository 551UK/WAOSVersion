"""Compile the real installers with recording replacements, then test each switch.
Runs on macOS CI: Foundation and the ObjC runtime are real; hook mutations are mocked.
"""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1];source=(r/'Tweak.m').read_text()
def body(marker):
    start=source.index(marker); opening=source.index('{',start); depth=0
    for i in range(opening,len(source)):
        if source[i]=='{':depth+=1
        elif source[i]=='}':
            depth-=1
            if depth==0:return source[start:i+1]
    raise AssertionError(marker)
functions=[body(m) for m in ['static BOOL hookEnabled(', 'static BOOL installFunction(', 'static BOOL installStringGetter(', 'static void installPayloadHooks(', 'static void installFoundationParser(', 'static void installFileReaders(', 'static void installAdditionalDictionaryReaders(', 'static void installTelemetryBuild(']]
start=source.index('        if (hookEnabled(@"HookDeviceVersion"))')
end=source.index('        // Never enumerate the runtime class list:',start)
core='static void installCore(void) {\n'+source[start:end]+'\n}'
pre=r'''
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "WASettings.h"
#include <assert.h>
#include <string.h>
static NSDictionary *hookSettings;
static NSMutableArray *installedHooks;
static NSMutableSet *installed;
static BOOL enabled=YES;
static NSString *version=@"27.2.1",*build=@"24B156",*realVersion=@"16.3",*descriptionString=@"Version 27.2.1";
static NSOperatingSystemVersion targetVersion={27,2,1},actual={16,3,0};
static BOOL recordHit(NSString *name) { return NO; }
static void recordValueHit(NSString *name,id value,id replacement) {}
static id rewriteFileResult(id result,id path) { return result; }
static NSDictionary *replaceSystemDictionary(NSDictionary *d) { return d; }
static BOOL WAHookTargetSupported(const void *target) { return target!=NULL; }
static void *fakeDlsym(void *handle,const char *name) { return (void *)name; }
static void fakeHook(void *target,void *replacement,void **original) {
    [installed addObject:[NSString stringWithUTF8String:(const char *)target]]; *original=target;
}
static void (*hookFunction)(void *,void *,void **)=fakeHook;
static IMP recordReplacement(Class cls,SEL sel,IMP imp,const char *type) {
    [installed addObject:[NSString stringWithFormat:@"%s.%@",class_getName(cls),NSStringFromSelector(sel)]];
    return NULL;
}
#define RTLD_DEFAULT NULL
#define dlsym fakeDlsym
#define class_replaceMethod recordReplacement
@interface UIDevice : NSObject
- (NSString *)systemVersion;
@end
@implementation UIDevice
- (NSString *)systemVersion { return @"16.3"; }
@end
@interface WAPBClientPayload_UserAgent : NSObject
@property(nonatomic,copy) NSString *osVersion;
@property(nonatomic,copy) NSString *osBuildNumber;
@end
@implementation WAPBClientPayload_UserAgent
@end
@interface WamEventDaily : NSObject
@property(nonatomic,copy) NSString *os_build_number;
@end
@implementation WamEventDaily
@end
'''
expected={
'HookDeviceVersion':['UIDevice.systemVersion'],
'HookProcessVersionString':['NSProcessInfo.operatingSystemVersionString'],
'HookProcessVersion':['NSProcessInfo.operatingSystemVersion','NSProcessInfo.isOperatingSystemAtLeastVersion:'],
'HookSysctl':['sysctl'],
'HookNamedSysctl':['sysctlbyname'],
'HookCFParser':['CFPropertyListCreateWithData'],
'HookFoundationParser':['NSPropertyListSerialization.propertyListWithData:options:format:error:'],
'HookOpen':['open'],'HookOpenNoCancel':['open$NOCANCEL'],'HookOpenAt':['openat'],'HookFopen':['fopen'],'HookCFStream':['CFReadStreamCreateWithFile'],
'HookDataFile':['NSData.dataWithContentsOfFile:'],'HookDataURL':['NSData.dataWithContentsOfURL:'],
'HookDictionaryFile':['NSDictionary.dictionaryWithContentsOfFile:'],'HookDictionaryURL':['NSDictionary.dictionaryWithContentsOfURL:'],
'HookDataFileOptions':['NSData.dataWithContentsOfFile:options:error:'],'HookDataURLOptions':['NSData.dataWithContentsOfURL:options:error:'],
'HookPayloadVersion':['WAPBClientPayload_UserAgent.osVersion','WAPBClientPayload_UserAgent.setOsVersion:'],
'HookPayloadBuild':['WAPBClientPayload_UserAgent.osBuildNumber','WAPBClientPayload_UserAgent.setOsBuildNumber:'],
'HookWAInternalVersion':['WASystemVersion'],
'HookDailyOSBuild':['WamEventDaily.os_build_number','WamEventDaily.setOs_build_number:'],
'HookDictionaryInitFile':['NSDictionary.initWithContentsOfFile:'],
'HookDictionaryURLError':['NSDictionary.dictionaryWithContentsOfURL:error:']}
exports=['WASystemVersion','sysctlbyname','sysctl','CFPropertyListCreateWithData','open','open$NOCANCEL','openat','fopen','CFReadStreamCreateWithFile']
run='static void runInstallers(void) { [installed removeAllObjects]; installCore(); installPayloadHooks(); installFoundationParser(); installFileReaders(); installAdditionalDictionaryReaders(); installTelemetryBuild(); void *original=NULL;\n'
run+='\n'.join('installFunction("'+n+'",NULL,&original);' for n in exports)+'\n}\n'
expected_literal='@{'+','.join('@"'+k+'":@['+','.join('@"'+v+'"' for v in vals)+']' for k,vals in expected.items())+'}'
main=r'''
int main(void) { @autoreleasepool {
    installedHooks=[NSMutableArray new]; installed=[NSMutableSet new];
    NSDictionary *expected=EXPECTED;
    NSMutableDictionary *flags=[NSMutableDictionary new];
    for (NSString *key in WAHookKeys()) flags[key]=@YES;
    hookSettings=flags; runInstallers();
    NSMutableSet *all=[NSMutableSet new]; for (NSArray *values in expected.allValues) [all addObjectsFromArray:values];
    assert([installed isEqualToSet:all]);
    for (NSString *key in WAHookKeys()) {
        for (NSString *k in WAHookKeys()) flags[k]=@NO;
        flags[key]=@YES; runInstallers();
        assert([installed isEqualToSet:[NSSet setWithArray:expected[key]]]);
        for (NSString *k in WAHookKeys()) flags[k]=@YES;
        flags[key]=@NO; runInstallers();
        NSMutableSet *remaining=[all mutableCopy]; [remaining minusSet:[NSSet setWithArray:expected[key]]];
        assert([installed isEqualToSet:remaining]);
    }
    for (NSString *key in WAHookKeys()) flags[key]=@NO;
    runInstallers(); assert(installed.count==0);
    hookSettings=nil; runInstallers(); assert(installed.count==0);
    puts("Actual installers: 24 only-ON + 24 only-OFF + all-ON/all-OFF/missing-settings: PASS");
} return 0; }
'''.replace('EXPECTED',expected_literal)
with tempfile.TemporaryDirectory() as d:
    f=Path(d)/'matrix.m'; exe=Path(d)/'matrix'
    f.write_text(pre+'\n'.join(functions)+'\n'+core+'\n'+run+main)
    subprocess.run(['clang','-fblocks','-framework','Foundation','-I'+str(r),str(f),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
