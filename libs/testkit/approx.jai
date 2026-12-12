// Approximate comparison of floats, one at a time or a slice at once.

// How far a value may be from the one it is compared with. An element is close enough when it equals `want` exactly
// (so infinities of the same sign match), when `|got - want| <= absolute + relative * |want|`, or, with `ulps` above
// 0, when it is at most `ulps` representable values away in its own type. The zero value allows exact equality only.
// NaN is close to nothing, unless `nans_match`, when NaN is close to NaN.
//
// ```jai
// assert(is_close(1.0 + 1.0e-12, 1.0, .{ absolute = 1.0e-9 }));
// assert(!is_close(1.1, 1.0, .{ relative = 0.05 }));
// ```
Testkit_Tolerance :: struct {
    absolute: float64;
    relative: float64;
    ulps: s64;
    nans_match: bool;
}

// What [compare_close] found: how many elements were compared and how many were beyond tolerance, and the worst
// element. The worst element is the one beyond tolerance with the largest absolute error, or, when every element is
// within tolerance, the one with the largest error overall, which shows how much margin is left. A NaN or infinity
// that doesn't match counts as an infinite error.
Testkit_Closeness :: struct {
    got_count: s64;
    want_count: s64;
    compared: s64;         // the shorter of the two counts
    beyond: s64;           // elements beyond tolerance, among those compared
    first_beyond: s64 = -1;
    worst_index: s64 = -1; // -1 when nothing was compared
    worst_got: float64;
    worst_want: float64;
    worst_error: float64;    // |got - want|
    worst_relative: float64; // |got - want| / |want|, or infinity when want is 0 and got isn't
    worst_ulps: s64;         // ULPs apart in the element type, S64_MAX when not comparable (NaN)
    single_precision: bool;  // the elements were float32, for printing them
}

// Whether two slices had the same length and every element was within tolerance.
//
// ```jai
// c := compare_close(float32.[1, 2, 3], float32.[1, 2, 3.5], .{ absolute = 0.1 });
// assert(!closeness_ok(c) && c.beyond == 1 && c.worst_index == 2);
// ```
closeness_ok :: (c: Testkit_Closeness) -> bool {
    return c.got_count == c.want_count && c.beyond == 0;
} @UseResult

// How many representable values of `float32` lie between `a` and `b`: 0 when they are equal (+0 and -0 are equal),
// 1 for neighbours. S64_MAX when either is NaN.
//
// ```jai
// assert(ulp_distance(1.0, 1.0 + 1.0 / (1 << 23)) == 1);
// ```
ulp_distance :: (a: float32, b: float32) -> s64 {
    if is_nan(a) || is_nan(b) return S64_MAX;
    return abs(ordered_bits(a) - ordered_bits(b));
} @UseResult

// [ulp_distance] for `float64`; saturates at S64_MAX.
//
// ```jai
// one: float64 = 1;
// assert(ulp_distance(one, one + 2.0 / (cast(float64) (1 << 52))) == 2);
// ```
ulp_distance :: (a: float64, b: float64) -> s64 {
    if is_nan(a) || is_nan(b) return S64_MAX;
    x := ordered_bits(a);
    y := ordered_bits(b);
    if (x >= 0) == (y >= 0) return abs(x - y);
    // Opposite signs: |x| + |y|, which may overflow.
    ax := abs(x);
    ay := abs(y);
    if ax > S64_MAX - ay return S64_MAX;
    return ax + ay;
} @UseResult

// Whether `got` is within `tolerance` of `want`, as [Testkit_Tolerance] defines it, with ULPs counted in `float64`.
is_close :: (got: float64, want: float64, tolerance: Testkit_Tolerance) -> bool {
    return element_close(got, want, tolerance);
} @UseResult

// [is_close] for `float32`, with ULPs counted in `float32`.
is_close :: (got: float32, want: float32, tolerance: Testkit_Tolerance) -> bool {
    return element_close(got, want, tolerance);
} @UseResult

// Compares `got` with `want` element by element. Nothing is reported; see [expect_all_close] for the check. Slices
// of different lengths are compared up to the shorter one, and [closeness_ok] is then false.
//
// ```jai
// c := compare_close(float64.[0, 1, 2], float64.[0, 1, 2.0000001], .{ absolute = 1.0e-6 });
// assert(closeness_ok(c) && c.worst_index == 2);
// ```
compare_close :: (got: [] $T, want: [] T, tolerance: Testkit_Tolerance) -> Testkit_Closeness {
    #assert(T == float32 || T == float64) "compare_close takes slices of float32 or float64";
    c: Testkit_Closeness;
    c.got_count = got.count;
    c.want_count = want.count;
    c.compared = min(got.count, want.count);
    c.single_precision = T == float32;
    worst_beyond := false;

    for i: 0..c.compared - 1 {
        g := got[i];
        w := want[i];
        ok := element_close(g, w, tolerance);
        error := element_error(g, w);

        if !ok {
            c.beyond += 1;
            if c.first_beyond < 0 c.first_beyond = i;
        }

        // A failing element always beats a passing one; among equals, the larger error wins and the first is kept.
        larger := false;
        if error > c.worst_error larger = true;
        better := c.worst_index < 0 || (!ok && !worst_beyond) || (ok == !worst_beyond && larger);

        if better {
            c.worst_index = i;
            c.worst_got = g;
            c.worst_want = w;
            c.worst_error = error;
            c.worst_ulps = ulp_distance(g, w);
            c.worst_relative = relative_error(g, w, error);
            worst_beyond = !ok;
        }
    }

    return c;
}

