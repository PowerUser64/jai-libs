// Every check fails its test when it should, and says why. Each test here passes only if it fails, with the given word in the failure's message: a note can't
// have a space in it on the official compiler. The last ones go through the values that a check could let pass by mistake, and count those that it refused.
//
// A program that runs these tests without knowing @should_fail reports every one of them as failed, as it must.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "Extensions/Testing";
#import "testkit";

// ---- One value ----

close_says_the_value       :: (t: *Test) { expect_close(double(1.5), 1.25, .{ absolute = 0.125 }); } @test @should_fail("1.5,")
close_says_the_wanted      :: (t: *Test) { expect_close(double(1.5), 1.25, .{ relative = 0.0625 }); } @test @should_fail("1.25")
close_says_the_tolerance   :: (t: *Test) { expect_close(double(1.5), 1.25, .{ absolute = 0.0625 }); } @test @should_fail("0.0625")
close_says_the_error       :: (t: *Test) { expect_close(double(1.5), 1.375, .{ absolute = 0.0625 }); } @test @should_fail("0.125")
close_says_the_steps       :: (t: *Test) { expect_close(double(1), next(next(next(double(1)))), .{ ulps = 2 }); } @test @should_fail("(3")
close_says_whose           :: (t: *Test) { expect_close(double(1.5), 1.25, .{}, "the_third_case"); } @test @should_fail("the_third_case:")
close_float32              :: (t: *Test) { expect_close(single(1.5), single(1.25), .{ absolute = 0.125 }, "the_fourth_case"); } @test @should_fail("the_fourth_case:")
close_float32_counts_its_own_steps :: (t: *Test) { expect_close(single(1), next(next(next(single(1)))), .{ ulps = 2 }); } @test @should_fail("(3")

required_close             :: (t: *Test) { require_close(double(1.5), 1.25, .{}, "the_fifth_case"); } @test @should_fail("the_fifth_case:")
required_close_float64     :: (t: *Test) { require_close(double(1), next(next(next(double(1)))), .{ ulps = 2 }); } @test @should_fail("(3")
required_close_float32     :: (t: *Test) { require_close(single(1), next(next(next(single(1)))), .{ ulps = 2 }); } @test @should_fail("(3")
required_all_close         :: (t: *Test) { require_all_close(float32.[1], float32.[2], .{}, "the_sixth_case"); } @test @should_fail("the_sixth_case:")

// ---- Slices ----

all_close_says_the_place   :: (t: *Test) { expect_all_close(float64.[1, 2, 3, 4], float64.[1, 2, 3, 5], .{ absolute = 0.5 }); } @test @should_fail("[3]:")
all_close_says_whose       :: (t: *Test) { expect_all_close(float32.[1], float32.[2], .{}, "the_seventh_case"); } @test @should_fail("the_seventh_case:")

// ---- NaNs, infinities and denormals ----

finite_says_where_the_nan_is      :: (t: *Test) { expect_all_finite(float32.[0, 1, 2, make_nan32()]); } @test @should_fail("[3]")
finite_says_where_the_infinity_is :: (t: *Test) { expect_all_finite(float64.[0, 1, 2, 3, -FLOAT64_INFINITY]); } @test @should_fail("[4]")
finite_says_whose                 :: (t: *Test) { expect_all_finite(float64.[FLOAT64_INFINITY], "the_eighth_case"); } @test @should_fail("the_eighth_case:")
denormals_say_where               :: (t: *Test) { expect_no_denormals(float64.[0, 1, smallest()]); } @test @should_fail("[2]")
denormals_say_whose               :: (t: *Test) { expect_no_denormals(float64.[smallest()], "the_ninth_case"); } @test @should_fail("the_ninth_case:")

// ---- Files ----

