// Changing filters while they run: ramps land on their targets, follow the path they promise, take away the click they
// exist for, and stay bounded; Svf's Q and gain; Fir_Filter against SciPy.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";

// From tools/oracle/oversample.py (SciPy).
FIR_TAPS :: float64.[
    0.0015451536643012373,
    0.0048099742423873947,
    -0.0066070620616848902,
    -0.036170832617440148,
    -0.026512521645953049,
    0.093642460954026133,
    0.28144309767805004,
    0.37569945957262646,
    0.28144309767805004,
    0.093642460954026133,
    -0.026512521645953049,
    -0.036170832617440148,
    -0.0066070620616848902,
    0.0048099742423873947,
    0.0015451536643012373,
];
FIR_INPUT :: float64.[
    0.25,
    0.40891923701773386,
    0.41751719408119892,
    0.53645696715026703,
    0.85520586847262148,
    1.1746624301768693,
    1.2114057788678276,
    0.90155283215833959,
    0.47268992703573698,
    0.20508209207748995,
    0.14222643255687992,
    0.065555833734082608,
    -0.24104945388473964,
    -0.72829476830890338,
    -1.1098140016353835,
    -1.1531293820407753,
    -0.91722867010602982,
    -0.67860534665419581,
    -0.62743403460237879,
    -0.66605221870161568,
    -0.52940570479758509,
    -0.094608599626733569,
    0.46044994233218073,
    0.82495097209769019,
    0.86839234044026969,
    0.75927823457982202,
    0.76168389063541553,
    0.93373449305465639,
    1.0586585389901735,
    0.88424586210588041,
    0.40879929843599172,
    -0.099833349039397792,
    -0.37447972183772804,
    -0.41482531633840719,
    -0.46097504244033194,
    -0.70567843250569762,
    -1.0619687056208822,
    -1.2420819489119306,
    -1.0628527660224341,
    -0.6446583007247545,
];
FIR_OUTPUT :: float64.[
    0.00038628841607530934,
    0.0018343366180780664,
    0.00096025370419411881,
    -0.0089073075337364489,
    -0.020275873025278626,
    -0.00014866174417548986,
    0.080050955156717049,
    0.20241216460618203,
    0.32363480287912788,
    0.44809786437514881,
    0.63476383894805199,
    0.89396567589897769,
    1.1091532245790463,
    1.1196847564440189,
    0.88964228075406715,
    0.55749333568523307,
    0.29674745093598676,
    0.14236654730964618,
    -0.025392871584578258,
    -0.32435652653935643,
    -0.71477026515571263,
    -1.0171108144785301,
    -1.0861953652541643,
    -0.95329356334306548,
    -0.78241872911107002,
    -0.68941551727844608,
    -0.62169625513767535,
    -0.42948537832558065,
    -0.049484903460545779,
    0.40153572469121984,
    0.72768224896112854,
    0.84148161520699205,
    0.83544938102624411,
    0.86161507494764045,
    0.95239165352422295,
    0.97970479469854521,
    0.79753264710980887,
    0.41185710500050488,
    -0.0086244506982059259,
    -0.29427360292120841,
];

RATE :: 48000.0;
BLOCK :: 128;

// The peak above 8 kHz relative to a 1 kHz sine of amplitude 0.5 that has nothing there: a click detector.
click_db :: (y: [] float32) -> float64 {
    f: Sos_Filter(float32);
    init(*f, design_butterworth(8, 8000, RATE, .HIGHPASS));
    peak: float64;
    for y {
        h := tick(*f, it);
        if it_index > 4800 peak = max_or_nan(peak, cast(float64) abs(h));
    }
    return 20 * log(peak / 0.5 + 1.0e-12) / log(cast(float64) 10);
}

make_sine :: () -> [] float32 {
    x := NewArray(48000, float32);
    for *x it.* = cast(float32) (0.5 * sin(TAU64 * 1000 * it_index / RATE));
    return x;
}

// Peaking gain and frequency jump every 1/8 s through a 20 ms block-rate smoother, as a host's automation does.
target_gain :: (n: int) -> float64 { return ifx (n / 6000) & 1 then 12.0 else 0.0; }
target_frequency :: (n: int) -> float64 { return ifx (n / 6000) & 1 then 4000.0 else 1000.0; }

