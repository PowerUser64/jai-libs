// Question: does New take a parameter named "initialized", called by keyword as the repository does? The repository passes false; this passes true so the result can be checked.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";

ID :: "kw_New_initialized";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    Pair :: struct { a: int = 3; b: int = 4; }
    p := New(Pair, initialized = true);
    if p.a + p.b == 7 print("PASS %: New(Pair, initialized = true) gave % and %\n", ID, p.a, p.b);
    else print("FAIL %: got % and %\n", ID, p.a, p.b);
}