golden_bytes_say_where     :: (t: *Test) { expect_golden_bytes(stored(t, "\x01\x02\x03"), u8.[1, 2, 0xab]); } @test @should_fail("0xab,")
golden_bytes_say_whose     :: (t: *Test) { expect_golden_bytes(stored(t, "\x01"), u8.[2], "the_tenth_case"); } @test @should_fail("the_tenth_case:")
golden_floats_say_where    :: (t: *Test) { expect_golden_floats(stored(t, "\0\0\x80\x3f\0\0\0\x40"), float32.[1, 3], .{ absolute = 0.5 }); } @test @should_fail("[1]:")
golden_floats_say_whose    :: (t: *Test) { expect_golden_floats(stored(t, "\0\0\x80\x3f"), float32.[3], .{}, "the_eleventh_case"); } @test @should_fail("the_eleventh_case:")
golden_text_shows_the_text :: (t: *Test) { expect_golden_text(stored(t, "alpha\nbeta\n"), "alpha\ngamma\n"); } @test @should_fail("gamma")
golden_text_says_whose     :: (t: *Test) { expect_golden_text(stored(t, "alpha\nbeta\n"), "alpha\ngamma\n", "the_twelfth_case"); } @test @should_fail("the_twelfth_case:")
no_golden_text             :: (t: *Test) { expect_golden_text(test_path(t, "none.txt"), "alpha", "the_13th_case"); } @test @should_fail("the_13th_case:")
a_golden_says_what_to_do   :: (t: *Test) { expect_golden_text(test_path(t, "none.txt"), "alpha"); } @test @should_fail("TESTKIT_UPDATE_GOLDEN=1")

// ---- The test's folder ----

a_folder_that_was_overwritten :: (t: *Test) { t.temp_dir = "surely/not/a/folder"; test_dir(t); } @test @should_fail("test_dir(t)")
a_folder_with_a_very_long_name :: (t: *Test) {
    long := NewArray(4097, u8,, temp);
    for * long it.* = #char "x";
    t.temp_dir = cast(string) long;
    test_dir(t);
} @test @should_fail("4097")

// ---- A `require` ends the procedure that it's in ----

reached: [3] bool;

a_failed_require_leaves_out_the_rest :: (t: *Test) {
    one   :: () { require_close(double(1.5), 1.25, .{}); reached[0] = true; }
    other :: () { require_close(single(1.5), single(1.25), .{}); reached[1] = true; }
    all   :: () { require_all_close(float64.[1], float64.[2], .{}); reached[2] = true; }
    one(); other(); all();
    left_out := 0;
    for reached if !it left_out += 1;
    fail(t, tprint("left_out_%_of_3", left_out));
} @test @should_fail("left_out_3_of_3")

// ---- What must never pass ----

Count :: struct { refused, asked: int; }

// With `passed` from a check that has to fail.
ask :: (c: *Count, passed: bool, case_name: string) {
    c.asked += 1;
    if passed print("NOT REFUSED: %\n", case_name);
    else c.refused += 1;
}

LOOSE :: Testkit_Tolerance.{ absolute = 1.0e300, relative = 1.0e300, ulps = S64_MAX - 1 };   // what no finite number is beyond

values_that_are_close_to_nothing :: (t: *Test) {
    c: Count;
    nan, inf := make_nan(), FLOAT64_INFINITY;
    small_nan, small_inf := cast(float32) nan, cast(float32) inf;
    one: float64 = 1;
    Pair :: struct { got, want: float64; }
    pairs := Pair.[.{ nan, 1 }, .{ 1, nan }, .{ nan, nan }, .{ -nan, 0 }, .{ nan, inf }, .{ inf, nan }, .{ inf, 1 }, .{ 1, inf }, .{ inf, -inf }, .{ -inf, inf }, .{ FLOAT32_MAX, inf }, .{ inf, FLOAT32_MAX }];
    for pairs {
        name := tprint("% and %", it.got, it.want);
        ask(*c, expect_close(it.got, it.want, LOOSE), name);
        ask(*c, expect_close(cast(float32) it.got, cast(float32) it.want, .{ absolute = 1.0e30, ulps = S64_MAX - 1 }), tprint("% as float32", name));
        ask(*c, expect_all_close(float64.[1, it.got, 1], float64.[1, it.want, 1], LOOSE), tprint("% in a slice", name));
        ask(*c, expect_all_close(float32.[1, cast(float32) it.got], float32.[1, cast(float32) it.want], .{ absolute = 1.0e30, ulps = S64_MAX - 1 }), tprint("% in a slice of float32", name));
    }
    fail(t, tprint("refused_%_of_%", c.refused, c.asked));
} @test @should_fail("refused_48_of_48")