ramps_remove_the_click :: (t: *Test) {
    x := make_sine();
    defer array_free(x);
    y := NewArray(x.count, float32);
    defer array_free(y);

    if !assert_that(click_db(x), less_than(-130)) print("the sine itself has nothing above 8 kHz\n");

    biquad_run :: (x: [] float32, y: [] float32, $ramped: bool, gain_mode: bool) {
        f: Biquad;
        s: Smoother(float64);
        init(*s, 20, RATE / BLOCK, value = ifx gain_mode then 0.0 else 1000.0);
        init(*f, design_rbj(.PEAKING, ifx gain_mode then 1000.0 else 1000.0, RATE, 2, ifx gain_mode then 0.0 else 6.0));
        i := 0;
        while i < x.count {
            set_target(*s, ifx gain_mode then target_gain(i) else target_frequency(i));
            v := tick(*s);
            c := ifx gain_mode then design_rbj(.PEAKING, 1000, RATE, 2, v) else design_rbj(.PEAKING, v, RATE, 2, 6);
            a := array_view(x, i, BLOCK);
            b := array_view(y, i, BLOCK);
            #if ramped process_ramped(*f, a, b, c);
            else {
                set_coefficients(*f, c);
                process(*f, a, b);
            }
            i += BLOCK;
        }
    }
    biquad_run(x, y, false, true);
    if !assert_that(click_db(y), greater_than(-60)) print("stepped gain: % dB should click\n", click_db(y));
    biquad_run(x, y, true, true);
    if !assert_that(click_db(y), less_than(-85)) print("ramped gain: % dB\n", click_db(y));
    biquad_run(x, y, false, false);
    if !assert_that(click_db(y), greater_than(-60)) print("stepped frequency: % dB should click\n", click_db(y));
    biquad_run(x, y, true, false);
    if !assert_that(click_db(y), less_than(-85)) print("ramped frequency: % dB\n", click_db(y));

    // The Sos_Filter's ramp, on a peaking section beside a lowpass that doesn't move
    {
        f: Sos_Filter;
        s: Smoother(float64);
        init(*s, 20, RATE / BLOCK, value = 0);
        make :: (gain: float64) -> Sos {
            sos: Sos;
            add_section(*sos, design_rbj(.PEAKING, 1000, RATE, 2, gain));
            add_section(*sos, design_rbj(.LOWPASS, 18000, RATE));
            return sos;
        }
        init(*f, make(0));
        i := 0;
        while i < x.count {
            set_target(*s, target_gain(i));
            process_ramped(*f, array_view(x, i, BLOCK), array_view(y, i, BLOCK), make(tick(*s)));
            i += BLOCK;
        }
        if !assert_that(click_db(y), less_than(-85)) print("ramped cascade: % dB\n", click_db(y));
    }

    // The Svf: the same, by parameter
    {
        f: Svf;
        s: Smoother(float64);
        init(*s, 20, RATE / BLOCK, value = 1000);
        init(*f, .PEAKING, 1000, RATE, 2, 6);
        i := 0;
        while i < x.count {
            set_target(*s, target_frequency(i));
            process_ramped(*f, array_view(x, i, BLOCK), array_view(y, i, BLOCK), tick(*s), 2, 6);
            i += BLOCK;
        }
        if !assert_that(click_db(y), less_than(-85)) print("ramped Svf: % dB\n", click_db(y));
    }
} @test

