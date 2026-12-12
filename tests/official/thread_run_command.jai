// Question: can a compiled program call run_command from several threads at once? It's the other way to run tests in parallel: a small program that the
// build compiles and starts, with a thread for each test that runs. Needs nothing new in #run. Four threads each run a shell that sleeps for a second.
#import "Basic";
#import "Process";
#import "Thread";

ID :: "thread_run_command";

results: [4] bool;

main :: () {
    #if OS == .WINDOWS {
        print("INFO %: not this platform (uses sh), skipped on %\n", ID, OS);
    } else {
        print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
        threads: [4] Thread;
        start := seconds_since_init();
        for * threads {
            thread_init(it, (t: *Thread) -> s64 {
                result, output, error, timed_out := run_command("sh", "-c", "sleep 1; echo said; exit 3", capture_and_return_output = true, timeout_ms = 10_000);
                results[t.index] = result.exit_code == 3 && output == "said\n" && !timed_out;
                return 0;
            });
            it.index = it_index;
            thread_start(it);
        }
        good := 0;
        for * threads {
            while !thread_is_done(it) sleep_milliseconds(5);
            if results[it_index] good += 1;
        }
        took := cast(int) ((seconds_since_init() - start) * 1000);
        print("% %: % of 4 right, together in % ms\n", ifx good == 4 && took < 3000 then "PASS" else "FAIL", ID, good, took);
    }
}
