// Question: does reading an environment variable through our own #foreign declaration work at run time, and agree
// with the standard library's POSIX getenv? (Entry 28: the plan replaces Extensions/Environment with this.)
// Prints only lengths, never the value.
#import "Basic";
#if OS != .WINDOWS { POSIX :: #import "POSIX"; }

ID :: "env_getenv";

#if OS == .WINDOWS {
    crt :: #system_library "msvcrt";
} else {
    crt :: #system_library "libc";
}
our_getenv :: (name: *u8) -> *u8 #foreign crt "getenv";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    ours := our_getenv("PATH".data);
    if !ours { print("FAIL %: getenv(PATH) returned null\n", ID); return; }
    n := to_string(ours).count;
    #if OS == .WINDOWS {
        print("INFO %: PATH has % chars (no POSIX module to compare on Windows)\n", ID, n);
    } else {
        theirs := POSIX.getenv("PATH".data);
        if theirs && to_string(theirs) == to_string(ours) print("PASS %\n", ID);
        else print("FAIL %: ours % chars, POSIX.getenv % chars\n", ID, n, ifx theirs then to_string(theirs).count else -1);
    }
}
