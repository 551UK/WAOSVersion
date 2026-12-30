"""macOS integration test: actual imported slots, including a later-loaded image."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
program=r'''
#include "Rebind.h"
#include <unistd.h>
#include <dlfcn.h>
#include <assert.h>
static pid_t appOnly(void) { return 424241; }
static pid_t libOnly(void) { return 424243; }
static pid_t replacement(void) { return 424242; }
int main(int argc,char **argv) {
 pid_t real=getpid(); assert(real!=424242);
 struct wa_rebinding b={"getpid",(void *)replacement};
 assert(wa_rebind_symbols(&b,1)==0);
 assert(getpid()==424242);
 struct wa_rebinding scoped[]={{"getpid",(void *)appOnly,""},{"getpid",(void *)libOnly,"/late.dylib"}};
 assert(wa_rebind_symbols(scoped,2)==0);
 assert(getpid()==424241);
 void *image=dlopen(argv[1],RTLD_NOW);assert(image);
 pid_t (*late)(void)=dlsym(image,"late_pid");assert(late && late()==424243 && getpid()==424241);
}
'''
with tempfile.TemporaryDirectory() as d:
 app=Path(d)/'Test.app';app.mkdir()
 (app/'main.c').write_text(program)
 (app/'late.c').write_text('#include <unistd.h>\npid_t late_pid(void) { return getpid(); }\n')
 subprocess.run(['clang','-dynamiclib',str(app/'late.c'),'-o',str(app/'late.dylib')],check=True)
 subprocess.run(['clang','-dynamiclib',str(r/'Rebind.c'),'-o',str(app/'Rebind.dylib')],check=True)
 subprocess.run(['clang','-I'+str(r),str(app/'main.c'),str(app/'Rebind.dylib'),'-o',str(app/'Test')],check=True)
 subprocess.run([str(app/'Test'),str(app/'late.dylib')],check=True)
print('Real import rebinding and late-loaded app image: PASS')

