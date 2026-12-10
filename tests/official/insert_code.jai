// Question: do the repository's #insert forms work: a Code argument inserted by a #expand macro, "#insert #run" of a
// string built by tprint, and "#insert #run -> string { ... }"? (Entry 20; #code 756 lines, #insert 126.)
#import "Basic";

ID :: "insert_code";

twice :: (body: Code) #expand {
    #insert body;
    #insert body;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    x := 1;
    twice(#code { x += 2; });
    #insert #run tprint("x += %;", 4);
    #insert #run -> string { return "x += 10;"; };
    if x == 19 print("PASS %\n", ID);
    else print("FAIL %: x is %\n", ID, x);
}
