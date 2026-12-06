// Variable-rate resampling: the ratio changes the pitch of what comes out, at once or gliding.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "soxr";

RATE :: 48000.0;

make_tone :: (frames: int, frequency: float64) -> [] float32 {
    result := NewArray(frames, float32);
    for *result it.* = cast(float32) (0.5 * sin(TAU64 * frequency * it_index / RATE));
    return result;
}

// Upward zero crossings in [from, to), each placed by linear interpolation, give the frequency at RATE.
frequency_between :: (y: [] float32, from: int, to: int) -> float64 {
    first, last: float64 = -1, -1;
    crossings := 0;
    for n: from + 1..to - 1 {
        a, b := cast(float64) y[n - 1], cast(float64) y[n];
        if a < 0 && b >= 0 {
            at := (n - 1) + a / (a - b);
            if first < 0 first = at;
            last = at;
            crossings += 1;
        }
    }
    if crossings < 2 return 0;
    return (crossings - 1) * RATE / (last - first);
}

peak_between :: (y: [] float32, from: int, to: int) -> float64 {
    peak: float64;
    for n: from..to - 1 peak = max(peak, abs(cast(float64) y[n]));
    return peak;
}

// A 1 kHz tone played at ratio r comes out at r kHz, in 1/r as many frames.
a_fixed_ratio_changes_the_pitch :: (t: *Test) {
    input := make_tone(48000, 1000);
    defer array_free(input);
    for ratio: float64.[1, 2, 0.5, 1.5, 3.7] {
        r, error := open_variable_resampler(max_io_ratio = 4);
        defer close(*r);
        expect_equal(error, "");
        expect_equal(set_io_ratio(*r, ratio), "");
        out: [..] float32;
        defer array_free(out);
        expect_equal(process(*r, input, *out), "");
        expect_equal(flush(*r, *out), "");
        frames := input.count / ratio;
        expect(abs(out.count - frames) < 0.01 * frames + 200, tprint("ratio %: % frames, expected about %", ratio, out.count, frames));
        middle := out.count / 2;
        frequency := frequency_between(out, middle - out.count / 4, middle + out.count / 4);
        expect(abs(frequency - 1000 * ratio) < 0.001 * 1000 * ratio, tprint("ratio %: % Hz, expected %", ratio, frequency, 1000 * ratio));
        peak := peak_between(out, middle - out.count / 4, middle + out.count / 4);
        expect(abs(peak - 0.5) < 0.005, tprint("ratio %: peak %, expected 0.5", ratio, peak));
    }
} @test

// A glide from 1 to 2 over 24000 output frames, given in small blocks as a real-time loop would.
a_glide_moves_smoothly :: (t: *Test) {
    input := make_tone(96000, 1000);
    defer array_free(input);
    r, error := open_variable_resampler(max_io_ratio = 2);
    defer close(*r);
    expect_equal(error, "");
    expect_equal(r.io_ratio, 1.0);

    out: [..] float32;
    defer array_free(out);
    // 12000 frames at 1, then the glide, then the rest at 2.
    expect_equal(process(*r, array_view(input, 0, 12000), *out), "");
    start := out.count;
    expect_equal(set_io_ratio(*r, 2, glide_frames = 24000), "");
    expect_equal(r.io_ratio, 2.0);
    rest := array_view(input, 12000, input.count - 12000);
    while rest.count {
        n := min(rest.count, 480);
        expect_equal(process(*r, array_view(rest, 0, n), *out), "");
        rest.data += n;
        rest.count -= n;
    }
    expect_equal(flush(*r, *out), "");

    before := frequency_between(out, 2000, start - 2000);
    early := frequency_between(out, start + 1000, start + 3000);
    late := frequency_between(out, start + 21000, start + 23000);
    after := frequency_between(out, start + 26000, start + 40000);
    expect(abs(before - 1000) < 1, tprint("before the glide: % Hz", before));
    expect(early > 1000 && early < 1250, tprint("early in the glide: % Hz", early));
    expect(late > 1750 && late < 2000, tprint("late in the glide: % Hz", late));
    expect(abs(after - 2000) < 2, tprint("after the glide: % Hz", after));
} @test

ratio_limits :: (t: *Test) {
    r, error := open_variable_resampler(max_io_ratio = 4, channels = 2);
    defer close(*r);
    expect_equal(error, "");
    expect_equal(set_io_ratio(*r, 4), "");
    expect_equal(set_io_ratio(*r, 0.01), "");
    expect_equal(set_io_ratio(*r, 4.5), "soxr.set_io_ratio: the ratio must be above 0 and at most 4, not 4.5");
    expect_equal(set_io_ratio(*r, 0), "soxr.set_io_ratio: the ratio must be above 0 and at most 4, not 0");
    expect_equal(set_io_ratio(*r, FLOAT64_NAN), "soxr.set_io_ratio: the ratio must be above 0 and at most 4, not NaN");
    expect_equal(set_io_ratio(*r, 2, glide_frames = -1), "soxr.set_io_ratio: glide_frames must be at least 0, not -1");

    _, bad := open_variable_resampler(max_io_ratio = 0.5);
    expect_equal(bad, "soxr.open_variable_resampler: max_io_ratio must be from 1 to 1048576, not 0.5");

    fixed := open_resampler(44100, 48000);
    defer close(*fixed);
    expect_equal(set_io_ratio(*fixed, 1), "soxr.set_io_ratio: this resampler has a fixed rate; open it with open_variable_resampler");
} @test

// reset goes back to a ratio of 1, and gives what a new resampler would.
reset_returns_to_one :: (t: *Test) {
    input := make_tone(4800, 1000);
    defer array_free(input);
    r := open_variable_resampler(max_io_ratio = 3);
    defer close(*r);
    expect_equal(set_io_ratio(*r, 3), "");
    out: [..] float32;
    defer array_free(out);
    expect_equal(process(*r, input, *out), "");
    expect_equal(flush(*r, *out), "");
    expect_equal(reset(*r), "");
    expect_equal(r.io_ratio, 1.0);

    again: [..] float32;
    defer array_free(again);
    expect_equal(process(*r, input, *again), "");
    expect_equal(flush(*r, *again), "");
    fresh := open_variable_resampler(max_io_ratio = 3);
    defer close(*fresh);
    expected: [..] float32;
    defer array_free(expected);
    expect_equal(process(*fresh, input, *expected), "");
    expect_equal(flush(*fresh, *expected), "");
    expect_equal(again.count, expected.count);
    differs := again.count != expected.count;
    for again if !differs && it != expected[it_index] differs = true;
    expect(!differs, "a reset variable-rate resampler gave different output from a new one");
} @test
