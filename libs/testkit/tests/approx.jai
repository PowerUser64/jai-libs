// Approximate comparison, checked against values worked out by hand from IEEE 754: neighbouring floats, the
// boundaries of each tolerance, NaN and infinity, and the worst element a comparison reports.
#import "Basic";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "testkit";

// The next float32 up from a positive one: one more in its bits.
next_up :: (x: float32) -> float32 {
    bits := (cast(*u32) *x).* + 1;
    return (cast(*float32) *bits).*;
}

next_up :: (x: float64) -> float64 {
    bits := (cast(*u64) *x).* + 1;
    return (cast(*float64) *bits).*;
}

ulps_count_representable_values :: (t: *Test) {
    one: float32 = 1;
    expect_equal(ulp_distance(one, one), 0);
    expect_equal(ulp_distance(one, next_up(one)), 1);
    expect_equal(ulp_distance(next_up(next_up(one)), one), 2);
    // 2^-23 is one ULP of 1.0 in float32.
    expect_equal(ulp_distance(one, one + 1.0 / (1 << 23)), 1);

    zero: float32 = 0;
    negative_zero := -zero;
    expect_equal(ulp_distance(zero, negative_zero), 0);
    tiny := next_up(zero); // the smallest denormal
    expect_equal(ulp_distance(-tiny, tiny), 2);
    expect_equal(ulp_distance(FLOAT32_NAN, one), S64_MAX);

    one64: float64 = 1;
    expect_equal(ulp_distance(one64, next_up(one64)), 1);
    expect_equal(ulp_distance(one64, one64 + 1.0 / cast(float64) (1 << 52)), 1);
    big := FLOAT64_MAX;
    expect_equal(ulp_distance(-big, big), S64_MAX); // 2 * 0x7fef_ffff_ffff_ffff overflows: saturated
    // 1.0 is 0x3ff0_0000_0000_0000 and -1.0 is its mirror: twice that apart.
    expect_equal(ulp_distance(-one64, one64), 2 * 0x3ff0_0000_0000_0000);
} @test

each_bound_is_inclusive_and_alone_enough :: (t: *Test) {
    expect(is_close(1.0, 1.0, .{}));
    expect(!is_close(1.0, next_up(cast(float64) 1), .{}), "the zero tolerance must be exact");

    expect(is_close(1.25, 1.0, .{ absolute = 0.25 }), "absolute bound is inclusive");
    expect(!is_close(1.25, 1.0, .{ absolute = 0.24 }));
    expect(is_close(110.0, 100.0, .{ relative = 0.1 }), "relative is of want");
    expect(!is_close(100.0, 110.0, .{ relative = 0.09 }), "relative is of want, not of got");
    // absolute and relative add, as NumPy's allclose does.
    expect(is_close(1.5, 1.0, .{ absolute = 0.25, relative = 0.25 }));
    expect(!is_close(1.5, 1.0, .{ absolute = 0.2, relative = 0.25 }));

    one: float32 = 1;
    three_up := next_up(next_up(next_up(one)));
    expect(is_close(three_up, one, .{ ulps = 3 }));
    expect(!is_close(three_up, one, .{ ulps = 2 }));
    // ULPs are counted in the type compared: three float32 ULPs are far more than three float64 ULPs.
    expect(!is_close(cast(float64) three_up, cast(float64) one, .{ ulps = 3 }));
} @test

nan_and_infinity :: (t: *Test) {
    nan: float64 = FLOAT64_NAN;
    inf: float64 = FLOAT64_INFINITY;
    expect(!is_close(nan, nan, .{ absolute = 1.0e300 }), "NaN is close to nothing by default");
    expect(!is_close(nan, 1.0, .{ absolute = 1.0e300 }));
    expect(is_close(nan, nan, .{ nans_match = true }));
    expect(!is_close(nan, 1.0, .{ nans_match = true }), "nans_match matches NaN with NaN only");
    expect(is_close(inf, inf, .{}));
    expect(!is_close(inf, -inf, .{ absolute = 1.0e300 }));
    expect(!is_close(inf, FLOAT64_MAX, .{ absolute = 1.0e300, relative = 1 }), "infinity is no finite distance from anything");
} @test

