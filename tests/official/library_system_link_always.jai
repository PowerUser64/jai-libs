// Question: does "#library,system,link_always" work, at run time and from #run? (Entry 18's replacement, used by
// raylib-jai; BUILD_PLAN.md relies on it.) Jacket: both work.
#import "Basic";

ID :: "library_system_link_always";

#if OS == .WINDOWS {
    probe_lib :: #library,system,link_always "kernel32";
    GetTickCount :: () -> u32 #foreign probe_lib;
    call_it :: () -> bool { GetTickCount(); return true; }
} else {
    probe_lib :: #library,system,link_always "m";
    cos :: (x: float64) -> float64 #foreign probe_lib;
    call_it :: () -> bool { return cos(0.0) == 1.0; }
}

AT_COMPILE_TIME :: #run call_it();

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    at_run_time := call_it();
    if AT_COMPILE_TIME && at_run_time print("PASS %\n", ID);
    else print("FAIL %: compile-time call % , run-time call %\n", ID, AT_COMPILE_TIME, at_run_time);
}
