// Upstream builds its Linux archives on manylinux2014 (glibc 2.17), so the objects call __xstat and friends, which
// that glibc's <sys/stat.h> routed stat() through. Since glibc 2.33 those names can no longer be linked against. This
// gives the merged object private definitions that forward to stat(), which every glibc lets you link.
// Compiled by tools/build_libs.jai on Linux only; the definitions are localized with the rest of the object.
#include <sys/stat.h>

int __xstat(int version, const char *path, struct stat *out)  { (void) version; return stat(path, out); }
int __lxstat(int version, const char *path, struct stat *out) { (void) version; return lstat(path, out); }
int __fxstat(int version, int fd, struct stat *out)           { (void) version; return fstat(fd, out); }
