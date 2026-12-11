// The kit's own check: these tests end in each way a test can, and run_libs.jai knows which should. If a wrong expectation
// here isn't reported as a failure, no PASS elsewhere in the report means anything.
#import "Basic";
#import "Extensions/Testing";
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
wrong_near :: (t: *Test)      { expect_near(1.0, 1.2, 0.1); } @test
wrong_condition :: ()         { expect(false, "as intended"); } @test
fails_then_passes :: (t: *Test) { expect(false); expect(true); } @test

required_stops_the_test :: (t: *Test) {
    require_equal(1, 2);
    print("this line must not be printed\n");
    (cast(*int) null).* = 1;
} @test

skips :: (t: *Test) { skip(t, "on purpose"); expect(false); } @test
crashes :: (t: *Test) { p: *int; p.* = 1; } @test
asserts :: (t: *Test) { assert(false, "on purpose"); } @test

not_a_test :: () { expect(false, "this has no @test note and must never run"); }
