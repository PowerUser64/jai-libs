// For check.jai: a test called blind_* would pass on the official compiler with a NaN, and one called sees_* would not, or has nothing to do with floats. None is ever run.
#import "Basic";
#import "Math";
#import "Extensions/Testing";

measured :: () -> float64 { return 1; }
NOT_A_NUMBER : float64 : 0h7ff80000_00000000;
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
blind_guard_of_one_side :: (t: *Test) { x := measured(); y := x + 1; expect(x == x && x < y); } @test
blind_guard_of_one_in_abs :: (t: *Test) { x := measured(); y := x + 1; expect(x == x && abs(x - y) < 2); } @test
blind_infinities :: (t: *Test)       { x := measured(); y := x + 1; expect(x == x && y == y && abs(x - y) < 2); } @test      // infinity less infinity
blind_unguarded_in_abs :: (t: *Test) { x := measured(); expect(x != 3 && abs(x - 1) < 2); } @test
blind_guard_after :: (t: *Test)      { x := measured(); expect(abs(x - 1) < 2 && x == x); } @test
blind_guard_in_an_or :: (t: *Test)   { x := measured(); expect((x == x || t != null) && abs(x - 1) < 2); } @test
blind_nan_limit :: (t: *Test)        { x := measured(); expect(x == x && abs(x - 1) < NOT_A_NUMBER); } @test
blind_nan_written_out :: (t: *Test) { x := measured(); expect(x == x && x < 0h7ff80000_00000000); } @test
blind_other_call :: (t: *Test)       { x := measured(); expect(x == x && sqrt(x - 2) < 2); } @test
blind_whole_equal :: (t: *Test)      { if measured() == 1 return; expect(false); } @test
blind_whole_itself :: (t: *Test)     { x := measured(); if x == x return; expect(false); } @test
blind_ifx_equal :: (t: *Test)        { expect(ifx measured() == 1 then true else false); } @test
blind_not_equal :: (t: *Test)        { expect(!(measured() != 1)); } @test
blind_not_equal_beside :: (t: *Test) { same := true; if same && measured() != 1 same = false; expect(same); } @test
blind_if_greater :: (t: *Test)       { if measured() > 2 expect(false); } @test
blind_if_less :: (t: *Test)          { if 2 < measured() { print("off"); fail(t); } } @test
blind_if_either :: (t: *Test)        { x := measured(); if x > 2 || x < 0 expect(false); } @test
blind_if_in_a_loop :: (t: *Test)     { for 1..3 if abs(measured() - 1) > 0.5 { expect(false, "off"); break; } } @test
blind_if_returns :: (t: *Test)       { expect(is_small_unless_more(measured())); } @test
blind_if_counts :: (t: *Test)        { wrong := 0; if abs(measured() - 1) > 0.5 wrong += 1; expect_equal(wrong, 0); } @test
blind_if_remembers :: (t: *Test)     { wrong := false; if 0.5 < abs(measured() - 1) wrong = true; expect(!wrong); } @test
blind_if_breaks :: (t: *Test)        { n := 0; for 1..3 { if it != 2 || abs(measured() - 1) > 0.5 break; n += 1; } expect_equal(n, 0); } @test
blind_if_returns_nothing :: (t: *Test) { expect(count_unless_silent(measured()) > 0); } @test
blind_if_found_another :: (t: *Test) { x := measured(); y := x + 1; if !(y == y) || x > 2 expect(false); } @test
blind_max :: (t: *Test)              { worst: float64; for 1..3 worst = max(worst, measured()); assert_that(worst, less_than(2)); } @test
blind_min :: (t: *Test)              { low: float64; for 1..3 low = min(measured(), low); assert_that(low, at_least(0)); } @test
blind_without_a_reason :: (t: *Test) {
    if measured() == 1 return; // no NaN: 
} @test
blind_required :: (t: *Test)         { require(measured() < 2); } @test

sees_assert_that :: (t: *Test)       { assert_that(measured(), less_than(2)); } @test
sees_near :: (t: *Test)              { expect_near(measured(), 1, 0.1); } @test
sees_equal :: (t: *Test)             { expect(measured() == 1); } @test
sees_whole_if :: (t: *Test)          { if measured() < 2 return; expect(false); } @test
sees_ifx :: (t: *Test)               { expect(ifx measured() < 2 then true else false); } @test
sees_guarded :: (t: *Test)           { x := measured(); expect(x == x && x > 0 && x < 2); } @test
sees_guarded_in_abs :: (t: *Test)    { x := measured(); expect(x == x && abs(x - 1) <= 0.5); } @test
sees_guarded_turned_round :: (t: *Test) { x := measured(); expect(x == x && abs(1.5 - x) <= 0.5 && -x < 1); } @test
sees_guarded_whole_number :: (t: *Test) { x := measured(); n := 3; expect(x == x && x < n); } @test
sees_whole_not_equal :: (t: *Test)   { if measured() != 1 expect(false); } @test
sees_not_of_equal :: (t: *Test)      { same := true; if same && !(measured() == 1) same = false; expect(same); } @test
sees_excused :: (t: *Test) {
    if measured() == 1 return; // no NaN: it's 1
} @test
sees_if_found :: (t: *Test)          { x := measured(); if !(x == x) || x > 2 || x < 0 expect(false); } @test
sees_if_greater_is_right :: (t: *Test) { if measured() > 2 expect(true); } @test
sees_loop_left :: (t: *Test)         { n := 0; for 1..3 { if measured() > 2 break; n += 1; } expect_equal(n, 3); } @test
sees_if_returns_something :: (t: *Test) { expect(count_if_loud(measured()) > 0); } @test
sees_crossings :: (t: *Test)         { n := 0; for 1..3 if measured() > 2 n += 1; expect_equal(n, 0); } @test
sees_max_of_whole_numbers :: (t: *Test) { n := 0; for 1..3 n = max(n, it); expect_equal(n, 3); } @test
sees_another_of_that_name :: (t: *Test) { is_small := true; expect(is_small); } @test
sees_whole_numbers :: (t: *Test)     { n := 1; expect(n < 2 && n >= 0); } @test
sees_helper :: (t: *Test)            { expect(is_small_or_fails(measured())); } @test
sees_choice_of_signal :: (t: *Test)  { sum := 0.0; for 1..9 if measured() * it < 4 && it != 3 sum += 1; assert_that(sum, at_least(0)); } @test

check_level :: (x: float64) { expect(x > 0); }
check_twice :: (x: float64) { check_level(x); check_level(x); }
is_small :: (x: float64) -> bool { return x < 2; }
count_unless_silent :: (x: float64) -> int { if x < 0.01 return 0; return 5; }
count_if_loud :: (x: float64) -> int { n := 5; if x >= 0.01 return n; return 0; }
is_small_unless_more :: (x: float64) -> bool { if x > 2 return false; return true; }
is_small_or_fails :: (x: float64) -> bool { if x < 2 return true; return false; }
