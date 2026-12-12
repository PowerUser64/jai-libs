// Question: does #bake_arguments with a named argument work? (Entry 20; 17 files.)
#import "Basic";

ID :: "bake_arguments";

add :: (a: int, b: int) -> int { return a + b; }
add_five :: #bake_arguments add(b = 5);

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    if add_five(2) == 7 print("PASS %\n", ID);
    else print("FAIL %: add_five(2) is %\n", ID, add_five(2));
}
