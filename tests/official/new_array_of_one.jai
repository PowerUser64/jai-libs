// Question: does NewArray(1, T, false).data give usable memory for one T? NewArray with a positional false works on both
// compilers (diff_new_array_official_form); this is the way to one uninitialized T that uses only that form.
// Round 5: see new_plain.
#import "Basic";

ID :: "new_array_of_one";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    Pair :: struct { a: int = 3; b: int = 4; }
    p := NewArray(1, Pair, false).data;
    // The bytes it starts with prove nothing, so they aren't read: only that the memory can be used.
    p.a = 11;
    p.b = 31;
    if p.a + p.b == 42 print("PASS %: compiled, and the memory holds what was written\n", ID);
    else print("FAIL %: wrote 11 and 31, read % and %\n", ID, p.a, p.b);
}
