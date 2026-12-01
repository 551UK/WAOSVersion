"""Exercise the ARM64 instruction guard independently of the hook engine."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
s=(r/'Tweak.m').read_text()
installer=s.split('static BOOL installFunction(',1)[1].split('static BOOL installStringGetter(',1)[0]
assert installer.index('if (!WAHookTargetSupported(target))') < installer.index('hookFunction(target,replacement,original)')
assert (r/'THIRD_PARTY_LICENSES').read_bytes() == (r/'layout/Library/Application Support/WAOSVersion/THIRD_PARTY_LICENSES').read_bytes()
program=r'''
#include "HookSafety.h"
#include <assert.h>
int main(void) {
    assert(!WAARM64InstructionSupported(0x14000000));
    assert(!WAARM64InstructionSupported(0x17FFFFFF));
    assert(WAARM64InstructionSupported(0x94000000));
    assert(WAARM64InstructionSupported(0xD503201F));
    assert(!WAHookTargetSupported(0));
    return 0;
}
'''
with tempfile.TemporaryDirectory() as d:
    f=Path(d)/'guard.c'; exe=Path(d)/'guard'
    f.write_text(program)
    subprocess.run(['cc','-Wall','-Wextra','-Werror','-I'+str(r),str(f),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
print('Hook safety guard and third-party licence: PASS')
