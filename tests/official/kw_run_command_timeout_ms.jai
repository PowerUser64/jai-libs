// Question: does run_command take a parameter named "timeout_ms", called by keyword as the repository does?
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";
#import "Process";

ID :: "kw_run_command_timeout_ms";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    #if OS == .WINDOWS {
        result, output := run_command("cmd", "/c", "echo kw-ok", capture_and_return_output = true, timeout_ms = 20000);
    } else {
        result, output := run_command("sh", "-c", "echo kw-ok", capture_and_return_output = true, timeout_ms = 20000);
    }
    trimmed := output;
    while trimmed.count && (trimmed[trimmed.count-1] == #char "\n" || trimmed[trimmed.count-1] == #char "\r") trimmed.count -= 1;
    if result.exit_code == 0 && trimmed == "kw-ok" print("PASS %: finished within the timeout, captured \"%\"\n", ID, trimmed);
    else print("FAIL %: exit %\n", ID, result.exit_code);
}