// A ramp is the straight line it promises: the same as stepping the coefficients by hand, one sample at a time, and it
// lands exactly. With the target where it already is, it's plain filtering.
ramp_follows_a_straight_line :: (t: *Test) {
    noise: White_Noise(float64);
    init(*noise, seed = 11);
    x: [64] float64;
    process(*noise, x);
    from := design_rbj(.PEAKING, 500, RATE, 1, -6);
    to := design_rbj(.LOW_SHELF, 3000, RATE, 0.7, 9);

    f: Biquad(float64);
    init(*f, from);
    y: [64] float64;
    process_ramped(*f, x, y, to);
    expect(f.b0 == to.b0 && f.b1 == to.b1 && f.b2 == to.b2 && f.a1 == to.a1 && f.a2 == to.a2, "lands on the target");

    by_hand: Biquad(float64);
    init(*by_hand, from);
    for v, i: x {
        k := cast(float64) (i + 1) / x.count;
        c: Biquad_Coefficients;
        c.b0 = from.b0 + k * (to.b0 - from.b0);
        c.b1 = from.b1 + k * (to.b1 - from.b1);
        c.b2 = from.b2 + k * (to.b2 - from.b2);
        c.a1 = from.a1 + k * (to.a1 - from.a1);
        c.a2 = from.a2 + k * (to.a2 - from.a2);
        set_coefficients(*by_hand, c);
        if !assert_that(abs(tick(*by_hand, v) - y[i]), less_than(1.0e-12)) print("sample %\n", i);
    }

    same: Biquad(float64);
    init(*same, from);
    plain: Biquad(float64);
    init(*plain, from);
    a: [64] float64;
    b: [64] float64;
    process_ramped(*same, x, a, from);
    process(*plain, x, b);
    for a expect_equal(it, b[it_index]);

    // An Sos of a different length takes effect at once, and an empty block still lands.
    long := design_butterworth(6, 1000, RATE);
    short := design_butterworth(2, 1000, RATE);
    c: Sos_Filter(float64);
    init(*c, short);
    process_ramped(*c, x, a, long);
    expect_equal(c.count, 3);
    d: Sos_Filter(float64);
    init(*d, short);
    set_coefficients(*d, long);
    process(*d, x, b);
    for a expect_equal(it, b[it_index]);
    empty: [] float64;
    init(*same, from);
    process_ramped(*same, empty, empty, to);
    expect_equal(same.b0, cast(float64) to.b0);

    // The Svf's ramp is a straight line between the coefficients of the two filters, whatever changes: every sample, by
    // hand, from what init works out for each end. For each kind, since each mixes its outputs differently.
    for kind: Dsp_Filter_Kind.[.LOWPASS, .HIGHPASS, .BANDPASS, .BANDSTOP, .ALLPASS, .PEAKING, .LOW_SHELF, .HIGH_SHELF] {
        start, end: Svf(float64);
        init(*start, kind, 400, RATE, 0.8, -6);
        init(*end, kind, 3000, RATE, 3, 9);
        ramped: Svf(float64);
        init(*ramped, kind, 400, RATE, 0.8, -6);
        out: [64] float64;
        process_ramped(*ramped, x, out, 3000, 3, 9);
        ic1, ic2: float64;
        for v, i: x {
            k := cast(float64) (i + 1) / x.count;
            a1 := start.a1 + k * (end.a1 - start.a1);
            a2 := start.a2 + k * (end.a2 - start.a2);
            a3 := start.a3 + k * (end.a3 - start.a3);
            m0 := start.m0 + k * (end.m0 - start.m0);
            m1 := start.m1 + k * (end.m1 - start.m1);
            m2 := start.m2 + k * (end.m2 - start.m2);
            v3 := v - ic2;
            v1 := a1 * ic1 + a2 * v3;
            v2 := ic2 + a2 * ic1 + a3 * v3;
            ic1 = 2 * v1 - ic1;
            ic2 = 2 * v2 - ic2;
            if !assert_that(abs(out[i] - (m0 * v + m1 * v1 + m2 * v2)), less_than(1.0e-11)) print("% sample %\n", kind, i);
        }
    }

    // The Svf lands on the same filter as one set directly: same impulse response afterwards.
    s: Svf(float64);
    init(*s, .PEAKING, 300, RATE, 0.8, -3);
    process_ramped(*s, x, y, 2500, 3, 6);
    reset(*s);
    direct: Svf(float64);
    init(*direct, .PEAKING, 2500, RATE, 3, 6);
    expect_equal(s.cutoff, 2500.0);
    expect_equal(s.gain_db, 6.0);
    for 0..200 {
        impulse: float64 = ifx it == 0 then 1.0 else 0.0;
        assert_that(abs(tick(*s, impulse) - tick(*direct, impulse)), less_than(1.0e-12));
    }
} @test

// The Sos_Filter's ramp too: every section on its straight line, and exactly on the target at the end, where adding up
// small steps in float32 wouldn't get to by itself.
sos_ramp_follows_a_straight_line :: (t: *Test) {
    noise: White_Noise(float64);
    init(*noise, seed = 29);
    x: [127] float64;
    process(*noise, x);
    from := design_butterworth(4, 500, RATE);
    to := design_chebyshev1(4, 1, 3000, RATE);
    f: Sos_Filter(float64);
    init(*f, from);
    y: [127] float64;
    process_ramped(*f, x, y, to);
    z: [2][2] float64;
    for v, i: x {
        k := cast(float64) (i + 1) / x.count;
        out := v;
        for s: 0..1 {
            a, b := from.sections[s], to.sections[s];
            b0 := a.b0 + k * (b.b0 - a.b0);
            b1 := a.b1 + k * (b.b1 - a.b1);
            b2 := a.b2 + k * (b.b2 - a.b2);
            a1 := a.a1 + k * (b.a1 - a.a1);
            a2 := a.a2 + k * (b.a2 - a.a2);
            w := b0 * out + z[s][0];
            z[s][0] = b1 * out + z[s][1] - a1 * w;
            z[s][1] = b2 * out - a2 * w;
            out = w;
        }
        if !assert_that(abs(out - y[i]), less_than(1.0e-11)) print("sample %: % by hand, % ramped\n", i, out, y[i]);
    }

    g: Sos_Filter;
    init(*g, from);
    single_in: [127] float32;
    single_out: [127] float32;
    for x single_in[it_index] = cast(float32) it;
    process_ramped(*g, single_in, single_out, to);
    for c, s: to {
        q := g.sections[s];
        expect(q.b0 == cast(float32) c.b0 && q.b1 == cast(float32) c.b1 && q.b2 == cast(float32) c.b2 && q.a1 == cast(float32) c.a1 && q.a2 == cast(float32) c.a2, tprint("section % didn't land", s));
    }
} @test

