// Question: is "#system_library,link_always" accepted, and can a program call through it? (Entry 18, UNKNOWN.)
// The repository writes it this way in 72 lines, e.g. bindings/box2d/c/link.jai:14 (#system_library,link_always "m").
#import "Basic";

ID :: "system_library_link_always";

#if OS == .WINDOWS {
    probe_lib :: #system_library,link_always "kernel32";
    GetTickCount :: () -> u32 #foreign probe_lib;
    call_it :: () -> bool { GetTickCount(); return true; }
} else {
    probe_lib :: #system_library,link_always "m";
    cos :: (x: float64) -> float64 #foreign probe_lib;
    call_it :: () -> bool { return cos(0.0) == 1.0; }
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    if call_it() print("PASS %\n", ID);
    else         print("FAIL %: the call returned a wrong value\n", ID);
}
