// Question: an unused constant whose #run reports an error, in an intercepted workspace: does the metaprogram see the
// failure? On Jacket 0.45.0 it doesn't: the workspace completes with no error, nothing is printed and the compiler exits 0,
// though the same file compiled as the main program fails. A build would then accept a program that must be rejected.
#import "Basic";
#import "Compiler";

ID :: "ws_unused_constant";

#load "helpers/ws_build.jai";

REPORTS :: "#import \"Compiler\";\nreport :: () -> int { compiler_report(\"PROBE_SENTINEL_ws_unused_constant: our own error, on purpose\"); return 1; }\n";

#run,stallable {
    unused := build_text("probe_unused", tprint("%UNUSED :: #run report();\nmain :: () {}\n", REPORTS));
    used   := build_text("probe_used",   tprint("%USED :: #run report();\nmain :: () { x := USED; }\n", REPORTS));
    print("INFO %: the metaprogram saw a failure: for the unused constant %, for the used one %\n", ID, !unused, !used);
}

main :: () {}
