// Runs jobs from several threads. Used by test_runner.jai, and by tests/build/threads.jai with a stand-in for the running.
#import "System";
#import "Thread";

// Calls `run` once for each job, `at_once` of them at a time, or one for each processor if that's 0. They start in their order, but for those that have to be alone: they come last, one after another.
// It's back when all have been run. `run` is called from several threads at once.
run_jobs :: (the_jobs: [] Job, at_once: int, run: (number: int)) {
    jobs_to_run = the_jobs;
    run_one = run;
    next_job = 0;
    init(*taking);

    together := 0;
    for jobs_to_run if !it.alone together += 1;
    count := ifx at_once then at_once else get_number_of_processors();
    if count < 1 count = 1;
    if count > together count = together;
    threads := NewArray(count, Thread);
    started := 0;
    for * threads {
        // With fewer threads than were wanted it takes longer, and with none it's done below.
        if !thread_init(it, work) break;
        thread_start(it);
        started += 1;
    }
    if !started work(null);
    for 0..started-1 while !thread_is_done(*threads[it]) sleep_milliseconds(2);
    for jobs_to_run if it.alone run_one(it_index);
}

#scope_file

jobs_to_run: [] Job;
run_one: (number: int);
next_job: int;
taking: Mutex;

// A test's parent is the thread that starts it, and on Linux the system ends a test when that ends. So a thread stays until there's nothing left to start.
work :: (thread: *Thread) -> s64 {
    while true {
        lock(*taking);
        while next_job < jobs_to_run.count && jobs_to_run[next_job].alone next_job += 1;
        number := next_job;
        next_job += 1;
        unlock(*taking);
        if number >= jobs_to_run.count return 0;
        run_one(number);
    }
    return 0;
}
