from pathlib import Path
root=Path(__file__).resolve().parents[1]
source=(root/'Tweak.m').read_text()
for name in ('byMIB','prepareSystemVersionSnapshot','installTelemetryBuild','installFileReaders','installFoundationParser','CFPropertyListCreateWithData','openFile','openStream','rewriteFileResult','WamEventDaily','operatingSystemVersionString','iphone_jailbroken','DCAppAttestService','WAAttestationManager'):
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
    fixture+=source[source.index('static id versionDictionary('):source.index('static BOOL useLegacyCamera')]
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
        subprocess.run(['clang','-fblocks','-framework','Foundation',str(p),'-o',tmp+'/local'],check=True)
        subprocess.run([tmp+'/local'],check=True)
