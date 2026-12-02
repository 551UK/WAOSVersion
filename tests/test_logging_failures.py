"""Compile the production writer and inject file-operation failures (macOS CI)."""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'Tweak.m').read_text()
writer=s[s.index('static BOOL appendLogLine('):s.index('static void writeLine(')]
writer=writer.replace('NSFileManager','TestFileManager').replace('NSFileHandle','TestFileHandle')
pre=r'''
#import <Foundation/Foundation.h>
#include <assert.h>
static int failure,closed;
static void failAt(int n) { if(failure==n) [NSException raise:@"InjectedIOFailure" format:@"test"]; }
@interface TestFileHandle : NSObject
+ (id)fileHandleForWritingAtPath:(NSString *)p;
- (void)seekToEndOfFile;
- (void)writeData:(NSData *)data;
- (void)closeFile;
@end
@implementation TestFileHandle
+ (id)fileHandleForWritingAtPath:(NSString *)p { failAt(4); return failure==8?nil:[self new]; }
- (void)seekToEndOfFile { failAt(5); }
- (void)writeData:(NSData *)data { failAt(6); }
- (void)closeFile { closed++; failAt(7); }
@end
@interface TestFileManager : NSObject
+ (id)defaultManager;
- (BOOL)createDirectoryAtPath:(NSString *)p withIntermediateDirectories:(BOOL)i attributes:(NSDictionary *)a error:(NSError **)e;
- (NSDictionary *)attributesOfItemAtPath:(NSString *)p error:(NSError **)e;
- (BOOL)fileExistsAtPath:(NSString *)p;
- (BOOL)createFileAtPath:(NSString *)p contents:(NSData *)d attributes:(NSDictionary *)a;
- (BOOL)removeItemAtPath:(NSString *)p error:(NSError **)e;
- (BOOL)moveItemAtPath:(NSString *)p toPath:(NSString *)q error:(NSError **)e;
@end
@implementation TestFileManager
+ (id)defaultManager { return [self new]; }
- (BOOL)createDirectoryAtPath:(NSString *)p withIntermediateDirectories:(BOOL)i attributes:(NSDictionary *)a error:(NSError **)e { failAt(1); return failure!=9; }
- (NSDictionary *)attributesOfItemAtPath:(NSString *)p error:(NSError **)e { failAt(2); return @{NSFileSize:@(failure>=11?600000:0)}; }
- (BOOL)fileExistsAtPath:(NSString *)p { return failure>=11; }
- (BOOL)createFileAtPath:(NSString *)p contents:(NSData *)d attributes:(NSDictionary *)a { failAt(3); return failure!=10; }
- (BOOL)removeItemAtPath:(NSString *)p error:(NSError **)e { return failure!=11; }
- (BOOL)moveItemAtPath:(NSString *)p toPath:(NSString *)q error:(NSError **)e { return failure!=12; }
@end
'''
main=r'''
int main(void) { @autoreleasepool {
    for(failure=0;failure<=13;failure++) {
        closed=0;
        BOOL ok=appendLogLine(@"/fake/diagnostics.log",@"line");
        assert(ok==(failure==0 || failure==13));
        assert(closed==((failure==0 || failure==5 || failure==6 || failure==7 || failure==13)?1:0));
    }
    puts("Production logger: success, rotation, exceptions and IO failures: PASS");
} return 0; }
'''
with tempfile.TemporaryDirectory() as d:
    src=Path(d)/'logging.m';exe=Path(d)/'logging'
    src.write_text(pre+writer+main)
    subprocess.run(['clang','-fobjc-arc','-framework','Foundation',str(src),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