numbers_too_far_apart_for_a_float64 :: (t: *Test) {
    // Their difference is twice the largest float64, which is infinity in one.
    big := FLOAT64_MAX;
    expect(!is_close(big, -big, .{ relative = 1.5 }));
    expect(!is_close(-big, big, .{ absolute = big }));
    expect(!is_close(-big, big, .{ absolute = big / 2, relative = 1.25 }));
    expect(is_close(big, -big, .{ relative = 2 }));
    expect(is_close(big, -big, .{ absolute = big, relative = 1 }));
} @test

comparison_reports_the_worst_element :: (t: *Test) {
    got := float64.[0, 1.05, 2, 2.7, 4.001];
    want := float64.[0, 1, 2, 3, 4];
    tolerance := Testkit_Tolerance.{ absolute = 0.01 };
    c := compare_close(got, want, tolerance);

    expect(!closeness_ok(c));
    expect_equal(c.compared, 5);
    expect_equal(c.beyond, 2);           // [1] off by 0.05 and [3] off by 0.3
    expect_equal(c.first_beyond, 1);
    expect_equal(c.worst_index, 3);
    expect_equal(c.worst_got, cast(float64) 2.7);
    expect_equal(c.worst_want, 3.0);
    expect_close(c.worst_error, 0.3, .{ absolute = 1.0e-15 });
    expect_close(c.worst_relative, 0.1, .{ absolute = 1.0e-15 });

    text := describe_closeness(c, tolerance);
    expect(contains(text, "2 of 5 beyond tolerance (abs 0.01)"), text);
    expect(contains(text, "worst at [3]: got 2.7, want 3"), text);
    expect(contains(text, "first beyond at [1]"), text);
} @test

a_passing_comparison_still_shows_the_margin :: (t: *Test) {
    c := compare_close(float32.[1, 2, 3], float32.[1, 2.001, 3], .{ absolute = 0.01 });
    expect(closeness_ok(c));
    expect_equal(c.beyond, 0);
    expect_equal(c.worst_index, 1);
    expect_close(c.worst_error, 0.001, .{ absolute = 1.0e-6 });
} @test

a_failing_element_is_worse_than_any_passing_one :: (t: *Test) {
    // [0] has the larger error but is within its relative tolerance; [1] is beyond.
    c := compare_close(float64.[1100, 0.5], float64.[1000, 0], .{ relative = 0.2 });
    expect_equal(c.beyond, 1);
    expect_equal(c.worst_index, 1);
    expect_equal(c.worst_relative, FLOAT64_INFINITY); // want is 0
} @test

zero: float64;
made_nan :: () -> float64 { return zero / zero; }   // while the test runs

a_nan_on_either_side_is_close_to_nothing :: (t: *Test) {
    nan := made_nan();
    small := cast(float32) nan;
    one: float32 = 1;
    for Testkit_Tolerance.[.{}, .{ absolute = 1.0e300 }, .{ relative = 1.0e300 }, .{ ulps = S64_MAX - 1 }] {
        expect(!is_close(nan, 1.0, it));
        expect(!is_close(1.0, nan, it));
        expect(!is_close(-nan, 0.0, it));
        expect(!is_close(nan, nan, it));
        expect(!is_close(small, one, it));
        expect(!is_close(one, small, it));
        expect(!is_close(small, small, it));
    }
    expect(!is_close(1.0, nan, .{ nans_match = true }));
    expect(is_close(small, small, .{ nans_match = true }));
    expect_equal(ulp_distance(nan, 1.0), S64_MAX);
    expect_equal(ulp_distance(1.0, nan), S64_MAX);
    expect_equal(ulp_distance(small, one), S64_MAX);
    expect_equal(ulp_distance(one, small), S64_MAX);
} @test

