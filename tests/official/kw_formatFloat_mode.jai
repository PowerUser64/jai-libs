// Question: does formatFloat take a parameter named "mode", called by keyword as the repository does? Uses .SCIENTIFIC, as the repository does.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";

ID :: "kw_formatFloat_mode";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    s := tprint("%", formatFloat(1500.0, mode = .SCIENTIFIC));
    has_e := false;
    for i: 0..s.count-1 if s[i] == #char "e" || s[i] == #char "E" has_e = true;
    if has_e print("PASS %: \"%\"\n", ID, s);
    else print("FAIL %: no exponent in \"%\"\n", ID, s);
}
