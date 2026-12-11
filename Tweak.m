#import <Foundation/Foundation.h>
#import "WASettings.h"
#import "HTTPUserAgent.h"
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <sys/sysctl.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdarg.h>
#include <sys/stat.h>
#include <limits.h>
#import "HookSafety.h"
#include "Rebind.h"
#include "StatusDiagnostics.h"
#include <dispatch/dispatch.h>

extern void WAInstallChatListBannerFilter(void);
extern void WAInstallExpiryWarningFilter(void);
extern void WAInstallUpdateAlertFilter(void);

// One profile drives every replacement. An unverified profile is never enabled.
static NSString *version, *build, *descriptionString, *realVersion, *realBuild;
static NSOperatingSystemVersion targetVersion, actual;
static BOOL enabled;
static NSDictionary *hookSettings;
static void (*hookFunction)(void *, void *, void **);
static int (*originalSysctl)(int *, unsigned, void *, size_t *, void *, size_t);
static NSString *(*originalWASystemVersion)(void);
static NSString *(*originalHTTPUserAgent)(void);
static CFPropertyListRef (*originalParse)(CFAllocatorRef, CFDataRef, CFOptionFlags, CFPropertyListFormat *, CFErrorRef *);
static int productMIB[CTL_MAXNAME], buildMIB[CTL_MAXNAME], supportMIB[CTL_MAXNAME];
static size_t productLen, buildLen, supportLen;
static char selectedVersionC[32], selectedBuildC[32];
static BOOL namedProductEnabled, namedBuildEnabled, namedSupportEnabled;
static int (*originalByName)(const char *,void *,size_t *,void *,size_t);

