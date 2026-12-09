// Times dsp's FFTs, ns per forward transform (best of 30), for comparison with tools/bench/fft_reference.c.
// From libs/dsp: jaic tools/bench/fft_bench.jai -import_dir .. -o -exe .build/fft_bench && .build/fft_bench
#import "Basic";
#import "dsp";

now :: () -> float64 {
    return cast(float64) to_nanoseconds(current_time_monotonic());
}

time_it :: (body: Code) -> float64 #expand {
    iterations := 1;
    while true {
        t0 := now();
        for 1..iterations {
            #insert body;
        }
        elapsed := now() - t0;
        if elapsed > 5.0e6 break;
        iterations *= 2;
    }
    best: float64 = 1.0e30;
    for 1..30 {
        t0 := now();
        for 1..iterations {
            #insert body;
        }
        e := (now() - t0) / iterations;
        if e < best best = e;
    }
    return best;
}

main :: () {
    print("n         jai_c32      jai_r32      jai_c64      jai_r64\n");
    n := 64;
    while n <= 65536 {
        c32 := NewArray(n, Complex32);
        o32 := NewArray(n, Complex32);
        c64 := NewArray(n, Complex64);
        o64 := NewArray(n, Complex64);
        r32 := NewArray(n, float32);
        r64 := NewArray(n, float64);
        b32 := NewArray(n / 2 + 1, Complex32);
        b64 := NewArray(n / 2 + 1, Complex64);
        for i: 0..n - 1 {
            c32[i] = .{ cast(float32) (i % 7), 1 };
            c64[i] = .{ cast(float64) (i % 7), 1 };
            r32[i] = cast(float32) (i % 5);
            r64[i] = cast(float64) (i % 5);
        }
        p32 := make_fft_plan(float32, n);
        p64 := make_fft_plan(float64, n);
        q32 := make_real_fft_plan(float32, n);
        q64 := make_real_fft_plan(float64, n);
        t1 := time_it(#code fft_forward(*p32, c32, o32));
        t2 := time_it(#code fft_forward(*q32, r32, b32));
        t3 := time_it(#code fft_forward(*p64, c64, o64));
        t4 := time_it(#code fft_forward(*q64, r64, b64));
        print("%  % % % %\n", formatInt(n, minimum_digits = 1, padding = #char " "), formatFloat(t1, width = 12, trailing_width = 0), formatFloat(t2, width = 12, trailing_width = 0), formatFloat(t3, width = 12, trailing_width = 0), formatFloat(t4, width = 12, trailing_width = 0));
        n *= 2;
    }
}
