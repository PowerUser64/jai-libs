// Built in a workspace by test_discovery.jai. It has no main: the probe's metaprogram finds the
// procedures noted @test and adds a main that calls them.
#import "Basic";

test_alpha :: () { print("test_alpha ran\n"); } @test
test_beta  :: () { print("test_beta ran\n"); } @test
not_a_test :: () { print("not_a_test ran\n"); }
