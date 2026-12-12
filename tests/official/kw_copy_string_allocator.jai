// Question: does copy_string take a parameter named "allocator", called by keyword as the repository does? A named argument, not the ,, context form (context_comma_comma covers that).
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";

ID :: "kw_copy_string_allocator";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    s := copy_string("copied", allocator = temp);
    if s == "copied" print("PASS %: \"%\"\n", ID, s);
    else print("FAIL %: got \"%\"\n", ID, s);
}