static BOOL hookEnabled(NSString *key) {
    return WAHookEnabled(hookSettings,key);
}
// Small local snapshots. Never perform file I/O in a hook callback.
enum WAProfileStatus { WAProfilePending, WAProfileValid, WAProfileNoMatch, WAProfileInvalid, WAProfileNoHooks };
static _Atomic unsigned waProfileStatus;
static void WAWriteStatus(void) {
    if (!waDiagEnabled) return;
    @autoreleasepool {
        waDiagWriting=true;
        @try {
            NSString *documents=WAProcessDocumentsDirectory();
            NSDictionary *current=WAReadSettingsAtPath(WASettingsPathForDocuments(documents),NULL);
            NSString *generation=WAStatusGeneration(hookSettings);
            // A clear or toggle changes the generation; an older running app
            // cannot publish an accepted report after that change.
            if (!WASettingBool(current,@"StatusDiagnostics") ||
                ![WAStatusGeneration(current) isEqual:generation]) return;
            NSMutableArray *states=[NSMutableArray arrayWithCapacity:WADiagCount];
            NSMutableArray *calls=[NSMutableArray arrayWithCapacity:WADiagCount];
            for (unsigned j=0;j<WADiagCount;j++) {
                [states addObject:@(atomic_load_explicit(&waDiagState[j],memory_order_relaxed))];
                [calls addObject:@(atomic_load_explicit(&waDiagCalled[j],memory_order_relaxed))];
            }
            NSMutableDictionary *primary=[NSMutableDictionary dictionary];
            for (NSString *key in WAPrimaryHookKeys()) primary[key]=@(WAHookEnabled(hookSettings,key));
            NSArray *expiryKeys=@[@"HookDelegateServerExpiry",@"HookInitializationServerExpiry",@"HookInitializationBuildExpired",@"HookRootBuildExpired",@"HookDelegateExpiredRead",@"HookRootExpireAction",@"HookStoredExpiryDate",@"HookAppExpiryDate"];
            NSMutableDictionary *expiry=[NSMutableDictionary dictionary];
            for (NSUInteger i=0;i<expiryKeys.count;i++)
                expiry[expiryKeys[i]]=@(atomic_load_explicit(&waExpiryInstallState[i],memory_order_relaxed));
            id appVersion=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
            if (![appVersion isKindOfClass:NSString.class] || [appVersion length]>64) appVersion=@"Unknown";
            NSDictionary *report=@{@"schema":@1,@"generation":generation,
                @"captured":[NSDate date],@"profile":@(atomic_load(&waProfileStatus)),
                @"states":states,@"calls":calls,@"primary":primary,@"expiryInstall":expiry,@"appVersion":appVersion};
            NSString *path=WAStatusPathForDocuments(documents);
            if (path.length) [report writeToFile:path atomically:YES];
        } @finally {
            waDiagWriting=false;
        }
    }
}
static void WAScheduleStatus(void) {
    if (!waDiagEnabled) return;
    const int seconds[]={0,1,5,30,120};
    for (unsigned i=0;i<sizeof(seconds)/sizeof(seconds[0]);i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)seconds[i]*NSEC_PER_SEC),dispatch_get_main_queue(), ^{
            WAWriteStatus();
        });
    }
    // Capture the latest state before returning to Settings, even if the
    // longer timers have not run. No observer is registered when disabled.
    for (NSString *name in @[UIApplicationDidEnterBackgroundNotification,UIApplicationDidBecomeActiveNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            (void)note; WAWriteStatus();
        }];
    }
}
static int respond(const char *value, void *out, size_t *size) {
    if (!size) { errno=EFAULT; return -1; }
    size_t required=strlen(value)+1;
    if (!out) { *size=required; return 0; }
    size_t copied=MIN(*size,required);
    memcpy(out,value,copied);
    *size=copied;
    if (copied<required) { errno=ENOMEM; return -1; }
    return 0;
}
// No Objective-C, allocation, or lazy initialization in this callback.
static int byName(const char *name,void *out,size_t *size,void *in,size_t inSize) {
    if (name && !in && !inSize) {
        if (!strcmp(name,"kern.osproductversion")) {
            const char *value=namedProductEnabled ? selectedVersionC : NULL;
            if (value && value[0]) return respond(value,out,size);
        }
        if (!strcmp(name,"kern.iossupportversion") && namedSupportEnabled && selectedVersionC[0]) {
            return respond(selectedVersionC,out,size);
        }
        if (!strcmp(name,"kern.osversion")) {
            const char *value=namedBuildEnabled ? selectedBuildC : NULL;
            if (value && value[0]) {
                int result=respond(value,out,size);
                if (result==0 && out) WADiagSeen(WADiagNamed);
                return result;
            }
        }
    }
    if (originalByName) return originalByName(name,out,size,in,inSize);
    errno=ENOSYS; return -1;
}
static void installByName(void) {
    namedProductEnabled=hookEnabled(@"HookNamedProductVersion");
    namedBuildEnabled=hookEnabled(@"HookNamedOSBuild");
    namedSupportEnabled=hookEnabled(@"HookNamedSupportVersion");
    if (!namedProductEnabled && !namedBuildEnabled && !namedSupportEnabled) return;
    originalByName=dlsym(RTLD_NEXT,"sysctlbyname");
    if (!originalByName || originalByName==byName) {
        originalByName=NULL;
        if (namedBuildEnabled) WADiagSet(WADiagNamed,WADiagUnavailable);
        return;
    }
    struct wa_rebinding binding={"sysctlbyname",(void *)byName};
    int result=wa_rebind_symbols(&binding,1);
    if (namedBuildEnabled) WADiagSet(WADiagNamed,result==0 ? WADiagRegistered : WADiagUnavailable);
}
static int byMIB(int *name,unsigned len,void *out,size_t *size,void *in,size_t inSize) {
    if (enabled && !in && !inSize && name) {
        const char *value=NULL;
        if (productLen && len==productLen && !memcmp(name,productMIB,len*sizeof(int))) value=selectedVersionC;
        if (supportLen && len==supportLen && !memcmp(name,supportMIB,len*sizeof(int))) value=selectedVersionC;
        if (buildLen && len==buildLen && !memcmp(name,buildMIB,len*sizeof(int))) value=selectedBuildC;
        if (value && value[0]) return respond(value,out,size);
    }
    if (originalSysctl) return originalSysctl(name,len,out,size,in,inSize);
    errno=ENOSYS; return -1;
}
static NSDictionary *replaceSystemDictionary(NSDictionary *d) {
    // Rewrite only dictionaries matching the installed iOS version and build.
    if (!enabled || ![d isKindOfClass:NSDictionary.class] || !realBuild) return d;
    if (![d[@"ProductName"] isEqual:@"iPhone OS"] || ![d[@"ProductVersion"] isEqual:realVersion] || ![d[@"ProductBuildVersion"] isEqual:realBuild]) return d;
    NSMutableDictionary *copy=[[d mutableCopy] autorelease];
    copy[@"ProductVersion"]=version;
    copy[@"ProductBuildVersion"]=build;
    if (copy[@"ProductUserVisibleVersion"]) copy[@"ProductUserVisibleVersion"]=version;
    return copy;
}
static CFPropertyListRef parse(CFAllocatorRef allocator, CFDataRef data, CFOptionFlags options, CFPropertyListFormat *format, CFErrorRef *error) {
    CFPropertyListRef result=originalParse(allocator,data,options,format,error);
    if (!enabled || !result || CFGetTypeID(result)!=CFDictionaryGetTypeID()) return result;
    NSDictionary *replacement=replaceSystemDictionary((NSDictionary *)result);
    if (replacement==(id)result) return result;
    // Preserve Create-rule ownership and the requested mutability, including leaves.
    CFPropertyListRef copy=CFPropertyListCreateDeepCopy(allocator,(CFPropertyListRef)replacement,options);
    if (!copy) return result;
    CFRelease(result);
    return copy;
}
// Foundation is not required to call the exported CF parser internally.
// Hook its public data entry point explicitly, with its exact Objective-C ABI.
static void installFoundationParser(void) {
    if (!hookEnabled(@"HookFoundationParser")) return;
    Class cls=object_getClass(NSPropertyListSerialization.class);
    SEL sel=@selector(propertyListWithData:options:format:error:);
    Method method=class_getInstanceMethod(cls,sel);
    if (!method) return;
    IMP original=method_getImplementation(method);
    IMP hook=imp_implementationWithBlock(^id(id receiver, NSData *data, NSPropertyListReadOptions options, NSPropertyListFormat *format, NSError **error) {
        id result=((id(*)(id,SEL,NSData *,NSPropertyListReadOptions,NSPropertyListFormat *,NSError **))original)(receiver,sel,data,options,format,error);
        if (!enabled || ![result isKindOfClass:NSDictionary.class]) return result;
        NSDictionary *replacement=replaceSystemDictionary(result);
        if (replacement==result) return result;
        CFPropertyListRef copy=CFPropertyListCreateDeepCopy(kCFAllocatorDefault,(CFPropertyListRef)replacement,options);
        return copy ? [(id)copy autorelease] : result;
    });
    class_replaceMethod(cls,sel,hook,method_getTypeEncoding(method));
}
static BOOL isSystemVersionPath(id path) {
    if ([path isKindOfClass:NSURL.class]) {
        if (![(NSURL *)path isFileURL]) return NO;
        path=[(NSURL *)path path];
    }
    return [path isKindOfClass:NSString.class] && [[path stringByStandardizingPath] isEqual:@"/System/Library/CoreServices/SystemVersion.plist"];
}
static id rewriteFileResult(id result, id path) {
    if (!enabled || !result || !isSystemVersionPath(path)) return result;
    if ([result isKindOfClass:NSDictionary.class]) {
        NSDictionary *replacement=replaceSystemDictionary(result);
        if (replacement==result) return result;
        return [result isKindOfClass:NSMutableDictionary.class] ? replacement : [[replacement copy] autorelease];
    }
    if (![result isKindOfClass:NSData.class]) return result;
    CFPropertyListFormat format=kCFPropertyListXMLFormat_v1_0;
    CFPropertyListRef parsed=originalParse ? originalParse(kCFAllocatorDefault,(CFDataRef)result,0,&format,NULL) : CFPropertyListCreateWithData(kCFAllocatorDefault,(CFDataRef)result,0,&format,NULL);
    if (!parsed) return result;
    NSDictionary *replacement=CFGetTypeID(parsed)==CFDictionaryGetTypeID() ? replaceSystemDictionary((NSDictionary *)parsed) : nil;
    CFDataRef data=replacement && replacement!=(id)parsed ? CFPropertyListCreateData(kCFAllocatorDefault,(CFPropertyListRef)replacement,format,0,NULL) : NULL;
    CFRelease(parsed);
    if (!data) return result;
    if ([result isKindOfClass:NSMutableData.class]) {
        id mutable=[(NSData *)data mutableCopy]; CFRelease(data); return [mutable autorelease];
    }
    return [(id)data autorelease];
}
static void installFileReaders(void) {
    NSDictionary *keys=@{@"dataWithContentsOfFile:":@"HookDataFile",@"dataWithContentsOfURL:":@"HookDataURL",
        @"dictionaryWithContentsOfFile:":@"HookDictionaryFile",@"dictionaryWithContentsOfURL:":@"HookDictionaryURL",
        @"dataWithContentsOfFile:options:error:":@"HookDataFileOptions",@"dataWithContentsOfURL:options:error:":@"HookDataURLOptions"};
    for (Class publicClass in @[NSData.class,NSDictionary.class]) {
        Class cls=object_getClass(publicClass);
        NSArray *selectors=publicClass==NSData.class ? @[@"dataWithContentsOfFile:",@"dataWithContentsOfURL:"] : @[@"dictionaryWithContentsOfFile:",@"dictionaryWithContentsOfURL:"];
        for (NSString *name in selectors) {
            if (!hookEnabled(keys[name])) continue;
            SEL sel=NSSelectorFromString(name); Method m=class_getInstanceMethod(cls,sel);
            if (!m) continue;
            IMP original=method_getImplementation(m);
            IMP hook=imp_implementationWithBlock(^id(id receiver,id path) {
                id result=((id(*)(id,SEL,id))original)(receiver,sel,path);
                return rewriteFileResult(result,path);
            });
            class_replaceMethod(cls,sel,hook,method_getTypeEncoding(m));
        }
    }
    Class cls=object_getClass(NSData.class);
    for (NSString *name in @[@"dataWithContentsOfFile:options:error:",@"dataWithContentsOfURL:options:error:"]) {
        if (!hookEnabled(keys[name])) continue;
        SEL sel=NSSelectorFromString(name); Method m=class_getInstanceMethod(cls,sel);
        if (!m) continue;
        IMP original=method_getImplementation(m);
        IMP hook=imp_implementationWithBlock(^id(id receiver,id path,NSDataReadingOptions options,NSError **error) {
            id result=((id(*)(id,SEL,id,NSDataReadingOptions,NSError **))original)(receiver,sel,path,options,error);
            return rewriteFileResult(result,path);
        });
        class_replaceMethod(cls,sel,hook,method_getTypeEncoding(m));
    }
}
// Additional Foundation entry points, each installed under its own switch.
static void installAdditionalDictionaryReaders(void) {
    if (hookEnabled(@"HookDictionaryInitFile")) {
        Class cls=NSDictionary.class;
        SEL sel=@selector(initWithContentsOfFile:);
        Method m=class_getInstanceMethod(cls,sel);
        if (m && method_getNumberOfArguments(m)==3) {
            char type[16]={0},arg[16]={0};
            method_getReturnType(m,type,sizeof(type)); method_getArgumentType(m,2,arg,sizeof(arg));
            if (type[0]=='@' && arg[0]=='@') {
                IMP original=method_getImplementation(m);
                IMP hook=imp_implementationWithBlock(^id(id receiver,id path) {
                    // An init-family method returns an owned object. Preserve that contract.
                    id result=((id(*)(id,SEL,id))original)(receiver,sel,path);
                    id replacement=rewriteFileResult(result,path);
                    if (replacement!=result) { [replacement retain]; [result release]; }
                    return replacement;
                });
                class_replaceMethod(cls,sel,hook,method_getTypeEncoding(m));
            }
        }
    }
    if (hookEnabled(@"HookDictionaryURLError")) {
        Class cls=object_getClass(NSDictionary.class);
        SEL sel=NSSelectorFromString(@"dictionaryWithContentsOfURL:error:");
        Method m=class_getInstanceMethod(cls,sel);
        if (m && method_getNumberOfArguments(m)==4) {
            char type[16]={0},arg[16]={0},err[16]={0};
            method_getReturnType(m,type,sizeof(type)); method_getArgumentType(m,2,arg,sizeof(arg)); method_getArgumentType(m,3,err,sizeof(err));
            if (type[0]=='@' && arg[0]=='@' && err[0]=='^') {
                IMP original=method_getImplementation(m);
                IMP hook=imp_implementationWithBlock(^id(id receiver,id path,NSError **error) {
                    id result=((id(*)(id,SEL,id,NSError **))original)(receiver,sel,path,error);
                    return rewriteFileResult(result,path);
                });
                class_replaceMethod(cls,sel,hook,method_getTypeEncoding(m));
            }
        }
    }
}
static char systemVersionSnapshot[PATH_MAX];
static int (*originalOpen)(const char *,int,...);
static int (*originalOpenNoCancel)(const char *,int,...);
static int (*originalOpenAt)(int,const char *,int,...);
static FILE *(*originalFopen)(const char *,const char *);
static const char *redirectReadPath(const char *path, int flags, int directory) {
    if (!enabled || !systemVersionSnapshot[0] || !path || (flags&O_ACCMODE)!=O_RDONLY || (flags&(O_CREAT|O_TRUNC|O_EVTONLY))) return path;
    // Most file activity is unrelated: avoid getcwd/fcntl and all Objective-C.
    const char *leaf=strrchr(path,'/'); leaf=leaf ? leaf+1 : path;
    if (strcmp(leaf,"SystemVersion.plist")) return path;
    const char *candidate=path;
    char resolved[PATH_MAX],parent[PATH_MAX];
    if (path[0]!='/') {
        BOOL found=directory==AT_FDCWD ? getcwd(parent,sizeof(parent))!=NULL : fcntl(directory,F_GETPATH,parent)!=-1;
        if (!found) return path;
        int length=snprintf(resolved,sizeof(resolved),"%s/%s",parent,path);
        if (length<0 || (size_t)length>=sizeof(resolved)) return path;
        candidate=resolved;
    }
    if (strcmp(candidate,"/System/Library/CoreServices/SystemVersion.plist")) return path;
    return systemVersionSnapshot;
}
static int openFile(const char *path,int flags,...) {
    mode_t mode=0;
    if (flags&O_CREAT) { va_list args; va_start(args,flags); mode=(mode_t)va_arg(args,int); va_end(args); }
    return originalOpen(redirectReadPath(path,flags,AT_FDCWD),flags,mode);
}
static int openFileNoCancel(const char *path,int flags,...) {
    mode_t mode=0;
    if (flags&O_CREAT) { va_list args; va_start(args,flags); mode=(mode_t)va_arg(args,int); va_end(args); }
    return originalOpenNoCancel(redirectReadPath(path,flags,AT_FDCWD),flags,mode);
}
static int openFileAt(int directory,const char *path,int flags,...) {
    mode_t mode=0;
    if (flags&O_CREAT) { va_list args; va_start(args,flags); mode=(mode_t)va_arg(args,int); va_end(args); }
    const char *replacement=redirectReadPath(path,flags,directory);
    return originalOpenAt(directory,replacement,flags,mode);
}
static FILE *openStream(const char *path,const char *mode) {
    if (mode && mode[0]=='r' && !strchr(mode,'+')) path=redirectReadPath(path,O_RDONLY,AT_FDCWD);
    return originalFopen(path,mode);
}
static void prepareSystemVersionSnapshot(void) {
    if (!hookEnabled(@"HookOpen") && !hookEnabled(@"HookOpenNoCancel") && !hookEnabled(@"HookOpenAt") && !hookEnabled(@"HookFopen")) return;
    // Called before any file/parser hooks: preserve the real file format and keys.
    NSData *data=[NSData dataWithContentsOfFile:@"/System/Library/CoreServices/SystemVersion.plist"];
    NSPropertyListFormat format=NSPropertyListXMLFormat_v1_0;
    id original=data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:&format error:nil] : nil;
    NSDictionary *replacement=replaceSystemDictionary(original);
    if (!replacement || replacement==original) return;
    NSData *output=[NSPropertyListSerialization dataWithPropertyList:replacement format:format options:0 error:nil];
    NSString *directory=[[NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@"WAOSVersion"];
    NSString *path=[directory stringByAppendingPathComponent:@"Firmware.plist"];
    if (output && [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil] && [output writeToFile:path options:NSDataWritingAtomic error:nil]) {
        chmod(path.fileSystemRepresentation,0600);
        const char *snapshotPath=path.fileSystemRepresentation;
        if (snapshotPath && strlen(snapshotPath)<sizeof(systemVersionSnapshot)) strcpy(systemVersionSnapshot,snapshotPath);
    }
}
static BOOL installFunction(const char *name, void *replacement, void **original) {
    NSDictionary *keys=@{@"WASystemVersion":@"HookWAInternalVersion",@"sysctl":@"HookSysctl",@"CFPropertyListCreateWithData":@"HookCFParser",@"open":@"HookOpen",@"open$NOCANCEL":@"HookOpenNoCancel",@"openat":@"HookOpenAt",@"fopen":@"HookFopen"};
    NSString *key=keys[[NSString stringWithUTF8String:name]];
    if (!key || !hookEnabled(key)) return NO;
    void *target=dlsym(RTLD_DEFAULT,name);
    if (!target || !hookFunction) {
        return NO;
    }
    // Avoid replacing a one-instruction ARM64 branch veneer.
    if (!WAHookTargetSupported(target)) {
        return NO;
    }
    hookFunction(target,replacement,original);
    return *original!=NULL;
}
// Capture each implementation independently. Searching by receiver class recurses
// when an override calls super, and mutating inherited Methods affects other classes.
static BOOL installStringGetter(Class cls, SEL selector, NSString *replacement) {
    Method method=class_getInstanceMethod(cls,selector);
    if (!method || method_getNumberOfArguments(method)!=2) {
        return NO;
    }
    char type[64]; method_getReturnType(method,type,sizeof(type));
    if (type[0]!='@') return NO;
    IMP original=method_getImplementation(method);
    IMP hook=imp_implementationWithBlock(^id(id receiver) {
        id value=((id(*)(id,SEL))original)(receiver,selector);
        if (!enabled) return value;
        return replacement;
    });
    class_replaceMethod(cls,selector,hook,method_getTypeEncoding(method));
    return YES;
}
// Optional adapter: accept supported runtime metadata, never an app-version number.
// Core OS hooks remain active if this private class or either field changes.
static void installPayloadHooks(void) {
    if (!WAHookEnabled(hookSettings,@"HookPayloadVersion") && !WAHookEnabled(hookSettings,@"HookPayloadBuild")) {
        return;
    }
    Class cls=NSClassFromString(@"WAPBClientPayload_UserAgent");
    if (!cls) {
        if (hookEnabled(@"HookPayloadVersion")) WADiagSet(WADiagVersion,WADiagNoClass);
        if (hookEnabled(@"HookPayloadBuild")) WADiagSet(WADiagBuild,WADiagNoClass);
        return;
    }
    NSArray *fields=@[@"osVersion",@"osBuildNumber"];
    NSArray *setters=@[@"setOsVersion:",@"setOsBuildNumber:"];
    NSArray *values=@[version,build];
    for (NSUInteger i=0;i<fields.count;i++) {
        if (!hookEnabled(i==0?@"HookPayloadVersion":@"HookPayloadBuild")) continue;
        unsigned diagIndex=i==0 ? WADiagVersion : WADiagBuild;
        objc_property_t property=class_getProperty(cls,[fields[i] UTF8String]);
        const char *attributes=property ? property_getAttributes(property) : NULL;
        if (!attributes || !strstr(attributes,"T@\"NSString\"")) {
            WADiagSet(diagIndex,WADiagProperty);
            continue;
        }
        SEL setter=NSSelectorFromString(setters[i]);
        Method method=class_getInstanceMethod(cls,setter);
        if (!method && [cls resolveInstanceMethod:setter]) method=class_getInstanceMethod(cls,setter);
        char resultType[16]={0},argumentType[16]={0};
        if (method) {
            method_getReturnType(method,resultType,sizeof(resultType));
            method_getArgumentType(method,2,argumentType,sizeof(argumentType));
        }
        if (!method || method_getNumberOfArguments(method)!=3 || resultType[0]!='v' || argumentType[0]!='@') {
            WADiagSet(diagIndex,WADiagSetter);
            continue;
        }
        SEL getter=NSSelectorFromString(fields[i]);
        Method getterMethod=class_getInstanceMethod(cls,getter);
        if (!getterMethod && [cls resolveInstanceMethod:getter]) getterMethod=class_getInstanceMethod(cls,getter);
        char getterType[64]={0};
        if (getterMethod) method_getReturnType(getterMethod,getterType,sizeof(getterType));
        // Validate the complete field before modifying either accessor.
        if (!getterMethod || method_getNumberOfArguments(getterMethod)!=2 || getterType[0]!='@') {
            WADiagSet(diagIndex,WADiagGetter);
            continue;
        }
        IMP original=method_getImplementation(method);
        NSString *replacement=values[i];
        IMP hook=imp_implementationWithBlock(^(id receiver,id value) {
            if (enabled) { value=replacement; WADiagSeen(diagIndex); }
            ((void(*)(id,SEL,id))original)(receiver,setter,value);
        });
        class_replaceMethod(cls,setter,hook,method_getTypeEncoding(method));
        BOOL getterInstalled=installStringGetter(cls,getter,replacement);
        WADiagSet(diagIndex,getterInstalled ? WADiagInstalled : WADiagGetter);
    }
}
// Optional app-internal OS version reporting. Never load additional frameworks
// or change expiry, account checks, or application identity.
static NSString *reportedWASystemVersion(void) {
    NSString *value=originalWASystemVersion ? originalWASystemVersion() : nil;
    if (!enabled || !version) return value;
    return version;
}
// Verified in SharedModules 26.46.74: no arguments, autoreleased NSString *.
// Rebind imported calls, retaining the original export for construction.
static NSString *reportedHTTPUserAgent(void) {
    NSString *agent=originalHTTPUserAgent ? originalHTTPUserAgent() : nil;
    return enabled ? WAHTTPUserAgentWithVersion(agent,version) : agent;
}
static void installHTTPUserAgent(void) {
    if (!hookEnabled(@"HookHTTPUserAgent") || !enabled || !version.length) return;
    void *target=dlsym(RTLD_DEFAULT,"WABuildHTTPUserAgentString");
    Dl_info info={0};
    if (!target || target==(void *)reportedHTTPUserAgent ||
        !dladdr(target,&info) || !info.dli_fname) return;
    const char *suffix="/SharedModules.framework/SharedModules";
    size_t n=strlen(info.dli_fname), m=strlen(suffix);
    if (n<m || strcmp(info.dli_fname+n-m,suffix)!=0) return;
    originalHTTPUserAgent=(NSString *(*)(void))target;
    struct wa_rebinding binding={"WABuildHTTPUserAgentString",(void *)reportedHTTPUserAgent};
    wa_rebind_symbols(&binding,1);
}
static void installTelemetryBuild(void) {
    if (!hookEnabled(@"HookDailyOSBuild")) return;
    Class cls=NSClassFromString(@"WamEventDaily");
    if (!cls) return;
    SEL getter=NSSelectorFromString(@"os_build_number"),setter=NSSelectorFromString(@"setOs_build_number:");
    Method gm=class_getInstanceMethod(cls,getter),sm=class_getInstanceMethod(cls,setter);
    char gt[16]={0},st[16]={0},arg[16]={0};
    if (gm) method_getReturnType(gm,gt,sizeof(gt));
    if (sm) { method_getReturnType(sm,st,sizeof(st)); if (method_getNumberOfArguments(sm)==3) method_getArgumentType(sm,2,arg,sizeof(arg)); }
    if (!gm || !sm || method_getNumberOfArguments(gm)!=2 || method_getNumberOfArguments(sm)!=3 ||
        gt[0]!='@' || st[0]!='v' || arg[0]!='@') {
        return;
    }
    IMP original=method_getImplementation(sm);
    IMP hook=imp_implementationWithBlock(^(id receiver,id value) {
        if (enabled) value=build;
        ((void(*)(id,SEL,id))original)(receiver,setter,value);
    });
    class_replaceMethod(cls,setter,hook,method_getTypeEncoding(sm));
    installStringGetter(cls,getter,build);
}
// Dedicated OS-deprecation functions observed in SharedModules (26.32.75).
// Do not alter app-build expiry, authentication, or global availability.
static BOOL deprecationFalse(void) { return NO; }
static NSDate *deprecationFutureDate(void) { return [NSDate distantFuture]; }
static void *deprecationTarget(const char *name) {
    void *target=dlsym(RTLD_DEFAULT,name);
    Dl_info info={0};
    if (!target || !dladdr(target,&info) || !info.dli_fname) return NULL;
    const char *suffix="/SharedModules.framework/SharedModules";
    size_t n=strlen(info.dli_fname), m=strlen(suffix);
    if (n<m || strcmp(info.dli_fname+n-m,suffix)!=0) return NULL;
#if defined(__aarch64__) || defined(__arm64__)
    // These two BOOL exports acquired a B +4 veneer in 26.46.74. Resolve
    // only that verified form inside this image's executable text section.
    if (!strcmp(name,"WAIsPlatformDeprecated") || !strcmp(name,"WAShouldShowPlatformDeprecationNags")) {
        const struct mach_header_64 *header=(const struct mach_header_64 *)info.dli_fbase;
        if (header->magic!=MH_MAGIC_64) return NULL;
        const struct section_64 *section=getsectbynamefromheader_64(header,"__TEXT","__text");
        if (!section || !(section->flags & S_ATTR_PURE_INSTRUCTIONS)) return NULL;
        for (uint32_t i=0;i<_dyld_image_count();i++) {
            if (_dyld_get_image_header(i)!=(const struct mach_header *)header) continue;
            const void *start=(const void *)(section->addr+_dyld_get_image_vmaddr_slide(i));
            return (void *)WAResolveDeprecationEntry(target,start,(size_t)section->size);
        }
        return NULL;
    }
#endif
    return WAHookTargetSupported(target) ? target : NULL;
}
static void installDeprecationHooks(void) {
    if (!hookFunction) return;
    NSString *keys[]={@"HookPlatformDeprecated",@"HookDeprecationNags",@"HookDeprecationCutoffDate",@"HookDeprecationCutoffPassed"};
    const char *names[]={"WAIsPlatformDeprecated","WAShouldShowPlatformDeprecationNags","WADeprecatedPlatformCutOffDate","WAIsAfterDeprecatedPlatformCutoffDate"};
    void *targets[4]={0};
    static void *originals[4]={0};
    BOOL active=NO;
    for (NSUInteger i=0;i<4;i++) if (hookEnabled(keys[i])) active=YES;
    if (!active) return;
    // Resolve every address before installing any replacement.
    for (NSUInteger i=0;i<4;i++) targets[i]=deprecationTarget(names[i]);
    for (NSUInteger i=0;i<4;i++) {
        if (!hookEnabled(keys[i]) || !targets[i]) continue;
        // The date-returning export must never share a boolean implementation.
        BOOL unsafe=NO;
        for (NSUInteger j=0;j<4;j++)
            if (j!=i && targets[j]==targets[i] && ((i==2)!=(j==2))) unsafe=YES;
        if (unsafe) continue;
        // Two boolean exports can refer to one implementation (as in 26.32.75).
        // Either enabled switch activates that shared target, but install only once.
        BOOL duplicate=NO;
        for (NSUInteger j=0;j<i;j++)
            if (hookEnabled(keys[j]) && targets[j]==targets[i]) duplicate=YES;
        if (duplicate) continue;
        void *replacement=i==2 ? (void *)deprecationFutureDate : (void *)deprecationFalse;
        hookFunction(targets[i],replacement,&originals[i]);
    }
}

