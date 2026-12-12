// Oversampling: SciPy's upfirdn for a stage's output, the half-band's exact property, measured image and alias
// rejection, the latency it reports, and the job it's for.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "String";
#import "dsp";

// From tools/oracle/oversample.py (SciPy).
// 75 taps, beta 5.65326
UP_2X_60DB :: float64.[
    0.00035072753856942425,
    0,
    -0.00092965005573447765,
    0,
    0.0018160816551749288,
    0,
    -0.0027926871967455919,
    0,
    0.0038490585881811048,
    0,
    -0.0052396885067051389,
    0,
    0.0071214022302714588,
    0,
    -0.0094670679561308386,
    0,
    0.012336757479929005,
    0,
    -0.015886914534496043,
    0,
    0.020311677523460064,
    0,
    -0.025913493831057351,
    0,
    0.033193504351940316,
    0,
    -0.043042050463770638,
    0,
    0.057184604276582625,
    0,
    -0.079388420794413606,
    0,
    0.11951421315401987,
    0,
    -0.21323323673408839,
    0,
    0.6659433845204803,
    1,
    0.41527021150185578,
    -0.5,
    -0.61391950331492018,
    0.25,
    1.0282593969107254,
    0.75,
    -0.29923106746997241,
    -1,
    -0.71456798101910046,
    0.125,
    0.65195954886536989,
    0.5,
    0.022599288102838511,
    -0.25,
    -0.17611556964087055,
    0,
    0.051155138401470582,
    0,
];
ROUND_2X_60DB :: float64.[
    6.1504903155483485e-08,
    -2.9530142420093965e-07,
    9.0604752393480674e-07,
    -2.1870722778096363e-06,
    4.5582018930948861e-06,
    -8.644384734553224e-06,
    1.5349273286987321e-05,
    -2.5925912109699235e-05,
    4.2089136786798125e-05,
    -6.6169551525568999e-05,
    0.0001013154427834748,
    -0.00015177876714183794,
    0.00022333684151841911,
    -0.00032395267697068211,
    0.00046489579405913941,
    -0.00066287448050369958,
    0.00094487796323571569,
    -0.0013633539648644172,
    0.0021097079227853162,
    -0.0028789477994774033,
    0.0036916148293432978,
    -0.0043631569787209532,
    0.0050436439986596268,
    -0.0059346189043235544,
    0.0069635515508619976,
    -0.0079602811562119544,
    0.0089197849136893534,
    -0.0098605485393693879,
];

// From tools/oracle/oversample.py too: factor, attenuation, passband, latency.
OVERSAMPLE_LATENCY :: ([4] float64).[
    .[2, 100, 0.9, 65.0],
    .[2, 60, 0.9, 37.0],
    .[2, 120, 0.8, 41.0],
    .[4, 100, 0.9, 71.5],
    .[4, 60, 0.9, 41.5],
    .[4, 120, 0.8, 48.5],
    .[8, 100, 0.9, 74.25],
    .[8, 60, 0.9, 42.75],
    .[8, 120, 0.8, 51.25],
    .[16, 100, 0.9, 75.375],
    .[16, 60, 0.9, 43.375],
    .[16, 120, 0.8, 52.625],
];

// The size in dB of frequency `f` (cycles per sample) in `x`, by a Hann-windowed projection.
tone_db :: (x: [] $T, f: float64) -> float64 {
    w := make_window(float64, .BLACKMAN_HARRIS, x.count);
    defer array_free(w);
    re, im, gain: float64;
    for x {
        re += w[it_index] * it * cos(TAU64 * f * it_index);
        im += w[it_index] * it * sin(TAU64 * f * it_index);
        gain += w[it_index];
    }
    return amplitude_to_db(2 * sqrt(re * re + im * im) / gain);
}

