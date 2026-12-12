// Runs tests, several at once. The build compiles this and starts it once for each folder of tests, in that folder, as a program has threads and #run hasn't.
//
//     <program> <file with the jobs> <how many at once, 0 for one for each processor>
//
// It prints how each ended, in the order in which they end (test_jobs.jai has both texts), and writes nothing. test_threads.jai has which run at the same time, and test_process.jai how one is started,
// timed and ended.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#if OS != .WINDOWS Posix :: #import "POSIX";
#load "text.jai";
#load "test_jobs.jai";
#load "signals.jai";
#load "test_process.jai";
#load "test_threads.jai";
#load "watch_parent.jai";

jobs: [..] Job;
telling: Mutex;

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
    end_with_the_parent();
    run_jobs(jobs, at_once, (number: int) {
        ended := text_of_ended(number, run_test_program(jobs[number]));
        lock(*telling);
        write_string(ended);
        unlock(*telling);
        reset_temporary_storage();
    });
}
