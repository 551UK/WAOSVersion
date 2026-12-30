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
#include <sys/utsname.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#import "HookSafety.h"
#include "Rebind.h"
#include "StatusDiagnostics.h"
#include <dispatch/dispatch.h>

extern void WAInstallChatListBannerFilter(void);
extern void WAInstallBannerEligibilitySpoof(void);
extern void WAInstallBannerManagerFilter(void);
extern void WAInstallExpiryWarningFilter(void);
extern void WAInstallUpdateAlertFilter(BOOL,BOOL);

// One profile drives every replacement. An unverified profile is never enabled.
static NSString *version, *build;
static NSOperatingSystemVersion targetVersion, actual;
static BOOL enabled;
static NSDictionary *hookSettings;
static void (*hookFunction)(void *, void *, void **);
static NSString *(*originalWASystemVersion)(void);
static NSString *(*originalHTTPUserAgent)(void);
static char selectedVersionC[32], selectedBuildC[32];
// Darwin kernel release string (e.g. "27.0.0") derived once from the target iOS,
// shared by the uname and kern.osrelease reporting paths so they never disagree.
static char selectedDarwinC[32];
static BOOL namedProductEnabled, namedBuildEnabled, namedSupportEnabled, cfNetworkEnabled;
static int (*originalByName)(const char *,void *,size_t *,void *,size_t);

