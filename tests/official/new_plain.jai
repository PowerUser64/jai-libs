// Question: does New(T) with no other argument work, giving a T with its default values?
// Round 5: New(T, initialized = ...) fails on the official compiler (kw_New_initialized), so what can replace it?
#import "Basic";

ID :: "new_plain";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    Pair :: struct { a: int = 3; b: int = 4; }
    p := New(Pair);
    if p.a == 3 && p.b == 4 print("PASS %: New(Pair) gave % and %\n", ID, p.a, p.b);
    else print("FAIL %: got % and %\n", ID, p.a, p.b);
}