// Private build-expiry methods are optional and checked before replacement.
// class_replaceMethod adds a class-local override for inherited implementations.
static void ignoreServerExpiry(id receiver, SEL selector) {}
static BOOL buildNotExpired(id receiver, SEL selector) { return NO; }
static void installBuildExpiryHooks(void) {
    NSString *keys[]={@"HookDelegateServerExpiry",@"HookInitializationServerExpiry",
        @"HookInitializationBuildExpired",@"HookRootBuildExpired",@"HookDelegateExpiredRead",@"HookRootExpireAction"};
    NSString *classes[]={@"WhatsAppAppDelegate",@"WARootViewControllerInitializationManager",
        @"WARootViewControllerInitializationManager",@"WARootViewController",@"WhatsAppAppDelegate",@"WARootViewController"};
    const char *selectors[]={"setBuildExpiredByServer","setBuildExpiredByServer","isBuildExpired","isBuildExpired","isBuildExpired","expireBuild"};
    for (NSUInteger i=0;i<sizeof(selectors)/sizeof(selectors[0]);i++) {
        if (!hookEnabled(keys[i])) continue;
        Class cls=NSClassFromString(classes[i]);
        SEL sel=sel_registerName(selectors[i]);
        Method method=cls ? class_getInstanceMethod(cls,sel) : NULL;
        if (!cls) { WAExpiryDiagSet((unsigned)i,WAExpiryClassMissing); continue; }
        if (!method) { WAExpiryDiagSet((unsigned)i,WAExpiryMethodMissing); continue; }
        if (method_getNumberOfArguments(method)!=2) { WAExpiryDiagSet((unsigned)i,WAExpirySignatureMismatch); continue; }
        char result[16]={0};
        method_getReturnType(method,result,sizeof(result));
        // ARM64 BOOL is B; older Objective-C declarations may use signed char c.
        BOOL returnsVoid=i<2 || i==5;
        if (returnsVoid ? strcmp(result,"v")!=0 : (strcmp(result,"B")!=0 && strcmp(result,"c")!=0)) {
            WAExpiryDiagSet((unsigned)i,WAExpirySignatureMismatch); continue;
        }
        IMP replacement=returnsVoid ? (IMP)ignoreServerExpiry : (IMP)buildNotExpired;
        class_replaceMethod(cls,sel,replacement,method_getTypeEncoding(method));
        if (waDiagEnabled) WAExpiryDiagSet((unsigned)i,class_getMethodImplementation(cls,sel)==replacement ? WAExpiryInstalled : WAExpiryNotVerified);
    }
}

