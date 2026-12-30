#include <unistd.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
// RootHide resolves bootstrap paths through jbroot(); the test build (which provides
// WA_DIR/WA_LOCK on the command line) and any host without roothide.h fall back to a
// passthrough so the physical-injection test still exercises the real logic.
#if __has_include(<roothide.h>)
#include <roothide.h>
#else
#define jbroot(p) (p)
#endif
#ifndef WA_DIR
#define WA_DIR "/Library/MobileSubstrate/DynamicLibraries"
#endif
#ifndef WA_LOCK
#define WA_LOCK "/var/lib/waosversion/control.lock"
#endif
static uid_t owner(void) {
#ifdef WA_TEST
    return geteuid();
#else
    return 0;
#endif
}
static int regular(const char *p) {
    struct stat s;
    if (lstat(p,&s)) return errno==ENOENT ? 0 : -1;
    return S_ISREG(s.st_mode) && s.st_uid==owner() ? 1 : -1;
}
int main(int argc,char **argv) {
    if (argc!=2 || (strcmp(argv[1],"on") && strcmp(argv[1],"off"))) return 64;
#ifndef WA_TEST
    if (geteuid()!=0 || setgid(0) || setuid(0)) return 77;
#endif
    int lock=open(jbroot(WA_LOCK),O_RDWR|O_NOFOLLOW);
    struct stat ls;
    if (lock<0 || fstat(lock,&ls) || !S_ISREG(ls.st_mode) || ls.st_uid!=owner() || flock(lock,LOCK_EX|LOCK_NB)) return 73;
    const char *active=jbroot(WA_DIR "/WAOSVersion.dylib");
    const char *inactive=jbroot(WA_DIR "/WAOSVersion.dylib.disabled");
    int a=regular(active), b=regular(inactive);
    if (a<0 || b<0 || a+b!=1) return 74;
    int on=!strcmp(argv[1],"on");
    if ((on && b) || (!on && a)) {
        if (rename(on?inactive:active,on?active:inactive)) return 74;
    }
    return regular(on?active:inactive)==1 && regular(on?inactive:active)==0 ? 0 : 74;
}
