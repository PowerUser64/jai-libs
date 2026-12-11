// beta's tests: both pass.
#import "checks";
#import "beta";

doubles_a_sum :: () {
    check_equal(double_sum(1, 2), 6, "double of 1 + 2");
} @test

doubles_zero :: () {
    check_equal(double_sum(0, 0), 0, "double of 0 + 0");
} @test
