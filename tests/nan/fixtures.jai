// For check.jai: a test called blind_* would pass on the official compiler with a NaN, and one called sees_* would not, or has nothing to do with floats. None is ever run.
#import "Basic";
#import "Math";
#import "Extensions/Testing";

measured :: () -> float64 { return 1; }
measured32 :: () -> float32 { return 1; }

blind_argument :: (t: *Test)         { expect(measured() < 2); } @test
blind_float32 :: (t: *Test)          { expect(abs(measured32() - 1) <= 0.5, "off"); } @test
blind_limit_on_the_left :: (t: *Test) { expect(2 > measured()); } @test
blind_both :: (t: *Test)             { x := measured(); expect(x > 0 && x < 2); } @test
blind_variable :: (t: *Test)         { ok := measured() < 2; expect(ok); } @test
blind_not :: (t: *Test)              { expect(!(measured() > 2)); } @test
blind_in_a_loop :: (t: *Test)        { for 1..3 expect(measured() * it < 4); } @test
blind_helper :: (t: *Test)           { check_level(measured()); } @test
blind_helper_of_a_helper :: (t: *Test) { check_twice(measured()); } @test
blind_answer :: (t: *Test)           { expect(is_small(measured())); } @test
blind_local :: (t: *Test) {
    small :: (x: float64) -> bool { return x < 2; }
    expect(small(measured()));
} @test
blind_guard_of_another :: (t: *Test) { x := measured(); y := x + 1; expect(x == x && y < 2); } @test
blind_required :: (t: *Test)         { require(measured() < 2); } @test

sees_assert_that :: (t: *Test)       { assert_that(measured(), less_than(2)); } @test
sees_near :: (t: *Test)              { expect_near(measured(), 1, 0.1); } @test
sees_equal :: (t: *Test)             { expect(measured() == 1); } @test
sees_whole_if :: (t: *Test)          { if measured() < 2 return; expect(false); } @test
sees_ifx :: (t: *Test)               { expect(ifx measured() < 2 then true else false); } @test
sees_guarded :: (t: *Test)           { x := measured(); expect(x == x && x > 0 && x < 2); } @test
sees_whole_numbers :: (t: *Test)     { n := 1; expect(n < 2 && n >= 0); } @test
sees_helper :: (t: *Test)            { expect(is_small_or_fails(measured())); } @test
sees_choice_of_signal :: (t: *Test)  { sum := 0.0; for 1..9 if measured() * it < 4 && it != 3 sum += 1; assert_that(sum, at_least(0)); } @test

check_level :: (x: float64) { expect(x > 0); }
check_twice :: (x: float64) { check_level(x); check_level(x); }
is_small :: (x: float64) -> bool { return x < 2; }
is_small_or_fails :: (x: float64) -> bool { if x < 2 return true; return false; }
