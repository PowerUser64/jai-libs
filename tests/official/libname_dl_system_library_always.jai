// Question: does `probe_lib :: #system_library,link_always "libdl";` compile, and does a call through it work at run time?
// Round 4: library names beyond libm (round 2 showed "libm" works and a bare "m" fails on the official compiler, which
// loads system libraries at compile time by the name given). On current glibc only libdl.so.2 exists (its functions moved into libc).
// Linux only; other systems print INFO and skip.
#import "Basic";

ID :: "libname_dl_system_library_always";

#if OS == .LINUX {
    probe_lib :: #system_library,link_always "libdl";
    dlsym :: (handle: *void, name: *u8) -> *void #foreign probe_lib;
}

main :: () {
    #if OS != .LINUX {
        print("INFO %: not this platform (Linux only), skipped on %\n", ID, OS);
    } else {
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        p := dlsym(null, "printf".data);  // null is RTLD_DEFAULT on glibc
        if p print("PASS %: dlsym found printf\n", ID);
        else print("FAIL %: dlsym returned null for printf\n", ID);
    }
}
