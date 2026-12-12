// Question: does `probe_lib :: #library,system,link_always "libm";` compile, and can a program call cos through it and from #run?
// Round 2 follow-up: on official beta 0.3.002 both round-1 link_always probes, which name the library "m", failed with
// "m: Dynamic library load failed ... cannot open shared object file". These variants separate the library's name
// ("m" or "libm") from the directive and its link_always flag. Linux only; other systems print INFO and skip.
#import "Basic";

ID :: "link_lib_system_always_libm_run";

#if OS == .LINUX {
    probe_lib :: #library,system,link_always "libm";
    cos :: (x: float64) -> float64 #foreign probe_lib;
    call_it :: () -> bool { return cos(0.0) == 1.0; }
    AT_COMPILE_TIME :: #run call_it();
}

main :: () {
    #if OS != .LINUX {
        print("INFO %: Linux-only question, skipped on %\n", ID, OS);
    } else {
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        if AT_COMPILE_TIME && call_it() print("PASS %\n", ID);
        else print("FAIL %: cos(0) was not 1 (compile time %)\n", ID, AT_COMPILE_TIME);
    }
}
