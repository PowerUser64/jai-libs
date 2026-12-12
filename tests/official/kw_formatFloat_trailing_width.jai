// Question: does formatFloat take a parameter named "trailing_width", called by keyword as the repository does?
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";

ID :: "kw_formatFloat_trailing_width";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    s := tprint("%", formatFloat(3.14159, trailing_width = 2));
    if s == "3.14" print("PASS %: \"%\"\n", ID, s);
    else print("FAIL %: got \"%\"\n", ID, s);
}
