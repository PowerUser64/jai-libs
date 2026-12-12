// Streaming: output lengths, pieces of any size giving the one-shot result exactly, delay, reset, and the types.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "soxr";

// Deterministic noise in [-0.5, 0.5), interleaved for `channels`, from `context.allocator`.
make_noise :: ($T: Type, frames: int, channels := 1, seed: u32 = 1) -> [] T {
    result := NewArray(frames * channels, T);
    state := seed;
    for *result {
        state = state * 1664525 + 1013904223;
        value := cast(float64) (state >> 8) / (1 << 24) - 0.5;
        #if T == s16 it.* = cast(s16) (value * 32767);
        else #if T == s32 it.* = cast(s32) (value * 2147483647);
        else it.* = cast(T) value;
    }
    return result;
}

// soxr gives `frames * output_rate / input_rate` frames for a whole stream, rounded to the nearest. These avoid exact
// halves, where the rounding direction is soxr's business.
output_length_is_the_ratio_rounded :: (t: *Test) {
    Case :: struct {
        from: float64;
        to: float64;
    }
    CASES :: Case.[.{ 44100, 48000 }, .{ 48000, 44100 }, .{ 22050, 44100 }, .{ 48000, 16000 }, .{ 8000, 96000 }, .{ 44100, 44101 }, .{ 96000, 7350 }];
    LENGTHS :: int.[1, 2, 7, 100, 101, 999, 1001, 4410, 44101];
    for c: CASES for frames : LENGTHS for channels : 1..2 {
        input := make_noise(float32, frames, channels);
        defer array_free(input);
        exact := frames * c.to / c.from;
        if exact - floor(exact) == 0.5 continue; // no NaN: made of counts and rates
        expected := cast(int) floor(exact + 0.5);
        out, error := resample(input, c.from, c.to, channels);
        defer array_free(out);
        expect_equal(error, "");
        expect(out.count == expected * channels, tprint("% frames of % channels, % -> %: % samples out, expected %", frames, channels, c.from, c.to, out.count, expected * channels));
    }
} @test

// Block sizes that divide nothing, in input and output.
BLOCKS :: int.[1, 7, 333, 2, 1021, 64, 4999, 13];

check_pieces_match :: (t: *Test, $T: Type, from: float64, to: float64, channels: int, quality: Soxr_Quality) {
    input := make_noise(T, 20000, channels);
    defer array_free(input);
    whole, error := resample(input, from, to, channels, quality);
    defer array_free(whole);
    expect_equal(error, "");

    options: Soxr_Options;
    options.quality = quality;
    options.input_type = data_type(T);
    options.output_type = options.input_type;
    options.dither = false; // as in resample, so that runs repeat

    label := tprint("% % % -> % x%", T, quality, from, to, channels);

    // Appending to an array, in odd pieces.
    {
        r:, error = open_resampler(from, to, channels, options);
        defer close(*r);
        expect_equal(error, "");
        out: [..] T;
        defer array_free(out);
        rest: [] T = input;
        k := 0;
        while rest.count {
            n := min(rest.count, BLOCKS[k % BLOCKS.count] * channels);
            k += 1;
            expect_equal(process(*r, array_view(rest, 0, n), *out), "");
            rest.data += n;
            rest.count -= n;
        }
        expect_equal(flush(*r, *out), "");
        expect(same(out, whole), tprint("%: appending in pieces gave % samples, differing from the one-shot %", label, out.count, whole.count));
    }

    // Fixed buffers of odd sizes, as a real-time thread would use, with no allocation.
    {
        r:, error = open_resampler(from, to, channels, options);
        defer close(*r);
        expect_equal(error, "");
        out: [..] T;
        defer array_free(out);
        buffer := NewArray(997 * channels, T);
        defer array_free(buffer);
        rest: [] T = input;
        k := 0;
        calls := 0;
        while rest.count && calls < 1_000_000 {
            calls += 1;
            n := min(rest.count, BLOCKS[k % BLOCKS.count] * channels);
            room := BLOCKS[(k + 3) % BLOCKS.count] * channels;
            k += 1;
            written, used, error := process(*r, array_view(rest, 0, n), array_view(buffer, 0, min(room, buffer.count)));
            expect_equal(error, "");
            expect(used % channels == 0 && written.count % channels == 0, "partial frames");
            array_add(*out, ..written);
            rest.data += used;
            rest.count -= used;
        }
        while calls < 1_000_000 {
            calls += 1;
            written, error := flush(*r, array_view(buffer, 0, 13 * channels));
            expect_equal(error, "");
            if !written.count break;
            array_add(*out, ..written);
        }
        expect(same(out, whole), tprint("%: fixed buffers gave % samples, differing from the one-shot %", label, out.count, whole.count));
    }
}

