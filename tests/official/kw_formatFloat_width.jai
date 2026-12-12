// Question: does formatFloat take a parameter named "width", called by keyword as the repository does?
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";

ID :: "kw_formatFloat_width";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    s := tprint("%", formatFloat(1.5, width = 8, trailing_width = 1));
    if s.count == 8 print("PASS %: \"%\" is 8 characters\n", ID, s);
    else print("FAIL %: \"%\" is % characters\n", ID, s, s.count);
}
