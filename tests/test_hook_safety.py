"""Exercise the ARM64 instruction guard independently of the hook engine."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
s=(r/'Tweak.m').read_text()
installer=s.split('static BOOL installFunction(',1)[1].split('static BOOL installStringGetter(',1)[0]
assert installer.index('if (!WAHookTargetSupported(target))') < installer.index('hookFunction(target,replacement,original)')
program=r'''
#include "HookSafety.h"
#include <assert.h>
int main(void) {
    assert(!WAARM64InstructionSupported(0x14000000));
    assert(!WAARM64InstructionSupported(0x17FFFFFF));
    assert(WAARM64InstructionSupported(0x94000000));
    assert(WAARM64InstructionSupported(0xD503201F));
    assert(!WAHookTargetSupported(0));
    uint32_t oldBody[]={0xA9BF7BFD,0x910003FD,0x52800040};
    uint32_t newBody[]={0x14000001,0xA9BF7BFD,0x910003FD,0x52800040};
    assert(WAResolveDeprecationEntry(oldBody,oldBody,sizeof(oldBody))==oldBody);
    assert(WAResolveDeprecationEntry(newBody,newBody,sizeof(newBody))==newBody+1);
    assert(!WAResolveDeprecationEntry(newBody,newBody,8));
    assert(!WAResolveDeprecationEntry(newBody+3,newBody,sizeof(newBody)-4));
    assert(!WAResolveDeprecationEntry((char *)newBody+1,newBody,sizeof(newBody)));
    assert(!WAResolveDeprecationEntry(0,newBody,sizeof(newBody)));
    assert(!WAResolveDeprecationEntry(newBody,0,sizeof(newBody)));
    newBody[0]=0x14000000; // self-loop
    assert(!WAResolveDeprecationEntry(newBody,newBody,sizeof(newBody)));
    newBody[0]=0x17FFFFFF; // backward branch
    assert(!WAResolveDeprecationEntry(newBody,newBody,sizeof(newBody)));
    newBody[0]=0x14000002; // unverified veneer shape
    assert(!WAResolveDeprecationEntry(newBody,newBody,sizeof(newBody)));
    newBody[0]=0x14000001; newBody[1]=0xD503201F;
    assert(!WAResolveDeprecationEntry(newBody,newBody,sizeof(newBody)));
    newBody[1]=0xA9BF7BFD; newBody[2]=0xD503201F;
    assert(!WAResolveDeprecationEntry(newBody,newBody,sizeof(newBody)));
    return 0;
}
'''
with tempfile.TemporaryDirectory() as d:
    f=Path(d)/'guard.c'; exe=Path(d)/'guard'
    f.write_text(program)
    subprocess.run(['cc','-Wall','-Wextra','-Werror','-I'+str(r),str(f),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
print('Hook safety guard: PASS')

