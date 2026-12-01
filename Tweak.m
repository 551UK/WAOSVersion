#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <sys/sysctl.h>
#include <syslog.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

#define VERSION "27.2.1"
#define BUILD "24B156"
static NSString *version, *build, *descriptionString, *realVersion, *realBuild;
static NSOperatingSystemVersion actual;
static void (*hookFunction)(void *, void *, void **);
static int (*originalByName)(const char *, void *, size_t *, void *, size_t);
static int (*originalSysctl)(int *, unsigned, void *, size_t *, void *, size_t);
static id (*originalWA)(void);
static CFPropertyListRef (*originalParse)(CFAllocatorRef, CFDataRef, CFOptionFlags, CFPropertyListFormat *, CFErrorRef *);
static int productMIB[16], buildMIB[16];
static size_t productLen, buildLen;
static void logOnce(const char *name, int *flag) {
    if (!__atomic_exchange_n(flag, 1, __ATOMIC_RELAXED)) syslog(LOG_NOTICE, "WAOSVersion: %s", name);
}
#define LOG(name) do { static int seen; logOnce(name, &seen); } while(0)
static NSString *deviceVersion(id self, SEL cmd) { LOG("UIDevice.systemVersion"); return version; }
static NSString *processString(id self, SEL cmd) { LOG("NSProcessInfo.operatingSystemVersionString"); return descriptionString; }
static NSOperatingSystemVersion processVersion(id self, SEL cmd) { LOG("NSProcessInfo.operatingSystemVersion"); return (NSOperatingSystemVersion){27,2,1}; }
static BOOL atLeast(id self, SEL cmd, NSOperatingSystemVersion q) {
    // Keep availability checks real, so unsupported APIs aren't intentionally enabled.
    if (actual.majorVersion != q.majorVersion) return actual.majorVersion > q.majorVersion;
    if (actual.minorVersion != q.minorVersion) return actual.minorVersion > q.minorVersion;
    return actual.patchVersion >= q.patchVersion;
}
static id waVersion(void) { LOG("WASystemVersion"); return version; }
static const char *valueFor(const char *name) {
    if (!name) return NULL;
    if (!strcmp(name, "kern.osversion")) return BUILD;
    if (!strcmp(name, "kern.osproductversion")) return VERSION;
    return NULL;
}
static int respond(const char *value, void *out, size_t *size) {
    size_t n = strlen(value)+1;
    if (!size) { errno=EFAULT; return -1; }
    if (!out) { *size=n; return 0; }
    size_t available=*size; *size=n;
    if (available<n) { memcpy(out,value,available); errno=ENOMEM; return -1; }
    memcpy(out,value,n); return 0;
}
static int byName(const char *name, void *out, size_t *size, void *in, size_t inSize) {
    const char *v=valueFor(name);
    if (v && !in) { LOG("sysctlbyname version query"); return respond(v,out,size); }
    return originalByName(name,out,size,in,inSize);
}
static int byMIB(int *name,unsigned len,void *out,size_t *size,void *in,size_t inSize) {
    if (!in && name) {
        const char *v=NULL;
        if (productLen && len==productLen && !memcmp(name,productMIB,len*sizeof(int))) v=VERSION;
        if (buildLen && len==buildLen && !memcmp(name,buildMIB,len*sizeof(int))) v=BUILD;
        if (v) { LOG("sysctl version MIB query"); return respond(v,out,size); }
    }
    return originalSysctl(name,len,out,size,in,inSize);
}
static void replace(Class c, SEL sel, IMP imp) {
    if (!c) return;
    Method m=class_getInstanceMethod(c,sel);
    if (m) method_setImplementation(m,imp);
}
struct Getter { Class c; IMP original; };
static struct Getter getters[256]; static unsigned count;
static id privateGetter(id self, SEL cmd) {
    for (Class c=object_getClass(self); c; c=class_getSuperclass(c)) {
        for (unsigned i=0;i<count;i++) if (getters[i].c==c) {
            id result=((id(*)(id,SEL))getters[i].original)(self,cmd);
            if ([result isKindOfClass:[NSString class]] && ([result isEqualToString:realVersion] || [result isEqualToString:version])) {
                LOG("currentDeviceSystemVersion"); return version;
            }
            return result;
        }
    }
    return nil;
}
static void installPrivateGetters(void) {
    unsigned n=0; Class *classes=objc_copyClassList(&n);
    SEL sel=sel_registerName("currentDeviceSystemVersion");
    for (unsigned i=0;i<n && count<256;i++) {
        const char *image=class_getImageName(classes[i]);
        if (!image || !strstr(image,"/WhatsApp.app/")) continue;
        Class candidates[]={classes[i],object_getClass(classes[i])};
        for (unsigned j=0;j<2 && count<256;j++) {
            Class c=candidates[j]; unsigned nm=0; Method *methods=class_copyMethodList(c,&nm);
            for (unsigned k=0;k<nm && count<256;k++) {
                Method m=methods[k];
                if (method_getName(m)!=sel || method_getNumberOfArguments(m)!=2) continue;
                char ret[32]; method_getReturnType(m,ret,sizeof ret);
                if (ret[0]!='@') continue;
                getters[count++]=(struct Getter){c,method_getImplementation(m)};
                method_setImplementation(m,(IMP)privateGetter);
            }
            free(methods);
        }
    }
    free(classes);
}
// Only recognize actual system-version metadata, not arbitrary application plists.
static CFPropertyListRef parse(CFAllocatorRef allocator, CFDataRef data, CFOptionFlags options, CFPropertyListFormat *format, CFErrorRef *error) {
    CFPropertyListRef result=originalParse(allocator,data,options,format,error);
    if (!result || CFGetTypeID(result)!=CFDictionaryGetTypeID() || !realVersion || !realBuild) return result;
    NSDictionary *d=(NSDictionary *)result;
    if (![d[@"ProductName"] isEqual:@"iPhone OS"] || ![d[@"ProductVersion"] isEqual:realVersion] || ![d[@"ProductBuildVersion"] isEqual:realBuild]) return result;
    NSMutableDictionary *copy=[d mutableCopy];
    copy[@"ProductVersion"]=version; copy[@"ProductBuildVersion"]=build;
    if (d[@"ProductUserVisibleVersion"]) copy[@"ProductUserVisibleVersion"]=version;
    CFRelease(result);
    LOG("SystemVersion property list");
    if (options==kCFPropertyListImmutable) {
        NSDictionary *immutable=[copy copy]; [copy release]; return (CFPropertyListRef)immutable;
    }
    return (CFPropertyListRef)copy;
}
static void installFunction(const char *name, void *replacement, void **original) {
    void *target=dlsym(RTLD_DEFAULT,name);
    if (target && hookFunction) hookFunction(target,replacement,original);
}
__attribute__((constructor)) static void initialize(void) {
    @autoreleasepool {
        if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:@"net.whatsapp.WhatsApp"]) return;
        version=[@VERSION retain]; build=[@BUILD retain];
        descriptionString=[[NSString alloc] initWithFormat:@"Version %@ (Build %@)",version,build];
        actual=[[NSProcessInfo processInfo] operatingSystemVersion];
        realVersion=[[[UIDevice currentDevice] systemVersion] copy];
        char buf[128]; size_t n=sizeof buf;
        if (!sysctlbyname("kern.osversion",buf,&n,NULL,0)) realBuild=[[NSString alloc] initWithUTF8String:buf];
        productLen=16; buildLen=16;
        if (sysctlnametomib("kern.osproductversion",productMIB,&productLen)) productLen=0;
        if (sysctlnametomib("kern.osversion",buildMIB,&buildLen)) buildLen=0;
        if (actual.majorVersion>0) {
            replace([NSProcessInfo class],@selector(isOperatingSystemAtLeastVersion:),(IMP)atLeast);
            replace([NSProcessInfo class],@selector(operatingSystemVersion),(IMP)processVersion);
            replace([NSProcessInfo class],@selector(operatingSystemVersionString),(IMP)processString);
        }
        replace([UIDevice class],@selector(systemVersion),(IMP)deviceVersion);
        installPrivateGetters();
        hookFunction=dlsym(RTLD_DEFAULT,"MSHookFunction");
        if (hookFunction) {
            installFunction("WASystemVersion",(void *)waVersion,(void **)&originalWA);
            installFunction("sysctlbyname",(void *)byName,(void **)&originalByName);
            installFunction("sysctl",(void *)byMIB,(void **)&originalSysctl);
            installFunction("CFPropertyListCreateWithData",(void *)parse,(void **)&originalParse);
        }
        syslog(LOG_NOTICE,"WAOSVersion initialized; %u private getter candidates, function hooks %s",count,hookFunction?"available":"unavailable");
    }
}
