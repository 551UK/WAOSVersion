"""Execute production file routing and (on macOS) dictionary runtime policy."""
from pathlib import Path
import subprocess, tempfile, sys
r=Path(__file__).resolve().parents[1]
s=(r/'Tweak.m').read_text()
redirect=s[s.index('static const char *redirectReadPath('):s.index('static int openFile(')]
assert 'fileSystemRepresentation' not in redirect
program=r'''
#include <assert.h>
#include <string.h>
#include <stdio.h>
#include <fcntl.h>
#include <limits.h>
typedef int BOOL;
#ifndef O_EVTONLY
#define O_EVTONLY 0x8000
#endif
#ifndef F_GETPATH
#define F_GETPATH 50
#endif
static int enabled=1,lookups;
static char systemVersionSnapshot[PATH_MAX]="/cache/Firmware.plist";
static char *fakecwd(char *p,size_t n) { lookups++; snprintf(p,n,"/System/Library/CoreServices"); return p; }
static int fakefcntl(int fd,int cmd,char *p) { lookups++; if(fd!=42)return -1; strcpy(p,"/System/Library/CoreServices"); return 0; }
#define getcwd fakecwd
#define fcntl fakefcntl
'''+redirect+r'''
int main(void) {
 const char *target="/System/Library/CoreServices/SystemVersion.plist";
 const char *other="chat.db";
 assert(redirectReadPath(other,O_RDONLY,AT_FDCWD)==other && lookups==0);
 assert(!strcmp(redirectReadPath(target,O_RDONLY,AT_FDCWD),systemVersionSnapshot));
 assert(redirectReadPath(target,O_WRONLY,AT_FDCWD)==target);
 assert(redirectReadPath(target,O_RDONLY|O_CREAT,AT_FDCWD)==target);
 assert(redirectReadPath(target,O_RDONLY|O_TRUNC,AT_FDCWD)==target);
 assert(redirectReadPath(target,O_EVTONLY,AT_FDCWD)==target);
 const char *relative="SystemVersion.plist";
 assert(!strcmp(redirectReadPath(relative,O_RDONLY,AT_FDCWD),systemVersionSnapshot));
 assert(!strcmp(redirectReadPath(relative,O_RDONLY,42),systemVersionSnapshot));
 assert(redirectReadPath(relative,O_RDONLY,43)==relative);
 const char *wrong="/Documents/SystemVersion.plist";
 assert(redirectReadPath(wrong,O_RDONLY,AT_FDCWD)==wrong);
 assert(redirectReadPath(NULL,O_RDONLY,AT_FDCWD)==NULL);
 enabled=0; assert(redirectReadPath(target,O_RDONLY,AT_FDCWD)==target);
 enabled=1;systemVersionSnapshot[0]=0;
 assert(redirectReadPath(target,O_RDONLY,AT_FDCWD)==target);
}
'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp); f=p/'file.c'; exe=p/'file'; f.write_text(program)
 subprocess.run(['cc','-Wall','-Wextra','-Wno-unused-parameter',str(f),'-o',str(exe)],check=True)
 subprocess.run([str(exe)],check=True)
 print('File routing: readonly exact paths, unrelated fast path, disabled and no snapshot: PASS')
 if sys.platform=='darwin':
  dictionary=s[s.index('static NSDictionary *replaceSystemDictionary('):s.index('static CFPropertyListRef parse(')]
  # Only the dictionary function; exclude any declarations between functions.
  dictionary=dictionary[:dictionary.index('\n}')+2]
  obj=r'''
#import <Foundation/Foundation.h>
#include <assert.h>
static BOOL enabled=YES,runtimeGuard=YES;
static NSString *realVersion=@"16.3",*realBuild=@"20D47",*version=@"27.2.1",*build=@"24B156";
'''+dictionary+r'''
int main(void) { @autoreleasepool {
 NSDictionary *d=@{@"ProductName":@"iPhone OS",@"ProductVersion":realVersion,@"ProductBuildVersion":realBuild};
 assert(replaceSystemDictionary(d)==d);
 runtimeGuard=NO; NSDictionary *v=replaceSystemDictionary(d);
 assert([v[@"ProductVersion"] isEqual:version] && [v[@"ProductBuildVersion"] isEqual:build]);
 assert([d[@"ProductVersion"] isEqual:realVersion]);
 enabled=NO;assert(replaceSystemDictionary(d)==d);enabled=YES;
 assert([replaceSystemDictionary(@{}) count]==0);
 assert(replaceSystemDictionary(nil)==nil);
 } }
'''
  f=p/'policy.m'; f.write_text(obj)
  subprocess.run(['clang','-framework','Foundation',str(f),'-o',str(exe)],check=True)
  subprocess.run([str(exe)],check=True)
  print('SystemVersion dictionary runtime guard: PASS')
 else:
  print('Foundation dictionary execution deferred to macOS CI')
