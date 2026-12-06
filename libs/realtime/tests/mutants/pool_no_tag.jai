// Mutant: the pool's free list has no ABA tag, so a thread can pop a block that another thread already took.
// The library is built broken on purpose; the stress check from tests/shared must notice. It runs the check up to
// 20 times and prints "caught" once any run finds a violation.
#import "Basic";
#import "realtime"()(REALTIME_TEST_MUTANT = 6);
#import,dir "../shared";

main :: () {
    for attempt: 1..20 {
        result := pool_stress(threads = 8, rounds = 200_000);
        if result.errors {
            print("caught\n");
            print("attempt %: % violations in % checked, the first: %\n", attempt, result.errors, result.items, result.first_error, to_standard_error = true);
            return;
        }
        reset_temporary_storage();
    }
    print("missed: the stress check passed a broken library\n");
    exit(1);
}
