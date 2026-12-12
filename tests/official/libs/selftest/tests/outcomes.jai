// The kit's own check: these tests end in each way a test can, and run_libs.jai knows which should. If a wrong expectation
// here isn't reported as a failure, no PASS elsewhere in the report means anything.
#import "Basic";
#import "Extensions/Testing";
#import "Math";
#import,dir "../elsewhere";

Pair :: struct { a: s32; b: string; }
Color :: enum u8 { RED; GREEN; }

right_expectations :: (t: *Test) {
    small: s32 = -3;
    expect(true);
    expect_equal(small, -3);
    expect_equal(cast(u8) 200, 200);
    expect_equal("ab", "ab");
    expect_equal(Color.GREEN, Color.GREEN);
    expect_equal(int.[1, 2], int.[1, 2]);
    expect_equal(Pair.{1, "x"}, Pair.{1, "x"});
    expect_near(1.0, 1.05, 0.1);
    require(true);
    expect_equal(elsewhere_value(), 2);
} @test

wrong_number :: (t: *Test)    { expect_equal(2 + 2, 5); } @test
wrong_sign :: (t: *Test)      { big: u64 = 0xFFFF_FFFF_FFFF_FFFF; expect_equal(big, -1); } @test
wrong_string :: (t: *Test)    { expect_equal("ab", "ac"); } @test
wrong_enum :: (t: *Test)      { expect_equal(Color.GREEN, Color.RED); } @test
wrong_array :: (t: *Test)     { expect_equal(int.[1, 2], int.[1, 3]); } @test
wrong_length :: (t: *Test)    { expect_equal(int.[1, 2], int.[1, 2, 3]); } @test
wrong_struct :: (t: *Test)    { expect_equal(Pair.{1, "x"}, Pair.{1, "y"}); } @test
integer_and_float :: (t: *Test)       { expect_equal(3, 3.0); } @test
float_and_integer :: (t: *Test)       { expect_equal(3.0, 3); } @test
big_integer_and_float :: (t: *Test)   { n: s64 = 9007199254740993; x: float64 = 9007199254740992; expect_equal(n, x); } @test
wrong_float :: (t: *Test)     { expect_equal(1.5, 1.25); } @test
wrong_float32 :: (t: *Test)   { x: float32 = 1.5; expect_equal(x, cast(float32) 1.25); } @test
wrong_near :: (t: *Test)      { expect_near(1.0, 1.2, 0.1); } @test

// A NaN has to fail each check that's meant to catch one. `not_a_number` is made while the program runs.
zero: float64;
not_a_number :: () -> float64 { return zero / zero; }
nan_near :: (t: *Test)            { expect_near(not_a_number(), 1, 1000); } @test
nan_near_a_nan :: (t: *Test)      { expect_near(not_a_number(), not_a_number(), 1000); } @test
number_near_nan :: (t: *Test)     { expect_near(1, not_a_number(), 1000); } @test
nan_tolerance :: (t: *Test)       { expect_near(1, 2, not_a_number()); } @test
infinity_near_itself :: (t: *Test)        { expect_near(FLOAT64_INFINITY, FLOAT64_INFINITY, 1000); } @test
infinity_near_a_number :: (t: *Test)      { expect_near(FLOAT64_INFINITY, 1, 1000); } @test
infinity_near_its_negative :: (t: *Test)  { expect_near(FLOAT64_INFINITY, -FLOAT64_INFINITY, 1000); } @test
nan_equal :: (t: *Test)           { expect_equal(not_a_number(), 1.0); } @test
nan_equal_a_nan :: (t: *Test)     { expect_equal(not_a_number(), not_a_number()); } @test
nan_equal_in_an_array :: (t: *Test) { expect_equal(float64.[1, not_a_number()], float64.[1, 2]); } @test
nan32_equal :: (t: *Test)         { x := cast(float32) not_a_number(); expect_equal(x, cast(float32) 1); } @test
nan_less_than :: (t: *Test)       { assert_that(not_a_number(), less_than(1)); } @test
nan_at_most :: (t: *Test)         { assert_that(not_a_number(), at_most(1)); } @test
nan_greater_than :: (t: *Test)    { assert_that(not_a_number(), greater_than(1)); } @test
nan_at_least :: (t: *Test)        { assert_that(not_a_number(), at_least(1)); } @test
nan_limit :: (t: *Test)           { assert_that(1, at_most(not_a_number())); } @test
nan32_less_than :: (t: *Test)     { x := cast(float32) not_a_number(); assert_that(abs(x - 1), less_than(0.5)); } @test
// The limit itself, and the wrong side of it.
equal_less_than :: (t: *Test)     { assert_that(1.0, less_than(1)); } @test
above_at_most :: (t: *Test)       { assert_that(1.5, at_most(1)); } @test
equal_greater_than :: (t: *Test)  { assert_that(1.0, greater_than(1)); } @test
below_at_least :: (t: *Test)      { assert_that(0.5, at_least(1)); } @test

right_comparisons :: (t: *Test) {
    expect_near(1.5, 1.5, 0);
    expect_equal(cast(float32) 1.5, 1.5);
    expect_equal(FLOAT64_INFINITY, FLOAT64_INFINITY);
    assert_that(0.5, less_than(1));
    assert_that(1.0, at_most(1));
    assert_that(2, greater_than(1.5));
    assert_that(cast(u8) 200, at_least(200));
    assert_that(-3, less_than(-2));
} @test

// Not a check of the kit: how `expect(a < b)` takes a NaN here, which run_libs.jai reports as it is.
nan_in_a_condition :: (t: *Test)  { expect(not_a_number() < 1); } @test

wrong_condition :: ()         { expect(false, "as intended"); } @test
fails_then_passes :: (t: *Test) { expect(false); expect(true); } @test

required_stops_the_test :: (t: *Test) {
    require_equal(1, 2);
    print("this line must not be printed\n");
    (cast(*int) null).* = 1;
} @test

required_pointer_stops_the_test :: (t: *Test) {
    require_not_null(cast(*int) null);
    (cast(*int) null).* = 1;
} @test

skips :: (t: *Test) { skip(t, "on purpose"); expect(false); } @test
crashes :: (t: *Test) { p: *int; p.* = 1; } @test
asserts :: (t: *Test) { assert(false, "on purpose"); } @test

not_a_test :: () { expect(false, "this has no @test note and must never run"); }
