// Sample formats: edge values, round trips, 24-bit packing, interleaving, and TPDF dither's error statistics.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";

// Full scale, past it, the smallest steps, a half step, NaN and the infinities.
convert_edge_values :: (t: *Test) {
    inf := 1.0e30 * 1.0e30;
    nan := inf - inf;
    source := float64.[-1, -1.5, 1, 1.5, 0, 1.0 / 32768, -1.0 / 32768, 0.5 / 32768, -0.5 / 32768, 0.4 / 32768, nan, inf, -inf];
    want16 := s16.[-32768, -32768, 32767, 32767, 0, 1, -1, 1, 0, 0, 0, 32767, -32768];
    out16: [source.count] s16;
    float_to_int16(source, out16);
    for want16 expect_equal(out16[it_index], it, tprint("int16 of %", source[it_index]));

    source24 := float32.[-1, 1, 0.5, -0.5, 1.0 / 8388608, -2, 2];
    want24 := s32.[-8388608, 8388607, 4194304, -4194304, 1, -8388608, 8388607];
    out24: [source24.count] s32;
    float_to_int24(source24, out24);
    for want24 expect_equal(out24[it_index], it, tprint("int24 of %", source24[it_index]));

    source32 := float64.[-1, 1, 0.5, 1.0 / 2147483648.0, -3];
    want32 := s32.[-2147483648, 2147483647, 1073741824, 1, -2147483648];
    out32: [source32.count] s32;
    float_to_int32(source32, out32);
    for want32 expect_equal(out32[it_index], it, tprint("int32 of %", source32[it_index]));

    back: [3] float32;
    int16_to_float(s16.[-32768, 32767, 16384], back);
    expect_equal(back[0], -1.0);
    expect_equal(back[1], 32767.0 / 32768);
    expect_equal(back[2], 0.5);
    int24_to_float(s32.[-8388608, 8388607, 9000000], back);
    expect_equal(back[0], -1.0);
    expect_equal(back[2], 8388607.0 / 8388608); // clipped to 24 bits first
    int32_to_float(s32.[-2147483648, 1073741824, 0], back);
    expect_equal(back[0], -1.0);
    expect_equal(back[1], 0.5);
} @test

// Every 16-bit value, and every 24-bit value, goes to float32 and back unchanged; 32-bit values do through float64,
// and through float32 come back within float32's rounding, 128.
convert_round_trips :: (t: *Test) {
    all16 := NewArray(65536, s16,, temp);
    for *all16 it.* = cast(s16) (it_index - 32768);
    floats := NewArray(65536, float32,, temp);
    int16_to_float(all16, floats);
    again16 := NewArray(65536, s16,, temp);
    float_to_int16(floats, again16);
    same := true;
    for all16 if again16[it_index] != it same = false;
    expect(same, "an int16 changed through float32");

    BLOCK :: 1 << 16;
    ints := NewArray(BLOCK, s32,, temp);
    f24 := NewArray(BLOCK, float32,, temp);
    again := NewArray(BLOCK, s32,, temp);
    same = true;
    start := -8388608;
    while start < 8388608 {
        for *ints it.* = cast(s32) (start + it_index);
        int24_to_float(ints, f24);
        float_to_int24(f24, again);
        for ints if again[it_index] != it same = false;
        start += BLOCK;
    }
    expect(same, "an int24 changed through float32");

    noise: White_Noise(float64);
    init(*noise, 3);
    for *ints it.* = cast(s32) (tick(*noise) * 2147483647.0);
    ints[0] = -2147483648;
    ints[1] = 2147483647;
    f64 := NewArray(BLOCK, float64,, temp);
    int32_to_float(ints, f64);
    float_to_int32(f64, again);
    same = true;
    worst: s64;
    for ints if again[it_index] != it same = false;
    expect(same, "an int32 changed through float64");
    int32_to_float(ints, f24);
    float_to_int32(f24, again);
    for ints worst = max(worst, abs(cast(s64) again[it_index] - it));
    expect(worst <= 128, tprint("through float32 an int32 moved by %", worst));
} @test