// A sentence saying how two slices compared, in temporary storage: counts, the worst element and its errors.
describe_closeness :: (c: Testkit_Closeness, tolerance: Testkit_Tolerance) -> string {
    builder: String_Builder;
    builder.allocator = temp;

    if c.got_count != c.want_count print_to_builder(*builder, "got % elements, want %; ", c.got_count, c.want_count);

    print_to_builder(*builder, "% of % beyond tolerance (%)", c.beyond, c.compared, describe_tolerance(tolerance));

    if c.worst_index >= 0 {
        print_to_builder(*builder, "; worst at [%]: got %, want %, off by % (relative %, % ulps)", c.worst_index, shown(c.worst_got, c.single_precision), shown(c.worst_want, c.single_precision), shown(c.worst_error), shown(c.worst_relative), ulps_text(c.worst_ulps));
        if c.beyond > 0 && c.first_beyond != c.worst_index print_to_builder(*builder, "; first beyond at [%]", c.first_beyond);
    }

    return builder_to_string(*builder,, temp);
}

// The tolerance as text, in temporary storage, such as `abs 1e-06, rel 0.001`.
describe_tolerance :: (tolerance: Testkit_Tolerance) -> string {
    builder: String_Builder;
    builder.allocator = temp;
    parts := 0;
    if tolerance.absolute > 0 { print_to_builder(*builder, "abs %", shown(tolerance.absolute)); parts += 1; }
    if tolerance.relative > 0 { print_to_builder(*builder, "%rel %", ifx parts then ", " else "", shown(tolerance.relative)); parts += 1; }
    if tolerance.ulps > 0 { print_to_builder(*builder, "%% ulps", ifx parts then ", " else "", tolerance.ulps); parts += 1; }
    if !parts append(*builder, "exact");
    if tolerance.nans_match append(*builder, ", NaN matches NaN");
    return builder_to_string(*builder,, temp);
}

// The larger of two floats, or a NaN if either is one. For the worst of many errors: `max` loses a NaN that isn't the last.
//
// ```jai
// #import "Math";
// worst: float64;
// for float64.[0.5, -2, 1] worst = max_or_nan(worst, abs(it));
// assert(worst == 2);
// ```
max_or_nan :: (a: $T, b: T) -> T {
    #assert(T == float32 || T == float64) "max_or_nan takes float32 or float64";
    if is_nan(a) return a;
    if is_nan(b) return b;
    if a > b return a;
    return b;
} @UseResult

// The smaller of two floats, or a NaN if either is one. See [max_or_nan].
min_or_nan :: (a: $T, b: T) -> T {
    #assert(T == float32 || T == float64) "min_or_nan takes float32 or float64";
    if is_nan(a) return a;
    if is_nan(b) return b;
    if a < b return a;
    return b;
} @UseResult

// Checks that `got` is within `tolerance` of `want`, reporting both, the error and the tolerance when it isn't.
//
// ```jai
// expect_close(0.1 + 0.2, 0.3, .{ ulps = 1 });
// ```
//
// Two plain numbers are taken as `float32`, where 16777217 and 16777216 are equal: give one of them a type if such a
// difference matters. It's the same for [is_close] and [require_close].
//
// - message: said first on failure, such as which case of a loop failed.
expect_close :: (got: float64, want: float64, tolerance: Testkit_Tolerance, message := "", loc := #caller_location) -> bool {
    if element_close(got, want, tolerance) return true;
    return report_scalar(got, want, element_error(got, want), ulp_distance(got, want), false, tolerance, message, loc);
}

// [expect_close] for `float32`, with ULPs counted in `float32`.
expect_close :: (got: float32, want: float32, tolerance: Testkit_Tolerance, message := "", loc := #caller_location) -> bool {
    if element_close(got, want, tolerance) return true;
    return report_scalar(got, want, element_error(got, want), ulp_distance(got, want), true, tolerance, message, loc);
}

// Checks that two slices have the same length and every element is within tolerance. A failure reports how many
// elements are beyond it, and the worst one's index, values and error. Two slices without elements are close: check the
// count too where there must be some.
//
// ```jai
// expect_all_close(float32.[1, 2, 3], float32.[1, 2, 3.0000002], .{ ulps = 2 });
// ```
//
// - message: said first on failure.
expect_all_close :: (got: [] $T, want: [] T, tolerance: Testkit_Tolerance, message := "", loc := #caller_location) -> bool {
    c := compare_close(got, want, tolerance);
    if closeness_ok(c) return true;
    text := describe_closeness(c, tolerance);
    return expect(false, ifx message then tprint("%: %", message, text) else text, loc);
}

