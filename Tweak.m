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
static NSString *originalAppVersion, *originalAppBuild, *deviceModel;
static BOOL deviceMatching;
static BOOL enabled, hooksReady;
static NSString *startupStatus=@"OS hook setup did not complete";
static NSDictionary *hookSettings;
static void (*hookFunction)(void *, void *, void **);
static int (*originalSysctl)(int *, unsigned, void *, size_t *, void *, size_t);
static NSString *(*originalWASystemVersion)(void);
static int productMIB[CTL_MAXNAME], buildMIB[CTL_MAXNAME];
static size_t productLen, buildLen;
static BOOL runtimeGuard;
static NSString *runtimeDescription;
static char runtimeVersionC[32], runtimeBuildC[32];
static unsigned long byNameVersionHits, byNameBuildHits;
static int (*originalByName)(const char *,void *,size_t *,void *,size_t);

static BOOL loggingEnabled;
static dispatch_queue_t logQueue;
static NSMutableSet *seenHits;
static NSMutableDictionary *hitCounts;
static NSMutableArray *installedHooks;
static NSString *logPath;
static NSString *startupSettingsPath;
static NSString *startupSettingsError;
static BOOL hookEnabled(NSString *key) {
    BOOL active=WAHookEnabled(hookSettings,key);
    if (!active) [installedHooks addObject:[key stringByAppendingString:@"=OFF (not installed)"]];
    return active;
}
static void diagnosticStatus(CFStringRef status) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),status,NULL,NULL,YES);
}
// Logging must never propagate a Foundation exception into the host app.
static BOOL appendLogLine(NSString *path, NSString *line) {
    NSFileHandle *handle=nil;
    BOOL success=NO;
    @try {
        NSFileManager *fm=NSFileManager.defaultManager;
        if (![fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil]) return NO;
        if ([fm attributesOfItemAtPath:path error:nil].fileSize>512*1024) {
            NSString *previous=[path stringByAppendingString:@".previous"];
            if ([fm fileExistsAtPath:previous] && ![fm removeItemAtPath:previous error:nil]) return NO;
            if (![fm moveItemAtPath:path toPath:previous error:nil]) return NO;
        }
        if (![fm fileExistsAtPath:path] && ![fm createFileAtPath:path contents:nil attributes:nil]) return NO;
        handle=[NSFileHandle fileHandleForWritingAtPath:path];
        if (!handle) return NO;
        [handle seekToEndOfFile];
        NSString *entry=[NSString stringWithFormat:@"%@ %@\n",[NSDate date],line];
        [handle writeData:[entry dataUsingEncoding:NSUTF8StringEncoding]];
        success=YES;
    } @catch (NSException *exception) { (void)exception; success=NO; }
    @finally {
        @try { [handle closeFile]; }
        @catch (NSException *exception) { (void)exception; success=NO; }
    }
    return success;
}
static void writeLine(NSString *line) {
    if (!__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) return;
    dispatch_async(logQueue, ^{
        @autoreleasepool {
            if (!__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) return;
            BOOL success=appendLogLine(logPath,line);
            diagnosticStatus(success ? CFSTR("uk.local.waosversion/logWritten") : CFSTR("uk.local.waosversion/logFailed"));
        }
    });
}
static BOOL recordHit(NSString *name) {
    if (!__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) return NO;
    BOOL first=NO;
    @synchronized(seenHits) {
        hitCounts[name]=@([hitCounts[name] unsignedLongLongValue]+1);
        first=![seenHits containsObject:name];
        if (first) [seenHits addObject:name];
    }
    if (first) {
        writeLine([NSString stringWithFormat:@"HIT %@ -> %@ (%@)",name,version,build]);
    }
    return first;
}
static NSString *safeVersionValue(id value) {
    if (![value isKindOfClass:NSString.class]) return value ? @"<non-string>" : @"<nil>";
    if ([value length]>64) return @"<unrecognized version>";
    NSRange match=[value rangeOfString:@"^([0-9]+(\\.[0-9]+){1,3}|[0-9]{2}[A-Z][0-9]{1,5}[a-z]?)$" options:NSRegularExpressionSearch];
    return match.location==NSNotFound ? @"<unrecognized version format>" : value;
}
static void recordValueHit(NSString *name,id original,id replacement) {
    if (recordHit(name)) writeLine([NSString stringWithFormat:@"VALUE %@ original=%@ returned=%@",name,safeVersionValue(original),safeVersionValue(replacement)]);
}
static BOOL preference(NSString *key, BOOL fallback) {
    NSDictionary *settings=WAReadProcessSettings();
    id value=settings[key];
    return [value isKindOfClass:NSNumber.class] ? [value boolValue] : fallback;
}
static void runDiagnostics(void);
static void preferencesChanged(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef info) {
    BOOL requested=name && CFEqual(name,CFSTR("uk.local.waosversion/diagnose"));
    BOOL explicitOn=name && CFEqual(name,CFSTR("uk.local.waosversion/loggingOn"));
    BOOL explicitOff=name && CFEqual(name,CFSTR("uk.local.waosversion/loggingOffRequest"));
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL wasOn=__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED);
        BOOL isOn=(requested || explicitOn) ? YES : (explicitOff ? NO : preference(@"LoggingEnabled",NO));
        __atomic_store_n(&loggingEnabled,isOn,__ATOMIC_RELAXED);
        if (isOn && !wasOn) {
            @synchronized(seenHits) { [seenHits removeAllObjects]; [hitCounts removeAllObjects]; }
            runDiagnostics();
        }
        if (requested && isOn && wasOn) runDiagnostics();
    });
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
// No Objective-C, allocation, logging, or lazy initialization in this callback.
static int byName(const char *name,void *out,size_t *size,void *in,size_t inSize) {
    if (runtimeGuard && name && !in && !inSize) {
        if (!strcmp(name,"kern.osproductversion") && runtimeVersionC[0]) {
            __atomic_fetch_add(&byNameVersionHits,1,__ATOMIC_RELAXED);
            return respond(runtimeVersionC,out,size);
        }
        if (!strcmp(name,"kern.osversion") && runtimeBuildC[0]) {
            __atomic_fetch_add(&byNameBuildHits,1,__ATOMIC_RELAXED);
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
        [installedHooks addObject:@"sysctlbyname=unavailable (no original); not installed"]; return;
    }
    struct wa_rebinding binding={"sysctlbyname",(void *)byName,NULL};
    int result=wa_rebind_symbols(&binding,1);
    [installedHooks addObject:[NSString stringWithFormat:@"sysctlbyname=rebind registration %@; runtime guard uses installed OS",result==0?@"OK":@"FAILED"]];
}
static int byMIB(int *name,unsigned len,void *out,size_t *size,void *in,size_t inSize) {
    if (enabled && !in && !inSize && name) {
        const char *value=NULL;
        if (productLen && len==productLen && !memcmp(name,productMIB,len*sizeof(int))) value=runtimeGuard ? runtimeVersionC : version.UTF8String;
        if (buildLen && len==buildLen && !memcmp(name,buildMIB,len*sizeof(int))) value=runtimeGuard ? runtimeBuildC : build.UTF8String;
        if (value) { recordHit(@"sysctl MIB"); return respond(value,out,size); }
    }
    return originalSysctl(name,len,out,size,in,inSize);
}
static BOOL installFunction(const char *name, void *replacement, void **original) {
    NSDictionary *keys=@{@"WASystemVersion":@"HookWAInternalVersion",@"sysctl":@"HookSysctl"};
    NSString *key=keys[[NSString stringWithUTF8String:name]];
    if (!key || !hookEnabled(key)) return NO;
    void *target=dlsym(RTLD_DEFAULT,name);
    if (!target || !hookFunction) {
        [installedHooks addObject:[NSString stringWithFormat:@"%s=unavailable",name]];
        return NO;
    }
    // Avoid replacing a one-instruction ARM64 branch veneer.
    if (!WAHookTargetSupported(target)) {
        [installedHooks addObject:[NSString stringWithFormat:@"%s=skipped (unsupported branch thunk)",name]];
        return NO;
    }
    hookFunction(target,replacement,original);
    BOOL success=*original!=NULL;
    [installedHooks addObject:[NSString stringWithFormat:@"%s=%@",name,success?@"installed":@"failed"]];
    return success;
}
// Capture each implementation independently. Searching by receiver class recurses
// when an override calls super, and mutating inherited Methods affects other classes.
static BOOL installStringGetter(Class cls, SEL selector, NSString *replacement) {
    Method method=class_getInstanceMethod(cls,selector);
    if (!method || method_getNumberOfArguments(method)!=2) {
        [installedHooks addObject:[NSString stringWithFormat:@"%@.%@=missing/incompatible",NSStringFromClass(cls),NSStringFromSelector(selector)]];
        return NO;
    }
    char type[64]; method_getReturnType(method,type,sizeof(type));
    if (type[0]!='@') { [installedHooks addObject:[NSStringFromSelector(selector) stringByAppendingString:@"=unsupported return type"]]; return NO; }
    IMP original=method_getImplementation(method);
    IMP hook=imp_implementationWithBlock(^id(id receiver) {
        id value=((id(*)(id,SEL))original)(receiver,selector);
        if (!enabled) return value;
        recordValueHit(NSStringFromSelector(selector),value,replacement);
        return replacement;
    });
    class_replaceMethod(cls,selector,hook,method_getTypeEncoding(method));
    [installedHooks addObject:[NSString stringWithFormat:@"%@.%@=installed",NSStringFromClass(cls),NSStringFromSelector(selector)]];
    return YES;
}
// Optional adapter: accept supported runtime metadata, never an app-version number.
// Core OS hooks remain active if this private class or either field changes.
static void installPayloadHooks(void) {
    if (!WAHookEnabled(hookSettings,@"HookPayloadVersion") && !WAHookEnabled(hookSettings,@"HookPayloadBuild")) {
        hookEnabled(@"HookPayloadVersion"); hookEnabled(@"HookPayloadBuild"); return;
    }
    Class cls=NSClassFromString(@"WAPBClientPayload_UserAgent");
    if (!cls) { [installedHooks addObject:@"payload user-agent=unavailable"]; return; }
    NSArray *fields=@[@"osVersion",@"osBuildNumber"];
    NSArray *setters=@[@"setOsVersion:",@"setOsBuildNumber:"];
    NSArray *values=@[version,build];
    for (NSUInteger i=0;i<fields.count;i++) {
        if (!hookEnabled(i==0?@"HookPayloadVersion":@"HookPayloadBuild")) continue;
        objc_property_t property=class_getProperty(cls,[fields[i] UTF8String]);
        const char *attributes=property ? property_getAttributes(property) : NULL;
        if (!attributes || !strstr(attributes,"T@\"NSString\"")) {
            [installedHooks addObject:[fields[i] stringByAppendingString:@" payload=unsupported type"]];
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
            [installedHooks addObject:[setters[i] stringByAppendingString:@" payload=unavailable or incompatible"]];
            continue;
        }
        SEL getter=NSSelectorFromString(fields[i]);
        Method getterMethod=class_getInstanceMethod(cls,getter);
        if (!getterMethod && [cls resolveInstanceMethod:getter]) getterMethod=class_getInstanceMethod(cls,getter);
        char getterType[64]={0};
        if (getterMethod) method_getReturnType(getterMethod,getterType,sizeof(getterType));
        // Validate the complete field before modifying either accessor.
        if (!getterMethod || method_getNumberOfArguments(getterMethod)!=2 || getterType[0]!='@') {
            [installedHooks addObject:[fields[i] stringByAppendingString:@" payload=skipped (incompatible getter)"]];
            continue;
        }
        IMP original=method_getImplementation(method);
        NSString *replacement=values[i];
        IMP hook=imp_implementationWithBlock(^(id receiver,id value) {
            if (enabled) {
                recordValueHit([@"PAYLOAD " stringByAppendingString:NSStringFromSelector(setter)],value,replacement);
                value=replacement;
            }
            ((void(*)(id,SEL,id))original)(receiver,setter,value);
        });
        class_replaceMethod(cls,setter,hook,method_getTypeEncoding(method));
        [installedHooks addObject:[setters[i] stringByAppendingString:@" payload=installed"]];
        installStringGetter(cls,getter,replacement);
    }
}
// Optional app-internal OS version reporting. Never load additional frameworks
// or change expiry, account checks, or application identity.
static NSString *reportedWASystemVersion(void) {
    NSString *value=originalWASystemVersion ? originalWASystemVersion() : nil;
    if (!enabled || !version) return value;
    recordValueHit(@"WASystemVersion",value,version);
    return version;
}
static void installTelemetryBuild(void) {
    if (!hookEnabled(@"HookDailyOSBuild")) return;
    Class cls=NSClassFromString(@"WamEventDaily");
    if (!cls) { [installedHooks addObject:@"WamEventDaily=unavailable"]; return; }
    SEL getter=NSSelectorFromString(@"os_build_number"),setter=NSSelectorFromString(@"setOs_build_number:");
    Method gm=class_getInstanceMethod(cls,getter),sm=class_getInstanceMethod(cls,setter);
    char gt[16]={0},st[16]={0},arg[16]={0};
    if (gm) method_getReturnType(gm,gt,sizeof(gt));
    if (sm) { method_getReturnType(sm,st,sizeof(st)); if (method_getNumberOfArguments(sm)==3) method_getArgumentType(sm,2,arg,sizeof(arg)); }
    if (!gm || !sm || method_getNumberOfArguments(gm)!=2 || method_getNumberOfArguments(sm)!=3 ||
        gt[0]!='@' || st[0]!='v' || arg[0]!='@') {
        [installedHooks addObject:@"WamEventDaily.os_build_number=unavailable or incompatible"]; return;
    }
    IMP original=method_getImplementation(sm);
    IMP hook=imp_implementationWithBlock(^(id receiver,id value) {
        if (enabled) { recordValueHit(@"WamEventDaily.setOs_build_number:",value,build); value=build; }
        ((void(*)(id,SEL,id))original)(receiver,setter,value);
    });
    class_replaceMethod(cls,setter,hook,method_getTypeEncoding(sm));
    [installedHooks addObject:@"WamEventDaily.setOs_build_number:=installed"];
    installStringGetter(cls,getter,build);
}
static void runDiagnostics(void) {
    if (!__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) return;
    // Passive snapshot only. Do not invoke any spoofed getter, parser, file read
    // or stack symbolication just to produce diagnostic output.
    writeLine([NSString stringWithFormat:@"STATE tweak=0.3.33 hooksReady=%@ status=%@",hooksReady?@"YES":@"NO",startupStatus]);
    writeLine([NSString stringWithFormat:@"SETTINGS startup path=%@ result=%@",startupSettingsPath ?: @"unavailable",startupSettingsError ?: @"readable"]);
    NSError *currentError=nil;
    NSDictionary *currentSettings=WAReadSettingsAtPath(WAProcessSettingsPath(),&currentError);
    writeLine([NSString stringWithFormat:@"SETTINGS current path=%@ result=%@ restartRequired=%@",WAProcessSettingsPath() ?: @"unavailable",currentSettings ? @"readable" : (currentError.localizedDescription ?: @"unreadable"),(currentSettings && ![currentSettings isEqualToDictionary:hookSettings])?@"YES":@"NO"]);
    for (NSString *key in WAHookKeys()) writeLine([NSString stringWithFormat:@"HOOK_CONFIG %@=%@",key,WAHookEnabled(hookSettings,key)?@"ON":@"OFF"]);
    if (!hooksReady) return;
    writeLine([NSString stringWithFormat:@"RUNTIME_GUARD %@ runtime=%@ (%@) reported=%@ (%@)",runtimeGuard?@"ON":@"OFF",realVersion,realBuild,version,build]);
    writeLine([NSString stringWithFormat:@"SYSCTLBYNAME slots=%lu failures=%lu versionCalls=%lu buildCalls=%lu",wa_rebind_count(),wa_rebind_failures(),__atomic_load_n(&byNameVersionHits,__ATOMIC_RELAXED),__atomic_load_n(&byNameBuildHits,__ATOMIC_RELAXED)]);
    writeLine([NSString stringWithFormat:@"SESSION pid=%d actual=%@ (%@) target=%@ (%@)",getpid(),realVersion,realBuild,version,build]);
    writeLine([NSString stringWithFormat:@"DEVICE model=%@ matching=%@",deviceModel ?: @"unavailable",deviceMatching?@"ON":@"OFF"]);
    writeLine([NSString stringWithFormat:@"APP_IDENTITY captured-before-hooks version=%@ build=%@",originalAppVersion,originalAppBuild]);
    NSDictionary *counts;
    @synchronized(seenHits) { counts=[hitCounts copy]; }
    if (!counts.count) writeLine(@"COUNTS no observed hook calls since logging was enabled");
    for (NSString *name in [[counts allKeys] sortedArrayUsingSelector:@selector(compare:)]) writeLine([NSString stringWithFormat:@"COUNT %@=%@",name,counts[name]]);
    [counts release];
    writeLine([@"INSTALL " stringByAppendingString:[installedHooks componentsJoinedByString:@"; "]]);
    writeLine(@"NOTE Passive logging only. No HIT means unobserved, not necessarily broken. No synthetic OS probes or stack collection.");
}
__attribute__((constructor)) static void initialize(void) {
    @autoreleasepool {
        NSString *bundleID=NSBundle.mainBundle.bundleIdentifier;
        BOOL business=[bundleID isEqual:@"net.whatsapp.WhatsAppSMB"];
        if (![bundleID isEqual:@"net.whatsapp.WhatsApp"] && !business) return;
        // Physical loader state is authoritative. Old Enabled preferences are ignored.
        // This guard also protects against a loader that cached the old filename.
        startupSettingsPath=[WAProcessSettingsPath() copy];
        NSError *readError=nil;
        NSDictionary *settings=WAReadSettingsAtPath(startupSettingsPath,&readError);
        startupSettingsError=settings ? nil : [[NSString stringWithFormat:@"%@ (domain=%@ code=%ld)",readError.localizedDescription ?: @"unreadable",readError.domain ?: @"unknown",(long)readError.code] copy];
        hookSettings=[settings copy];
        BOOL anyHook=NO;
        for (NSString *key in WAHookKeys()) if (WAHookEnabled(settings,key)) anyHook=YES;
        if (access("/var/jb/Library/MobileSubstrate/DynamicLibraries/WAOSVersion.dylib.disabled",F_OK)==0) return;
        if (business && !WASettingBool(settings,@"IncludeBusiness")) return;
        enabled=YES;
        installedHooks=[NSMutableArray new]; seenHits=[NSMutableSet new]; hitCounts=[NSMutableDictionary new];
        logQueue=dispatch_queue_create("uk.local.waosversion.log",DISPATCH_QUEUE_SERIAL);
        logPath=[[WAProcessDocumentsDirectory() stringByAppendingPathComponent:@"WAOSVersion/diagnostics.log"] copy];
        __atomic_store_n(&loggingEnabled,!business && WASettingBool(settings,@"LoggingEnabled"),__ATOMIC_RELAXED);
        if (!business) {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,preferencesChanged,CFSTR("uk.local.waosversion/preferencesChanged"),NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,preferencesChanged,CFSTR("uk.local.waosversion/diagnose"),NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,preferencesChanged,CFSTR("uk.local.waosversion/loggingOn"),NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),NULL,preferencesChanged,CFSTR("uk.local.waosversion/loggingOffRequest"),NULL,CFNotificationSuspensionBehaviorDeliverImmediately);
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
            if (__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) { runDiagnostics(); dispatch_sync(logQueue,^{}); }
        }];
        }
        writeLine(@"STARTUP tweak=0.3.33 injection=loaded OS hooks not installed yet");
        if (__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) dispatch_sync(logQueue,^{});
        // Safe all-OFF baseline: no version queries, private
        // class resolution, hooks or diagnostic probes after this point.
        if (!settings || !anyHook) {
            enabled=NO;
            startupStatus=settings ? @"ALL HOOKS OFF: no spoof setup or probes executed" : @"SETTINGS UNREADABLE: open WAOSVersion Settings to sync configuration, then relaunch WhatsApp (fail closed)";
            writeLine(startupStatus);
            for (NSString *key in WAHookKeys()) writeLine([NSString stringWithFormat:@"HOOK_CONFIG %@=OFF",key]);
            if (__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) dispatch_sync(logQueue,^{});
            return;
        }
        id profileValue=settings[@"WAOSVersionProfile"];
        NSDictionary *profile=[profileValue isKindOfClass:NSDictionary.class] ? profileValue : nil;
        char machineBuf[64]={0}; size_t machineLen=sizeof(machineBuf);
        if (sysctlbyname("hw.machine",machineBuf,&machineLen,NULL,0)==0 &&
            machineLen>0 && machineLen<=sizeof(machineBuf) && machineBuf[0]!='\0' &&
            memchr(machineBuf,0,machineLen)) {
            deviceModel=[[NSString alloc] initWithUTF8String:machineBuf];
        }
        deviceMatching=WADeviceMatchingEnabled(settings);
        if (deviceMatching) {
            profile=WADeviceFirmware(profile,deviceModel);
            if (!profile) {
                enabled=NO;
                startupStatus=@"DEVICE MATCH UNAVAILABLE: no verified configuration for this model; no hooks installed";
                writeLine([NSString stringWithFormat:@"DEVICE model=%@ matching=ON",deviceModel ?: @"unavailable"]);
                runDiagnostics();
                return;
            }
        }
        if (!deviceMatching) profile=WAManualFirmware(settings,profile);
        if (!validVersion(profile[@"ProductVersion"],&targetVersion) || !validBuild(profile[@"ProductBuildVersion"])) {
            enabled=NO;
            startupStatus=@"PROFILE UNREADABLE OR INVALID: no hooks installed";
            runDiagnostics();
            return;
        }
        version=[profile[@"ProductVersion"] copy]; build=[profile[@"ProductBuildVersion"] copy];
        descriptionString=[[NSString alloc] initWithFormat:@"Version %@ (Build %@)",version,build];
        originalAppVersion=[[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] copy];
        originalAppBuild=[[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] copy];
        actual=NSProcessInfo.processInfo.operatingSystemVersion;
        realVersion=[UIDevice.currentDevice.systemVersion copy];
        char buffer[128]={0}; size_t size=sizeof(buffer);
        if (!sysctlbyname("kern.osversion",buffer,&size,NULL,0) && memchr(buffer,0,sizeof(buffer))) realBuild=[[NSString alloc] initWithUTF8String:buffer];
        runtimeGuard=WAHookEnabled(settings,@"HookSysctlByName");
        if (runtimeGuard) {
            if (!realVersion.length || !realBuild.length || strlen(realVersion.UTF8String)>=sizeof(runtimeVersionC) || strlen(realBuild.UTF8String)>=sizeof(runtimeBuildC)) {
                enabled=NO; startupStatus=@"Runtime firmware unavailable; no hooks installed"; runDiagnostics(); return;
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
            recordHit(@"operatingSystemVersion"); return runtimeGuard?actual:targetVersion;
        }),method_getTypeEncoding(m));
        [installedHooks addObject:@"NSProcessInfo.operatingSystemVersion=installed"];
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
        // Core hooks use OS APIs; optional payload fields are checked at runtime.
        hooksReady=YES;
        startupStatus=@"selected hooks installed; inspect INSTALL for unsupported targets";
        runDiagnostics();
    }
}
