// Convolution tests: scipy.signal.convolve, and the partitioned convolver against direct convolution.

#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";
#import,dir "fft_golden";

convolve_matches_scipy :: (t: *Test) {
    for pair: [2] int.[.[50, 7], .[7, 20], .[300, 120]] {
        na, nb := pair[0], pair[1];
        a := golden(tprint("convolve.%.%.a", na, nb));
        b := golden(tprint("convolve.%.%.b", na, nb));
        for mode: Dsp_Convolve_Mode.[.FULL, .SAME, .VALID] {
            name := tprint("convolve.%.%.%", na, nb, mode_name(mode));
            want := golden(name);
            d := convolve_direct(a, b, mode);
            defer array_free(d);
            expect_close(d, want, 0, 1.0e-13, tprint("direct %", name));
            f := convolve_fft(a, b, mode);
            defer array_free(f);
            expect_close(f, want, 0, 1.0e-12, tprint("fft %", name));
            f32 := convolve_fft(to_float32(a), to_float32(b), mode);
            defer array_free(f32);
            expect_close(f32, want, 0, 1.0e-4, tprint("fft float32 %", name));
            expect(d.count == convolution_length(na, nb, mode));
        }
    }
} @test

convolve_closed_forms :: (t: *Test) {
    // A unit impulse is the identity; a delayed one delays.
    x := float64.[3, -1, 4, 1, -5];
    y := convolve_direct(x, float64.[0, 0, 1]);
    defer array_free(y);
    expect(y.count == 7 && y[0] == 0 && y[1] == 0);
    for x expect(y[it_index + 2] == it);
    // Box * box is a triangle.
    ones := float64.[1, 1, 1, 1];
    tri := convolve_fft(ones, ones);
    defer array_free(tri);
    want := float64.[1, 2, 3, 4, 3, 2, 1];
    for tri assert_that(abs(it - want[it_index]), less_than(1.0e-14));
    empty := convolve_direct(float64.[], x);
    defer array_free(empty);
    expect(empty.count == 0);
} @test

partitioned_convolver_matches_direct_convolution :: (t: *Test) {
    // A decaying noise response longer than many blocks, fed in chunks of awkward sizes.
    ir_count := 1000;
    ir := NewArray(ir_count, float32,, temp);
    state: u32 = 12345;
    for *ir {
        state = state * 1664525 + 1013904223;
        it.* = cast(float32) ((cast(float64) (state >> 8) / (1 << 24) - 0.5) * exp(-it_index / 200.0));
    }
    n := 5000;
    x := NewArray(n, float32,, temp);
    for *x {
        state = state * 1664525 + 1013904223;
        it.* = cast(float32) (cast(float64) (state >> 8) / (1 << 24) - 0.5);
    }
    reference := convolve_direct(x, ir);
    defer array_free(reference);
    for block: int.[64, 128, 100, 1] {
        c: Partitioned_Convolver(float32);
        init(*c, ir, block);
        defer close(*c);
        expect(c.partition_count == (ir_count + block - 1) / block);
        y := NewArray(n, float32,, temp);
        chunks := int.[1, 7, 64, 333, 1000];
        start := 0;
        k := 0;
        while start < n {
            count := min(chunks[k % chunks.count], n - start);
            process(*c, array_view(x, start, count), array_view(y, start, count));
            start += count;
            k += 1;
        }
        worst: float64;
        for i: 0..n - 1 {
            want := ifx i >= block then reference[i - block] else 0;
            worst = max_or_nan(worst, abs(cast(float64) y[i] - want));
        }
        if !assert_that(worst, less_than(2.0e-5)) print("block %: worst error %\n", block, worst);
        // After reset the convolver gives the same output again, in place this time.
        reset(*c);
        z := NewArray(n, float32,, temp);
        memcpy(z.data, x.data, n * size_of(float32));
        process(*c, z, z);
        for z assert_that(abs(it - y[it_index]), less_than(1.0e-6));
    }
} @test

partitioned_convolver_zero_value_and_close :: (t: *Test) {
    c: Partitioned_Convolver(float64);
    close(*c);
    init(*c, float64.[1], 16);
    init(*c, float64.[0.5, 0.5], 4); // again: re-initializes
    out: [8] float64;
    process(*c, .[1.0, 0, 0, 0, 0, 0, 0, 0], out);
    assert_that(abs(out[4] - 0.5), less_than(1.0e-15)); assert_that(abs(out[5] - 0.5), less_than(1.0e-15)); assert_that(abs(out[6]), less_than(1.0e-15));
    close(*c);
    close(*c);
    expect(c.block_size == 0);
} @test

// With zero_latency, the output is the convolution with no delay at all, in blocks of any size, in place or not.
convolver_zero_latency_is_the_convolution :: (t: *Test) {
    noise: White_Noise(float64);
    init(*noise, seed = 21);
    h := NewArray(1500, float64);
    defer array_free(h);
    x := NewArray(4000, float64);
    defer array_free(x);
    process(*noise, h);
    process(*noise, x);
    want := convolve_direct(x, h);
    defer array_free(want);

    for block_size: int.[16, 64, 256, 1024, 4096] for sizes: ([] int).[int.[64], int.[1, 7, 200, 3, 64], int.[1024], int.[37]] {
        c: Partitioned_Convolver(float64);
        init(*c, h, block_size, zero_latency = true);
        defer close(*c);
        expect_equal(c.latency, 0);
        y := NewArray(x.count, float64);
        defer array_free(y);
        at := 0;
        n := 0;
        while at < x.count {
            count := min(sizes[n % sizes.count], x.count - at);
            process(*c, array_view(x, at, count), array_view(y, at, count));
            at += count;
            n += 1;
        }
        for y { if !assert_that(abs(it - want[it_index]), less_than(1.0e-10)) print("block size %, sample %: % not %\n", block_size, it_index, it, want[it_index]); }
    }

    // In place, then reset and again, and float32.
    c: Partitioned_Convolver(float64);
    init(*c, h, 128, zero_latency = true);
    defer close(*c);
    for 1..2 {
        y := array_copy(x);
        defer array_free(y);
        at := 0;
        while at < y.count {
            count := min(128, y.count - at);
            part := array_view(y, at, count);
            process(*c, part, part);
            at += count;
        }
        for y assert_that(abs(it - want[it_index]), less_than(1.0e-10));
        reset(*c);
    }
    f: Partitioned_Convolver(float32);
    hf := float32.[0.5, -0.25, 0.125, 1, 0, 0, 0, 0.75, 0.5];
    init(*f, hf, 4, zero_latency = true);
    defer close(*f);
    input := float32.[1, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    output: [10] float32;
    process(*f, input, output);
    for hf { if !assert_that(abs(output[it_index] - it), less_than(1.0e-5)) print("sample %: %\n", it_index, output[it_index]); }

    // The ordinary kind still says its latency.
    late: Partitioned_Convolver(float64);
    init(*late, h, 128);
    defer close(*late);
    expect_equal(late.latency, 128);
} @test
