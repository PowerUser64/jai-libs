// Runs a program over and over the way build.jai's `step` does: output captured through pipes, from jaic -interp.
// usage: jaic realtime-hang-step.jai -interp -- LABEL EXE BUDGET_SECONDS LIMIT_SECONDS CAP
#import "Basic";
#import "Process";
#import "String";
#import "File";

main :: () {
    args := get_command_line_arguments();
    args.data += args.count - 5;
    args.count = 5;
    label, exe := args[0], args[1];
    budget := string_to_int(args[2]);
    limit := string_to_int(args[3]);
    cap := string_to_int(args[4]);
    runs, hung_alive, hung_pipe, other := 0;
    start := seconds_since_init();
    while runs < cap && seconds_since_init() - start < cast(float64) budget {
        result, out, err, timed_out := run_command(exe, capture_and_return_output = true, timeout_ms = limit * 1000);
        runs += 1;
        ok := result.type == .EXITED && result.exit_code == 0;
        if timed_out {
            // Killed by the limit means it was still running; ended by itself means only the pipes kept us waiting.
            if result.type == .EXITED { hung_pipe += 1; print("%: run % exited but its pipes stayed open\n", label, runs); }
            else { hung_alive += 1; print("%: run % still running at the limit, output: %\n", label, runs, out); }
        } else if !ok {
            other += 1;
            print("%: run % ended with % %\n", label, runs, result.type, result.exit_code);
        }
        reset_temporary_storage();
    }
    print("RESULT % mode=step runs=% hung_alive=% hung_pipe=% other=% seconds=%\n", label, runs, hung_alive, hung_pipe, other, cast(int) (seconds_since_init() - start));
}