static BOOL hookEnabled(NSString *key) {
    return WAHookEnabled(hookSettings,key);
}
// Small local snapshots. Never perform file I/O in a hook callback.
enum WAProfileStatus { WAProfilePending, WAProfileValid, WAProfileInvalid, WAProfileNoHooks };
static _Atomic unsigned waProfileStatus;
static _Atomic unsigned optionalCalls;
static void optionalSeen(unsigned bit) {
    if (waDiagEnabled && !waDiagWriting)
        atomic_fetch_or_explicit(&optionalCalls,bit,memory_order_relaxed);
}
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
                ![WAStatusGeneration(current) isEqual:generation] || ![current isEqualToDictionary:hookSettings]) return;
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
            NSMutableDictionary *observed=[NSMutableDictionary dictionary];
            unsigned mask=atomic_load_explicit(&optionalCalls,memory_order_relaxed);
            unsigned bit=1;
            for (NSString *key in [WAOptionalKeys() arrayByAddingObjectsFromArray:@[@"HookLegacyCamera",@"HookVersionFopen",@"HookVersionStream"]]) {
                observed[key]=@((mask & bit)!=0);
                bit<<=1;
            }
            NSDictionary *report=@{@"schema":@1,@"generation":generation,
                @"captured":[NSDate date],@"profile":@(atomic_load(&waProfileStatus)),
                @"optionalCalls":observed,@"states":states,@"calls":calls,@"primary":primary,@"expiryInstall":expiry,@"appVersion":appVersion};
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
        // Darwin kernel release, so the default CFNetwork user agent carries a
        // Darwin version matching the reported iOS instead of the real device.
        if (!strcmp(name,"kern.osrelease") && cfNetworkEnabled && selectedDarwinC[0]) {
            return respond(selectedDarwinC,out,size);
        }
    }
    if (originalByName) return originalByName(name,out,size,in,inSize);
    errno=ENOSYS; return -1;
}
static void installByName(void) {
    namedProductEnabled=hookEnabled(@"HookNamedProductVersion");
    namedBuildEnabled=hookEnabled(@"HookNamedOSBuild");
    namedSupportEnabled=hookEnabled(@"HookNamedSupportVersion");
    cfNetworkEnabled=hookEnabled(@"HookCFNetwork");
    if (!namedProductEnabled && !namedBuildEnabled && !namedSupportEnabled && !cfNetworkEnabled) return;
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
// Match only resolved, read-only kernel queries from app import slots.
typedef struct {
    int path[CTL_MAXNAME];
    size_t count;
    const char *value;
} VersionQuery;
static VersionQuery queries[4];
static int (*systemQuery)(int *,unsigned,void *,size_t *,void *,size_t);
static int queryVersion(int *path,unsigned count,void *out,size_t *size,void *input,size_t length) {
    if (path && count && count<=CTL_MAXNAME && !input && !length) {
        for (unsigned i=0;i<4;i++) {
            const VersionQuery *q=&queries[i];
            if (q->count==count && !memcmp(q->path,path,count*sizeof(int)))
                return respond(q->value,out,size);
        }
    }
    if (systemQuery) return systemQuery(path,count,out,size,input,length);
    errno=ENOSYS;
    return -1;
}

static void installVersionQueries(void) {
    BOOL numeric=hookEnabled(@"HookNumericVersion");
    // The Darwin kernel release feeds the default CFNetwork user agent; it is
    // derived from the target iOS and gated by its own CFNetwork switch.
    BOOL darwin=hookEnabled(@"HookCFNetwork") && selectedDarwinC[0];
    if (!numeric && !darwin) return;
    const char *names[]={"kern.osproductversion","kern.iossupportversion","kern.osversion","kern.osrelease"};
    systemQuery=dlsym(RTLD_NEXT,"sysctl");
    if (!systemQuery || systemQuery==queryVersion) return;
    BOOL found=NO;
    for (unsigned i=0;i<4;i++) {
        if (i<3 ? !numeric : !darwin) continue;
        size_t count=CTL_MAXNAME;
        if (sysctlnametomib(names[i],queries[i].path,&count) || !count || count>CTL_MAXNAME) continue;
        queries[i].value=i==3 ? selectedDarwinC : (i==2 ? selectedBuildC : selectedVersionC);
        queries[i].count=count;
        found=YES;
    }
    if (found) {
        struct wa_rebinding binding={"sysctl",(void *)queryVersion};
        wa_rebind_symbols(&binding,1);
    }
}

// Only change the returned dictionary. No disk writes or system-wide parsers.
static id versionDictionary(id result,id location) {
    if (!enabled || ![result isKindOfClass:NSDictionary.class]) return result;
    if ([location isKindOfClass:NSURL.class]) {
        if (![location isFileURL] || [[location host] length]) return result;
        location=[location path];
    }
    if (![location isKindOfClass:NSString.class] ||
        (![location isEqualToString:@"/System/Library/CoreServices/SystemVersion.plist"] &&
         ![location isEqualToString:@"/System/Library/CoreServices//SystemVersion.plist"]) ||
        ![result[@"ProductVersion"] isKindOfClass:NSString.class] ||
        ![result[@"ProductBuildVersion"] isKindOfClass:NSString.class]) return result;
    NSMutableDictionary *pair=[NSMutableDictionary dictionaryWithDictionary:result];
    pair[@"ProductVersion"]=version;
    pair[@"ProductBuildVersion"]=build;
    return [result isKindOfClass:NSMutableDictionary.class] ? pair : [NSDictionary dictionaryWithDictionary:pair];
}

static void installVersionDictionary(Class cls,SEL sel) {
    Class meta=object_getClass(cls);
    Method m=class_getInstanceMethod(meta,sel);
    if (!m || method_getNumberOfArguments(m)!=3) return;
    char type[32]={0};
    method_getReturnType(m,type,sizeof(type));
    if (strcmp(type,"@")) return;
    method_getArgumentType(m,2,type,sizeof(type));
    if (strcmp(type,"@")) return;
    IMP original=method_getImplementation(m);
    IMP replacement=imp_implementationWithBlock(^id(id receiver,id location) {
        id result=((id(*)(id,SEL,id))original)(receiver,sel,location);
        return versionDictionary(result,location);
    });
    class_replaceMethod(meta,sel,replacement,method_getTypeEncoding(m));
}

// Immutable after installation. Each reader has an independent file position.
static FILE *(*originalVersionRead)(const char *,const char *);
static const unsigned char *plistBytes;
static size_t plistSize;

static int readVersionBytes(void *cursor,char *out,int count) {
    size_t *offset=cursor;
    if (count<=0 || *offset>=plistSize) return 0;
    size_t amount=MIN((size_t)count,plistSize-*offset);
    memcpy(out,plistBytes+*offset,amount);
    *offset+=amount;
    return (int)amount;
}

static fpos_t seekVersionBytes(void *cursor,fpos_t delta,int origin) {
    size_t *offset=cursor;
    fpos_t base;
    switch (origin) {
        case SEEK_SET: base=0; break;
        case SEEK_CUR: base=(fpos_t)*offset; break;
        case SEEK_END: base=(fpos_t)plistSize; break;
        default: errno=EINVAL; return -1;
    }
    fpos_t position;
    if (__builtin_add_overflow(base,delta,&position) || position<0) {
        errno=EINVAL;
        return -1;
    }
    *offset=(size_t)position;
    return position;
}

static int closeVersionBytes(void *cursor) { free(cursor); return 0; }

static FILE *versionRead(const char *path,const char *mode) {
    if (plistBytes && path && mode && (!strcmp(mode,"r") || !strcmp(mode,"rb")) &&
        (!strcmp(path,"/System/Library/CoreServices/SystemVersion.plist") ||
         !strcmp(path,"/System/Library/CoreServices//SystemVersion.plist"))) {
        size_t *cursor=calloc(1,sizeof(*cursor));
        if (cursor) {
            FILE *reader=funopen(cursor,readVersionBytes,NULL,seekVersionBytes,closeVersionBytes);
            if (reader) { optionalSeen(1u<<5); return reader; }
            free(cursor);
        }
    }
    return originalVersionRead(path,mode);
}

static NSData *versionFileData(NSData *source) {
    if (!source.length || source.length>1024*1024) return nil;
    NSPropertyListFormat format=NSPropertyListXMLFormat_v1_0;
    id raw=[NSPropertyListSerialization propertyListWithData:source options:NSPropertyListImmutable format:&format error:NULL];
    id updated=versionDictionary(raw,@"/System/Library/CoreServices/SystemVersion.plist");
    if (updated==raw || (format!=NSPropertyListXMLFormat_v1_0 && format!=NSPropertyListBinaryFormat_v1_0)) return nil;
    return [NSPropertyListSerialization dataWithPropertyList:updated format:format options:0 error:NULL];
}

static CFReadStreamRef (*originalVersionStream)(CFAllocatorRef,CFURLRef);
static CFURLRef systemVersionURL;

static CFReadStreamRef scopedVersionStream(CFAllocatorRef allocator,CFURLRef url) {
    // No filesystem operations, Foundation parsing or URL construction in this callback.
    if (url && systemVersionURL && plistBytes && CFEqual(url,systemVersionURL)) {
        CFReadStreamRef reader=CFReadStreamCreateWithBytesNoCopy(allocator,plistBytes,(CFIndex)plistSize,kCFAllocatorNull);
        if (reader) {
            optionalSeen(1u<<6);
            return reader;
        }
    }
    return originalVersionStream(allocator,url);
}

static void installVersionReaders(void) {
    BOOL file=hookEnabled(@"HookVersionFopen"), stream=hookEnabled(@"HookVersionStream");
    if (!file && !stream) return;
    NSString *path=@"/System/Library/CoreServices/SystemVersion.plist";
    NSData *data=versionFileData([NSData dataWithContentsOfFile:path]);
    if (!data.length) return;
    // A single process-lifetime copy backs independent readers and survives autorelease.
    unsigned char *bytes=malloc(data.length);
    if (!bytes) return;
    memcpy(bytes,data.bytes,data.length);
    plistSize=data.length;
    plistBytes=bytes;
    struct wa_rebinding bindings[3];
    size_t count=0;
    if (file) {
        originalVersionRead=dlsym(RTLD_NEXT,"fopen");
        if (originalVersionRead && originalVersionRead!=versionRead) {
            bindings[count++]=(struct wa_rebinding){"fopen",(void *)versionRead,""};
            bindings[count++]=(struct wa_rebinding){"fopen",(void *)versionRead,"/SharedModules.framework/SharedModules"};
        }
    }
    if (stream) {
        originalVersionStream=dlsym(RTLD_NEXT,"CFReadStreamCreateWithFile");
        systemVersionURL=CFURLCreateWithFileSystemPath(NULL,CFSTR("/System/Library/CoreServices/SystemVersion.plist"),kCFURLPOSIXPathStyle,false);
        if (systemVersionURL && originalVersionStream && originalVersionStream!=scopedVersionStream)
            bindings[count++]=(struct wa_rebinding){"CFReadStreamCreateWithFile",(void *)scopedVersionStream,"/SharedModules.framework/SharedModules"};
    }
    if (count) wa_rebind_symbols(bindings,count);
}

static BOOL useLegacyCamera(id receiver, SEL selector) {
    optionalSeen(1u<<4);
    return NO;
}

static void installLegacyCamera(NSInteger installedMajor) {
    if (installedMajor<15 || installedMajor>=17 || !hookEnabled(@"HookLegacyCamera")) return;
    Class cls=NSClassFromString(@"WAABProperties");
    SEL sel=NSSelectorFromString(@"enable_calling_optic_camera_ios");
    Method method=class_getInstanceMethod(cls,sel);
    if (!method || method_getNumberOfArguments(method)!=2) return;
    char result[16]={0};
    method_getReturnType(method,result,sizeof(result));
    if (strcmp(result,"B") && strcmp(result,"c")) return;
    class_replaceMethod(cls,sel,(IMP)useLegacyCamera,method_getTypeEncoding(method));
}

static BOOL installFunction(const char *name, void *replacement, void **original) {
    NSDictionary *keys=@{@"WASystemVersion":@"HookWAInternalVersion"};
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
    if (strcmp(type,"@")) return NO;
    IMP original=method_getImplementation(method);
    IMP hook=imp_implementationWithBlock(^id(id receiver) {
        id value=((id(*)(id,SEL))original)(receiver,selector);
        if (!enabled || ![value isKindOfClass:NSString.class] || ![value length]) return value;
        return replacement;
    });
    class_replaceMethod(cls,selector,hook,method_getTypeEncoding(method));
    return YES;
}
// Optional adapter: accept supported runtime metadata, never an app-version number.
// Core OS hooks remain active if this private class or either field changes.
static Method reportingMethod(Class cls, SEL selector, BOOL classMethod) {
    if (!cls) return NULL;
    Class target=classMethod ? object_getClass(cls) : cls;
    Method found=class_getInstanceMethod(target,selector);
    if (found) return found;
    SEL resolver=classMethod ? @selector(resolveClassMethod:) : @selector(resolveInstanceMethod:);
    if (!class_respondsToSelector(object_getClass(cls),resolver)) return NULL;
    @try {
        if (classMethod) [cls resolveClassMethod:selector];
        else [cls resolveInstanceMethod:selector];
    } @catch (NSException *exception) { return NULL; }
    return class_getInstanceMethod(target,selector);
}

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
        Method method=reportingMethod(cls,setter,NO);
        char resultType[16]={0},argumentType[16]={0};
        if (method && method_getNumberOfArguments(method)==3) {
            method_getReturnType(method,resultType,sizeof(resultType));
            method_getArgumentType(method,2,argumentType,sizeof(argumentType));
        }
        if (!method || method_getNumberOfArguments(method)!=3 || strcmp(resultType,"v") || strcmp(argumentType,"@")) {
            WADiagSet(diagIndex,WADiagSetter);
            continue;
        }
        SEL getter=NSSelectorFromString(fields[i]);
        Method getterMethod=reportingMethod(cls,getter,NO);
        char getterType[64]={0};
        if (getterMethod) method_getReturnType(getterMethod,getterType,sizeof(getterType));
        // Validate the complete field before modifying either accessor.
        if (!getterMethod || method_getNumberOfArguments(getterMethod)!=2 || getterType[0]!='@' || getterType[1]!=0) {
            WADiagSet(diagIndex,WADiagGetter);
            continue;
        }
        IMP original=method_getImplementation(method);
        NSString *replacement=values[i];
        IMP hook=imp_implementationWithBlock(^(id receiver,id value) {
            if (enabled && [value isKindOfClass:NSString.class] && [value length]) { value=replacement; WADiagSeen(diagIndex); }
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
static id adjustedFields(id agent, BOOL whatsapp, BOOL facebook);
static BOOL useWhatsAppAgent;
static NSString *reportedHTTPUserAgent(void) {
    NSString *agent=originalHTTPUserAgent ? originalHTTPUserAgent() : nil;
    if (!enabled || ![agent isKindOfClass:NSString.class] || agent.length>4096) return agent;
    return useWhatsAppAgent ? WAHTTPUserAgentWithVersion(agent,version) : agent;
}
static void installHTTPUserAgent(void) {
    useWhatsAppAgent=hookEnabled(@"HookHTTPUserAgent");
    if (!useWhatsAppAgent || !enabled || !version.length) return;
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
static void *deprecationImportTarget(const char *name) {
    void *target=dlsym(RTLD_DEFAULT,name);
    Dl_info info={0};
    if (!target || !dladdr(target,&info) || !info.dli_fname) return NULL;
    const char *suffix="/SharedModules.framework/SharedModules";
    size_t n=strlen(info.dli_fname), m=strlen(suffix);
    if (n<m || strcmp(info.dli_fname+n-m,suffix)!=0) return NULL;
    return target;
}
static NSString *reportedMetaVersion(void) {
    optionalSeen(1u);
    return version;
}
static NSString *(*originalFormatter)(NSOperatingSystemVersion);
static NSString *formatInstalledVersion(NSOperatingSystemVersion input) {
    optionalSeen(2u);
    if (enabled && input.majorVersion==actual.majorVersion &&
        input.minorVersion==actual.minorVersion && input.patchVersion==actual.patchVersion)
        return version;
    return originalFormatter(input);
}

static BOOL matchesInstalledOS(id current) {
    if (![current isKindOfClass:NSString.class]) return NO;
    NSString *shortOS=[NSString stringWithFormat:@"%ld.%ld",(long)actual.majorVersion,(long)actual.minorVersion];
    NSString *fullOS=[shortOS stringByAppendingFormat:@".%ld",(long)actual.patchVersion];
    return [current isEqual:shortOS] || [current isEqual:fullOS];
}

static id adjustedFields(id agent, BOOL whatsapp, BOOL facebook) {
    if (!enabled || ![agent isKindOfClass:NSString.class] || [agent length]>4096) return agent;
    NSString *text=whatsapp ? WAHTTPUserAgentWithVersion(agent,version) : agent;
    if (!facebook) return text;
    NSRange marker=[text rangeOfString:@"FBSV/"];
    if (marker.location==NSNotFound) return text;
    if ([text rangeOfString:@"[FB"].location==NSNotFound || ![text hasSuffix:@"]"] ||
        marker.location!=[text rangeOfString:@"FBSV/" options:NSBackwardsSearch].location) return text;
    NSRange field=[text rangeOfString:@"(?<=;FBSV/)[0-9]+(\\.[0-9]+){1,2}(?=;|\\])"
                              options:NSRegularExpressionSearch];
    if (field.location==NSNotFound) return text;
    NSString *current=[text substringWithRange:field];
    if (!matchesInstalledOS(current) || [current isEqual:version]) return text;
    return [text stringByReplacingCharactersInRange:field withString:version];
}

static id adjustedAgent(id agent) { return adjustedFields(agent,YES,YES); }

static void installAgentMethod(NSString *name, NSString *methodName, BOOL classMethod, unsigned bit) {
    Class cls=NSClassFromString(name);
    if (!cls) return;
    SEL sel=NSSelectorFromString(methodName);
    Method method=reportingMethod(cls,sel,classMethod);
    if (classMethod) cls=object_getClass(cls);
    BOOL takesObject=[methodName hasSuffix:@":"];
    if (!method || method_getNumberOfArguments(method)!=(takesObject?3:2)) return;
    char type[64]={0};
    method_getReturnType(method,type,sizeof(type));
    if (strcmp(type,"@")) return;
    IMP original=method_getImplementation(method);
    if (!original) return;
    IMP replacement;
    if (takesObject) {
        method_getArgumentType(method,2,type,sizeof(type));
        if (strcmp(type,"@")) return;
        replacement=imp_implementationWithBlock(^id(id receiver,id argument) {
            optionalSeen(bit);
            return adjustedAgent(((id(*)(id,SEL,id))original)(receiver,sel,argument));
        });
    } else {
        replacement=imp_implementationWithBlock(^id(id receiver) {
            optionalSeen(bit);
            return adjustedAgent(((id(*)(id,SEL))original)(receiver,sel));
        });
    }
    class_replaceMethod(cls,sel,replacement,method_getTypeEncoding(method));
}

// Bit positions follow WAOptionalKeys() and are checked by test_hook_switches.py.
static void installOptionalReporting(void) {
    if (!enabled || !version.length) return;
    if (hookEnabled(@"HookMetaVersion") && deprecationImportTarget("METAOSGetVersionString")) {
        struct wa_rebinding binding={"METAOSGetVersionString",(void *)reportedMetaVersion};
        wa_rebind_symbols(&binding,1);
    }
    if (hookEnabled(@"HookVersionFormatter")) {
        originalFormatter=(NSString *(*)(NSOperatingSystemVersion))deprecationImportTarget("WASystemVersionFromOSVersion");
        if (originalFormatter) {
            struct wa_rebinding binding={"WASystemVersionFromOSVersion",(void *)formatInstalledVersion};
            wa_rebind_symbols(&binding,1);
        }
    }
    if (hookEnabled(@"HookFOALoggedOut")) installAgentMethod(@"WAFOASessionStatelessAdapterImpl",@"httpLoggedOutUserAgent",NO,1u<<2);
    if (hookEnabled(@"HookFOAProperties")) installAgentMethod(@"WAFOASessionStatelessAdapterImpl",@"httpUserAgentForABProperties:",NO,1u<<3);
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

// Additional OS-version *reporting* surfaces, kept strictly to values the app
// discloses (in logs, telemetry and request metadata). Availability gates such
// as -isOperatingSystemAtLeastVersion: and _availability_version_check are left
// truthful on purpose, so the app never calls an API the installed OS lacks.
static int (*originalUname)(struct utsname *);
static int spoofedUname(struct utsname *out) {
    int result=originalUname ? originalUname(out) : -1;
    if (result==0 && enabled && out && selectedDarwinC[0]) {
        size_t n=strlen(selectedDarwinC);
        if (n<sizeof(out->release)) memcpy(out->release,selectedDarwinC,n+1);
    }
    return result;
}
// Swift reads the OS through two low-level symbols the Objective-C reporting hooks
// above do not cover:
//   - _swift_stdlib_operatingSystemVersion backs Swift's ProcessInfo.operatingSystemVersion
//     and the server-serialised CanonicalOsVersion. It is a REPORTING read: Swift will not
//     let the app call a newer API gated only on it (the compiler demands @available), so
//     spoofing it to the target firmware cannot unlock an unavailable API and cannot cause
//     the availability crash. HookSwiftOSVersion (default on) spoofs it.
//   - _availability_version_check backs the compiler-lowered @available gate. This is a real
//     feature gate: forcing it true makes the app call APIs the installed OS lacks and crash.
//     HookAvailabilityGate (default OFF) spoofs it, capped to iOS queries at or below the
//     target, and is the only control that can crash WhatsApp.
typedef struct { intptr_t major, minor, patch; } WASwiftOSVersion;
static WASwiftOSVersion (*originalSwiftOSVersion)(void);
static WASwiftOSVersion spoofedSwiftOSVersion(void) {
    if (enabled) return (WASwiftOSVersion){(intptr_t)targetVersion.majorVersion,(intptr_t)targetVersion.minorVersion,(intptr_t)targetVersion.patchVersion};
    return originalSwiftOSVersion ? originalSwiftOSVersion() : (WASwiftOSVersion){0,0,0};
}
typedef struct { uint32_t platform; uint32_t version; } WAAvailabilityQuery;
static bool (*originalAvailabilityCheck)(uint32_t, WAAvailabilityQuery *);
static bool spoofedAvailabilityCheck(uint32_t count, WAAvailabilityQuery *queries) {
    if (!enabled || !queries) return originalAvailabilityCheck ? originalAvailabilityCheck(count,queries) : true;
    uint32_t target=((uint32_t)targetVersion.majorVersion<<16)|((uint32_t)targetVersion.minorVersion<<8)|(uint32_t)targetVersion.patchVersion;
    for (uint32_t i=0;i<count;i++) {
        // Platform 2 == iOS. Only vouch for iOS queries within the target version;
        // anything else stays truthful so unavailable APIs are not unlocked.
        if (queries[i].platform!=2 || queries[i].version>target)
            return originalAvailabilityCheck ? originalAvailabilityCheck(count,queries) : true;
    }
    return true;
}
static void installAvailabilitySpoof(void) {
    struct wa_rebinding bindings[2];
    size_t count=0;
    // Safe: spoof Swift's OS reporting read (ProcessInfo.operatingSystemVersion and
    // CanonicalOsVersion). Leaves @available gates untouched, so no missing-API crash.
    if (hookEnabled(@"HookSwiftOSVersion")) {
        originalSwiftOSVersion=(WASwiftOSVersion (*)(void))dlsym(RTLD_DEFAULT,"_swift_stdlib_operatingSystemVersion");
        bindings[count++]=(struct wa_rebinding){"_swift_stdlib_operatingSystemVersion",(void *)spoofedSwiftOSVersion,NULL};
    }
    // Opt-in and crash-prone: spoof the compiler-lowered @available gate itself.
    if (hookEnabled(@"HookAvailabilityGate")) {
        originalAvailabilityCheck=(bool (*)(uint32_t,WAAvailabilityQuery *))dlsym(RTLD_DEFAULT,"_availability_version_check");
        bindings[count++]=(struct wa_rebinding){"_availability_version_check",(void *)spoofedAvailabilityCheck,NULL};
    }
    if (count) wa_rebind_symbols(bindings,count);
}
// Mirror the active settings (profile embedded) into the shared App Group so the
// app's extensions can read the same configuration. Best-effort and idempotent.
static void WAPublishExtensionSettings(NSDictionary *settings, BOOL business) {
    if (![settings isKindOfClass:NSDictionary.class]) return;
    NSString *path=WAGroupActivePath(business);
    if (!path.length) return;
    if ([WAReadSettingsAtPath(path,NULL) isEqualToDictionary:settings]) return;
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
        withIntermediateDirectories:YES attributes:nil error:NULL];
    [settings writeToFile:path atomically:YES];
}
// The "iOS update required / unsupported OS" chat-list banner is drawn when
// WhatsApp's own A/B flags say so: ios_deprecation_banner_enabled and the
// fpm_unsupported_os_notice flags on WAABProperties. On a real old OS the
// server can set these even though the local WAIsPlatformDeprecated() check
// (iOS >= 15.5) is satisfied, so the OS spoof alone need not clear them. Force
// the gates off directly, the same way the legacy-camera flag is overridden.
static BOOL reportBannerDisabled(id receiver, SEL selector) { return NO; }
static void installUpdateBannerProperties(void) {
    if (!hookEnabled(@"HookUpdateBannerProperties")) return;
    Class cls=NSClassFromString(@"WAABProperties");
    if (!cls) return;
    NSArray *flags=@[@"ios_deprecation_banner_enabled",
                     @"ios_fpm_unsupported_os_notice_enabled",
                     @"ios_fpm_unsupported_os_notice_enabled_prechatd"];
    for (NSString *name in flags) {
        SEL sel=NSSelectorFromString(name);
        Method method=class_getInstanceMethod(cls,sel);
        if (!method || method_getNumberOfArguments(method)!=2) continue;
        char ret[16]={0};
        method_getReturnType(method,ret,sizeof(ret));
        if (strcmp(ret,"B") && strcmp(ret,"c")) continue;  // boolean getters only
        class_replaceMethod(cls,sel,(IMP)reportBannerDisabled,method_getTypeEncoding(method));
    }
}
static void installReportedOSStrings(void) {
    if (!enabled || !version.length) return;
    // Darwin kernel release reported by uname(). Opt-in on its own switch, but also
    // installed for the CFNetwork user agent, which reads the Darwin release this way.
    if (hookEnabled(@"HookUname") || hookEnabled(@"HookCFNetwork")) {
        originalUname=dlsym(RTLD_DEFAULT,"uname");
        if (originalUname && originalUname!=spoofedUname) {
            struct wa_rebinding binding={"uname",(void *)spoofedUname};
            wa_rebind_symbols(&binding,1);
        }
    }
}
// CFNetwork builds the default system user agent ("<app>/<build> CFNetwork/<v> Darwin/<d>")
// from its OWN framework bundle version, which maps one-to-one to an iOS release. Left
// alone it still reports the real device iOS on any request that uses the system default
// agent, so spoof CFNetwork's own bundle version (and, above, the Darwin release) to match
// the target iOS. Only com.apple.CFNetwork's version is touched; the app's is never read.
static CFStringRef gFakeCFNetworkVersion;
static CFTypeRef (*originalCFBundleInfoValue)(CFBundleRef, CFStringRef);
static CFTypeRef spoofedCFBundleInfoValue(CFBundleRef bundle, CFStringRef key) {
    if (gFakeCFNetworkVersion && bundle && key && CFEqual(key,kCFBundleVersionKey)) {
        CFStringRef identifier=CFBundleGetIdentifier(bundle);
        if (identifier && CFEqual(identifier,CFSTR("com.apple.CFNetwork"))) return gFakeCFNetworkVersion;
    }
    return originalCFBundleInfoValue ? originalCFBundleInfoValue(bundle,key) : NULL;
}
// CFNetwork framework build shipping with the reported iOS line. Exactness is not
// validated by the server (it is a fingerprint), but it must belong to the reported
// family; an unrecognised target leaves CFNetwork's version untouched.
static const char *cfNetworkVersionForTarget(void) {
    if (targetVersion.majorVersion==27) return targetVersion.minorVersion>=2 ? "3896.200.52" : "3896.100.1";
    return NULL;
}
static void installCFNetwork(void) {
    if (!enabled || !hookEnabled(@"HookCFNetwork") || !hookFunction) return;
    const char *cfVersion=cfNetworkVersionForTarget();
    if (!cfVersion) return;
    gFakeCFNetworkVersion=CFStringCreateWithCString(NULL,cfVersion,kCFStringEncodingUTF8);
    if (!gFakeCFNetworkVersion) return;
    void *target=dlsym(RTLD_DEFAULT,"CFBundleGetValueForInfoDictionaryKey");
    if (!target || target==(void *)spoofedCFBundleInfoValue) { CFRelease(gFakeCFNetworkVersion); gFakeCFNetworkVersion=NULL; return; }
    hookFunction(target,(void *)spoofedCFBundleInfoValue,(void **)&originalCFBundleInfoValue);
}

__attribute__((constructor)) static void initialize(void) {
    @autoreleasepool {
        NSString *bundleID=NSBundle.mainBundle.bundleIdentifier;
        BOOL mainApp=[bundleID isEqual:@"net.whatsapp.WhatsApp"];
        BOOL smbApp=[bundleID isEqual:@"net.whatsapp.WhatsAppSMB"];
        // App extensions carry a suffixed bundle id (e.g. .ServiceExtension).
        BOOL waExtension=!mainApp && [bundleID hasPrefix:@"net.whatsapp.WhatsApp."];
        BOOL smbExtension=!smbApp && [bundleID hasPrefix:@"net.whatsapp.WhatsAppSMB."];
        if (!mainApp && !smbApp && !waExtension && !smbExtension) return;
        BOOL extension=waExtension || smbExtension;
        BOOL business=smbApp || smbExtension;
        // Physical loader state is authoritative. Old Enabled preferences are ignored.
        // This guard also protects against a loader that cached the old filename.
        NSDictionary *settings=WAReadSettingsAtPath(WAProcessSettingsPath(),NULL);
        // Extensions cannot see the per-container copy; they read the active copy
        // (settings with the firmware profile embedded) that the main app publishes
        // into the shared App Group container both processes are entitled to.
        if (!settings && extension) settings=WAReadSettingsAtPath(WAGroupActivePath(business),NULL);
        hookSettings=[settings copy];
        BOOL anyHook=NO;
        for (NSString *key in WAHookKeys()) if (WAHookEnabled(settings,key)) anyHook=YES;
        if (access("/var/jb/Library/MobileSubstrate/DynamicLibraries/WAOSVersion.dylib.disabled",F_OK)==0) return;
        if (business && !WASettingBool(settings,@"IncludeBusiness")) return;
        // Extension spoofing defaults ON: only an explicit <false/> turns it off.
        if (extension && !WAExtensionsEnabled(settings)) return;
        // In the main app, mirror the active settings to the App Group so extensions
        // can pick them up. Off the launch path, and only when extensions are enabled.
        if (!extension && WAExtensionsEnabled(settings)) {
            NSDictionary *published=settings;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{ WAPublishExtensionSettings(published,business); });
        }
        // Missing settings or all switches OFF must install no hooks.
        if (!settings || !anyHook) return;
        if (!WAHasHookConfiguration(settings)) return;
        waDiagEnabled=WASettingBool(settings,@"StatusDiagnostics");
        if (!hookEnabled(@"HookPayloadVersion")) WADiagSet(WADiagVersion,WADiagOff);
        if (!hookEnabled(@"HookPayloadBuild")) WADiagSet(WADiagBuild,WADiagOff);
        if (!hookEnabled(@"HookProcessVersion")) WADiagSet(WADiagProcess,WADiagOff);
        if (!hookEnabled(@"HookNamedOSBuild")) WADiagSet(WADiagNamed,WADiagOff);
        WAScheduleStatus();
        actual=NSProcessInfo.processInfo.operatingSystemVersion;
        installLegacyCamera(actual.majorVersion);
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
        // User-facing banner, alert and expiry-screen filters have no role in an
        // extension process; only the version and reporting hooks run there.
        if (!extension) WAInstallUpdateAlertFilter(hookEnabled(@"HookUpdateAlert"),hookEnabled(@"HookExpiryScreen"));
        if (!extension && hookEnabled(@"HookHideUpdateBanner")) WAInstallChatListBannerFilter();
        if (!extension && hookEnabled(@"HookUpdateBannerProperties")) WAInstallBannerEligibilitySpoof();
        if (!extension && hookEnabled(@"HookDropUpdateBanner")) WAInstallBannerManagerFilter();
        if (!extension && hookEnabled(@"HookExpiryWarning")) WAInstallExpiryWarningFilter();
        BOOL anyLegacyHook=NO;
        for (NSString *key in WALegacyHookKeys()) if (WAHookEnabled(settings,key)) anyLegacyHook=YES;
        // OS deprecation controls do not depend on a valid spoofed firmware profile.
        if (!anyLegacyHook) { atomic_store(&waProfileStatus,WAProfileNoHooks); return; }
        enabled=YES;
        id profileValue=settings[@"WAOSVersionProfile"];
        NSDictionary *profile=[profileValue isKindOfClass:NSDictionary.class] ? profileValue : nil;
        profile=WAManualFirmware(settings,profile);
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
        // Darwin kernel major matches the target iOS major for the year-based releases
        // (iOS 26 -> Darwin 26, iOS 27 -> Darwin 27) and is iOS-major + 6 for iOS 13-18.
        // Shared by the uname and kern.osrelease reporting paths. Unknown majors stay empty.
        {
            long dmajor=targetVersion.majorVersion, darwin=0;
            if (dmajor>=26) darwin=dmajor;
            else if (dmajor>=13 && dmajor<=18) darwin=dmajor+6;
            if (darwin>0) snprintf(selectedDarwinC,sizeof(selectedDarwinC),"%ld.%ld.0",darwin,(long)targetVersion.minorVersion);
        }
        if (hookEnabled(@"HookDeviceVersion")) installStringGetter(UIDevice.class,@selector(systemVersion),version);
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
        // its check to the version getter above. Preserve the pre-hook OS snapshot,
        // unless the opt-in availability gate is on, in which case this gate answers
        // against the target OS to match _availability_version_check.
        NSOperatingSystemVersion availabilityRef=hookEnabled(@"HookAvailabilityGate") ? targetVersion : actual;
        m=class_getInstanceMethod(NSProcessInfo.class,@selector(isOperatingSystemAtLeastVersion:));
        class_replaceMethod(NSProcessInfo.class,@selector(isOperatingSystemAtLeastVersion:),imp_implementationWithBlock(^BOOL(id receiver, NSOperatingSystemVersion q) {
            if (availabilityRef.majorVersion!=q.majorVersion) return availabilityRef.majorVersion>q.majorVersion;
            if (availabilityRef.minorVersion!=q.minorVersion) return availabilityRef.minorVersion>q.minorVersion;
            return availabilityRef.patchVersion>=q.patchVersion;
        }),method_getTypeEncoding(m));
        }
        // Never enumerate the runtime class list: this realizes unrelated Swift
        // classes while dyld is still running initializers (launch crash on 16.3).
        installPayloadHooks();
        installInternalVersionImport();
        installHTTPUserAgent();
        installFunction("WASystemVersion",(void *)reportedWASystemVersion,(void **)&originalWASystemVersion);
        installVersionQueries();
        installVersionReaders();
        installAvailabilitySpoof();
        if (hookEnabled(@"HookVersionFile")) installVersionDictionary(NSDictionary.class,NSSelectorFromString(@"dictionaryWithContentsOfFile:"));
        if (hookEnabled(@"HookVersionURL")) installVersionDictionary(NSDictionary.class,NSSelectorFromString(@"dictionaryWithContentsOfURL:"));
        installByName();
        installOptionalReporting();
        installReportedOSStrings();
        installCFNetwork();
        installUpdateBannerProperties();
    }
}

