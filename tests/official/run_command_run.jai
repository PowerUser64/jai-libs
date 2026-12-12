// Question: does Process.run_command work inside #run, with the named parameters the repository passes
// (capture_and_return_output, timeout_ms, working_directory) and the four results (Process_Result, output, error,
// timeout_reached)? Runs "sh -c 'echo probe-ok'" (on Windows "cmd /c echo probe-ok").
#import "Basic";
#import "Process";

ID :: "run_command_run";

#run {
    #if OS == .WINDOWS {
        result, output, error, timed_out := run_command("cmd", "/c", "echo probe-ok", working_directory = "", capture_and_return_output = true, timeout_ms = 20000);
    } else {
        result, output, error, timed_out := run_command("sh", "-c", "echo probe-ok", working_directory = "", capture_and_return_output = true, timeout_ms = 20000);
    }
    trimmed := output;
    while trimmed.count && (trimmed[trimmed.count-1] == #char "\n" || trimmed[trimmed.count-1] == #char "\r") trimmed.count -= 1;
    if result.exit_code == 0 && !timed_out && trimmed == "probe-ok" print("PASS %\n", ID);
    else print("FAIL %: type=% exit=% timed_out=% output has % bytes\n", ID, result.type, result.exit_code, timed_out, output.count);
}

main :: () {}