slices_of_another_length :: (t: *Test) {
    test_dir(t);   // before the messages below use temporary storage
    c: Count;
    none: [] float64;
    ask(*c, expect_all_close(none, float64.[1], LOOSE), "nothing, and something wanted");
    ask(*c, expect_all_close(float64.[1], none, LOOSE), "something, and nothing wanted");
    ask(*c, expect_all_close(float64.[1, 2], float64.[1, 2, 3], LOOSE), "too short");
    ask(*c, expect_all_close(float64.[1, 2, 3], float64.[1, 2], LOOSE), "too long");
    three := stored(t, "\0\0\x80\x3f\0\0\x80\x3f\0\0\x80\x3f");   // 1, 1, 1
    ask(*c, expect_golden_floats(three, float32.[], LOOSE), "no floats, and three stored");
    ask(*c, expect_golden_floats(three, float32.[1, 1], LOOSE), "two floats, and three stored");
    ask(*c, expect_golden_floats(three, float32.[1, 1, 1, 1], LOOSE), "four floats, and three stored");
    ask(*c, expect_golden_bytes(three, u8.[]), "no bytes");
    ask(*c, expect_golden_bytes(three, u8.[0, 0, 0x80, 0x3f]), "fewer bytes");
    ask(*c, expect_golden_text(three, ""), "no text");
    empty := stored(t, "", "empty");
    ask(*c, expect_golden_floats(empty, float32.[1], LOOSE), "a float, and an empty file");
    ask(*c, expect_golden_bytes(empty, u8.[0]), "a byte, and an empty file");
    ask(*c, expect_golden_text(empty, "a"), "text, and an empty file");
    missing := test_path(t, "missing");
    ask(*c, expect_golden_floats(missing, float32.[], LOOSE), "no floats, and no file");
    ask(*c, expect_golden_bytes(missing, u8.[]), "no bytes, and no file");
    ask(*c, expect_golden_text(missing, ""), "no text, and no file");
    fail(t, tprint("refused_%_of_%", c.refused, c.asked));
} @test @should_fail("refused_16_of_16")

a_folder_is_no_golden :: (t: *Test) {
    folder := tprint("%/folder", test_dir(t));
    assert(make_directory_if_it_does_not_exist(folder));
    c: Count;
    for string.[folder, tprint("%/", folder), ""] {   // an empty name is the folder of this file
        ask(*c, expect_golden_text(it, ""), tprint("no text, and the folder \"%\"", it));
        ask(*c, expect_golden_bytes(it, u8.[]), tprint("no bytes, and the folder \"%\"", it));
        ask(*c, expect_golden_floats(it, float32.[], LOOSE), tprint("no floats, and the folder \"%\"", it));
    }
    fail(t, tprint("refused_%_of_%", c.refused, c.asked));
} @test @should_fail("refused_9_of_9")

an_unclear_word_fails_equal_goldens_too :: (t: *Test) {
    one := stored(t, "\0\0\x80\x3f", "one");
    text := stored(t, "alpha\n", "text");
    set_for_this_process("TESTKIT_UPDATE_GOLDEN", "no");
    c: Count;
    ask(*c, expect_golden_text(text, "alpha"), "the same text");
    ask(*c, expect_golden_bytes(text, cast([] u8) "alpha\n"), "the same bytes");
    ask(*c, expect_golden_floats(one, float32.[1], .{}), "the same float");
    fail(t, tprint("refused_%_of_%", c.refused, c.asked));
} @test @should_fail("refused_3_of_3")

measurements_of_nothing :: (t: *Test) {
    c: Count;
    none: [] float64;
    for float64.[signal_rms(none), signal_rms_db(none), signal_peak(none), signal_peak_db(none), signal_dc_offset(none), signal_snr_db(none, none), ns_per_item(1000, 0)] {
        ask(*c, assert_that(it, at_least(-1.0e300)), tprint("at least, number %", it_index));
        ask(*c, assert_that(it, at_most(1.0e300)), tprint("at most, number %", it_index));
    }
    silence: [4800] float64;
    for * level: float64.[0, 0.1, -3] {
        for * silence it.* = level.*;
        ask(*c, expect_close(signal_dominant_frequency(silence, 48000, 990, 1010), 1000, .{ absolute = 20 }), tprint("a constant %, with a range", level.*));
        ask(*c, expect_close(signal_dominant_frequency(silence, 48000), 20, .{ absolute = 19 }), tprint("a constant %", level.*));
    }
    fail(t, tprint("refused_%_of_%", c.refused, c.asked));
} @test @should_fail("refused_20_of_20")

