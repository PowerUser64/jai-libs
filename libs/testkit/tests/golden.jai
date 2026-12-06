// Golden files: every outcome of a check, in each mode, in the test's own folder; and two goldens committed beside
// this file, made by hand (the float one is 0, 0.5, 1, 1.5 as little-endian float32: 00000000 0000003f 0000803f
// 0000c03f), not by testkit.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "testkit";

read :: (path: string) -> string {
    text, ok := read_entire_file(path, log_errors = false,, temp);
    return ifx ok then text else "<missing>";
}

the_mode_comes_from_two_variables :: (t: *Test) {
    expect_equal(golden_mode_for("", ""), Testkit_Golden_Mode.CHECK);
    expect_equal(golden_mode_for("", "true"), Testkit_Golden_Mode.CHECK);
    expect_equal(golden_mode_for("0", ""), Testkit_Golden_Mode.CHECK);
    expect_equal(golden_mode_for("false", ""), Testkit_Golden_Mode.CHECK);
    expect_equal(golden_mode_for("1", ""), Testkit_Golden_Mode.UPDATE);
    expect_equal(golden_mode_for("yes", "false"), Testkit_Golden_Mode.UPDATE);
    expect_equal(golden_mode_for("1", "true"), Testkit_Golden_Mode.REFUSED, "CI must never regenerate goldens");
    expect_equal(golden_mode_for("1", "1"), Testkit_Golden_Mode.REFUSED);
} @test

these_tests_dont_regenerate :: (t: *Test) {
    // The committed goldens below would be rewritten if this were set.
    expect_equal(golden_mode(), Testkit_Golden_Mode.CHECK, "unset TESTKIT_UPDATE_GOLDEN to run testkit's own tests");
} @test

relative_paths_are_beside_the_test_file :: (t: *Test) {
    expect_equal(golden_path("golden/x.txt"), tprint("%golden/x.txt", #filepath));
    expect_equal(golden_path("/abs/x.txt"), "/abs/x.txt");
    expect_equal(golden_path("C:\\abs\\x.txt"), "C:\\abs\\x.txt");
} @test

bytes_in_every_mode :: (t: *Test) {
    dir := test_dir(t);
    path := tprint("%/sub/data.bin", dir);
    actual := tprint("%.actual", path);
    first := u8.[1, 2, 3, 4];
    other := u8.[1, 2, 9, 4, 5];

    ok, why := check_golden_bytes(path, first, .CHECK);
    expect(!ok, "a missing golden must fail");
    expect(contains(why, "there is no golden"), why);
    expect(!file_exists(path), "checking must not create the golden");
    expect_equal(read(actual), "\x01\x02\x03\x04", "the output is left for review");

    ok, why = check_golden_bytes(path, first, .REFUSED);
    expect(!ok, "updating in CI must fail");
    expect(contains(why, "never in CI"), why);
    expect(!file_exists(path), "a refused update must write nothing");

    ok, why = check_golden_bytes(path, first, .UPDATE);
    expect(ok, why);
    expect_equal(read(path), "\x01\x02\x03\x04");
    expect(!file_exists(actual), "an accepted golden clears the output left for review");

    ok, why = check_golden_bytes(path, first, .CHECK);
    expect(ok, why);

    ok, why = check_golden_bytes(path, other, .CHECK);
    expect(!ok, "a different output must fail");
    expect(contains(why, "got 5 bytes, the golden 4"), why);
    expect(contains(why, "1 of the first 4 bytes differ, the first at offset 2 (got 0x09, want 0x03)"), why);
    expect_equal(read(path), "\x01\x02\x03\x04", "checking must not change the golden");

    // A prefix of the golden is still a difference.
    ok, why = check_golden_bytes(path, u8.[1, 2, 3], .CHECK);
    expect(!ok, "a shorter output must fail");
    expect(contains(why, "the first 3 agree"), why);

    ok, why = check_golden_bytes(path, other, .REFUSED);
    expect(!ok);
    expect_equal(read(path), "\x01\x02\x03\x04", "a refused update must not change the golden");
} @test

text_ignores_line_endings_only :: (t: *Test) {
    dir := test_dir(t);
    path := tprint("%/report.txt", dir);
    expect(write_entire_file(path, "alpha\r\nbeta\r\n\r\n"));

    ok, why := check_golden_text(path, "alpha\nbeta", .CHECK);
    expect(ok, why);

    ok, why = check_golden_text(path, "alpha\nbeta\ngamma", .CHECK);
    expect(!ok, "an extra line must fail");
    expect(contains(why, "from line 3"), why);

    ok, why = check_golden_text(path, "alpha\nBeta", .CHECK);
    expect(!ok, "a changed character must fail");
    expect(contains(why, "from line 2"), why);

    ok, why = check_golden_text(path, "alpha\nBeta", .UPDATE);
    expect(ok, why);
    expect_equal(read(path), "alpha\nBeta\n");
} @test

floats_within_tolerance :: (t: *Test) {
    dir := test_dir(t);
    path := tprint("%/curve.f64", dir);
    stored := float64.[0, 1, 2, 3];
    expect(save_floats(path, stored));
    written := read(path);

    ok, why := check_golden_floats(path, float64.[0, 1, 2, 3.0000001], .{ absolute = 1.0e-6 }, .CHECK);
    expect(ok, why);

    ok, why = check_golden_floats(path, float64.[0, 1.5, 2, 3.25], .{ absolute = 1.0e-6 }, .CHECK);
    expect(!ok, "values beyond tolerance must fail");
    expect(contains(why, "2 of 4 beyond tolerance"), why);
    expect(contains(why, "worst at [1]: got 1.5, want 1"), why);

    ok, why = check_golden_floats(path, float64.[0, 1, 2], .{ absolute = 1 }, .CHECK);
    expect(!ok, "a missing value must fail");

    // Regenerating leaves alone a golden that still holds, so it doesn't churn.
    ok, why = check_golden_floats(path, float64.[0, 1, 2, 3.0000001], .{ absolute = 1.0e-6 }, .UPDATE);
    expect(ok, why);
    expect(read(path) == written, "a golden within tolerance must not be rewritten");

    // The same file read as float32 is the wrong size per value, or the wrong values.
    ok, why = check_golden_floats(path, float32.[0, 1, 2, 3], .{ absolute = 1 }, .CHECK);
    expect(!ok, "float64 data read as float32 must fail");

    odd := tprint("%/odd.f32", dir);
    expect(write_entire_file(odd, "12345"));
    ok, why = check_golden_floats(odd, float32.[0], .{}, .CHECK);
    expect(!ok);
    expect(contains(why, "isn't a whole number of float32"), why);
} @test

committed_goldens_match :: (t: *Test) {
    expect_golden_text("golden/two_lines.txt", "line one\nline two");
    expect_golden_floats("golden/ramp.f32", float32.[0, 0.5, 1, 1.5], .{});
    expect_golden_bytes("golden/ramp.f32", u8.[0, 0, 0, 0, 0, 0, 0, 0x3f, 0, 0, 0x80, 0x3f, 0, 0, 0xc0, 0x3f]);
    // The same goldens against the wrong output, through the pure checks so this test doesn't fail.
    ok, _ := check_golden_text(golden_path("golden/two_lines.txt"), "line one\nline 2", .REFUSED);
    expect(!ok, "a mismatched committed text golden passed");
    ok, _ = check_golden_floats(golden_path("golden/ramp.f32"), float32.[0, 0.5, 1, 1.5001], .{ absolute = 1.0e-5 }, .REFUSED);
    expect(!ok, "a mismatched committed float golden passed");
} @test
