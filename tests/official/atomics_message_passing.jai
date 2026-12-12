// Question: does a thread that sees a flag set with atomic_store also see the data written before it, when it reads the flag
// with atomic_load? libs/realtime needs this (release and acquire ordering).
// A clean run does NOT prove the ordering. An x64 processor keeps these loads and stores in order by itself, so only a reordering by
// the compiler could show. A stale value proves the ordering is missing; none seen proves nothing, least of all for arm64.
// Two threads hand a number back and forth. Every wait has a time limit, so it can't hang.
#import "Basic";
#import "Atomics";
#import "Thread";

ID :: "atomics_message_passing";

TIME_LIMIT :: 20.0;  // seconds for the whole test: every wait gives up then, in both threads

// Waits until the value at `pointer` is `wanted`. False when the time is up.
wait_for :: (pointer: *s64, wanted: s64) -> bool {
    spins := 0;
    while atomic_load(pointer) != wanted {
        spins += 1;
        if spins % 4096 == 0 && seconds_since_init() - start_time > TIME_LIMIT return false;
    }
    return true;
}

start_time: float64;

ROUNDS :: 300_000;

Shared :: struct {
    data: s64; gap0: [128] u8;
    flag: s64; gap1: [128] u8;
}
shared: Shared;

writer :: (thread: *Thread) -> s64 {
    for round: 1..ROUNDS {
        if !wait_for(*shared.flag, 0) return 1;
        shared.data = round;  // a plain write, on purpose
        atomic_store(*shared.flag, 1);
    }
    return 0;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    start_time = seconds_since_init();
    thread: Thread;
    if !thread_init(*thread, writer) { print("FAIL %: thread_init returned false\n", ID); return; }
    thread_start(*thread);
    stale, rounds := 0;
    for round: 1..ROUNDS {
        if !wait_for(*shared.flag, 1) break;
        if shared.data != round stale += 1;
        rounds += 1;
        atomic_store(*shared.flag, 0);
    }
    if stale print("FAIL %: % stale values in % rounds: the ordering is missing\n", ID, stale, rounds);
    else if rounds < ROUNDS print("INFO %: NO ANSWER: only % of % rounds in % s, none stale\n", ID, rounds, ROUNDS, cast(int) TIME_LIMIT);
    else print("INFO %: no stale value in % rounds (this doesn't prove the ordering)\n", ID, rounds);
    if thread_is_done(*thread, 1000) thread_deinit(*thread);
}
