// Question: can a build run several programs at once in #run, with create_process, and look at each in turn without waiting? It decides whether
// build_new.jai can run tests in parallel itself. Four shells sleep 1 second each and print 100,000 bytes, more than a pipe holds, on each stream. All
// four must end well, with all their output, in clearly less than 4 seconds. A fifth, which would sleep for 20 seconds, is stopped with kill_process.
#import "Basic";
#import "Process";

ID :: "run_parallel";

Child :: struct { process: Process; started: bool; ended: bool; code: s32; out: int; err: int; }

#run,stallable {
    #if OS == .WINDOWS {
        print("INFO %: not this platform (uses sh), skipped on %\n", ID, OS);
    } else {
        COUNT :: 4;
        children: [COUNT] Child;
        start := seconds_since_init();
        for * children it.started = create_process(*it.process, "sh", "-c", "sleep 1; i=0; while [ $i -lt 1000 ]; do printf '%0100d' 7; printf '%0100d' 7 >&2; i=$((i+1)); done; exit 3", capture_and_return_output = true);
        looks := 0;
        running := COUNT;
        while running && seconds_since_init() - start < 15 {
            running = 0;
            looks += 1;
            for * children if it.started && !it.ended {
                out_space, err_space: [4096] u8;
                ok, out_count, err_count := read_from_process(*it.process, out_space, err_space, 1);
                it.out += out_count;
                it.err += err_count;
                known, result := get_process_result(*it.process, 0);
                // What's left in the pipes comes after the end.
                if known && result.type == .EXITED && !out_count && !err_count { it.ended = true; it.code = result.exit_code; }
                else running += 1;
            }
        }
        took := seconds_since_init() - start;
        good := 0;
        for children if it.started && it.ended && it.code == 3 && it.out == 100_000 && it.err == 100_000 good += 1;

        long: Process;
        long_started := create_process(*long, "sleep", "20", capture_and_return_output = true);
        before := seconds_since_init();
        known, early := get_process_result(*long, 0);
        still_running := known && early.type != .EXITED && early.type != .SIGNALED;
        kill_process(*long);
        known2, late := get_process_result(*long, 5000);
        killed := known2 && late.type == .SIGNALED && seconds_since_init() - before < 5;
        for * children deinit(*it.process);
        deinit(*long);
        at_once := took < 3;
        print("% %: % of % ended well with all their output, together in % ms (% looks); one that runs on: seen running %, killed %\n", ifx good == COUNT && at_once && long_started && still_running && killed then "PASS" else "FAIL",
              ID, good, COUNT, cast(int) (took * 1000), looks, still_running, killed);
        for children if !it.started || !it.ended || it.code != 3 || it.out != 100_000 || it.err != 100_000
            print("INFO %: one of them: started %, ended %, exit %, % and % bytes\n", ID, it.started, it.ended, it.code, it.out, it.err);
    }
}

main :: () {}
