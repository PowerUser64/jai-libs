// Question: does formatInt take a parameter named "padding", called by keyword as the repository does? Uses #char " ", as the repository does.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";

ID :: "kw_formatInt_padding";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    s := tprint("%", formatInt(7, minimum_digits = 3, padding = #char " "));
    if s == "  7" print("PASS %: \"%\"\n", ID, s);
    else print("FAIL %: got \"%\"\n", ID, s);
}