// A design that fails returns an empty Sos and an error. A ramp to one, in the form the README shows, leaves the filter
// running as it was, where it used to drop it to nothing from one sample to the next.
sos_ramp_to_a_failed_design_holds :: (t: *Test) {
    noise: White_Noise(float64);
    init(*noise, seed = 31);
    x: [256] float64;
    process(*noise, x);
    held: Sos_Filter(float64);
    init(*held, design_butterworth(4, 1000, RATE));
    plain: Sos_Filter(float64);
    init(*plain, design_butterworth(4, 1000, RATE));
    a: [256] float64;
    b: [256] float64;
    process_ramped(*held, x, a, design_butterworth(4, RATE / 2, RATE));
    process(*plain, x, b);
    expect_equal(held.count, 2);
    for a expect_equal(it, b[it_index]);
} @test

// An Svf's ramp leaves it set to what it ramped to: a later setter builds on the new Q and gain.
svf_ramp_stores_its_parameters :: (t: *Test) {
    x: [32] float64;
    y: [32] float64;
    s: Svf(float64);
    init(*s, .PEAKING, 300, RATE, 0.8, -3);
    process_ramped(*s, x, y, 2500, 3, 6);
    expect_equal(s.cutoff, 2500.0);
    expect_equal(s.q, 3.0);
    expect_equal(s.gain_db, 6.0);
    set_cutoff(*s, 900);
    want: Svf(float64);
    init(*want, .PEAKING, 900, RATE, 3, 6);
    expect(s.k == want.k && s.a1 == want.a1 && s.a2 == want.a2 && s.a3 == want.a3 && s.m0 == want.m0 && s.m1 == want.m1 && s.m2 == want.m2);
} @test