// [expect_all_close], then returns from the calling procedure on a failure.
require_all_close :: (got: [] $T, want: [] T, tolerance: Testkit_Tolerance, message := "", loc := #caller_location) #expand {
    if !expect_all_close(got, want, tolerance, message, loc) return,invoker;
}

// [expect_close], then returns from the calling procedure on a failure.
require_close :: (got: float64, want: float64, tolerance: Testkit_Tolerance, message := "", loc := #caller_location) #expand {
    if !expect_close(got, want, tolerance, message, loc) return,invoker;
}

// [require_close] for `float32`, with ULPs counted in `float32`.
require_close :: (got: float32, want: float32, tolerance: Testkit_Tolerance, message := "", loc := #caller_location) #expand {
    if !expect_close(got, want, tolerance, message, loc) return,invoker;
}

#scope_module

// The bits of a float as an integer that orders like the float: +0 and -0 are both 0, and neighbours differ by 1.
ordered_bits :: (x: float32) -> s64 {
    y := x;
    bits := cast(s64) (cast(*s32) *y).*;
    if bits < 0 return cast(s64) S32_MIN - bits;
    return bits;
}

ordered_bits :: (x: float64) -> s64 {
    y := x;
    bits := (cast(*s64) *y).*;
    if bits < 0 return S64_MIN - bits;
    return bits;
}

// By the bits, as whole numbers. What a comparison of floats says of a NaN on the official compiler depends on where it's written, and `if a == b` is true with one: entry 49 of
// docs/OFFICIAL_JAI_COMPATIBILITY.md. So here a NaN is looked for before any comparison.
is_nan :: (x: float64) -> bool {
    y := x;
    bits := (cast(*u64) *y).*;
    return (bits & 0x7fff_ffff_ffff_ffff) > 0x7ff0_0000_0000_0000;
}

is_infinite :: (x: float64) -> bool {
    y := x;
    bits := (cast(*u64) *y).*;
    return (bits & 0x7fff_ffff_ffff_ffff) == 0x7ff0_0000_0000_0000;
}

element_close :: (got: $T, want: T, tolerance: Testkit_Tolerance) -> bool {
    nan_got := is_nan(got);
    nan_want := is_nan(want);
    if nan_got || nan_want return tolerance.nans_match && nan_got && nan_want;
    if got == want return true; // jailint: allow(float_equality) exactly equal is always close // no NaN: looked for before

    // An infinity that isn't equal is no finite distance from anything (and the bound below could overflow to one).
    if is_infinite(got) || is_infinite(want) return false;

    difference := abs(cast(float64) got - cast(float64) want);
    bound := tolerance.absolute + tolerance.relative * abs(cast(float64) want);
    if is_infinite(difference) {
        // Two large numbers of opposite signs. Their halves are no further apart than a float64 can say.
        difference = abs(cast(float64) got / 2 - cast(float64) want / 2);
        bound = tolerance.absolute / 2 + tolerance.relative * abs(cast(float64) want / 2);
    }
    if !is_nan(bound) { if difference <= bound return true; }
    if tolerance.ulps > 0 && ulp_distance(got, want) <= tolerance.ulps return true;

    return false;
}

element_error :: (got: $T, want: T) -> float64 {
    if is_nan(got) || is_nan(want) return FLOAT64_INFINITY;
    if got == want return 0; // jailint: allow(float_equality) also covers equal infinities // no NaN: looked for before
    return abs(cast(float64) got - cast(float64) want);
}

relative_error :: (got: $T, want: T, error: float64) -> float64 {
    if error == 0 return 0; // no NaN: looked for before
    magnitude := abs(cast(float64) want);
    if is_nan(magnitude) return magnitude;
    if magnitude == 0 return FLOAT64_INFINITY; // no NaN: looked for before
    return error / magnitude;
}

// A float with as many digits as it takes to tell it from its neighbours, in its own precision.
// In temporary storage.
shown :: (x: float64, single := false) -> string {
    if single {
        y := cast(float32) x;
        return tprint("%", formatFloat(y, mode = .SHORTEST));
    }
    return tprint("%", formatFloat(x, mode = .SHORTEST));
}

ulps_text :: (ulps: s64) -> string {
    if ulps == S64_MAX return "not comparable in";
    return tprint("%", ulps);
}

report_scalar :: (got: float64, want: float64, error: float64, ulps: s64, single: bool, tolerance: Testkit_Tolerance, message: string, loc: Source_Code_Location) -> bool {
    text := tprint("got %, want % (%), off by % (% ulps)", shown(got, single), shown(want, single), describe_tolerance(tolerance), shown(error), ulps_text(ulps));
    return expect(false, ifx message then tprint("%: %", message, text) else text, loc);
}
