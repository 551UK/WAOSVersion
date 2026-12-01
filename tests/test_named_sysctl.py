"""Test named response semantics and callback isolation."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
s=(r/'Tweak.m').read_text()
start=s.index('static int respondNamed(')
end=s.index('static int respond(',start)
callback=s[start:end]
assert 'recordHit(' not in callback and 'UTF8String' not in callback and '@"' not in callback
helper=callback[:callback.index('static int namedSysctl(')]
program=r'''
#include <stddef.h>
#include <string.h>
#include <errno.h>
#include <assert.h>
'''+helper+r'''
int main(void) {
    size_t n=0;
    assert(respondNamed("16.3",0,&n)==0 && n==5);
    char out[8]="XXXXXXX";
    n=3;
    assert(respondNamed("16.3",out,&n)==-1 && errno==ENOMEM && n==5);
    assert(!strcmp(out,"XXXXXXX"));
    n=sizeof(out);
    assert(respondNamed("16.3",out,&n)==0 && n==5 && !strcmp(out,"16.3"));
    assert(respondNamed("16.3",out,0)==-1 && errno==EINVAL);
    return 0;
}
'''
with tempfile.TemporaryDirectory() as d:
    f=Path(d)/'named.c'; exe=Path(d)/'named'
    f.write_text(program)
    subprocess.run(['cc','-Wall','-Wextra','-Werror',str(f),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
print('Named query response and callback isolation: PASS')
