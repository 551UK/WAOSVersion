"""Compile the actual response helper and check sysctl buffer semantics."""
import pathlib, subprocess, tempfile
source = (pathlib.Path(__file__).parents[1] / 'Tweak.m').read_text()
helper = source[source.index('static int respond('):source.index('// No Objective-C, allocation')]
program = '''#include <string.h>
#include <errno.h>
#include <assert.h>
#include <stddef.h>
#define MIN(a,b) ((a)<(b)?(a):(b))
''' + helper + '''
int main(void) {
 size_t n=0; assert(respond("27.2.1",0,&n)==0 && n==7);
 char b[16]; memset(b,0x55,sizeof b); n=sizeof b;
 assert(respond("27.2.1",b,&n)==0 && n==7 && !strcmp(b,"27.2.1"));
 assert(b[7]==0x55);
 n=3; assert(respond("27.2.1",b,&n)==-1 && errno==ENOMEM && n==3);
 assert(!memcmp(b,"27.",3));
 n=0; b[0]='X'; assert(respond("27.2.1",b,&n)==-1 && n==0 && b[0]=='X');
 assert(respond("27.2.1",b,0)==-1 && errno==EFAULT);
 return 0;
}
'''
with tempfile.TemporaryDirectory() as d:
    p=pathlib.Path(d)
    (p/'test.c').write_text(program)
    subprocess.run(['cc','-Wall','-Wextra','-Werror',str(p/'test.c'),'-o',str(p/'test')],check=True)
    subprocess.run([str(p/'test')],check=True)
print('sysctl response contract: PASS')

# Compile the actual numeric callback; MIB values here are synthetic test fixtures.
numeric = source[source.index('static int byMIB('):source.index('static NSDictionary *replaceSystemDictionary(')]
assert 'sysctlnametomib("kern.iossupportversion",supportMIB,&supportLen) || supportLen>CTL_MAXNAME' in source
assert 'installFunction("sysctl",(void *)byMIB,(void **)&originalSysctl);' in source
program = r'''
#include <string.h>
#include <errno.h>
#include <assert.h>
#include <stddef.h>
#define MIN(a,b) ((a)<(b)?(a):(b))
static int enabled=1, calls;
static int productMIB[]={1,2}, buildMIB[]={1,3}, supportMIB[]={1,4};
static size_t productLen=2,buildLen=2,supportLen=2;
static char selectedVersionC[32]="27.2.1", selectedBuildC[32]="24B156";
static int passthrough(int *name,unsigned len,void *out,size_t *size,void *in,size_t inSize) {
 (void)name;(void)len;(void)out;(void)size;(void)in;(void)inSize;
 calls++; errno=EPERM; return 73;
}
static int (*originalSysctl)(int *,unsigned,void *,size_t *,void *,size_t)=passthrough;
''' + helper + numeric + r'''
int main(void) {
 char b[32]; size_t n=sizeof b;
 assert(byMIB(productMIB,2,b,&n,0,0)==0 && !strcmp(b,"27.2.1"));
 n=sizeof b; assert(byMIB(buildMIB,2,b,&n,0,0)==0 && !strcmp(b,"24B156"));
 n=sizeof b; assert(byMIB(supportMIB,2,b,&n,0,0)==0 && !strcmp(b,"27.2.1"));
 strcpy(selectedVersionC,"18.7.12");
 n=sizeof b; assert(byMIB(supportMIB,2,b,&n,0,0)==0 && !strcmp(b,"18.7.12"));
 n=0; assert(byMIB(supportMIB,2,0,&n,0,0)==0 && n==8);
 n=2; assert(byMIB(supportMIB,2,b,&n,0,0)==-1 && errno==ENOMEM && n==2 && !memcmp(b,"18",2));
 assert(byMIB(supportMIB,2,b,0,0,0)==-1 && errno==EFAULT);
 assert(byMIB(supportMIB,2,b,&n,b,1)==73 && errno==EPERM);
 assert(byMIB(supportMIB,2,b,&n,0,1)==73);
 int other[]={1,99};
 assert(byMIB(other,2,b,&n,0,0)==73);
 assert(byMIB(supportMIB,1,b,&n,0,0)==73);
 assert(byMIB(0,2,b,&n,0,0)==73);
 supportLen=0; assert(byMIB(supportMIB,2,b,&n,0,0)==73);
 supportLen=2; enabled=0; assert(byMIB(supportMIB,2,b,&n,0,0)==73);
 assert(calls==7);
 originalSysctl=0; assert(byMIB(other,2,b,&n,0,0)==-1 && errno==ENOSYS);
 return 0;
}
'''
with tempfile.TemporaryDirectory() as d:
    p=pathlib.Path(d)
    (p/'numeric.c').write_text(program)
    subprocess.run(['cc','-Wall','-Wextra','-Werror',str(p/'numeric.c'),'-o',str(p/'numeric')],check=True)
    subprocess.run([str(p/'numeric')],check=True)
print('Numeric sysctl contract: selected firmware, support MIB, passthrough and unresolved key: PASS')

# Disabled numeric hooks must not perform numeric MIB resolution at startup.
assert source.index('if (hookEnabled(@"HookSysctl")) {') < source.index('sysctlnametomib("kern.osproductversion"') < source.index('prepareSystemVersionSnapshot();')
