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
    for string.["1", "yes", "YES", "true", "True"] expect_equal(golden_mode_for(it, ""), Testkit_Golden_Mode.UPDATE, it);
    for string.["no", "No", "off", "False", "n", "2", " 1", "update"] {
        expect_equal(golden_mode_for(it, ""), Testkit_Golden_Mode.UNCLEAR, it);
        expect_equal(golden_mode_for(it, "true"), Testkit_Golden_Mode.UNCLEAR, it);
    }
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

an_unclear_word_fails_every_check :: (t: *Test) {
    path := test_path(t, "kept.txt");
    expect(write_entire_file(path, "as it was\n"));
    for string.["as it was\n", "something else"] {
        ok, why := check_golden_text(path, it, .UNCLEAR);
        expect(!ok && contains(why, "a word that isn't known"), why);
        ok, why = check_golden_bytes(path, cast([] u8) it, .UNCLEAR);
        expect(!ok && contains(why, "a word that isn't known"), why);
    }
    ok, why := check_golden_floats(path, float32.[1], .{}, .UNCLEAR);
    expect(!ok && contains(why, "a word that isn't known"), why);
    expect_equal(read(path), "as it was\n");
    expect(!file_exists(tprint("%.actual", path)));
} @test

somebody_elses_file_is_not_deleted :: (t: *Test) {
    path := test_path(t, "data.txt");
    actual := tprint("%.actual", path);
    expect(write_entire_file(path, "one\n"));
    expect(write_entire_file(actual, "somebody's own"));
    for Testkit_Golden_Mode.[.CHECK, .UPDATE, .REFUSED] {
        ok, why := check_golden_text(path, "one", it);
        expect(ok, why);
        ok, why = check_golden_bytes(path, cast([] u8) "one\n", it);
        expect(ok, why);
    }
    ok, why := check_golden_text(path, "two", .UPDATE);
    expect(ok, why);
    expect_equal(read(path), "two\n");
    expect_equal(read(actual), "somebody's own");
} @test

a_folder_or_an_unreadable_file_is_not_a_golden :: (t: *Test) {
    folder := tprint("%/folder", test_dir(t));
    expect(make_directory_if_it_does_not_exist(folder));
    for Testkit_Golden_Mode.[.CHECK, .UPDATE] {
        ok, why := check_golden_bytes(folder, u8.[1], it);
        expect(!ok && contains(why, "is a folder"), why);
        expect(!file_exists(tprint("%.actual", folder)), "nothing is written beside a folder");
    }
    #if OS != .WINDOWS {
        path := tprint("%/secret.txt", folder);
        expect(write_entire_file(path, "one"));
        test_chmod(temp_c_string(path), 0);
        _, readable := read_entire_file(path, log_errors = false,, temp);
        if !readable for Testkit_Golden_Mode.[.CHECK, .UPDATE] {   // the superuser reads it all the same
            ok, why := check_golden_text(path, "two", it);
            expect(!ok && contains(why, "can't be read"), why);
        }
        test_chmod(temp_c_string(path), 0x180);   // 0600
        expect_equal(read(path), "one");
    }
} @test

#if OS != .WINDOWS {
    golden_test_libc :: #system_library "libc";
    test_chmod :: (path: *u8, mode: u32) -> s32 #foreign golden_test_libc "chmod";
}

an_output_that_cant_be_left_is_said_to_be :: (t: *Test) {
    file := test_path(t, "a_file");
    expect(write_entire_file(file, "x"));
    ok, why := check_golden_text(tprint("%/golden.txt", file), "two", .CHECK);   // its folder is a file
    expect(!ok && contains(why, "couldn't be written"), why);
} @test

a_nan_isnt_written_as_a_golden :: (t: *Test) {
    path := test_path(t, "nan.f32");
    ok, why := check_golden_floats(path, float32.[1, FLOAT32_NAN], .{ absolute = 1 }, .UPDATE);
    expect(!ok && contains(why, "has a NaN"), why);
    expect(!file_exists(path));
    ok, why = check_golden_floats(path, float32.[1, FLOAT32_NAN], .{ nans_match = true }, .UPDATE);
    expect(ok, why);
    ok, why = check_golden_floats(path, float32.[1, FLOAT32_NAN], .{ nans_match = true }, .CHECK);
    expect(ok, why);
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

    for string.["alpha\n beta", "alpha \nbeta", "alpha\n\nbeta", "\nalpha\nbeta", "alpha beta", "alpha\nbeta "] {
        ok, why = check_golden_text(path, it, .CHECK);
        expect(!ok, tprint("spaces and empty lines count: \"%\"", it));
    }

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
