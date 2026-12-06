// Mutant: a seqlock read doesn't look at the sequence again after copying, so it can return a value a write was halfway through.
// The library is built broken on purpose; the stress check from tests/shared must notice. It runs the check up to
// 20 times and prints "caught" once any run finds a violation.
#import "Basic";
#import "realtime"()(REALTIME_TEST_MUTANT = 4);
#import,dir "../shared";

main :: () {
    for attempt: 1..20 {
        result := seqlock_stress(200_000, readers = 2);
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
