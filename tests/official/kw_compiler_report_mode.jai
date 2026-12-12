// Question: does compiler_report take a parameter named "mode", called by keyword as the repository does? Uses .WARNING, as the repository does: the compile should go on and the program print PASS.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "Compiler";

ID :: "kw_compiler_report_mode";

#run compiler_report("PROBE_SENTINEL_kw_compiler_report_mode: a warning from our own probe", mode = .WARNING);

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    print("PASS %: the #run above reported a warning and the compile went on\n", ID);
}