// The phase in radians of frequency `f` in `x`, relative to a cosine starting at x[0].
tone_phase :: (x: [] $T, f: float64) -> float64 {
    w := make_window(float64, .HANN, x.count);
    defer array_free(w);
    re, im: float64;
    for x {
        re += w[it_index] * it * cos(TAU64 * f * it_index);
        im -= w[it_index] * it * sin(TAU64 * f * it_index);
    }
    return phase(Complex64.{ re, im }); // Not Math's atan2: see atan2.jai
}

// A stage's output is SciPy's upfirdn of the same half-band filter, and the way back its upfirdn with down = 2.
oversampler_matches_upfirdn :: (t: *Test) {
    os: Oversampler(float64);
    init(*os, factor = 2, max_block = 64, attenuation_db = 60);
    defer close(*os);
    x: [UP_2X_60DB.count / 2] float64;
    for float64.[1.0, -0.5, 0.25, 0.75, -1.0, 0.125, 0.5, -0.25] x[it_index] = it;
    up := upsample(*os, x);
    expect_equal(up.count, UP_2X_60DB.count);
    for UP_2X_60DB { if !assert_that(abs(up[it_index] - it), less_than(1.0e-13)) print("up[%] is %, SciPy says %\n", it_index, up[it_index], it); }
    y: [UP_2X_60DB.count / 2] float64;
    downsample(*os, up, y);
    for ROUND_2X_60DB { if !assert_that(abs(y[it_index] - it), less_than(1.0e-13)) print("down[%] is %, SciPy says %\n", it_index, y[it_index], it); }
} @test

// A half-band interpolator keeps the input: every second output is an input sample, delayed by a whole number.
oversampler_keeps_input_samples :: (t: *Test) {
    os: Oversampler(float64);
    init(*os, factor = 2, max_block = 256);
    defer close(*os);
    noise: White_Noise(float64);
    init(*noise, seed = 5);
    x: [256] float64;
    process(*noise, x);
    up := upsample(*os, x);
    // The filter delays by c = 2m + 1 doubled-rate samples, which oversampler_latency reports for a factor of 2, and
    // its middle tap, 1/2 times the gain of 2, puts each input sample at output 2 (i + m) + 1.
    m := (cast(int) oversampler_latency(os) - 1) / 2;
    found := 0;
    for x {
        at := 2 * (it_index + m) + 1;
        if at >= up.count break;
        expect(up[at] == it, tprint("sample %", it_index));
        found += 1;
    }
    expect(found > 100);
} @test

// Images of a tone are down by what was asked, flat passband, and a constant goes through unchanged.
oversampler_rejects_images :: (t: *Test) {
    for factor: int.[2, 4, 8, 16] {
        os: Oversampler(float64);
        init(*os, factor = factor, max_block = 4096, attenuation_db = 100);
        defer close(*os);
        x: [4096] float64;
        for F: float64.[0.02, 0.123, 0.2, 0.3124, 0.37, 0.44] {
            reset(*os);
            for *x it.* = sin(TAU64 * F * it_index);
            up := upsample(*os, x);
            settled := array_view(up, 512 * factor);
            if !assert_that(abs(tone_db(settled, F / factor)), less_than(0.001)) print("factor %: tone at % dB\n", factor, tone_db(settled, F / factor));
            for k: 1..factor - 1 {
                image_a := (k - F) / factor;
                image_b := (k + F) / factor;
                if !assert_that(tone_db(settled, image_a), less_than(-99)) print("factor %, tone %: image at % is % dB\n", factor, F, image_a, tone_db(settled, image_a));
                if image_b < 0.5 { if !assert_that(tone_db(settled, image_b), less_than(-99)) print("factor %, tone %: image at % is % dB\n", factor, F, image_b, tone_db(settled, image_b)); }
            }
        }
    }
    // DC, exactly: the taps are normalized, not just nearly so
    os: Oversampler(float64);
    init(*os, factor = 4, max_block = 1024);
    defer close(*os);
    x: [1024] float64;
    for *x it.* = 1;
    up := upsample(*os, x);
    for 1000..up.count - 1 assert_that(abs(up[it] - 1), less_than(1.0e-13));
    y: [1024] float64;
    downsample(*os, up, y);
    assert_that(abs(y[1000] - 1), less_than(1.0e-13));
} @test