// Svf's fields are public, so writing one and then calling a setter has to count. These bits came from the code before
// the setters kept a cached amplitude (tools: compile this same sequence against trunk at d32cbcd); they must stay.
SVF_FIELD_WRITES_64 :: u64.[
    0x3fd009b9cf334253,
    0x3fef59b3a2071bcd,
    0x3fb070421c3420c6,
    0x3f713d2e5b6c8415,
    0x3ff0000000000000,
    0x3fe7e7bb45c21785,
    0x0,
    0x3fe0c47ba155927e,
    0xbfb58e49bbcb28ea,
    0x3fe8a389ff3ab1cf,
    0x3fed21639d1a673c,
    0x3fba097bfa3b8598,
    0x3f8745ac1dbb2cf5,
    0x3ff0000000000000,
    0xbfdc7f5801ad9d62,
    0x0,
    0x3fde8d01645904f9,
    0xbfc47c8b202b26f4,
    0x3ff33b5d1308ac0a,
    0x3feec1bc9c0be313,
    0x3fa01c26b7d9f378,
    0x3f50e057ebba8442,
    0x3ff0000000000000,
    0x3fdfbc4a0e07d6f5,
    0x0,
    0x3fe03fe840b6f443,
    0xbfbcaa13c0dc5450,
    0x3ff6db6db6db6db7,
    0x3fee8a001860c2b5,
    0x3f9ffdea259b99cc,
    0x3f50c1c2be4cdb44,
    0x3ff0000000000000,
    0x0,
    0x0,
    0x3fe0000000000000,
    0xbfc0000000000000,
    0x3ff6db6db6db6db7,
    0x3fef31ef4719ae61,
    0x3f91ceeea6873ce4,
    0x3f34551e0240607f,
    0x3ff699c0f7e86e0e,
    0xbfd47bb4e54ec934,
    0xbfda6703dfa1b838,
    0x3fe605cf404ee501,
    0xbfc929a2dff45442,
    0x3fe0000000000000,
    0x3fef357035c244ce,
    0x3fa72b83c579404c,
    0x3f6133ac11f12fdb,
    0x3ff0000000000000,
    0x3fdfd9305ab7715c,
    0x4007d93c1f526ddd,
    0x3fe075e17bca45d4,
    0xbfb82606e1522792,
    0x3fe0000000000000,
    0x3fed65a4298cd64e,
    0x3fc04d93b038cb22,
    0x3f92152c0d8209a2,
    0x3ff0000000000000,
    0xbfc6708806707388,
    0xbfe28176559df958,
    0x3fdef56cd2522e3f,
    0xbfc48a1489ddae87,
    0x3ff6db6db6db6db7,
    0x3feea83ffef06f2d,
    0x3f9d757a9482fae9,
    0x3f4c4eb2ddbb0d9d,
    0x3ff0000000000000,
    0x3fd13c077ebcd040,
    0x3fda6703dfa1b838,
    0x3fe0213109b747df,
    0xbfbe2eb4a486bf5c,
    0x3ff6db6db6db6db7,
    0x3fee8a001860c2b5,
    0x3f9ffdea259b99cc,
    0x3f50c1c2be4cdb44,
    0x3ff0000000000000,
    0x0,
    0x0,
    0x3fe0000000000000,
    0xbfc0000000000000,
    0x3ff6db6db6db6db7,
    0x3fef31ef4719ae61,
    0x3f91ceeea6873ce4,
    0x3f34551e0240607f,
    0x3ff699c0f7e86e0e,
    0xbfd47bb4e54ec934,
    0xbfda6703dfa1b838,
    0x3fe60c2f9318c968,
    0xbfc9107b8a1d8603,
    0x3fe0000000000000,
    0x3fee55f0458ea70c,
    0x3fb677ed2824cc65,
    0x3f80a439fbc30b4f,
    0x400fd93c1f526ddd,
    0xbfefc5e01149230c,
    0xc007d93c1f526ddd,
    0x3ffef52729f4e5cb,
    0xbfe39a7aa76bed15,
    0x3fe0000000000000,
    0x3fee62c4efadca0a,
    0x3fb5e2cf07793fd1,
    0x3f7f870fed50fc32,
    0x3fdafd1354c40d50,
    0x3fbd24c94996fe4f,
    0x3fe28176559df958,
    0x3fcbe5771069a5bd,
    0xbfa2c6ff6afeeb14,
    0x3ff6db6db6db6db7,
    0x3fee6929e4025d0d,
    0x3fa15d82286f22e1,
    0x3f53d4f9e76d62b8,
    0x3ff699c0f7e86e0e,
    0xbfd47bb4e54ec934,
    0xbfda6703dfa1b838,
    0x3fe66b3f0fc99b16,
    0xbfc7dcbdae1ce25a,
    0x3ff6db6db6db6db7,
    0x3fee8a001860c2b5,
    0x3f9ffdea259b99cc,
    0x3f50c1c2be4cdb44,
    0x3ff0000000000000,
    0x0,
    0x0,
    0x3fe0000000000000,
    0xbfc0000000000000,
    0x3ff6db6db6db6db7,
    0x3fef31ef4719ae61,
    0x3f91ceeea6873ce4,
    0x3f34551e0240607f,
    0x3ff699c0f7e86e0e,
    0xbfd47bb4e54ec934,
    0xbfda6703dfa1b838,
    0x3fe602295b14c728,
    0xbfc937fa57dfa4a2,
    0x3fe0000000000000,
    0x3feedb31f7a37921,
    0x3fb02decc2c595ee,
    0x3f70f79e1816bfe9,
    0x0,
    0x0,
    0x3ff0000000000000,
    0x3f60f79e1816bfe9,
    0x3f7f230977beb6e1,
    0x3fe0000000000000,
    0x3fedf3edd7ddac51,
    0x3fbac5aab85f2c0b,
    0x3f87eddf27183b88,
    0x0,
    0x0,
    0x3ff0000000000000,
    0x3f77eddf27183b88,
    0x3f95874525aee91d,
    0x3ff6db6db6db6db7,
    0x3fee8a001860c2b5,
    0x3f9ffdea259b99cc,
    0x3f50c1c2be4cdb44,
    0x0,
    0x0,
    0x3ff0000000000000,
    0x3f40c1c2be4cdb44,
    0x3f5ea3117187f368,
    0x3ff6db6db6db6db7,
    0x3fee8a001860c2b5,
    0x3f9ffdea259b99cc,
    0x3f50c1c2be4cdb44,
    0x0,
    0x0,
    0x3ff0000000000000,
    0x3f6faced2d1b4990,
    0x3f7a5d0356f9e824,
    0x3ff6db6db6db6db7,
    0x3fef31ef4719ae61,
    0x3f91ceeea6873ce4,
    0x3f34551e0240607f,
    0x3ff699c0f7e86e0e,
    0xbfd47bb4e54ec934,
    0xbfda6703dfa1b838,
    0x3fe6075ee71dfcd8,
    0xbfc923756a090a28,
];
SVF_FIELD_WRITES_32 :: u64.[
    0x3e804dce,
    0x3f7acd9d,
    0x3d838211,
    0x3b89e973,
    0x3f800000,
    0x3f3f3dda,
    0x0,
    0x3f0623dd,
    0xbdac724e,
    0x3f451c50,
    0x3f690b1d,
    0x3dd04be0,
    0x3c3a2d61,
    0x3f800000,
    0xbee3fac0,
    0x0,
    0x3ef4680b,
    0xbe23e459,
    0x3f99dae9,
    0x3f760de5,
    0x3d00e136,
    0x3a8702bf,
    0x3f800000,
    0x3efde250,
    0x0,
    0x3f01ff42,
    0xbde5509e,
    0x3fb6db6e,
    0x3f745001,
    0x3cffef51,
    0x3a860e16,
    0x3f800000,
    0x0,
    0x0,
    0x3f000000,
    0xbe000000,
    0x3fb6db6e,
    0x3f798f7a,
    0x3c8e7775,
    0x39a2a8f0,
    0x3fb4ce08,
    0xbea3dda7,
    0xbed3381f,
    0x3f302e7a,
    0xbe494d17,
    0x3f000000,
    0x3f79ab82,
    0x3d395c1e,
    0x3b099d61,
    0x3f800000,
    0x3efec983,
    0x403ec9e1,
    0x3f03af0c,
    0xbdc13037,
    0x3f000000,
    0x3f6b2d21,
    0x3e026c9e,
    0x3c90a960,
    0x3f800000,
    0xbe338440,
    0xbf140bb3,
    0x3ef7ab67,
    0xbe2450a4,
    0x3fb6db6e,
    0x3f754200,
    0x3cebabd5,
    0x3a627597,
    0x3f800000,
    0x3e89e03c,
    0x3ed3381f,
    0x3f010989,
    0xbdf175a5,
    0x3fb6db6e,
    0x3f745001,
    0x3cffef51,
    0x3a860e16,
    0x3f800000,
    0x0,
    0x0,
    0x3f000000,
    0xbe000000,
    0x3fb6db6e,
    0x3f798f7a,
    0x3c8e7775,
    0x39a2a8f0,
    0x3fb4ce08,
    0xbea3dda7,
    0xbed3381f,
    0x3f30617d,
    0xbe4883dd,
    0x3f000000,
    0x3f72af82,
    0x3db3bf69,
    0x3c0521d0,
    0x407ec9e1,
    0xbf7e2f01,
    0xc03ec9e1,
    0x3ff7a93a,
    0xbf1cd3d5,
    0x3f000000,
    0x3f731627,
    0x3daf1678,
    0x3bfc387f,
    0x3ed7e89b,
    0x3de9264a,
    0x3f140bb3,
    0x3e5f2bb9,
    0xbd1637fc,
    0x3fb6db6e,
    0x3f73494f,
    0x3d0aec11,
    0x3a9ea7cf,
    0x3fb4ce08,
    0xbea3dda7,
    0xbed3381f,
    0x3f3359f9,
    0xbe3ee5ed,
    0x3fb6db6e,
    0x3f745001,
    0x3cffef51,
    0x3a860e16,
    0x3f800000,
    0x0,
    0x0,
    0x3f000000,
    0xbe000000,
    0x3fb6db6e,
    0x3f798f7a,
    0x3c8e7775,
    0x39a2a8f0,
    0x3fb4ce08,
    0xbea3dda7,
    0xbed3381f,
    0x3f30114b,
    0xbe49bfd3,
    0x3f000000,
    0x3f76d990,
    0x3d816f66,
    0x3b87bcf1,
    0x0,
    0x0,
    0x3f800000,
    0x3b07bcf1,
    0x3bf9184c,
    0x3f000000,
    0x3f6f9f6f,
    0x3dd62d56,
    0x3c3f6ef9,
    0x0,
    0x0,
    0x3f800000,
    0x3bbf6ef9,
    0x3cac3a29,
    0x3fb6db6e,
    0x3f745001,
    0x3cffef51,
    0x3a860e16,
    0x0,
    0x0,
    0x3f800000,
    0x3a060e16,
    0x3af5188c,
    0x3fb6db6e,
    0x3f745001,
    0x3cffef51,
    0x3a860e16,
    0x0,
    0x0,
    0x3f800000,
    0x3b7d676a,
    0x3bd2e81b,
    0x3fb6db6e,
    0x3f798f7a,
    0x3c8e7775,
    0x39a2a8f0,
    0x3fb4ce08,
    0xbea3dda7,
    0xbed3381f,
    0x3f303af8,
    0xbe491bac,
];

