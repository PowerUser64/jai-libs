// Question: does New(T, false) compile, the second argument by position? On Jacket it means "leave it uninitialized".
// Round 5: see new_plain.
#import "Basic";

ID :: "new_positional_false";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    Pair :: struct { a: int = 3; b: int = 4; }
    p := New(Pair, false);
    // The bytes it starts with prove nothing, so they aren't read: only that the memory can be used.
    p.a = 11;
    p.b = 31;
    if p.a + p.b == 42 print("PASS %: compiled, and the memory holds what was written\n", ID);
    else print("FAIL %: wrote 11 and 31, read % and %\n", ID, p.a, p.b);
}