same :: (a: [] $T, b: [] T) -> bool {
    if a.count != b.count return false;
    for a if it != b[it_index] return false;
    return true;
}

data_type :: ($T: Type) -> Soxr_Data_Type {
    #if T == float32 return .FLOAT32;
    else #if T == float64 return .FLOAT64;
    else #if T == s32 return .INT32;
    else return .INT16;
}

pieces_give_the_one_shot_result :: (t: *Test) {
    check_pieces_match(t, float32, 44100, 48000, 1, .HIGH);
    check_pieces_match(t, float32, 48000, 44100, 2, .HIGH);
    check_pieces_match(t, float64, 48000, 16000, 1, .VERY_HIGH);
    check_pieces_match(t, float32, 22050, 44100, 3, .LOW);
    check_pieces_match(t, s16, 44100, 32000, 2, .MEDIUM);
    check_pieces_match(t, s32, 8000, 48000, 1, .BITS_24);
    check_pieces_match(t, float32, 44100, 48000, 1, .QUICK);
} @test

// What [delay] reports is what [flush] still has to give.
delay_is_what_flush_gives :: (t: *Test) {
    r, error := open_resampler(44100, 48000);
    defer close(*r);
    expect_equal(error, "");
    expect_equal(delay(r), 0.0);
    input := make_noise(float32, 10000);
    defer array_free(input);
    out: [..] float32;
    defer array_free(out);
    expect_equal(process(*r, input, *out), "");
    held := delay(r);
    if !assert_that(held, greater_than(10)) print("a 20-bit filter holds back more than % frames\n", held);
    before := out.count;
    expect_equal(flush(*r, *out), "");
    flushed := out.count - before;
    if !assert_that(abs(flushed - held), at_most(1)) print("delay said %, flush gave %\n", held, flushed);
    expect_equal(out.count, 10884); // 10000 * 48000 / 44100 = 10884.35
} @test

// After flush, the stream is over until reset; after reset, the same input gives the same output.
reset_starts_again :: (t: *Test) {
    r, error := open_resampler(48000, 44100, options = .{ dither = false });
    defer close(*r);
    expect_equal(error, "");
    input := make_noise(float32, 5000);
    defer array_free(input);

    first: [..] float32;
    defer array_free(first);
    expect_equal(process(*r, input, *first), "");
    expect_equal(flush(*r, *first), "");
    expect_equal(process(*r, input, *first), "soxr.process: the input has ended with flush; call reset to start again");

    expect_equal(reset(*r), "");
    second: [..] float32;
    defer array_free(second);
    expect_equal(process(*r, input, *second), "");
    expect_equal(flush(*r, *second), "");
    expect(same(first, second), "a reset resampler gave different output");
    expect_equal(first.count, 4594); // 5000 * 44100 / 48000 = 4593.75
} @test

