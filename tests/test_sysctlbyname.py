"""Run the production C callback, including write-query and unrelated-key passthrough."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1];s=(r/'Tweak.m').read_text()
body=s[s.index('static int respond('):s.index('static void installByName(')]
assert 'MSHookFunction' not in body and 'NSString' not in body and 'recordHit(' not in body
pre=r'''
#include <assert.h>
#include <errno.h>
#include <string.h>
#include <stddef.h>
#define MIN(a,b) ((a)<(b)?(a):(b))
static int runtimeGuard=1,calls,namedProductEnabled,namedBuildEnabled;
static char selectedVersionC[32]="27.2.1",selectedBuildC[32]="24B156";
static char runtimeVersionC[32]="16.3",runtimeBuildC[32]="20D47";
static int pass(const char *n,void *o,size_t *s,void *i,size_t l) { calls++; errno=EPERM; return 73; }
static int (*originalByName)(const char *,void *,size_t *,void *,size_t)=pass;
'''
main=r'''
int main(void) {
 char out[32];size_t n=sizeof(out);
 assert(byName("kern.osproductversion",out,&n,0,0)==0 && !strcmp(out,"16.3"));
 n=sizeof(out);assert(byName("kern.osversion",out,&n,0,0)==0 && !strcmp(out,"20D47"));
 n=2;assert(byName("kern.osproductversion",out,&n,0,0)==-1 && errno==ENOMEM && n==2 && !memcmp(out,"16",2));
 n=0;assert(byName("kern.osproductversion",0,&n,0,0)==0 && n==5);
 assert(byName("kern.osproductversion",out,0,0,0)==-1 && errno==EFAULT);
 assert(byName("kern.osproductversion",out,&n,out,1)==73 && errno==EPERM);
 assert(byName("kern.osversion",out,&n,0,1)==73);
 assert(byName("hw.machine",out,&n,0,0)==73);
 assert(byName("kern.osrelease",out,&n,0,0)==73);
 assert(byName(0,out,&n,0,0)==73);
 runtimeGuard=0;assert(byName("kern.osproductversion",out,&n,0,0)==73);
 assert(calls==6);
 namedProductEnabled=1;n=sizeof(out);assert(byName("kern.osproductversion",out,&n,0,0)==0 && !strcmp(out,"27.2.1"));
 n=sizeof(out);assert(byName("kern.osversion",out,&n,0,0)==73);
 namedProductEnabled=0;namedBuildEnabled=1;n=sizeof(out);assert(byName("kern.osversion",out,&n,0,0)==0 && !strcmp(out,"24B156"));
 n=sizeof(out);assert(byName("kern.osproductversion",out,&n,0,0)==73);
 namedProductEnabled=1;runtimeGuard=1;n=sizeof(out);assert(byName("kern.osproductversion",out,&n,0,0)==0 && !strcmp(out,"16.3"));
 n=sizeof(out);assert(byName("kern.osversion",out,&n,0,0)==0 && !strcmp(out,"20D47"));
 originalByName=0;assert(byName("other",out,&n,0,0)==-1 && errno==ENOSYS);
}
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d);(p/'test.c').write_text(pre+body+main)
 subprocess.run(['cc','-Wall','-Wextra','-Wno-unused-parameter',str(p/'test.c'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)
print('sysctlbyname: runtime values, buffers, passthrough and missing original: PASS')
