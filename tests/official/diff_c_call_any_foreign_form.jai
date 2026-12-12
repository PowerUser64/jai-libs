// Claimed difference 4.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: the official compiler doesn't allow ..Any on a #c_call procedure; one workaround it names is
// #foreign. This calls the C library's variadic snprintf through a #foreign declaration with ..Any (Linux and macOS).
// This is a third form of the pair diff_c_call_any_*. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_c_call_any_foreign_form";

#if OS != .WINDOWS {
    crt :: #system_library "libc";
    snprintf :: (buffer: *u8, size: u64, format: *u8, args: ..Any) -> s32 #foreign crt;
}

main :: () {
    #if OS == .WINDOWS {
        print("INFO %: skipped on Windows\n", ID);
    } else {
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        buffer: [32] u8;
        n := snprintf(buffer.data, buffer.count, "%d-%d".data, cast(s32) 7, cast(s32) 8);
        text := to_string(buffer.data);
        if text == "7-8" print("PASS %: snprintf wrote \"%\" (% bytes)\n", ID, text, n);
        else print("FAIL %: snprintf wrote \"%\" (returned %)\n", ID, text, n);
    }
}
