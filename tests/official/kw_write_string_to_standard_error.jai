// Question: does write_string take a parameter named "to_standard_error", called by keyword as the repository does? This program prints its lines to standard error; run_all.jai reads both.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";

ID :: "kw_write_string_to_standard_error";

main :: () {
    write_string(tprint("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID), to_standard_error = true);
    write_string(tprint("PASS %: written to standard error\n", ID), to_standard_error = true);
}
