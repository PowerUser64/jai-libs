// Runs tests, several at once. The build compiles this and starts it once for each folder of tests, in that folder, as a program has threads and #run hasn't.
//
//     <program> <file with the jobs> <how many at once, 0 for one for each processor>
//
// It prints how each ended, in the order in which they end (test_jobs.jai has both texts), and writes nothing. test_threads.jai has which run at the same time, and test_process.jai how one is started,
// timed and ended.
#import "Basic";
#import "File";
#load "text.jai";
#load "test_jobs.jai";
#load "test_process.jai";
#load "test_threads.jai";

jobs: [..] Job;
telling: Mutex;

PARENT_ENDED :: 3;   // the exit code

// When the build is killed, or stopped with Ctrl-C, this program ends too, and on Linux so do the tests that it has started (testing/jai_libs_testing/process.jai). It asks who its parent is, and doesn't have
// the system send it a signal when that ends (PR_SET_PDEATHSIG), as the system goes by the parent's thread, and nobody knows how long a compiler's thread lives.
//
// If the build ended before this asked for the first time, it takes the new parent for the old. Then it only does what it was started for, and each test has its time limit. On Windows the build's job ends it.
#if OS != .WINDOWS {
    parent: int;
    watcher: Thread;

    end_with_the_parent :: (thread: *Thread) -> s64 {
        while parent_process() == parent sleep_milliseconds(200);
        exit(PARENT_ENDED);
        return 0;
    }
}

main :: () {
    words := get_command_line_arguments();
    text, ok := "", false;
    at_once := -1;
    if words.count == 3 {
        at_once = whole_number(words[2]);
        text, ok = read_entire_file(words[1]);
        if ok jobs, ok = jobs_of_text(text);
    }
    if !ok || at_once < 0 { print("usage: <program> <file with the jobs> <how many at once>\n", to_standard_error = true); exit(2); }
    init(*telling);
    #if OS != .WINDOWS {
        parent = parent_process();
        if thread_init(*watcher, end_with_the_parent) thread_start(*watcher);
    }
    run_jobs(jobs, at_once, (number: int) {
        ended := text_of_ended(number, run_test_program(jobs[number]));
        lock(*telling);
        write_string(ended);
        unlock(*telling);
        reset_temporary_storage();
    });
}