svf_bits :: (x: float64) -> u64 { y := x; return << cast(*u64) *y; }
svf_bits :: (x: float32) -> u64 { y := x; return cast(u64) << cast(*u32) *y; }

svf_field_writes_match :: (t: *Test, $T: Type, golden: [] u64) {
    at := 0;
    emit :: (s: *Svf(T)) #expand {
        in: T = 0.5;
        y0 := tick(s, in);
        y1 := tick(s, -0.25 * in);
        for v: T.[s.k, s.a1, s.a2, s.a3, s.m0, s.m1, s.m2, y0, y1] {
            expect_equal(svf_bits(v), golden[at]);
            at += 1;
        }
    }
    for kind: Dsp_Filter_Kind.[.PEAKING, .LOW_SHELF, .HIGH_SHELF, .LOWPASS] {
        a: Svf(T);
        init(*a, kind, 1000, 48000, 2, 0);
        a.gain_db = 12;
        set_cutoff(*a, 1000);
        emit(*a);
        b: Svf(T);
        b.kind = kind;
        b.rate = 48000;
        b.q = 2;
        b.gain_db = -7.5;
        set_cutoff(*b, 1700);
        emit(*b);
        c: Svf(T);
        init(*c, kind, 1000, 48000, 2, 3);
        c.q = 0.7;
        set_cutoff(*c, 500);
        emit(*c);
        c.gain_db = 0;
        set_cutoff(*c, 500);
        emit(*c);
        c.kind = .HIGH_SHELF;
        c.rate = 96000;
        c.gain_db = 3;
        set_cutoff(*c, 500);
        emit(*c);
    }
    expect_equal(at, golden.count);
}