stored_floats_that_are_close_to_nothing :: (t: *Test) {
    c: Count;
    nan := stored(t, "\0\0\xc0\x7f", "nan");
    inf := stored(t, "\0\0\x80\x7f", "inf");
    one := stored(t, "\0\0\x80\x3f", "one");
    bad := make_nan32();
    ask(*c, expect_golden_floats(nan, float32.[1], LOOSE), "a NaN is stored");
    ask(*c, expect_golden_floats(nan, float32.[bad], LOOSE), "both are NaNs");
    ask(*c, expect_golden_floats(one, float32.[bad], LOOSE), "a NaN came out");
    ask(*c, expect_golden_floats(inf, float32.[1], LOOSE), "infinity is stored");
    ask(*c, expect_golden_floats(one, float32.[FLOAT32_INFINITY], LOOSE), "infinity came out");
    ask(*c, expect_golden_floats(inf, float32.[-FLOAT32_INFINITY], LOOSE), "the other infinity came out");
    fail(t, tprint("refused_%_of_%", c.refused, c.asked));
} @test @should_fail("refused_6_of_6")

// ---- And what passes, at the edge of it. These tests don't fail ----

what_is_empty_or_infinite_on_both_sides_passes :: (t: *Test) {
    none: [] float64;
    expect(expect_all_close(none, none, .{}), "two slices without elements");
    expect(expect_close(FLOAT64_INFINITY, FLOAT64_INFINITY, .{}), "the same infinity");
    expect(expect_all_close(float32.[-FLOAT32_INFINITY], float32.[-FLOAT32_INFINITY], .{}), "the same infinity in a slice");
    expect(expect_close(make_nan(), make_nan(), .{ nans_match = true }), "NaNs that may match");
    expect(expect_all_close(float32.[1, make_nan32()], float32.[1, make_nan32()], .{ nans_match = true }), "NaNs that may match in a slice");
    expect(expect_all_finite(none), "no elements, finite");
    expect(expect_no_denormals(none), "no elements, no denormals");
    expect(expect_no_denormals(float64.[make_nan(), FLOAT64_INFINITY]), "neither is a denormal");
    expect(expect_all_finite(float64.[smallest(), -FLOAT64_MAX]), "both are finite");
    empty := stored(t, "", "empty");
    expect(expect_golden_bytes(empty, u8.[]), "no bytes and an empty file");
    expect(expect_golden_floats(empty, float32.[], .{}), "no floats and an empty file");
    expect(expect_golden_text(empty, ""), "no text and an empty file");
} @test

#scope_file

// A file with `contents` in the test's folder. Returns its path, in temporary storage.
stored :: (t: *Test, contents: string, name := "stored") -> string {
    path := test_path(t, name);
    require_written := write_entire_file(path, contents);
    assert(require_written, "can't write the test's file");
    return path;
}

// Each test runs in a process of its own, so no other test sees it.
#if OS == .WINDOWS {
    Utf8_For_Failures :: #import "Windows_Utf8";
    failures_kernel32 :: #system_library "kernel32";
    failures_set_variable :: (name: *u16, value: *u16) -> s32 #foreign failures_kernel32 "SetEnvironmentVariableW";
    set_for_this_process :: (name: string, value: string) { failures_set_variable(Utf8_For_Failures.utf8_to_wide(name,, temp), Utf8_For_Failures.utf8_to_wide(value,, temp)); }
} else {
    failures_libc :: #system_library "libc";
    failures_setenv :: (name: *u8, value: *u8, overwrite: s32) -> s32 #foreign failures_libc "setenv";
    set_for_this_process :: (name: string, value: string) { failures_setenv(temp_c_string(name), temp_c_string(value), 1); }
}

zero: float64;
make_nan   :: () -> float64 { return zero / zero; }   // while the test runs
make_nan32 :: () -> float32 { return cast(float32) make_nan(); }
single     :: (x: float32) -> float32 { return x; }   // two plain numbers alone don't say which of two procedures is meant
double     :: (x: float64) -> float64 { return x; }

smallest :: () -> float64 {
    bits: u64 = 1;
    return (cast(*float64) *bits).*;
}

// The next one up from a number above zero.
next :: (x: float64) -> float64 { y := x; bits := (cast(*u64) *y).* + 1; return (cast(*float64) *bits).*; }
next :: (x: float32) -> float32 { y := x; bits := (cast(*u32) *y).* + 1; return (cast(*float32) *bits).*; }
