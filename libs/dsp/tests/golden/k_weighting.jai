// K-weighting and BS.1770 integrated loudness built from dsp's filters, shared by tests/filter_design.jai and
// tools/check_ebur128.jai, which compares them with libebur128.

// BS.1770's two stages from their analog prototypes, as libebur128 builds them at any rate: a high shelf and the RLB
// highpass, each prewarped at its own frequency.
k_weighting :: (rate: float64) -> pre: Biquad_Coefficients, rlb: Biquad_Coefficients {
    f0: float64 = 1681.974450955533;
    q: float64 = 0.7071752369554196;
    w0 := TAU64 * f0;
    vh: float64 = 1.5848647011308556; // 10^(3.999843853973347 / 20), worked out by tools/oracle/pow.py's power()
    vb: float64 = 1.2587209302325617; // vh^0.4996667741545416
    pre := bilinear_biquad(.[vh, vb * w0 / q, w0 * w0], .[1, w0 / q, w0 * w0], rate, prewarp = f0);
    f1: float64 = 38.13547087602444;
    q1: float64 = 0.5003270373238773;
    w1 := TAU64 * f1;
    rlb := bilinear_biquad(.[1, 0, 0], .[1, w1 / q1, w1 * w1], rate, prewarp = f1);
    // BS.1770 writes the RLB numerator as 1, -2, 1.
    g := rlb.b0;
    rlb.b0 /= g;
    rlb.b1 /= g;
    rlb.b2 /= g;
    return pre, rlb;
}

// The test signal tools/check_ebur128.jai measures: four tones, 5 s.
k_weighting_test_signal :: (rate: float64) -> [] float64 {
    n := cast(int) (5 * rate);
    x := NewArray(n, float64);
    for i: 0..n - 1 {
        t := i / rate;
        x[i] = 0.25 * sin(TAU64 * 60 * t) + 0.2 * sin(TAU64 * 1000 * t) + 0.15 * sin(TAU64 * 6000 * t) + 0.1 * sin(TAU64 * 15000 * t);
    }
    return x;
}

// Integrated loudness by BS.1770: K-weighting, 400 ms blocks every 100 ms, the absolute and relative gates.
k_weighted_loudness :: (rate: float64) -> float64 {
    x := k_weighting_test_signal(rate);
    defer array_free(x);
    pre, rlb := k_weighting(rate);
    f: Sos_Filter(float64);
    sos: Sos;
    add_section(*sos, pre);
    add_section(*sos, rlb);
    init(*f, sos);
    process(*f, x);
    block := cast(int) (0.4 * rate + 0.5);
    hop := cast(int) (0.1 * rate + 0.5);
    energies: [..] float64;
    defer array_free(energies);
    start := 0;
    while start + block <= x.count {
        e: float64 = 0.0;
        for i: start..start + block - 1 e += x[i] * x[i];
        array_add(*energies, e / block);
        start += hop;
    }
    loudness :: (e: float64) -> float64 {
        return -0.691 + 10 * log(e) / log(cast(float64) 10);
    }
    sum: float64;
    n := 0;
    for energies if loudness(it) > -70 {
        sum += it;
        n += 1;
    }
    relative := loudness(sum / n) - 10;
    sum, n = 0, 0;
    for energies if loudness(it) > -70 && loudness(it) > relative {
        sum += it;
        n += 1;
    }
    return loudness(sum / n);
}
