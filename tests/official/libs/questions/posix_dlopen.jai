// Question: does the POSIX module have dlopen, dlerror and RTLD_NOW, callable in #run? Each binding's c/link.jai uses them when
// a shared build is beside the archive. This opens a name that doesn't exist.
#import "Basic";
Dl :: #import "POSIX";
ANSWER :: #run -> bool {
    handle := Dl.dlopen("no-such-library-jai-libs.so", Dl.RTLD_NOW);
    Dl.dlerror();
    return handle == null;
};
main :: () {
    if ANSWER print("PASS posix_dlopen\n");
    else print("FAIL posix_dlopen: opened a library that doesn't exist\n");
}
