// Checks which tests the build runs at the same time. Nothing is started: a stand-in takes the place of running a test.
//     jaic tests/build/threads.jai -exe <program>, and then run that. It's a program, as it has threads
#import "Basic";
#load "../../build_new/text.jai";
#load "../../build_new/test_jobs.jai";
#load "../../build_new/signals.jai";      // for who this program's parent is
#load "../../build_new/test_threads.jai";
#if OS != .WINDOWS Posix :: #import "POSIX";

checks, failures: int;

check :: (ok: bool, what: string, args: ..Any) {
    checks += 1;
    if ok return;
    failures += 1;
    print("FAIL ");
    print(what, ..args);
    print("\n");
}

the_jobs: [] Job;
noting: Mutex;
running, most: int;
times_run: [12] int;
met_one_alone: bool;
alone_running: bool;
order: [..] int;

stand_in :: (number: int) {
    lock(*noting);
    running += 1;
    if running > most most = running;
    times_run[number] += 1;
    array_add(*order, number);
    if alone_running || (the_jobs[number].alone && running > 1) met_one_alone = true;
    if the_jobs[number].alone alone_running = true;
    unlock(*noting);
    sleep_milliseconds(30);
    lock(*noting);
    running -= 1;
    if the_jobs[number].alone alone_running = false;
    unlock(*noting);
}

try_it :: (count: int, alone: [] int, at_once: int) {
    list := NewArray(count, Job);
    for alone list[it].alone = true;
    the_jobs = list;
    running, most = 0;
    times_run = .{};
    met_one_alone = false;
    order.count = 0;
    run_jobs(list, at_once, stand_in);
    once := true;
    for 0..times_run.count-1 if times_run[it] != (ifx it < count then 1 else 0) once = false;
    check(once && running == 0, "% jobs, % at once: each ran once: %", count, at_once, times_run);
    check(!met_one_alone, "% jobs, % at once: nothing runs beside one that has to be alone", count, at_once);
    together := count - alone.count;
    if at_once {
        wanted := ifx at_once < together then at_once else together;
        if count && wanted < 1 wanted = 1;
        check(most == wanted, "% jobs, % of them alone, % at once: % ran at once, not %", count, alone.count, at_once, most, wanted);
    }
    check(order.count == count, "% of % jobs ran", order.count, count);
    if order.count != count return;
    same := true;
    for alone if order[together + it_index] != it same = false;
    check(same, "the ones that are alone come last, in their order: %", order);
}

main :: () {
    init(*noting);
    try_it(0, .[], 4);
    try_it(1, .[], 4);
    try_it(1, int.[0], 4);
    try_it(12, .[], 1);
    try_it(12, .[], 4);
    try_it(12, int.[0, 3, 11], 4);
    try_it(12, int.[0, 3, 11], 0);
    try_it(3, int.[0, 1, 2], 2);
    try_it(12, .[], 100);
    print("DONE threads: % checks, % failed\n", checks, failures);
    if failures exit(1);
}
