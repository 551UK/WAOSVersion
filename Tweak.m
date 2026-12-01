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
#include <fcntl.h>
#include <stdio.h>
#include <stdarg.h>
#include <sys/stat.h>
#include <limits.h>
#include <stdint.h>
#import "HookSafety.h"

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
static int (*originalNamedSysctl)(const char *,void *,size_t *,void *,size_t);
static char namedVersion[64],namedBuild[64];
static NSString *(*originalWASystemVersion)(void);
static CFPropertyListRef (*originalParse)(CFAllocatorRef, CFDataRef, CFOptionFlags, CFPropertyListFormat *, CFErrorRef *);
static int productMIB[CTL_MAXNAME], buildMIB[CTL_MAXNAME];
static size_t productLen, buildLen;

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
static __thread BOOL diagnosticProbe;
static void diagnosticStatus(CFStringRef status) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),status,NULL,NULL,YES);
}
static void writeLine(NSString *line) {
    if (!__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) return;
    dispatch_async(logQueue, ^{
        @autoreleasepool {
            if (!__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) return;
            NSFileManager *fm=NSFileManager.defaultManager;
            [fm createDirectoryAtPath:logPath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            if ([fm attributesOfItemAtPath:logPath error:nil].fileSize>512*1024) {
                NSString *previous=[logPath stringByAppendingString:@".previous"];
                [fm removeItemAtPath:previous error:nil];
                [fm moveItemAtPath:logPath toPath:previous error:nil];
            }
            if (![fm fileExistsAtPath:logPath]) [fm createFileAtPath:logPath contents:nil attributes:nil];
            NSFileHandle *handle=[NSFileHandle fileHandleForWritingAtPath:logPath];
            if (!handle) { diagnosticStatus(CFSTR("uk.local.waosversion/logFailed")); return; }
            @try {
                [handle seekToEndOfFile];
                NSString *entry=[NSString stringWithFormat:@"%@ %@\n",[NSDate date],line];
                [handle writeData:[entry dataUsingEncoding:NSUTF8StringEncoding]];
                diagnosticStatus(CFSTR("uk.local.waosversion/logWritten"));
            } @catch (NSException *exception) { (void)exception; diagnosticStatus(CFSTR("uk.local.waosversion/logFailed")); }
            @finally { [handle closeFile]; }
        }
    });
}
static BOOL recordHit(NSString *name) {
    if (diagnosticProbe || !__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) return NO;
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
        if (requested && !isOn) diagnosticStatus(CFSTR("uk.local.waosversion/loggingOff"));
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
// Named-query callback deliberately uses only C operations, no logging or Objective-C.
static int respondNamed(const char *value,void *out,size_t *size) {
    if (!size) { errno=EINVAL; return -1; }
    size_t required=strlen(value)+1;
    if (!out) { *size=required; return 0; }
    if (*size<required) { *size=required; errno=ENOMEM; return -1; }
    memcpy(out,value,required);
    *size=required;
    return 0;
}
static int namedSysctl(const char *name,void *out,size_t *size,void *in,size_t inSize) {
    if (enabled && name && !in && !inSize) {
        if (namedBuild[0] && !strcmp(name,"kern.osversion")) return respondNamed(namedBuild,out,size);
        if (namedVersion[0] && !strcmp(name,"kern.osproductversion")) return respondNamed(namedVersion,out,size);
    }
    if (originalNamedSysctl) return originalNamedSysctl(name,out,size,in,inSize);
    errno=ENOSYS;
    return -1;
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
static int byMIB(int *name,unsigned len,void *out,size_t *size,void *in,size_t inSize) {
    if (enabled && !in && !inSize && name) {
        const char *value=NULL;
        if (productLen && len==productLen && !memcmp(name,productMIB,len*sizeof(int))) value=version.UTF8String;
        if (buildLen && len==buildLen && !memcmp(name,buildMIB,len*sizeof(int))) value=build.UTF8String;
        if (value) { recordHit(@"sysctl MIB"); return respond(value,out,size); }
    }
    return originalSysctl(name,len,out,size,in,inSize);
}
static NSDictionary *replaceSystemDictionary(NSDictionary *d) {
    if (!enabled || ![d isKindOfClass:NSDictionary.class] || !realBuild) return d;
    if (![d[@"ProductName"] isEqual:@"iPhone OS"] || ![d[@"ProductVersion"] isEqual:realVersion] || ![d[@"ProductBuildVersion"] isEqual:realBuild]) return d;
    NSMutableDictionary *copy=[[d mutableCopy] autorelease];
    copy[@"ProductVersion"]=version;
    copy[@"ProductBuildVersion"]=build;
    if (copy[@"ProductUserVisibleVersion"]) copy[@"ProductUserVisibleVersion"]=version;
    recordHit(@"SystemVersion plist");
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
        if (![result isKindOfClass:NSDictionary.class]) return result;
        NSDictionary *replacement=replaceSystemDictionary(result);
        if (replacement==result) return result;
        CFPropertyListRef copy=CFPropertyListCreateDeepCopy(kCFAllocatorDefault,(CFPropertyListRef)replacement,options);
        return copy ? [(id)copy autorelease] : result;
    });
    class_replaceMethod(cls,sel,hook,method_getTypeEncoding(method));
    [installedHooks addObject:@"NSPropertyListSerialization.data=installed"];
}
static BOOL isSystemVersionPath(id path) {
    if ([path isKindOfClass:NSURL.class]) {
        if (![(NSURL *)path isFileURL]) return NO;
        path=[(NSURL *)path path];
    }
    return [path isKindOfClass:NSString.class] && [[path stringByStandardizingPath] isEqual:@"/System/Library/CoreServices/SystemVersion.plist"];
}
static id rewriteFileResult(id result, id path) {
    if (!enabled || !isSystemVersionPath(path)) return result;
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
    recordHit(@"SystemVersion file data");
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
            [installedHooks addObject:[name stringByAppendingString:@"=installed"]];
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
        [installedHooks addObject:[name stringByAppendingString:@"=installed"]];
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
                [installedHooks addObject:@"NSDictionary.initWithContentsOfFile:=installed"];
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
                [installedHooks addObject:@"NSDictionary.dictionaryWithContentsOfURL:error:=installed"];
            }
        }
    }
}
static NSString *systemVersionSnapshot;
static int (*originalOpen)(const char *,int,...);
static int (*originalOpenNoCancel)(const char *,int,...);
static int (*originalOpenAt)(int,const char *,int,...);
static FILE *(*originalFopen)(const char *,const char *);
static CFReadStreamRef (*originalFileStream)(CFAllocatorRef,CFURLRef);
static const char *redirectReadPath(const char *path, int flags, int directory) {
    if (!enabled || !systemVersionSnapshot || !path || (flags&O_ACCMODE)!=O_RDONLY || (flags&(O_CREAT|O_TRUNC|O_EVTONLY))) return path;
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
    recordHit(@"SystemVersion raw file read");
    return systemVersionSnapshot.fileSystemRepresentation;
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
static CFReadStreamRef fileStream(CFAllocatorRef allocator,CFURLRef url) {
    if (!enabled || !systemVersionSnapshot || !url || !isSystemVersionPath((NSURL *)url)) return originalFileStream(allocator,url);
    CFURLRef replacement=CFURLCreateWithFileSystemPath(kCFAllocatorDefault,(CFStringRef)systemVersionSnapshot,kCFURLPOSIXPathStyle,false);
    if (!replacement) return originalFileStream(allocator,url);
    CFReadStreamRef stream=originalFileStream(allocator,replacement);
    CFRelease(replacement);
    recordHit(@"CFReadStream SystemVersion file");
    return stream;
}
static void prepareSystemVersionSnapshot(void) {
    // Called before any file/parser hooks: preserve the real file format and keys.
    NSData *data=[NSData dataWithContentsOfFile:@"/System/Library/CoreServices/SystemVersion.plist"];
    NSPropertyListFormat format=NSPropertyListXMLFormat_v1_0;
    id original=data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:&format error:nil] : nil;
    NSDictionary *replacement=replaceSystemDictionary(original);
    if (!replacement || replacement==original) { [installedHooks addObject:@"SystemVersion snapshot=unavailable"]; return; }
    NSData *output=[NSPropertyListSerialization dataWithPropertyList:replacement format:format options:0 error:nil];
    NSString *directory=[[NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@"WAOSVersion"];
    NSString *path=[directory stringByAppendingPathComponent:@"SystemVersion.plist"];
    if (output && [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil] && [output writeToFile:path options:NSDataWritingAtomic error:nil]) {
        chmod(path.fileSystemRepresentation,0600);
        systemVersionSnapshot=[path copy];
        [installedHooks addObject:@"SystemVersion snapshot=prepared"];
    } else [installedHooks addObject:@"SystemVersion snapshot=write failed"];
}
static BOOL installFunction(const char *name, void *replacement, void **original) {
    NSDictionary *keys=@{@"sysctlbyname":@"HookNamedSysctl",@"WASystemVersion":@"HookWAInternalVersion",@"sysctl":@"HookSysctl",@"CFPropertyListCreateWithData":@"HookCFParser",@"open":@"HookOpen",@"open$NOCANCEL":@"HookOpenNoCancel",@"openat":@"HookOpenAt",@"fopen":@"HookFopen",@"CFReadStreamCreateWithFile":@"HookCFStream"};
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
static BOOL installStringGetter(Class cls, SEL selector, NSString *replacement, BOOL requireRealMatch) {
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
        if (!enabled || (requireRealMatch && ![value isEqual:realVersion])) return value;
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
        installStringGetter(cls,getter,replacement,NO);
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
    installStringGetter(cls,getter,build,NO);
}
static void runDiagnostics(void) {
    if (!__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) return;
    // Passive snapshot only. Do not invoke any spoofed getter, parser, file read
    // or stack symbolication just to produce diagnostic output.
    writeLine([NSString stringWithFormat:@"STATE tweak=0.3.22 hooksReady=%@ status=%@",hooksReady?@"YES":@"NO",startupStatus]);
    writeLine([NSString stringWithFormat:@"SETTINGS startup path=%@ result=%@",startupSettingsPath ?: @"unavailable",startupSettingsError ?: @"readable"]);
    NSError *currentError=nil;
    NSDictionary *currentSettings=WAReadSettingsAtPath(WAProcessSettingsPath(),&currentError);
    writeLine([NSString stringWithFormat:@"SETTINGS current path=%@ result=%@ restartRequired=%@",WAProcessSettingsPath() ?: @"unavailable",currentSettings ? @"readable" : (currentError.localizedDescription ?: @"unreadable"),(currentSettings && ![currentSettings isEqualToDictionary:hookSettings])?@"YES":@"NO"]);
    for (NSString *key in WAHookKeys()) writeLine([NSString stringWithFormat:@"HOOK_CONFIG %@=%@",key,WAHookEnabled(hookSettings,key)?@"ON":@"OFF"]);
    if (!hooksReady) return;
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
        writeLine(@"STARTUP tweak=0.3.22 injection=loaded OS hooks not installed yet");
        if (__atomic_load_n(&loggingEnabled,__ATOMIC_RELAXED)) dispatch_sync(logQueue,^{});
        // Safe all-OFF baseline: no version queries, snapshot creation, private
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
        snprintf(namedVersion,sizeof(namedVersion),"%s",version.UTF8String);
        snprintf(namedBuild,sizeof(namedBuild),"%s",build.UTF8String);
        descriptionString=[[NSString alloc] initWithFormat:@"Version %@ (Build %@)",version,build];
        originalAppVersion=[[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] copy];
        originalAppBuild=[[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] copy];
        actual=NSProcessInfo.processInfo.operatingSystemVersion;
        realVersion=[UIDevice.currentDevice.systemVersion copy];
        char buffer[128]={0}; size_t size=sizeof(buffer);
        if (!sysctlbyname("kern.osversion",buffer,&size,NULL,0) && memchr(buffer,0,sizeof(buffer))) realBuild=[[NSString alloc] initWithUTF8String:buffer];
        productLen=CTL_MAXNAME; buildLen=CTL_MAXNAME;
        if (sysctlnametomib("kern.osproductversion",productMIB,&productLen)) productLen=0;
        if (sysctlnametomib("kern.osversion",buildMIB,&buildLen)) buildLen=0;
        diagnosticProbe=YES;
        prepareSystemVersionSnapshot();
        diagnosticProbe=NO;
        if (hookEnabled(@"HookDeviceVersion")) installStringGetter(UIDevice.class,@selector(systemVersion),version,NO);
        if (hookEnabled(@"HookProcessVersionString")) installStringGetter(NSProcessInfo.class,@selector(operatingSystemVersionString),descriptionString,NO);
        if (hookEnabled(@"HookProcessVersion")) {
        Method m=class_getInstanceMethod(NSProcessInfo.class,@selector(operatingSystemVersion));
        IMP original=method_getImplementation(m);
        class_replaceMethod(NSProcessInfo.class,@selector(operatingSystemVersion),imp_implementationWithBlock(^NSOperatingSystemVersion(id receiver) {
            if (!enabled) return ((NSOperatingSystemVersion(*)(id,SEL))original)(receiver,@selector(operatingSystemVersion));
            recordHit(@"operatingSystemVersion"); return targetVersion;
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
        [installedHooks addObject:@"private getter discovery=removed (unsafe global class realization)"];
        installPayloadHooks();
        installFoundationParser();
        hookFunction=dlsym(RTLD_DEFAULT,"MSHookFunction");
        installFunction("WASystemVersion",(void *)reportedWASystemVersion,(void **)&originalWASystemVersion);
        installTelemetryBuild();
        installFunction("sysctlbyname",(void *)namedSysctl,(void **)&originalNamedSysctl);
        installFunction("sysctl",(void *)byMIB,(void **)&originalSysctl);
        installFunction("CFPropertyListCreateWithData",(void *)parse,(void **)&originalParse);
        if (systemVersionSnapshot) {
            installFunction("open",(void *)openFile,(void **)&originalOpen);
            installFunction("open$NOCANCEL",(void *)openFileNoCancel,(void **)&originalOpenNoCancel);
            installFunction("openat",(void *)openFileAt,(void **)&originalOpenAt);
            installFunction("fopen",(void *)openStream,(void **)&originalFopen);
            installFunction("CFReadStreamCreateWithFile",(void *)fileStream,(void **)&originalFileStream);
        }
        installFileReaders();
        installAdditionalDictionaryReaders();
        // Core hooks use OS APIs; optional payload fields are checked at runtime.
        hooksReady=YES;
        startupStatus=@"selected hooks installed; inspect INSTALL for unsupported targets";
        runDiagnostics();
    }
}