svf_public_fields_then_a_setter :: (t: *Test) {
    svf_field_writes_match(t, float64, SVF_FIELD_WRITES_64);
    svf_field_writes_match(t, float32, SVF_FIELD_WRITES_32);
    // By the design it should equal, too: the gain written is the gain you get.
    s: Svf(float64);
    init(*s, .PEAKING, 1000, RATE, 2, 0);
    s.gain_db = 12;
    set_cutoff(*s, 1000);
    if !assert_that(abs(s.m1 - 0.747038), less_than(1.0e-6)) print("m1 %\n", s.m1);
    want: Svf(float64);
    init(*want, .PEAKING, 1000, RATE, 2, 12);
    expect_equal(s.m1, want.m1);
    expect_equal(s.k, want.k);

    // A NaN gain gives NaN, as it always did, and the next real one still counts.
    zero: float64 = 0;
    s.gain_db = zero / zero;
    set_cutoff(*s, 1000);
    expect(!(s.m1 == s.m1), tprint("m1 % after a NaN gain", s.m1));
    s.gain_db = 12;
    set_cutoff(*s, 1000);
    expect_equal(s.m1, want.m1);
    expect_equal(s.k, want.k);
} @test

// Ramping across the whole range every block, on loud noise, stays bounded for each kind.
ramps_stay_bounded :: (t: *Test) {
    noise: White_Noise;
    init(*noise, seed = 13);
    x: [64] float32;
    y: [64] float32;
    q := 12.0;
    b: Biquad;
    init(*b, design_rbj(.LOWPASS, 20, RATE, q));
    s: Svf;
    init(*s, .LOWPASS, 20, RATE, q);
    c: Sos_Filter;
    init(*c, design_chebyshev1(4, 1, 20, RATE));
    stepped: Sos_Filter;
    init(*stepped, design_chebyshev1(4, 1, 20, RATE));
    worst_b, worst_s, worst_c, worst_stepped: float;
    for block: 0..4999 {
        process(*noise, x);
        f := ifx block & 1 then 20000.0 else 20.0;
        process_ramped(*b, x, y, design_rbj(.LOWPASS, f, RATE, q));
        for y worst_b = max_or_nan(worst_b, abs(it));
        process_ramped(*s, x, y, f, q);
        for y worst_s = max_or_nan(worst_s, abs(it));
        process_ramped(*c, x, y, design_chebyshev1(4, 1, f, RATE));
        for y worst_c = max_or_nan(worst_c, abs(it));
        set_coefficients(*stepped, design_chebyshev1(4, 1, f, RATE));
        process(*stepped, x, y);
        for y if !(it == it && abs(it) < 1000) worst_stepped = 1;
    }
    // A Q of 12 can ring to about 12 times the input on noise; 1000 means something has gone wrong.
    if !assert_that(worst_b, less_than(1000)) print("biquad peak %\n", worst_b);
    if !assert_that(worst_s, less_than(1000)) print("svf peak %\n", worst_s);
    if !assert_that(worst_c, less_than(1000)) print("cascade peak %\n", worst_c);
    expect(worst_stepped == 1, "stepping that cascade the same way should blow up, or this test isn't testing anything");
} @test

