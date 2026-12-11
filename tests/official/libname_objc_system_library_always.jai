// Question: does `probe_lib :: #system_library,link_always "libobjc";` compile, and does a call through it work at run time?
// Round 4: library names beyond libm (round 2 showed "libm" works and a bare "m" fails on the official compiler, which
// loads system libraries at compile time by the name given). macOS only; other systems print INFO.
// macOS only; other systems print INFO and skip.
#import "Basic";

ID :: "libname_objc_system_library_always";

#if OS == .MACOS {
    probe_lib :: #system_library,link_always "libobjc";
    objc_getClass :: (name: *u8) -> *void #foreign probe_lib;
}

main :: () {
    #if OS != .MACOS {
        print("INFO %: not this platform (macOS only), skipped on %\n", ID, OS);
    } else {
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        c := objc_getClass("NSObject".data);
        if c print("PASS %: objc_getClass found NSObject\n", ID);
        else print("FAIL %: objc_getClass returned null for NSObject\n", ID);
    }
}
