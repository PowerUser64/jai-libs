// Question: does assert take a parameter named "loc", called by keyword as the repository does?
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";

ID :: "kw_assert_loc";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    here_loc := #location();
    assert(1 + 1 == 2, "never fails", loc = here_loc);
    print("PASS %: assert(..., loc = ...) compiled and passed (line %)\n", ID, here_loc.line_number);
}
