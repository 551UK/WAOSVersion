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

