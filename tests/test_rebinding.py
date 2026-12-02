"""macOS integration test: actual imported slots, including a later-loaded image."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
program=r'''
#include "Rebind.h"
#include <unistd.h>
#include <dlfcn.h>
#include <assert.h>
#include <stdio.h>
static pid_t replacement(void) { return 424242; }
int main(int argc,char **argv) {
 pid_t real=getpid(); assert(real!=424242);
 struct wa_rebinding b={"getpid",(void *)replacement,0};
 assert(wa_rebind_symbols(&b,1)==0);
 fprintf(stderr,"rebind pid=%d expected=424242 slots=%lu failures=%lu\n",getpid(),wa_rebind_count(),wa_rebind_failures());
 assert(getpid()==424242 && wa_rebind_count()>0 && wa_rebind_failures()==0);
 void *image=dlopen(argv[1],RTLD_NOW);assert(image);
 pid_t (*late)(void)=dlsym(image,"late_pid");assert(late && late()==424242);
 assert(wa_rebind_count()>=2 && wa_rebind_failures()==0);
}
'''
with tempfile.TemporaryDirectory() as d:
 app=Path(d)/'Test.app';app.mkdir()
 (app/'main.c').write_text(program)
 (app/'late.c').write_text('#include <unistd.h>\npid_t late_pid(void) { return getpid(); }\n')
 subprocess.run(['clang','-dynamiclib',str(app/'late.c'),'-o',str(app/'late.dylib')],check=True)
 subprocess.run(['clang','-dynamiclib',str(r/'Rebind.c'),'-o',str(app/'Guard.dylib')],check=True)
 subprocess.run(['clang','-I'+str(r),str(app/'main.c'),str(app/'Guard.dylib'),'-o',str(app/'Test')],check=True)
 subprocess.run([str(app/'Test'),str(app/'late.dylib')],check=True)
print('Real import rebinding and late-loaded app image: PASS')
