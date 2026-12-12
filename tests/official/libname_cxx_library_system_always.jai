// Question: does `probe_lib :: #library,system,link_always "libc++";` compile, and does a call through it work at run time?
// Round 4: library names beyond libm (round 2 showed "libm" works and a bare "m" fails on the official compiler, which
// loads system libraries at compile time by the name given). On Linux libc++.so is often a linker script (INPUT(libc++.so.1 -lc++abi)), not a loadable library; __cxa_demangle is the C-callable symbol of the C++ runtime (in libc++abi, which libc++ brings in). A compile failure may mean libc++ isn't installed.
// Linux only; other systems print INFO and skip.
#import "Basic";

ID :: "libname_cxx_library_system_always";

#if OS == .LINUX {
    probe_lib :: #library,system,link_always "libc++";
    __cxa_demangle :: (mangled: *u8, buffer: *u8, length: *u64, status: *s32) -> *u8 #foreign probe_lib;
}

main :: () {
    #if OS != .LINUX {
        print("INFO %: not this platform (Linux only), skipped on %\n", ID, OS);
    } else {
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        status: s32 = -9;
        out := __cxa_demangle("_Z3fooi".data, null, null, *status);
        text := ifx out then to_string(out) else "(null)";
        if status == 0 && text == "foo(int)" print("PASS %: __cxa_demangle gave \"%\"\n", ID, text);
        else print("FAIL %: __cxa_demangle status %, result \"%\"\n", ID, status, text);
    }
}