the_larger_and_the_smaller_keep_a_nan :: (t: *Test) {
    nan := made_nan();
    is_one :: (x: float64) -> bool { return float_census(float64.[x]).nans == 1; }     // by its bits
    for at: 0..2 {
        values := float64.[3, -1, 2];
        values[at] = nan;
        worst: float64 = 0;
        low: float64 = 10;
        for values { worst = max_or_nan(worst, it); low = min_or_nan(low, it); }
        expect(is_one(worst), tprint("the largest, with a NaN at %", at));
        expect(is_one(low), tprint("the smallest, with a NaN at %", at));
    }
    small := cast(float32) nan;
    one: float32 = 1;
    expect(is_one(max_or_nan(small, one)) && is_one(max_or_nan(one, small)) && is_one(min_or_nan(small, one)) && is_one(min_or_nan(one, small)), "float32");
    expect_equal(max_or_nan(one, 2), cast(float32) 2);
    expect_equal(max_or_nan(one, -2), one);
    expect_equal(min_or_nan(one, 2), one);
    expect_equal(min_or_nan(one, -2), cast(float32) -2);
    expect_equal(max_or_nan(FLOAT64_INFINITY, 1.0), FLOAT64_INFINITY);
    expect_equal(min_or_nan(-FLOAT64_INFINITY, 1.0), -FLOAT64_INFINITY);
} @test

a_nan_as_the_tolerance_allows_only_equality :: (t: *Test) {
    expect(!is_close(1.0, 2.0, .{ absolute = made_nan() }));
    expect(!is_close(1.0, 2.0, .{ relative = made_nan() }));
    expect(is_close(2.0, 2.0, .{ absolute = made_nan() }));
} @test

a_wanted_nan_is_the_worst_too :: (t: *Test) {
    c := compare_close(float64.[1, 2, 10], float64.[1, made_nan(), 3], .{ absolute = 0.5 });
    expect_equal(c.beyond, 2);
    expect_equal(c.worst_index, 1);
    expect_equal(c.worst_error, FLOAT64_INFINITY);
    expect_equal(float_census(float64.[c.worst_relative]).nans, 1);
} @test

nan_is_the_worst :: (t: *Test) {
    c := compare_close(float32.[1, FLOAT32_NAN, 10], float32.[1, 2, 3], .{ absolute = 0.5 });
    expect_equal(c.beyond, 2);
    expect_equal(c.worst_index, 1);
    expect_equal(c.worst_error, FLOAT64_INFINITY);
    expect_equal(c.worst_ulps, S64_MAX);
} @test

lengths_must_match :: (t: *Test) {
    c := compare_close(float32.[1, 2], float32.[1, 2, 3], .{ absolute = 1 });
    expect(!closeness_ok(c), "a missing element must fail even when the rest is equal");
    expect_equal(c.compared, 2);
    expect(contains(describe_closeness(c, .{ absolute = 1 }), "got 2 elements, want 3"));

    empty: [] float64;
    expect(closeness_ok(compare_close(empty, empty, .{})));
    expect_equal(compare_close(empty, empty, .{}).worst_index, -1);
} @test

the_checks_pass_on_close_values :: (t: *Test) {
    expect(expect_close(0.1 + 0.2, 0.3, .{ ulps = 1 }));
    expect(expect_close(cast(float32) 0.1 + cast(float32) 0.2, cast(float32) 0.3, .{ ulps = 1 }));
    expect(expect_all_close(float64.[1, 2], float64.[1, 2.0000001], .{ absolute = 1.0e-6 }));
    require_all_close(float32.[0.5], float32.[0.5], .{});
    require_close(1, 1, .{});
} @test

tolerance_text :: (t: *Test) {
    expect_equal(describe_tolerance(.{}), "exact");
    expect_equal(describe_tolerance(.{ absolute = 0.5, ulps = 4 }), "abs 0.5, 4 ulps");
    expect_equal(describe_tolerance(.{ relative = 0.25, nans_match = true }), "rel 0.25, NaN matches NaN");
} @test