// The app executable imports WASystemVersion from SharedModules. Rebinding this
// import is distinct from replacing its implementation; no inline patch required.
static NSString *reportedVersionImport(void) { return version; }
static void installInternalVersionImport(void) {
    if (!hookEnabled(@"HookInternalVersionImport") || !version.length) return;
    void *target=dlsym(RTLD_DEFAULT,"WASystemVersion");
    Dl_info info={0};
    if (!target || !dladdr(target,&info) || !info.dli_fname) return;
    const char *suffix="/SharedModules.framework/SharedModules";
    size_t n=strlen(info.dli_fname), m=strlen(suffix);
    if (n<m || strcmp(info.dli_fname+n-m,suffix)!=0) return;
    struct wa_rebinding binding={"WASystemVersion",(void *)reportedVersionImport};
    wa_rebind_symbols(&binding,1);
}

// Separate app import slots may remain usable when an inline target is unsupported.
static void *deprecationImportTarget(const char *name) {
    void *target=dlsym(RTLD_DEFAULT,name);
    Dl_info info={0};
    if (!target || !dladdr(target,&info) || !info.dli_fname) return NULL;
    const char *suffix="/SharedModules.framework/SharedModules";
    size_t n=strlen(info.dli_fname), m=strlen(suffix);
    if (n<m || strcmp(info.dli_fname+n-m,suffix)!=0) return NULL;
    return target;
}
static void installDeprecationImports(void) {
    NSString *keys[]={@"HookPlatformDeprecatedImport",@"HookDeprecationNagsImport",@"HookDeprecationCutoffDateImport",@"HookDeprecationCutoffPassedImport"};
    const char *names[]={"WAIsPlatformDeprecated","WAShouldShowPlatformDeprecationNags","WADeprecatedPlatformCutOffDate","WAIsAfterDeprecatedPlatformCutoffDate"};
    BOOL active=NO;
    for (NSUInteger i=0;i<4;i++) if (hookEnabled(keys[i])) active=YES;
    if (!active) return;
    void *targets[4]={0};
    for (NSUInteger i=0;i<4;i++) targets[i]=deprecationImportTarget(names[i]);
    struct wa_rebinding bindings[4];
    size_t count=0;
    for (NSUInteger i=0;i<4;i++) {
        if (!hookEnabled(keys[i]) || !targets[i]) continue;
        BOOL unsafe=NO;
        for (NSUInteger j=0;j<4;j++)
            if (j!=i && targets[j]==targets[i] && ((i==2)!=(j==2))) unsafe=YES;
        if (unsafe) continue;
        // Keep separate import names even when two boolean exports alias.
        bindings[count++]=(struct wa_rebinding){names[i],i==2 ? (void *)deprecationFutureDate : (void *)deprecationFalse};
    }
    if (count) wa_rebind_symbols(bindings,count);
}