// What's asked for is what's delivered, at every tone in the passband, for every combination: the impulse response's
// spectrum gives the level of every image of every tone at once, with no window to leak, and the same for the passband's
// ripple.
oversampler_delivers_its_attenuation :: (t: *Test) {
    check :: (t: *Test, $T: Type, factor: int, attenuation_db: float64, passband: float64) {
        BASE :: 4096;
        os: Oversampler(T);
        init(*os, factor, BASE, attenuation_db, passband);
        defer close(*os);
        x := NewArray(BASE, T);
        defer array_free(x);
        x[0] = 1;
        up := upsample(*os, x);
        wide := NewArray(up.count, float64);
        defer array_free(wide);
        for up wide[it_index] = cast(float64) it;
        spectrum := rfft(wide);
        defer array_free(spectrum);
        edge := 0.5 * passband;
        worst_image, worst_ripple: float64;
        for spectrum {
            f := it_index / cast(float64) BASE; // In cycles per base-rate sample
            level := abs(it) / factor;
            nearest := floor(f + 0.5);
            if nearest == 0 { // no NaN: made of a count
                if f <= edge worst_ripple = max_or_nan(worst_ripple, abs(level - 1));
            } else if abs(f - nearest) <= edge {
                worst_image = max_or_nan(worst_image, level);
            }
        }
        limit := pow(cast(float64) 10, -attenuation_db / 20);
        name := tprint("% factor %, % dB, passband %", T, factor, attenuation_db, passband);
        if !assert_that(worst_image, at_most(limit)) print("%: images at % dB\n", name, 20 * log(worst_image) / log(cast(float64) 10));
        if !assert_that(worst_ripple, at_most(5 * limit)) print("%: ripple %, limit %\n", name, worst_ripple, limit);
    }
    for factor: int.[2, 4, 8, 16] for passband: float64.[0.5, 0.8, 0.9, 0.95] {
        for attenuation: float64.[60, 80, 100, 120, 140] check(t, float64, factor, attenuation, passband);
        for attenuation: float64.[60, 80, 100, 110] check(t, float32, factor, attenuation, passband);
    }
    // A narrower passband costs fewer taps, so it's less late.
    a, b: Oversampler;
    init(*a, 4, 16, passband = 0.5);
    defer close(*a);
    init(*b, 4, 16, passband = 0.95);
    defer close(*b);
    if !assert_that(oversampler_latency(a) * 5, less_than(oversampler_latency(b))) print("% and %\n", oversampler_latency(a), oversampler_latency(b));
} @test

// What can't be met comes back as an error saying so, promptly, whatever the arguments, and leaves it closed.
oversampler_init_always_ends :: (t: *Test) {
    zero: float64 = 0;
    nan := zero / zero;
    inf := 1 / zero;
    Bad :: struct { factor: int; block: int; attenuation: float64; passband: float64; says: string; }
    bad := Bad.[
        .{ 3, 64, 100, 0.9, "factor" },
        .{ 2, 0, 100, 0.9, "max_block" },
        .{ 2, 64, 100, 0, "passband" },
        .{ 2, 64, 100, 1, "passband" },
        .{ 2, 64, 100, nan, "passband" },
        .{ 2, 64, 7.5, 0.9, "attenuate" },
        .{ 2, 64, -100, 0.9, "attenuate" },
        .{ 2, 64, 281, 0.9, "attenuate" },
        .{ 2, 64, 300, 0.9, "attenuate" },
        .{ 2, 64, 400, 0.9, "attenuate" },
        .{ 2, 64, nan, 0.9, "attenuate" },
        .{ 2, 64, inf, 0.9, "attenuate" },
        .{ 2, 64, 100, 0.9999, "taps" },
        .{ 2, 64, 280, 0.999, "taps" },
    ];
    for bad {
        os: Oversampler(float64);
        error := init(*os, it.factor, it.block, it.attenuation, it.passband);
        expect(contains(error, it.says), tprint("% says '%'", it, error));
        expect_equal(os.factor, 0);
        close(*os);
    }
    // An old one is gone, too.
    os: Oversampler(float32);
    expect_equal(init(*os, 2, 64), "");
    expect(contains(init(*os, 2, 64, attenuation_db = 111), "110"));
    expect_equal(os.factor, 0);
    expect_equal(init(*os, 2, 64, attenuation_db = 110), "");
    close(*os);

    // The hardest it accepts ends, and delivers: 8 dB, and 280 dB, and a passband next to Nyquist.
    deep: Oversampler(float64);
    expect_equal(init(*deep, 16, 64, attenuation_db = 280), "");
    close(*deep);
    shallow: Oversampler(float64);
    expect_equal(init(*shallow, 16, 64, attenuation_db = 8), "");
    close(*shallow);
    narrow: Oversampler(float64);
    expect_equal(init(*narrow, 2, 64, passband = 0.999), "");
    close(*narrow);
} @test

