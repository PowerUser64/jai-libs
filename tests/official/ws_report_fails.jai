// Question: when a #run's last act is compiler_report (an error), does the compiler exit non-zero, and does what was printed
// before arrive? This is how the in-process build reports failure, instead of exit(1). Expected: compile 1 and this line.
#import "Basic";
#import "Compiler";

ID :: "ws_report_fails";

#run {
    for 1..200 print("@@probe line %\n", it);
    print("INFO %: printed before compiler_report (expected: compile 1)\n", ID);
    compiler_report("PROBE_SENTINEL_ws_report_fails: our own error, on purpose");
}

main :: () {}
