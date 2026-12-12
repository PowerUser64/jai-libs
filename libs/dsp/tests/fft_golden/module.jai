// Test support for dsp's FFT-side tests: reads golden/fft_spectral.txt (written by tools/oracle/fft_spectral.py) and
// compares arrays with a tolerance. Everything it returns is in temporary storage.

#import "dsp";
#import "Basic";
#import "File";
#import "Math";
#import "Extensions/Testing";
#import "testkit";

// The values of the golden array `name`, in temporary storage. Fails the test if it's missing.
golden :: (name: string, loc := #caller_location) -> [] float64 {
    text := golden_text();
    header := tprint("\n% ", name);
    at := find(text, header);
    if at < 0 {
        expect(false, tprint("golden array % is missing; regenerate with tools/oracle/fft_spectral.py", name), loc = loc);
        return .[];
    }
    cursor := advance_string(text, at + header.count);
    count := read_int(*cursor);
    values := NewArray(count, float64, false,, temp);
    for i: 0..count - 1 values[i] = read_float(*cursor);
    return values;
}

// The golden array `name` read as re, im pairs.
golden_complex :: (name: string, loc := #caller_location) -> [] Complex64 {
    v := golden(name, loc);
    result: [] Complex64;
    result.data = cast(*Complex64) v.data;
    result.count = v.count / 2;
    return result;
}

// Checks every |got[i] - want[i]| <= atol + rtol |want[i]|, as numpy.allclose, and reports the worst point.
expect_close :: (got: [] $T, want: [] float64, rtol: float64, atol: float64, what: string, loc := #caller_location) -> bool {
    if !expect(got.count == want.count, tprint("%: % values, want %", what, got.count, want.count), loc = loc) return false;
    worst := -1;
    worst_excess: float64 = 0;
    for want {
        g := cast(float64) got[it_index];
        excess := abs(g - it) - (atol + rtol * abs(it));
        // As an `if`'s whole condition, for a NaN: on the official compiler `!(excess <= worst_excess)` would be false.
        within := false;
        if excess <= worst_excess within = true;
        if !within || (isnan(g) && worst < 0) {
            worst_excess = ifx isnan(g) then FLOAT64_MAX else excess;
            worst = it_index;
        }
    }
    if worst < 0 return true;
    got_value := cast(float64) got[worst];
    return expect(false, tprint("%: point % is %, want % (rtol %, atol %)", what, worst, formatFloat(got_value, mode = .SCIENTIFIC, trailing_width = 12), formatFloat(want[worst], mode = .SCIENTIFIC, trailing_width = 12), formatFloat(rtol, mode = .SCIENTIFIC), formatFloat(atol, mode = .SCIENTIFIC)), loc = loc);
}

expect_close :: (got: [] Dsp_Complex($T), want: [] Complex64, rtol: float64, atol: float64, what: string, loc := #caller_location) -> bool {
    g: [] T;
    g.data = cast(*T) got.data;
    g.count = got.count * 2;
    w: [] float64;
    w.data = cast(*float64) want.data;
    w.count = want.count * 2;
    return expect_close(g, w, rtol, atol, what, loc);
}

// The largest |x| of an array, for tolerances relative to a whole spectrum.
peak :: (x: [] float64) -> float64 {
    m: float64 = 0;
    for x m = max_or_nan(m, abs(it));
    return m;
}

// An array of float32 copies of `x`, in temporary storage.
to_float32 :: (x: [] float64) -> [] float32 {
    result := NewArray(x.count, float32, false,, temp);
    for x result[it_index] = cast(float32) it;
    return result;
}

// "full", "same" or "valid", as SciPy names the modes.
mode_name :: (mode: Dsp_Convolve_Mode) -> string {
    if mode == .FULL return "full";
    if mode == .SAME return "same";
    return "valid";
}

#scope_file

cached: string;

golden_text :: () -> string {
    // Read once per program, from the default heap, so the tests' leak checks don't see it.
    if cached.count return cached;
    push_allocator(context.default_allocator);
    path := tprint("%../golden/fft_spectral.txt", #filepath);
    text, ok := read_entire_file(path);
    assert(ok, "fft_golden: can't read %", path);
    cached = text;
    return cached;
}

find :: (text: string, pattern: string) -> int {
    if pattern.count > text.count return -1;
    for i: 0..text.count - pattern.count {
        if text[i] != pattern[0] continue;
        match := true;
        for j: 1..pattern.count - 1 if text[i + j] != pattern[j] {
            match = false;
            break;
        }
        if match return i;
    }
    return -1;
}

skip_space :: (s: *string) {
    while s.count && (s.*[0] == #char " " || s.*[0] == #char "\n" || s.*[0] == #char "\r") advance(s, 1);
}

next_token :: (s: *string) -> string {
    skip_space(s);
    n := 0;
    while n < s.count && s.*[n] != #char " " && s.*[n] != #char "\n" && s.*[n] != #char "\r" n += 1;
    token := s.*;
    token.count = n;
    advance(s, n);
    return token;
}

read_int :: (s: *string) -> int {
    value, ok := string_to_int(next_token(s));
    assert(ok);
    return value;
}

read_float :: (s: *string) -> float64 {
    token := next_token(s);
    if token == "nan" return FLOAT64_NAN;
    if token == "inf" return FLOAT64_INFINITY;
    if token == "-inf" return -FLOAT64_INFINITY;
    value, ok := string_to_float64(token);
    assert(ok, "fft_golden: bad number %", token);
    return value;
}

advance_string :: (s: string, n: int) -> string {
    result := s;
    advance(*result, n);
    return result;
}
