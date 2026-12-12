// Question: does `probe_lib :: #library,system,link_always "librt";` compile, and does a call through it work at run time?
// Round 4: library names beyond libm (round 2 showed "libm" works and a bare "m" fails on the official compiler, which
// loads system libraries at compile time by the name given). On current glibc only librt.so.1 exists (its functions moved into libc).
// Linux only; other systems print INFO and skip.
#import "Basic";

ID :: "libname_rt_library_system_always";

#if OS == .LINUX {
    probe_lib :: #library,system,link_always "librt";
    Timespec :: struct { seconds: s64; nanoseconds: s64; }
    clock_gettime :: (clock: s32, out: *Timespec) -> s32 #foreign probe_lib;
}

main :: () {
    #if OS != .LINUX {
        print("INFO %: not this platform (Linux only), skipped on %\n", ID, OS);
    } else {
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        t: Timespec;
        r := clock_gettime(1, *t);  // 1 is CLOCK_MONOTONIC on Linux
        if r == 0 && (t.seconds > 0 || t.nanoseconds > 0) print("PASS %: clock_gettime returned 0 with a nonzero time\n", ID);
        else print("FAIL %: clock_gettime returned %\n", ID, r);
    }
}
