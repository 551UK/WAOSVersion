from pathlib import Path
root=Path(__file__).resolve().parents[1]
source=(root/'Tweak.m').read_text()
for name in ('byMIB','prepareSystemVersionSnapshot','installTelemetryBuild','installFileReaders','installFoundationParser','CFPropertyListCreateWithData','openFile','openStream','rewriteFileResult','METATerminationReporterTerminationReportMetricData','fopen$DARWIN_EXTSN','operatingSystemVersionString','iphone_jailbroken','DCAppAttestService','WAAttestationManager'):
    assert name not in source,name
print('Retired hooks and integrity overrides absent')

import sys,subprocess,tempfile
if sys.platform=='darwin':
    fixture=r'''
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <sys/sysctl.h>
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#import <CoreFoundation/CoreFoundation.h>
static unsigned seen;
static void optionalSeen(unsigned bit) { seen|=bit; }
static unsigned fallbackCalls;
static CFReadStreamRef fallbackStream(CFAllocatorRef alloc,CFURLRef url) { fallbackCalls++; return NULL; }
static FILE *pass(const char *path,const char *mode) { return stderr; }
#include <string.h>
static BOOL enabled=YES;
static NSString *version=@"18.7.2", *build=@"22H123";
@interface Reader:NSObject
+ (NSDictionary *)read:(id)location;
@end
@implementation Reader
+ (NSDictionary *)read:(id)location {
    return @{@"ProductVersion":@"16.3",@"ProductBuildVersion":@"20D47",@"other":@42};
}
@end
static int fallback(int *p,unsigned n,void *out,size_t *size,void *in,size_t len) { return 17; }
'''
    fixture+=source[source.index('static int respond('):source.index('// No Objective-C, allocation')]
    fixture+=source[source.index('// Match only resolved'):source.index('static void installVersionQueries')]
    fixture+=source[source.index('static id versionDictionary('):source.index('static void installVersionReaders')]
    fixture+=r'''
int main(void) { @autoreleasepool {
    NSString *path=@"/System/Library/CoreServices/SystemVersion.plist";
    installVersionDictionary(Reader.class,@selector(read:));
    NSDictionary *value=[Reader read:path];
    assert([value[@"ProductVersion"] isEqual:version] && [value[@"other"] isEqual:@42]);
    assert([ [Reader read:[NSURL fileURLWithPath:path]][@"ProductBuildVersion"] isEqual:build]);
    assert([[Reader read:@"/tmp/SystemVersion.plist"][@"ProductVersion"] isEqual:@"16.3"]);
    assert([[Reader read:[NSURL URLWithString:@"https://example.org/System/Library/CoreServices/SystemVersion.plist"]][@"ProductVersion"] isEqual:@"16.3"]);
    assert(!versionDictionary(nil,path));
    originalVersionRead=pass;
    originalVersionStream=fallbackStream;
    systemVersionURL=CFURLCreateWithFileSystemPath(NULL,(CFStringRef)path,kCFURLPOSIXPathStyle,false);
    assert(!scopedVersionStream(NULL,(CFURLRef)[NSURL fileURLWithPath:@"/tmp/SystemVersion.plist"]));
    assert(fallbackCalls==1);
    for (NSNumber *format in @[@(NSPropertyListXMLFormat_v1_0),@(NSPropertyListBinaryFormat_v1_0)]) {
        NSData *raw=[NSPropertyListSerialization dataWithPropertyList:@{@"ProductVersion":@"16.3",@"ProductBuildVersion":@"20D47",@"other":@42} format:format.integerValue options:0 error:NULL];
        NSData *data=versionFileData(raw);
        assert(data.length);
        plistBytes=data.bytes; plistSize=data.length;
        FILE *a=versionRead(path.UTF8String,"rb");
        FILE *b=versionRead(path.UTF8String,"r");
        assert(a && b && a!=b && a!=stderr && b!=stderr);
        assert(fgetc(a)==fgetc(b));
        assert(!fseek(a,0,SEEK_END) && ftell(a)==(long)plistSize);
        assert(ftell(b)==1);
        rewind(a);
        NSMutableData *result=[NSMutableData dataWithLength:plistSize];
        assert(fread(result.mutableBytes,1,plistSize,a)==plistSize && fgetc(a)==EOF);
        NSPropertyListFormat readFormat;
        NSDictionary *decoded=[NSPropertyListSerialization propertyListWithData:result options:0 format:&readFormat error:NULL];
        assert(readFormat==format.integerValue && [decoded isEqual:value]);
        fclose(a); fclose(b);
        for (unsigned i=0;i<100;i++) {
            CFReadStreamRef stream=scopedVersionStream(NULL,(CFURLRef)[NSURL fileURLWithPath:path]);
            assert(stream && CFReadStreamOpen(stream));
            NSMutableData *copy=[NSMutableData data];
            UInt8 buf[31]; CFIndex n;
            while ((n=CFReadStreamRead(stream,buf,sizeof(buf)))>0) [copy appendBytes:buf length:n];
            assert(n==0 && [copy isEqual:data]);
            CFReadStreamClose(stream); CFRelease(stream);
        }
        assert(seen==((1u<<18)|(1u<<19)));
        assert(fallbackCalls==1);
        assert(versionRead(path.UTF8String,"r+")==stderr);
        assert(versionRead(path.UTF8String,"w")==stderr);
        assert(versionRead("/tmp/SystemVersion.plist","r")==stderr);
    }
    CFRelease(systemVersionURL);
    assert(!versionFileData([NSData data]));
    enabled=NO;
    assert([[Reader read:path][@"ProductVersion"] isEqual:@"16.3"]);
    systemQuery=fallback;
    queries[0]=(VersionQuery){{1,2},2,"18.7.2"};
    int pathIDs[]={1,2};
    size_t n=0;
    assert(queryVersion(pathIDs,2,NULL,&n,NULL,0)==0 && n==7);
    char out[32]={0};
    assert(queryVersion(pathIDs,2,out,&n,NULL,0)==0 && !strcmp(out,"18.7.2"));
    assert(queryVersion(pathIDs,2,out,&n,out,1)==17);
    assert(queryVersion(pathIDs,1,out,&n,NULL,0)==17);
    pathIDs[1]=4;
    assert(queryVersion(pathIDs,2,out,&n,NULL,0)==17);
} return 0; }
'''
    with tempfile.TemporaryDirectory() as tmp:
        p=Path(tmp)/'local.m'
        p.write_text(fixture)
        subprocess.run(['clang','-fblocks','-framework','Foundation','-framework','CoreFoundation',str(p),'-o',tmp+'/local'],check=True)
        subprocess.run([tmp+'/local'],check=True)
