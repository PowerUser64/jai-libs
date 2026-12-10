// Question: does `probe_lib :: #system_library,link_always "libpthread";` compile, and does a call through it work at run time?
// Round 4: library names beyond libm (round 2 showed "libm" works and a bare "m" fails on the official compiler, which
// loads system libraries at compile time by the name given). On current glibc only libpthread.so.0 exists (its functions moved into libc).
// Linux only; other systems print INFO and skip.
#import "Basic";

ID :: "libname_pthread_system_library_always";

#if OS == .LINUX {
    probe_lib :: #system_library,link_always "libpthread";
    pthread_self :: () -> u64 #foreign probe_lib;
}

main :: () {
    #if OS != .LINUX {
        print("INFO %: not this platform (Linux only), skipped on %\n", ID, OS);
    } else {
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        v := pthread_self();
        if v != 0 print("PASS %: pthread_self returned a nonzero id\n", ID);
        else print("FAIL %: pthread_self returned 0\n", ID);
    }
}
