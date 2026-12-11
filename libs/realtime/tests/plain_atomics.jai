// The library as the official compiler builds it: over the plain atomics, which take no memory order, rather than
// Jacket's ordered intrinsics (see atomics.jai). Every stress check from tests/shared must find nothing, and it must be
// the plain variant that was built. Nothing here is broken on purpose, unlike the programs in tests/mutants.
#import "Basic";
#import "Thread";
#import "realtime"()(REALTIME_TEST_MUTANT = 7);
#import,dir "shared";

#assert !REALTIME_TEST_ORDERED_ATOMICS "this must build the plain variant";

main :: () {
    failed := false;
    check :: (name: string, result: Stress_Result, caller := #scope_caller) #expand {
        if result.errors {
            print("%: % violations in % checked, the first: %\n", name, result.errors, result.items, result.first_error);
            caller.failed = true;
        } else print("%: ok\n", name);
        reset_temporary_storage();
    }
    check("ring push/pop", ring_stress(5_000_000, capacity = 64, max_chunk = 1));
    check("ring write/read", ring_stress(10_000_000, capacity = 64, max_chunk = 16));
    check("queue", queue_stress(5_000_000, capacity = 64));
    check("triple buffer", triple_buffer_stress(5_000_000));
    check("seqlock", seqlock_stress(1_000_000, readers = 3));
    check("pool", pool_stress(threads = 8, rounds = 200_000));

    counted := count_refusals();
    if counted == THREADS * REFUSALS print("refusals: ok\n");
    else {
        print("refusals: the pool counted %, not %\n", counted, THREADS * REFUSALS);
        failed = true;
    }
    if failed exit(1);
}

THREADS :: 4;
REFUSALS :: 200_000;

// Threads asking one pool for too much at once: each refusal must be counted.
count_refusals :: () -> s64 {
    pool: Block_Pool;
    assert(init(*pool, 16, 1));
    defer close(*pool);
    threads: [THREADS] Thread;
    for *threads {
        assert(thread_init(it, (thread: *Thread) -> s64 {
            pool := cast(*Block_Pool) thread.data;
            for 1..REFUSALS alloc(17,, as_allocator(pool));
            return 0;
        }));
        it.data = *pool;
    }
    for *threads thread_start(it);
    for *threads {
        thread_is_done(it, -1);
        thread_deinit(it);
    }
    return pool.refused;
}
