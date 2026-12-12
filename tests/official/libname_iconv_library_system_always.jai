// Question: does `probe_lib :: #library,system,link_always "libiconv";` compile, and does a call through it work at run time?
// Round 4: library names beyond libm (round 2 showed "libm" works and a bare "m" fails on the official compiler, which
// loads system libraries at compile time by the name given). On glibc iconv is part of libc and there is usually no libiconv at all, so a failure here is expected there; what matters is the message.
// Linux only; other systems print INFO and skip.
#import "Basic";

ID :: "libname_iconv_library_system_always";

#if OS == .LINUX {
    probe_lib :: #library,system,link_always "libiconv";
    iconv_open :: (to: *u8, from: *u8) -> *void #foreign probe_lib;
}

main :: () {
    #if OS != .LINUX {
        print("INFO %: not this platform (Linux only), skipped on %\n", ID, OS);
    } else {
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        h := iconv_open("UTF-8".data, "UTF-8".data);
        if h != cast(*void) -1 print("PASS %: iconv_open gave a handle\n", ID);
        else print("FAIL %: iconv_open failed\n", ID);
    }
}
