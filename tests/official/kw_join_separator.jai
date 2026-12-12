// Question: does join take a parameter named "separator", called by keyword as the repository does?
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "String";

ID :: "kw_join_separator";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    s := join("a", "b", "c", separator = ", ");
    if s == "a, b, c" print("PASS %: \"%\"\n", ID, s);
    else print("FAIL %: got \"%\"\n", ID, s);
}
