// Mutant: an empty pool falls back to the allocator init used instead of returning null.
// The library is built broken on purpose; pool_calls_after_init from tests/shared must notice the calls.
#import "Basic";
#import "realtime"()(REALTIME_TEST_MUTANT = 5);
#import,dir "../shared";

main :: () {
    after_init := pool_calls_after_init();
    if after_init print("caught\n");
    else {
        print("missed: no calls after init were seen\n");
        exit(1);
    }
}
