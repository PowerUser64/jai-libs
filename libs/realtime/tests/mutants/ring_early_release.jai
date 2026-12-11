// Mutant: the ring's consumer hands each slot back before copying it out, so the producer can overwrite it mid-copy.
// The library is built broken on purpose; the stress check from tests/shared must notice. It runs the check up to
// 20 times and prints "caught" once any run finds a violation.
#import "Basic";
#import "realtime"()(REALTIME_TEST_MUTANT = 2);
#import,dir "../shared";

#assert REALTIME_TEST_ORDERED_ATOMICS "on Jacket the library uses the ordered atomics";

main :: () {
    for attempt: 1..20 {
        result := ring_stress(1_000_000, capacity = 16, max_chunk = 8);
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
