// Claimed difference 8.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: a variable declared `#elsewhere <library> "<symbol>"` may fail on the official compiler. Reads the C library's `environ` (Linux and macOS; skipped elsewhere).
// This is the only form (no official replacement is given). A compile failure is itself the answer.
#import "Basic";

ID :: "diff_elsewhere_data";

#if OS != .WINDOWS {
    crt :: #system_library "libc";
    c_environ: **u8 #elsewhere crt "environ";
}

main :: () {
    #if OS == .WINDOWS {
        print("INFO %: skipped on Windows\n", ID);
    } else {
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        n := 0;
        if c_environ while c_environ[n] n += 1;
        if n > 0 print("PASS %: environ has % entries\n", ID, n);
        else print("FAIL %: environ is empty or null\n", ID);
    }
}
