// Question: can a #c_call procedure be passed to a C function as a callback? Calls qsort from the C library.
// (#c_call: 9,424 lines in the repository's bindings.)
#import "Basic";

ID :: "c_call_callback";

#if OS == .WINDOWS {
    crt :: #system_library "msvcrt";
} else {
    crt :: #system_library "libc";
}
qsort :: (base: *void, count: u64, size: u64, compare: (*void, *void) -> s32 #c_call) #foreign crt;

compare_s32 :: (a: *void, b: *void) -> s32 #c_call {
    x := << cast(*s32) a;
    y := << cast(*s32) b;
    if x < y return -1;
    if x > y return 1;
    return 0;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    values: [4] s32 = .[3, 1, 4, 2];
    qsort(values.data, 4, size_of(s32), compare_s32);
    if values[0] == 1 && values[1] == 2 && values[2] == 3 && values[3] == 4 print("PASS %\n", ID);
    else print("FAIL %: % % % %\n", ID, values[0], values[1], values[2], values[3]);
}