// The design takes no more than it needs: these latencies are from SciPy, tools/oracle/oversample.py, stepping the design
// 1 dB at a time until each stage's stopband is met.
oversampler_uses_the_shortest_design :: (t: *Test) {
    for OVERSAMPLE_LATENCY {
        os: Oversampler(float64);
        expect_equal(init(*os, cast(int) it[0], 64, attenuation_db = it[1], passband = it[2]), "");
        expect_equal(oversampler_latency(os), it[3]);
        close(*os);
    }
} @test

// Going down, a tone among the frequencies the filters remove comes out down by what was asked, wherever it lands.
oversampler_rejects_aliases :: (t: *Test) {
    for factor: int.[2, 4, 8, 16] {
        os: Oversampler(float64);
        init(*os, factor, 2048);
        defer close(*os);
        limit := pow(cast(float64) 10, -100.0 / 20);
        high := NewArray(2048 * factor, float64);
        defer array_free(high);
        y: [2048] float64;
        for F: float64.[0.56, 0.7, 0.8124, 0.99] for k: 0..factor / 2 - 1 {
            f := (k + F) / factor; // Cycles per high-rate sample
            for *high it.* = sin(TAU64 * f * it_index);
            reset(*os);
            downsample(*os, high, y);
            peak: float64;
            for i: 1024..2047 peak = max_or_nan(peak, abs(y[i]));
            if !assert_that(peak, at_most(1.05 * limit)) print("factor %, % of the high rate: % dB\n", factor, f, 20 * log(peak) / log(cast(float64) 10));
        }
    }
} @test

// The round trip is flat up to the passband's edge, and late by exactly what oversampler_latency says, fraction and all:
// checked from the phase of a sine, at two frequencies, against a delay found independently.
oversampler_latency_is_measured :: (t: *Test) {
    for factor: int.[1, 2, 4, 8, 16] {
        os: Oversampler(float64);
        init(*os, factor = factor, max_block = 8192);
        defer close(*os);
        late := oversampler_latency(os);
        if factor == 1 expect_equal(late, 0.0);
        for F: float64.[0.03, 0.21, 0.43] {
            reset(*os);
            x: [8192] float64;
            for *x it.* = cos(TAU64 * F * it_index);
            y: [8192] float64;
            up := upsample(*os, x);
            downsample(*os, up, y);
            settled := array_view(y, 2048, 4096);
            source := array_view(x, 2048, 4096);
            gain := tone_db(settled, F);
            if !assert_that(abs(gain), less_than(0.002)) print("factor %, % of the rate: % dB\n", factor, F, gain);
            delay := -(tone_phase(settled, F) - tone_phase(source, F));
            // The phase says the delay only modulo a period
            cycles := delay / TAU64;
            want := late * F;
            cycles += floor(want - cycles + 0.5);
            if !assert_that(abs(cycles / F - late), less_than(1.0e-6)) print("factor %, % of the rate: late by %, reported %\n", factor, F, cycles / F, late);
        }
    }
} @test