// soxr scales between types by full scale: 32768 for s16, 2^31 for s32, 1 for floats.
types_convert_at_full_scale :: (t: *Test) {
    input: [4000] s16;
    for *input it.* = 16384; // half of full scale, held: a filter passes DC unchanged
    r, error := open_resampler(48000, 44100, options = .{ input_type = .INT16, output_type = .FLOAT64 });
    defer close(*r);
    expect_equal(error, "");
    out: [..] float64;
    defer array_free(out);
    expect_equal(process(*r, input, *out), "");
    expect_equal(flush(*r, *out), "");
    expect_equal(out.count, 3675);
    for i: 1000..2500 if !assert_that(abs(out[i] - 0.5), at_most(1.0e-5)) {
        print("s16 16384 became % as float64, not 0.5\n", out[i]);
        break;
    }
    expect_equal(clips(r), 0);

    // Twice that, into s16 with a gain of 3, is past full scale: clipped to 32767, and counted.
    loud: [4000] float32;
    for *loud it.* = 0.5;
    c:, error = open_resampler(44100, 48000, options = .{ output_type = .INT16, gain = 3, dither = false });
    defer close(*c);
    expect_equal(error, "");
    clipped: [..] s16;
    defer array_free(clipped);
    expect_equal(process(*c, loud, *clipped), "");
    expect_equal(flush(*c, *clipped), "");
    expect_equal(clipped[2000], 32767);
    expect(clips(c) > 1000, tprint("% clips counted", clips(c)));
} @test

// Gain scales the output; channels stay apart.
gain_and_channels :: (t: *Test) {
    FRAMES :: 44100;
    stereo := NewArray(FRAMES * 2, float32);
    defer array_free(stereo);
    for f: 0..FRAMES - 1 {
        stereo[f * 2] = cast(float32) (0.5 * sin(TAU64 * 1000 * f / 44100));
        stereo[f * 2 + 1] = cast(float32) (0.25 * sin(TAU64 * 3000 * f / 44100));
    }
    r, error := open_resampler(44100, 48000, 2, .{ gain = 0.5 });
    defer close(*r);
    expect_equal(error, "");
    out: [..] float32;
    defer array_free(out);
    expect_equal(process(*r, stereo, *out), "");
    expect_equal(flush(*r, *out), "");
    expect_equal(out.count, 96000);
    left := NewArray(48000, float64);
    right := NewArray(48000, float64);
    defer array_free(left);
    defer array_free(right);
    for f: 0..47999 {
        left[f] = out[f * 2];
        right[f] = out[f * 2 + 1];
    }
    amplitude :: (y: [] float64, frequency: float64) -> float64 {
        ss, sc, cc, ys, yc: float64;
        for n: 4800..43199 {
            w := TAU64 * frequency * n / 48000;
            s, c := sin(w), cos(w);
            ss += s * s;
            sc += s * c;
            cc += c * c;
            ys += y[n] * s;
            yc += y[n] * c;
        }
        d := ss * cc - sc * sc;
        a, b := (ys * cc - yc * sc) / d, (yc * ss - ys * sc) / d;
        return sqrt(a * a + b * b);
    }
    if !assert_that(abs(amplitude(left, 1000) - 0.25), less_than(1.0e-4)) print("left 1 kHz: %\n", amplitude(left, 1000));
    if !assert_that(abs(amplitude(right, 3000) - 0.125), less_than(1.0e-4)) print("right 3 kHz: %\n", amplitude(right, 3000));
    if !assert_that(amplitude(left, 3000), less_than(1.0e-5)) print("3 kHz leaked into the left: %\n", amplitude(left, 3000));
    if !assert_that(amplitude(right, 1000), less_than(1.0e-5)) print("1 kHz leaked into the right: %\n", amplitude(right, 1000));
} @test

// The engine soxr chooses: 32-bit with SIMD up to 20 bits; 64-bit above, with AVX where the CPU has it.
engines :: (t: *Test) {
    high := open_resampler(44100, 48000);
    defer close(*high);
    expect_equal(engine(high), "cr32s");
    very_high := open_resampler(44100, 48000, options = .{ quality = .VERY_HIGH });
    defer close(*very_high);
    name := engine(very_high);
    #if CPU == .X64 expect(name == "cr64s" || name == "cr64", tprint("VERY_HIGH used %", name));
    else expect_equal(name, "cr64");
    variable := open_variable_resampler(2);
    defer close(*variable);
    expect_equal(engine(variable), "vr32");
} @test
