#import <Foundation/Foundation.h>
#import "WASettings.h"
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <sys/sysctl.h>
#include <errno.h>
#include <string.h>
#include <unistd.h>
#import "HookSafety.h"
#include "Rebind.h"

// One profile drives every replacement. An unverified profile is never enabled.
static NSString *version, *build, *descriptionString, *realVersion, *realBuild;
static NSOperatingSystemVersion targetVersion, actual;
static BOOL enabled;
static NSDictionary *hookSettings;
static void (*hookFunction)(void *, void *, void **);
static int (*originalSysctl)(int *, unsigned, void *, size_t *, void *, size_t);
static NSString *(*originalWASystemVersion)(void);
static int productMIB[CTL_MAXNAME], buildMIB[CTL_MAXNAME];
static size_t productLen, buildLen;
static BOOL runtimeGuard;
static NSString *runtimeDescription;
static char runtimeVersionC[32], runtimeBuildC[32];
static int (*originalByName)(const char *,void *,size_t *,void *,size_t);

static BOOL hookEnabled(NSString *key) {
    return WAHookEnabled(hookSettings,key);
}
static BOOL validVersion(NSString *value, NSOperatingSystemVersion *result) {
    if (![value isKindOfClass:NSString.class]) return NO;
    NSArray *parts=[value componentsSeparatedByString:@"."];
    if (parts.count<2 || parts.count>3) return NO;
    NSInteger numbers[3]={0,0,0};
    for (NSUInteger i=0;i<parts.count;i++) {
        NSString *part=parts[i];
        if (!part.length || [part rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location!=NSNotFound) return NO;
        numbers[i]=part.integerValue;
        if (numbers[i]<0 || numbers[i]>999) return NO;
    }
    if (!numbers[0]) return NO;
    *result=(NSOperatingSystemVersion){numbers[0],numbers[1],numbers[2]};
    return YES;
}
static BOOL validBuild(NSString *value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    return [value rangeOfString:@"^[0-9]{2}[A-Z][0-9]{1,5}[a-z]?$" options:NSRegularExpressionSearch].location!=NSNotFound;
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
    if (runtimeGuard && name && !in && !inSize) {
        if (!strcmp(name,"kern.osproductversion") && runtimeVersionC[0]) {
            return respond(runtimeVersionC,out,size);
        }
        if (!strcmp(name,"kern.osversion") && runtimeBuildC[0]) {
            return respond(runtimeBuildC,out,size);
        }
    }
    if (originalByName) return originalByName(name,out,size,in,inSize);
    errno=ENOSYS; return -1;
}
static void installByName(void) {
    if (!hookEnabled(@"HookSysctlByName")) return;
    originalByName=dlsym(RTLD_NEXT,"sysctlbyname");
    if (!originalByName || originalByName==byName) {
        originalByName=NULL;
        return;
    }
    struct wa_rebinding binding={"sysctlbyname",(void *)byName,NULL};
    wa_rebind_symbols(&binding,1);
}
static int byMIB(int *name,unsigned len,void *out,size_t *size,void *in,size_t inSize) {
    if (enabled && !in && !inSize && name) {
        const char *value=NULL;
        if (productLen && len==productLen && !memcmp(name,productMIB,len*sizeof(int))) value=runtimeGuard ? runtimeVersionC : version.UTF8String;
        if (buildLen && len==buildLen && !memcmp(name,buildMIB,len*sizeof(int))) value=runtimeGuard ? runtimeBuildC : build.UTF8String;
        if (value) return respond(value,out,size);
    }
    return originalSysctl(name,len,out,size,in,inSize);
}
static BOOL installFunction(const char *name, void *replacement, void **original) {
    NSDictionary *keys=@{@"WASystemVersion":@"HookWAInternalVersion",@"sysctl":@"HookSysctl"};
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
    if (!cls) return;
    NSArray *fields=@[@"osVersion",@"osBuildNumber"];
    NSArray *setters=@[@"setOsVersion:",@"setOsBuildNumber:"];
    NSArray *values=@[version,build];
    for (NSUInteger i=0;i<fields.count;i++) {
        if (!hookEnabled(i==0?@"HookPayloadVersion":@"HookPayloadBuild")) continue;
        objc_property_t property=class_getProperty(cls,[fields[i] UTF8String]);
        const char *attributes=property ? property_getAttributes(property) : NULL;
        if (!attributes || !strstr(attributes,"T@\"NSString\"")) {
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
            continue;
        }
        SEL getter=NSSelectorFromString(fields[i]);
        Method getterMethod=class_getInstanceMethod(cls,getter);
        if (!getterMethod && [cls resolveInstanceMethod:getter]) getterMethod=class_getInstanceMethod(cls,getter);
        char getterType[64]={0};
        if (getterMethod) method_getReturnType(getterMethod,getterType,sizeof(getterType));
        // Validate the complete field before modifying either accessor.
        if (!getterMethod || method_getNumberOfArguments(getterMethod)!=2 || getterType[0]!='@') {
            continue;
        }
        IMP original=method_getImplementation(method);
        NSString *replacement=values[i];
        IMP hook=imp_implementationWithBlock(^(id receiver,id value) {
            if (enabled) value=replacement;
            ((void(*)(id,SEL,id))original)(receiver,setter,value);
        });
        class_replaceMethod(cls,setter,hook,method_getTypeEncoding(method));
        installStringGetter(cls,getter,replacement);
    }
}
// Optional app-internal OS version reporting. Never load additional frameworks
// or change expiry, account checks, or application identity.
static NSString *reportedWASystemVersion(void) {
    NSString *value=originalWASystemVersion ? originalWASystemVersion() : nil;
    if (!enabled || !version) return value;
    return version;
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
        enabled=YES;
        id profileValue=settings[@"WAOSVersionProfile"];
        NSDictionary *profile=[profileValue isKindOfClass:NSDictionary.class] ? profileValue : nil;
        NSString *deviceModel=nil;
        char machineBuf[64]={0}; size_t machineLen=sizeof(machineBuf);
        if (sysctlbyname("hw.machine",machineBuf,&machineLen,NULL,0)==0 &&
            machineLen>0 && machineLen<=sizeof(machineBuf) && machineBuf[0]!='\0' &&
            memchr(machineBuf,0,machineLen)) {
            deviceModel=[[NSString alloc] initWithUTF8String:machineBuf];
        }
        BOOL deviceMatching=WADeviceMatchingEnabled(settings);
        if (deviceMatching) {
            profile=WADeviceFirmware(profile,deviceModel);
            if (!profile) {
                enabled=NO;
                return;
            }
        }
        if (!deviceMatching) profile=WAManualFirmware(settings,profile);
        if (!validVersion(profile[@"ProductVersion"],&targetVersion) || !validBuild(profile[@"ProductBuildVersion"])) {
            enabled=NO;
            return;
        }
        version=[profile[@"ProductVersion"] copy]; build=[profile[@"ProductBuildVersion"] copy];
        descriptionString=[[NSString alloc] initWithFormat:@"Version %@ (Build %@)",version,build];
        actual=NSProcessInfo.processInfo.operatingSystemVersion;
        realVersion=[UIDevice.currentDevice.systemVersion copy];
        char buffer[128]={0}; size_t size=sizeof(buffer);
        if (!sysctlbyname("kern.osversion",buffer,&size,NULL,0) && memchr(buffer,0,sizeof(buffer))) realBuild=[[NSString alloc] initWithUTF8String:buffer];
        runtimeGuard=WAHookEnabled(settings,@"HookSysctlByName");
        if (runtimeGuard) {
            if (!realVersion.length || !realBuild.length || strlen(realVersion.UTF8String)>=sizeof(runtimeVersionC) || strlen(realBuild.UTF8String)>=sizeof(runtimeBuildC)) {
                enabled=NO; return;
            }
            strcpy(runtimeVersionC,realVersion.UTF8String); strcpy(runtimeBuildC,realBuild.UTF8String);
            runtimeDescription=[[NSString alloc] initWithFormat:@"Version %@ (Build %@)",realVersion,realBuild];
        }
        productLen=CTL_MAXNAME; buildLen=CTL_MAXNAME;
        if (sysctlnametomib("kern.osproductversion",productMIB,&productLen)) productLen=0;
        if (sysctlnametomib("kern.osversion",buildMIB,&buildLen)) buildLen=0;
        if (hookEnabled(@"HookDeviceVersion")) installStringGetter(UIDevice.class,@selector(systemVersion),runtimeGuard?realVersion:version);
        if (hookEnabled(@"HookProcessVersionString")) installStringGetter(NSProcessInfo.class,@selector(operatingSystemVersionString),runtimeGuard?runtimeDescription:descriptionString);
        if (hookEnabled(@"HookProcessVersion")) {
        Method m=class_getInstanceMethod(NSProcessInfo.class,@selector(operatingSystemVersion));
        IMP original=method_getImplementation(m);
        class_replaceMethod(NSProcessInfo.class,@selector(operatingSystemVersion),imp_implementationWithBlock(^NSOperatingSystemVersion(id receiver) {
            if (!enabled) return ((NSOperatingSystemVersion(*)(id,SEL))original)(receiver,@selector(operatingSystemVersion));
            return runtimeGuard?actual:targetVersion;
        }),method_getTypeEncoding(m));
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
        hookFunction=dlsym(RTLD_DEFAULT,"MSHookFunction");
        installFunction("WASystemVersion",(void *)reportedWASystemVersion,(void **)&originalWASystemVersion);
        installTelemetryBuild();
        installFunction("sysctl",(void *)byMIB,(void **)&originalSysctl);
        installByName();
    }
}
