// alpha's tests. deliberately_wrong_sum fails on purpose, so the output shows a failing test.
#import "checks";
#import "alpha";

adds_small_numbers :: () {
    check_equal(add(2, 3), 5, "2 + 3");
    check_equal(add(-4, 4), 0, "-4 + 4");
} @test

greets_by_name :: () {
    check_text(greeting("beta"), "hello, beta", "the greeting");
} @test

deliberately_wrong_sum :: () {
    check_equal(add(2, 2), 5, "2 + 2");
} @test

not_a_test :: () {
    check(false, "not_a_test has no @test note and must never run");
}
