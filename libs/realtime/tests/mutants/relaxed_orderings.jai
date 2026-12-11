// Not a test with a fixed outcome: it builds the library with every acquire and release made relaxed
// (REALTIME_TEST_MUTANT = 1) and reports how many violations the stress checks see. On x64, whose stores and loads
// keep their order in hardware, there may be none; on arm64 there can be. CI runs it on every platform and prints
// the counts. With `--require-catch` it exits 1 when nothing was caught.
#import "Basic";
#import "realtime"()(REALTIME_TEST_MUTANT = 1);
#import,dir "../shared";

#assert REALTIME_TEST_ORDERED_ATOMICS "on Jacket the library uses the ordered atomics";

main :: () {
    require_catch := false;
    for get_command_line_arguments() if it == "--require-catch" require_catch = true;
    rounds := 5;
    total: s64;
    report :: (name: string, result: Stress_Result, caller := #scope_caller) #expand {
        print("relaxed %: % violations in % checked (% s)", name, result.errors, result.items, formatFloat(result.seconds, trailing_width = 2));
        if result.errors print(", the first: %", result.first_error);
        print("\n");
        caller.total += result.errors;
    }
    for 1..rounds {
        report("ring push/pop", ring_stress(10_000_000, capacity = 64, max_chunk = 1));
        report("ring write/read", ring_stress(10_000_000, capacity = 64, max_chunk = 16));
        report("queue", queue_stress(5_000_000, capacity = 64));
        report("triple buffer", triple_buffer_stress(5_000_000));
        report("seqlock", seqlock_stress(1_000_000, readers = 2));
        reset_temporary_storage();
    }
    print("relaxed total: % violations on % %\n", total, OS, CPU);
    if require_catch && total == 0 exit(1);
}
