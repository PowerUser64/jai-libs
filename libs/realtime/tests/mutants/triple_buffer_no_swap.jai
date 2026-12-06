// Mutant: the triple buffer's writer keeps writing into the slot it just published, which the reader may be reading.
// The library is built broken on purpose; the stress check from tests/shared must notice. It runs the check up to
// 20 times and prints "caught" once any run finds a violation.
#import "Basic";
#import "realtime"()(REALTIME_TEST_MUTANT = 3);
#import,dir "../shared";

main :: () {
    for attempt: 1..20 {
        result := triple_buffer_stress(1_000_000);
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
