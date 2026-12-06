// Convolution tests: scipy.signal.convolve, and the partitioned convolver against direct convolution.

#import "dsp"; // before Math, whose own `Complex` would otherwise be the one these files see
#import "Basic";
#import "Math";
#import "Extensions/Testing";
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
    for tri expect(abs(it - want[it_index]) < 1.0e-14);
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
            worst = max(worst, abs(cast(float64) y[i] - want));
        }
        expect(worst < 2.0e-5, tprint("block %: worst error %", block, worst));
        // After reset the convolver gives the same output again, in place this time.
        reset(*c);
        z := NewArray(n, float32,, temp);
        memcpy(z.data, x.data, n * size_of(float32));
        process(*c, z, z);
        for z expect(abs(it - y[it_index]) < 1.0e-6);
    }
} @test

partitioned_convolver_zero_value_and_close :: (t: *Test) {
    c: Partitioned_Convolver(float64);
    close(*c);
    init(*c, float64.[1], 16);
    init(*c, float64.[0.5, 0.5], 4); // again: re-initializes
    out: [8] float64;
    process(*c, .[1.0, 0, 0, 0, 0, 0, 0, 0], out);
    expect(abs(out[4] - 0.5) < 1.0e-15 && abs(out[5] - 0.5) < 1.0e-15 && abs(out[6]) < 1.0e-15);
    close(*c);
    close(*c);
    expect(c.block_size == 0);
} @test
