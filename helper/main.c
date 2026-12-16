#include <unistd.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#ifdef WA_TEST
#define jbroot(p) (p)
#else
#include <roothide.h>
#define WA_DIR "/Library/MobileSubstrate/DynamicLibraries"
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
    if (lstat(p,&s)) return errno==ENOENT ? 0 : (errno==EACCES || errno==EPERM ? -80 : -81);
    if (!S_ISREG(s.st_mode)) return -82;
    return s.st_uid==owner() ? 1 : -83;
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
    if (a<0) return -a;
    if (b<0) return -b;
    if (!a && !b) return 84;
    if (a && b) return 85;
    int on=!strcmp(argv[1],"on");
    if ((on && b) || (!on && a)) {
        if (rename(on?inactive:active,on?active:inactive)) {
            if (errno==EACCES || errno==EPERM) return 86;
            if (errno==EROFS) return 87;
            return 88;
        }
    }
    return regular(on?active:inactive)==1 && regular(on?inactive:active)==0 ? 0 : 89;
}