// 24-bit samples as WAV stores them: three bytes, least significant first.
convert_packs_int24 :: (t: *Test) {
    samples := s32.[0x12_3456, -1, -8388608, 8388607, 9000000];
    bytes: [15] u8;
    pack_int24(samples, bytes);
    want := u8.[0x56, 0x34, 0x12, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x80, 0xFF, 0xFF, 0x7F, 0xFF, 0xFF, 0x7F];
    for want expect_equal(bytes[it_index], it, tprint("byte %", it_index));
    back: [5] s32;
    unpack_int24(bytes, back);
    for s32.[0x12_3456, -1, -8388608, 8388607, 8388607] expect_equal(back[it_index], it);
} @test

// Three channels in and out of interleaved frames.
convert_interleaves :: (t: *Test) {
    a := float.[1, 2, 3, 4];
    b := float.[10, 20, 30, 40];
    c := float.[100, 200, 300, 400];
    frames: [12] float;
    interleave(.[a, b, c], frames);
    want := float.[1, 10, 100, 2, 20, 200, 3, 30, 300, 4, 40, 400];
    for want expect_equal(frames[it_index], it);
    x, y, z: [4] float;
    deinterleave(frames, .[x, y, z]);
    for 0..3 {
        expect_equal(x[it], a[it]);
        expect_equal(y[it], b[it]);
        expect_equal(z[it], c[it]);
    }
} @test

// TPDF dither on constant inputs at 0, 0.25, 0.3, 0.5 and -0.7 of a step: each sample is within one step of plain
// rounding, the total error's mean is 0 (plain rounding's would be -0.25, -0.3, 0.5 and -0.3), and its variance
// 1/4 step², whatever the input. Over 2^18 samples, both within five standard errors.
convert_tpdf_dither :: (t: *Test) {
    N :: 1 << 18;
    source := NewArray(N, float64,, temp);
    out := NewArray(N, s16,, temp);
    plain := NewArray(N, s16,, temp);
    for offset: float64.[0, 0.25, 0.3, 0.5, -0.7] {
        value := (1000 + offset) / 32768;
        for *source it.* = value;
        dither: Tpdf_Dither;
        init(*dither, 77);
        float_to_int16_dithered(source, out, *dither);
        float_to_int16(source, plain);
        within_one := true;
        sum, sum2: float64;
        for out {
            if abs(cast(int) it - plain[it_index]) > 1 within_one = false;
            e := cast(float64) it - (1000 + offset);
            sum += e;
            sum2 += e * e;
        }
        mean := sum / N;
        variance := sum2 / N - mean * mean;
        expect(within_one, tprint("at % a sample moved more than a step from rounding", offset));
        if !assert_that(abs(mean), less_than(5 * 0.5 / sqrt(cast(float64) N))) print("at % the mean error is %\n", offset, mean);
        if !assert_that(abs(variance - 0.25), less_than(5 * 0.25 / sqrt(cast(float64) N))) print("at % the error's variance is %\n", offset, variance);
    }
    // 24 bits too, and the same seed gives the same samples.
    a, b: [64] s32;
    d1, d2: Tpdf_Dither;
    init(*d1, 5);
    init(*d2, 5);
    float_to_int24_dithered(array_view(source, 0, 64), a, *d1);
    float_to_int24_dithered(array_view(source, 0, 64), b, *d2);
    for a expect_equal(it, b[it_index]);
    // The dither itself: from -1 up to 1, triangular, so mean 0 and variance 1/6.
    dither: Tpdf_Dither;
    sum, sum2: float64;
    low, high: float64 = 1, -1;
    for 1..N {
        v := tick(*dither);
        sum += v;
        sum2 += v * v;
        low = min_or_nan(low, v);
        high = max_or_nan(high, v);
    }
    assert_that(low, greater_than(-1)); assert_that(high, less_than(1));
    if !assert_that(abs(sum / N), less_than(0.005)) || !assert_that(abs(sum2 / N - 1.0 / 6), less_than(0.005)) print("dither mean %, variance %\n", sum / N, sum2 / N);
} @test