// Any block sizes give the same stream as one big block, and factor 1 is the identity.
oversampler_blocks_dont_matter :: (t: *Test) {
    x: [1000] float32;
    noise: White_Noise;
    init(*noise, seed = 9);
    process(*noise, x);
    whole: [1000] float32;
    a: Oversampler;
    init(*a, 4, 1000);
    defer close(*a);
    downsample(*a, upsample(*a, x), whole);
    b: Oversampler;
    init(*b, 4, 64);
    defer close(*b);
    pieces: [1000] float32;
    at := 0;
    sizes := int.[1, 64, 7, 33, 2, 60];
    n := 0;
    while at < x.count {
        count := min(sizes[n % sizes.count], x.count - at);
        downsample(*b, upsample(*b, array_view(x, at, count)), array_view(pieces, at, count));
        at += count;
        n += 1;
    }
    for pieces expect_equal(it, whole[it_index]);
    reset(*a);
    again: [1000] float32;
    downsample(*a, upsample(*a, x), again);
    for again expect_equal(it, whole[it_index]);

    one: Oversampler;
    init(*one, 1, 1000);
    defer close(*one);
    same: [1000] float32;
    up := upsample(*one, x);
    expect_equal(up.count, 1000);
    downsample(*one, up, same);
    for same expect_equal(it, x[it_index]);
} @test

// The job: tanh at a high frequency. Alone, its harmonics fold back to inharmonic frequencies; at 4x, they don't.
oversampler_removes_aliases :: (t: *Test) {
    RATE :: 48000.0;
    FREQUENCY :: 7000.0;
    N :: 32768;
    run :: (factor: int) -> float64 {
        os: Oversampler(float64);
        init(*os, factor, N);
        defer close(*os);
        x := NewArray(N, float64);
        defer array_free(x);
        y := NewArray(N, float64);
        defer array_free(y);
        for *x it.* = 0.9 * sin(TAU64 * FREQUENCY * it_index / RATE);
        up := upsample(*os, x);
        for *up {
            e := exp(3 * it.*);
            it.* = (e - 1 / e) / (e + 1 / e);
        }
        downsample(*os, up, y);
        M :: 16384;
        w := make_window(float64, .BLACKMAN_HARRIS, M);
        defer array_free(w);
        frame := NewArray(M, float64);
        defer array_free(frame);
        for *frame it.* = y[it_index + 4096] * w[it_index];
        spectrum := rfft(frame);
        defer array_free(spectrum);
        harmonic, other: float64;
        for spectrum {
            f := it_index * RATE / cast(float64) M;
            nearest := floor(f / FREQUENCY + 0.5) * FREQUENCY;
            if abs(f - nearest) < 8 * RATE / M harmonic += abs_squared(it);
            else other += abs_squared(it);
        }
        return 10 * log(other / harmonic) / log(cast(float64) 10);
    }
    if !assert_that(run(1), greater_than(-30)) print("plain tanh: % dB of aliases\n", run(1));
    if !assert_that(run(4), less_than(-80)) print("4x: % dB of aliases\n", run(4));
} @test

// A wrong block trips an assertion rather than writing past the buffers; nothing allocates in the process path.
oversampler_does_not_allocate :: (t: *Test) {
    os: Oversampler;
    init(*os, 8, 128);
    defer close(*os);
    x: [128] float32;
    y: [128] float32;
    before := allocations;
    saved := context.allocator;
    context.allocator = .{ counting_allocator, null };
    for 1..4 downsample(*os, upsample(*os, x), y);
    context.allocator = saved;
    expect_equal(allocations, before);
} @test

allocations := 0;
counting_allocator :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    if mode == .ALLOCATE || mode == .RESIZE allocations += 1;
    return context.default_allocator.proc(mode, size, old_size, old_memory, data);
}