// set_q, set_gain_db and set_parameters give the same filter as init, as the RBJ design with those arguments, and
// keep the state: with the same value, the output doesn't notice.
svf_parameters_change_while_running :: (t: *Test) {
    noise: White_Noise(float64);
    init(*noise, seed = 17);
    x: [512] float64;
    process(*noise, x);
    for kind: Dsp_Filter_Kind.[.LOWPASS, .HIGHPASS, .BANDPASS, .BANDSTOP, .ALLPASS, .PEAKING, .LOW_SHELF, .HIGH_SHELF] {
        running: Svf(float64);
        init(*running, kind, 700, RATE, 1, 4);
        untouched: Svf(float64);
        init(*untouched, kind, 700, RATE, 1, 4);
        for v, i: x {
            if i == 100 set_q(*running, 1);
            if i == 150 set_gain_db(*running, 4);
            if i == 200 set_cutoff(*running, 700);
            if i == 250 set_parameters(*running, 700, 1, 4);
            expect_equal(tick(*running, v), tick(*untouched, v));
        }

        set_q(*running, 2.5);
        set_gain_db(*running, -7);
        set_cutoff(*running, 1900);
        reset(*running);
        fresh: Biquad(float64);
        init(*fresh, design_rbj(kind, 1900, RATE, 2.5, -7));
        for 0..300 {
            impulse: float64 = ifx it == 0 then 1.0 else 0.0;
            a, b := tick(*running, impulse), tick(*fresh, impulse);
            if !assert_that(abs(a - b), less_than(1.0e-10)) print("% sample %: svf %, rbj %\n", kind, it, a, b);
        }
    }
} @test

// Fir_Filter is scipy.signal.lfilter of the taps, sample by sample or in any blocks, in place or not, in float32 too.
fir_filter_matches_scipy :: (t: *Test) {
    f: Fir_Filter(float64);
    init(*f, FIR_TAPS);
    defer close(*f);
    for FIR_INPUT { if !assert_that(abs(tick(*f, it) - FIR_OUTPUT[it_index]), less_than(1.0e-14)) print("sample %\n", it_index); }
    reset(*f);
    y: [FIR_INPUT.count] float64;
    process(*f, array_view(FIR_INPUT, 0, 7), array_view(y, 0, 7));
    process(*f, array_view(FIR_INPUT, 7, 33), array_view(y, 7, 33));
    for y assert_that(abs(it - FIR_OUTPUT[it_index]), less_than(1.0e-14));
    reset(*f);
    in_place: [FIR_INPUT.count] float64;
    for FIR_INPUT in_place[it_index] = it;
    process(*f, in_place);
    for in_place assert_that(abs(it - FIR_OUTPUT[it_index]), less_than(1.0e-14));

    g: Fir_Filter;
    init(*g, FIR_TAPS);
    defer close(*g);
    for FIR_INPUT assert_that(abs(tick(*g, cast(float32) it) - FIR_OUTPUT[it_index]), less_than(1.0e-5));

    // Designed here, it's still SciPy's filter, and one tap is a gain.
    h := fir_kaiser(15, 3000, 16000, 5);
    defer array_free(h);
    for h assert_that(abs(it - FIR_TAPS[it_index]), less_than(1.0e-14));
    one: Fir_Filter(float64);
    init(*one, float64.[2]);
    defer close(*one);
    expect_equal(tick(*one, 3), 6.0);
    close(*one);
    close(*one);
} @test