__attribute__((constructor)) static void initialize(void) {
    @autoreleasepool {
        NSString *bundleID=NSBundle.mainBundle.bundleIdentifier;
        BOOL business=[bundleID isEqual:@"net.whatsapp.WhatsAppSMB"];
        if (![bundleID isEqual:@"net.whatsapp.WhatsApp"] && !business) return;
        // Physical loader state is authoritative. Old Enabled preferences are ignored.
        // This guard also protects against a loader that cached the old filename.
        NSDictionary *settings=WAReadSettingsAtPath(WAProcessSettingsPath(),NULL);
        hookSettings=[settings copy];
        BOOL anyHook=NO;
        for (NSString *key in WAHookKeys()) if (WAHookEnabled(settings,key)) anyHook=YES;
        if (access("/var/jb/Library/MobileSubstrate/DynamicLibraries/WAOSVersion.dylib.disabled",F_OK)==0) return;
        if (business && !WASettingBool(settings,@"IncludeBusiness")) return;
        // Missing settings or all switches OFF must install no hooks.
        if (!settings || !anyHook) return;
        waDiagEnabled=WASettingBool(settings,@"StatusDiagnostics");
        if (!hookEnabled(@"HookPayloadVersion")) WADiagSet(WADiagVersion,WADiagOff);
        if (!hookEnabled(@"HookPayloadBuild")) WADiagSet(WADiagBuild,WADiagOff);
        if (!hookEnabled(@"HookProcessVersion")) WADiagSet(WADiagProcess,WADiagOff);
        if (!hookEnabled(@"HookNamedOSBuild")) WADiagSet(WADiagNamed,WADiagOff);
        WAScheduleStatus();
        hookFunction=dlsym(RTLD_DEFAULT,"MSHookFunction");
        installDeprecationImports();
        installDeprecationHooks();
        installBuildExpiryHooks();
        if (hookEnabled(@"HookStoredExpiryDate")) {
            SEL read=@selector(objectForKey:);
            Method method=class_getInstanceMethod(NSUserDefaults.class,read);
            IMP original=method_getImplementation(method);
            IMP filtered=imp_implementationWithBlock(^id(NSUserDefaults *defaults, NSString *key) {
                if ([key isEqualToString:@"appExpirationDeviceDateFromServer"]) return nil;
                return ((id(*)(id,SEL,id))original)(defaults,read,key);
            });
            class_replaceMethod(NSUserDefaults.class,read,filtered,method_getTypeEncoding(method));
            if (waDiagEnabled) WAExpiryDiagSet(6,class_getMethodImplementation(NSUserDefaults.class,read)==filtered ? WAExpiryInstalled : WAExpiryNotVerified);
        }
        if (hookEnabled(@"HookAppExpiryDate") && hookFunction) {
            void *dateTarget=deprecationTarget("WAAppExpirationDate");
            static void *originalAppDate;
            if (dateTarget) {
                hookFunction(dateTarget,(void *)deprecationFutureDate,&originalAppDate);
                WAExpiryDiagSet(7,WAExpiryRequested);
            } else WAExpiryDiagSet(7,WAExpiryUnavailable);
        } else if (hookEnabled(@"HookAppExpiryDate")) WAExpiryDiagSet(7,WAExpiryUnavailable);
        if (hookEnabled(@"HookUpdateAlert")) WAInstallUpdateAlertFilter();
        if (hookEnabled(@"HookHideUpdateBanner")) WAInstallChatListBannerFilter();
        if (hookEnabled(@"HookExpiryWarning")) WAInstallExpiryWarningFilter();
        BOOL anyLegacyHook=NO;
        for (NSString *key in WALegacyHookKeys()) if (WAHookEnabled(settings,key)) anyLegacyHook=YES;
        // OS deprecation controls do not depend on a valid spoofed firmware profile.
        if (!anyLegacyHook) { atomic_store(&waProfileStatus,WAProfileNoHooks); return; }
        enabled=YES;
        id profileValue=settings[@"WAOSVersionProfile"];
        NSDictionary *profile=[profileValue isKindOfClass:NSDictionary.class] ? profileValue : nil;
        BOOL deviceMatching=WADeviceMatchingEnabled(settings);
        if (deviceMatching) {
            NSString *deviceModel=nil;
            char machineBuf[64]={0}; size_t machineLen=sizeof(machineBuf);
            if (sysctlbyname("hw.machine",machineBuf,&machineLen,NULL,0)==0 &&
                machineLen>0 && machineLen<=sizeof(machineBuf) && machineBuf[0]!='\0' &&
                memchr(machineBuf,0,machineLen)) {
                deviceModel=[NSString stringWithUTF8String:machineBuf];
            }
            profile=WADeviceFirmware(profile,deviceModel);
            if (!profile) {
                atomic_store(&waProfileStatus,WAProfileNoMatch);
                enabled=NO;
                return;
            }
        }
        if (!deviceMatching) profile=WAManualFirmware(settings,profile);
        if (!WAFirmwarePairValid(profile)) {
            atomic_store(&waProfileStatus,WAProfileInvalid);
            enabled=NO;
            return;
        }
        version=[profile[@"ProductVersion"] copy]; build=[profile[@"ProductBuildVersion"] copy];
        NSArray *parts=[version componentsSeparatedByString:@"."];
        targetVersion=(NSOperatingSystemVersion){[parts[0] integerValue],[parts[1] integerValue],
            parts.count==3 ? [parts[2] integerValue] : 0};
        if (strlen(version.UTF8String)>=sizeof(selectedVersionC) || strlen(build.UTF8String)>=sizeof(selectedBuildC)) { atomic_store(&waProfileStatus,WAProfileInvalid); enabled=NO; return; }
        atomic_store(&waProfileStatus,WAProfileValid);
        strcpy(selectedVersionC,version.UTF8String); strcpy(selectedBuildC,build.UTF8String);
        descriptionString=[[NSString alloc] initWithFormat:@"Version %@ (Build %@)",version,build];
        actual=NSProcessInfo.processInfo.operatingSystemVersion;
        realVersion=[UIDevice.currentDevice.systemVersion copy];
        char buffer[128]={0}; size_t size=sizeof(buffer);
        if (!sysctlbyname("kern.osversion",buffer,&size,NULL,0) && memchr(buffer,0,sizeof(buffer))) realBuild=[[NSString alloc] initWithUTF8String:buffer];
        if (hookEnabled(@"HookSysctl")) {
            productLen=CTL_MAXNAME; buildLen=CTL_MAXNAME; supportLen=CTL_MAXNAME;
            if (sysctlnametomib("kern.osproductversion",productMIB,&productLen) || productLen>CTL_MAXNAME) productLen=0;
            if (sysctlnametomib("kern.osversion",buildMIB,&buildLen) || buildLen>CTL_MAXNAME) buildLen=0;
            if (sysctlnametomib("kern.iossupportversion",supportMIB,&supportLen) || supportLen>CTL_MAXNAME) supportLen=0;
        }
        prepareSystemVersionSnapshot();
        if (hookEnabled(@"HookDeviceVersion")) installStringGetter(UIDevice.class,@selector(systemVersion),version);
        if (hookEnabled(@"HookProcessVersionString")) installStringGetter(NSProcessInfo.class,@selector(operatingSystemVersionString),descriptionString);
        if (hookEnabled(@"HookProcessVersion")) {
        Method m=class_getInstanceMethod(NSProcessInfo.class,@selector(operatingSystemVersion));
        IMP original=method_getImplementation(m);
        class_replaceMethod(NSProcessInfo.class,@selector(operatingSystemVersion),imp_implementationWithBlock(^NSOperatingSystemVersion(id receiver) {
            if (!enabled) return ((NSOperatingSystemVersion(*)(id,SEL))original)(receiver,@selector(operatingSystemVersion));
            WADiagSeen(WADiagProcess);
            return targetVersion;
        }),method_getTypeEncoding(m));
        WADiagSet(WADiagProcess,WADiagInstalled);
        // Availability must describe the installed OS, even if Foundation delegates
        // its check to the version getter above. Preserve the pre-hook OS snapshot.
        m=class_getInstanceMethod(NSProcessInfo.class,@selector(isOperatingSystemAtLeastVersion:));
        class_replaceMethod(NSProcessInfo.class,@selector(isOperatingSystemAtLeastVersion:),imp_implementationWithBlock(^BOOL(id receiver, NSOperatingSystemVersion q) {
            if (actual.majorVersion!=q.majorVersion) return actual.majorVersion>q.majorVersion;
            if (actual.minorVersion!=q.minorVersion) return actual.minorVersion>q.minorVersion;
            return actual.patchVersion>=q.patchVersion;
        }),method_getTypeEncoding(m));
        }
        // Never enumerate the runtime class list: this realizes unrelated Swift
        // classes while dyld is still running initializers (launch crash on 16.3).
        installPayloadHooks();
        installInternalVersionImport();
        installHTTPUserAgent();
        installFunction("WASystemVersion",(void *)reportedWASystemVersion,(void **)&originalWASystemVersion);
        installTelemetryBuild();
        installFunction("sysctl",(void *)byMIB,(void **)&originalSysctl);
        installByName();
        installFoundationParser();
        installFunction("CFPropertyListCreateWithData",(void *)parse,(void **)&originalParse);
        if (systemVersionSnapshot[0]) {
            installFunction("open",(void *)openFile,(void **)&originalOpen);
            installFunction("open$NOCANCEL",(void *)openFileNoCancel,(void **)&originalOpenNoCancel);
            installFunction("openat",(void *)openFileAt,(void **)&originalOpenAt);
            installFunction("fopen",(void *)openStream,(void **)&originalFopen);
        }
        installFileReaders();
        installAdditionalDictionaryReaders();
    }
}
