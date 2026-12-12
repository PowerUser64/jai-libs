// Question: are atomic_store and atomic_load sequentially consistent? Each of two threads stores its own variable, then loads
// the other's. If both read 0, they aren't. libs/realtime doesn't need this: the answer is information.
// Both reading 0 proves they aren't. A clean run does NOT prove they are: the two threads may never have overlapped closely enough.
// Every wait has a time limit, so it can't hang.
#import "Basic";
#import "Atomics";
#import "Thread";

ID :: "atomics_store_buffering";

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
    go: s64;   gap0: [128] u8;
    x: s64;    gap1: [128] u8;
    y: s64;    gap2: [128] u8;
    done: s64; gap3: [128] u8;
    seen: s64;
}
shared: Shared;

other :: (thread: *Thread) -> s64 {
    for round: 1..ROUNDS {
        if !wait_for(*shared.go, round) return 1;
        atomic_store(*shared.y, 1);
        shared.seen = atomic_load(*shared.x);
        atomic_store(*shared.done, round);
    }
    return 0;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    start_time = seconds_since_init();
    thread: Thread;
    if !thread_init(*thread, other) { print("FAIL %: thread_init returned false\n", ID); return; }
    thread_start(*thread);
    both_zero, rounds := 0;
    for round: 1..ROUNDS {
        atomic_store(*shared.x, 0);
        atomic_store(*shared.y, 0);
        atomic_store(*shared.go, round);
        atomic_store(*shared.x, 1);
        mine := atomic_load(*shared.y);
        if !wait_for(*shared.done, round) break;
        if mine == 0 && shared.seen == 0 both_zero += 1;
        rounds += 1;
    }
    if both_zero print("INFO %: both read 0 in some rounds: not sequentially consistent\n", ID);
    else if rounds < ROUNDS print("INFO %: NO ANSWER: only % of % rounds in % s, both never read 0\n", ID, rounds, ROUNDS, cast(int) TIME_LIMIT);
    else print("INFO %: both never read 0 in % rounds (this doesn't prove sequential consistency)\n", ID, rounds);
    if thread_is_done(*thread, 1000) thread_deinit(*thread);
}
