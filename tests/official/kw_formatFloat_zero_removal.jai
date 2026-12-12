// Question: does formatFloat take a parameter named "zero_removal", called by keyword as the repository does? Uses .NO, as the repository does.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";

ID :: "kw_formatFloat_zero_removal";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    s := tprint("%", formatFloat(2.5, trailing_width = 3, zero_removal = .NO));
    if s == "2.500" print("PASS %: \"%\"\n", ID, s);
    else print("FAIL %: got \"%\"\n", ID, s);
}
