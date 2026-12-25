// Pan laws, stereo width and the dry/wet mixer, against their formulas.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "dsp";

pan_laws_are_what_they_say :: (t: *Test) {
    Law_Case :: struct { law: Dsp_Pan_Law; centre_db: float64; }
    cases :: Law_Case.[
        .{ .CONSTANT_POWER, -3.0102999566398120 }, // 20 log10(√½)
        .{ .MINUS_4_5_DB, -4.5154499349597180 }, // 10 log10(½ √½)
        .{ .MINUS_6_DB, -6.0205999132796240 },
        .{ .LINEAR, -6.0205999132796240 },
        .{ .BALANCE, 0 },
    ];
    db :: (x: float64) -> float64 { return 20 * log(x) / log(cast(float64) 10); }
    for c: cases {
        l, r := pan_gains(0, c.law);
        if !assert_that(abs(db(l) - c.centre_db), less_than(1.0e-12)) print("%: centre %\n", c.law, db(l));
        expect_equal(l, r);
        // Exactly 1 and 0 at the ends, clamped beyond them.
        l, r = pan_gains(-1, c.law);
        expect(l == 1 && r == 0, tprint("% at the left: %, %", c.law, l, r));
        l, r = pan_gains(3, c.law);
        expect(l == 0 && r == 1, tprint("% past the right: %, %", c.law, l, r));
        // Mirror images, and the left never rises as the pan goes right.
        last_left: float64 = 2;
        for i: -100..100 {
            p := cast(float64) i / 100;
            l1, r1 := pan_gains(p, c.law);
            l2, r2 := pan_gains(-p, c.law);
            assert_that(abs(l1 - r2), less_than(1.0e-15));
            assert_that(l1, at_most(last_left));
            last_left = l1;
            if c.law == {
                case .CONSTANT_POWER; assert_that(abs(l1 * l1 + r1 * r1 - 1), less_than(1.0e-15));
                case .MINUS_6_DB; #through;
                case .LINEAR; assert_that(abs(l1 + r1 - 1), less_than(1.0e-15));
                case .MINUS_4_5_DB; {
                    cl, cr := pan_gains(p, .CONSTANT_POWER);
                    ll, lr := pan_gains(p, .LINEAR);
                    assert_that(abs(l1 * l1 - cl * ll), less_than(1.0e-15)); // The geometric mean of the two
                }
            }
        }
    }
} @test

panner_glides_to_its_position :: (t: *Test) {
    p: Panner(float64);
    init(*p, 1000, .CONSTANT_POWER, smoothing_ms = 10);
    set_pan(*p, 1);
    mono := NewArray(20, float64,, temp);
    for *mono it.* = 1;
    left := NewArray(20, float64,, temp);
    right := NewArray(20, float64,, temp);
    process(*p, mono, left, right);
    // Ten samples of a straight line in position, then there.
    for k: 0..19 {
        position := cast(float64) min(k + 1, 10) / 10;
        l, r := pan_gains(position, .CONSTANT_POWER);
        assert_that(abs(left[k] - l), less_than(1.0e-12));
        assert_that(abs(right[k] - r), less_than(1.0e-12));
    }
    expect(left[19] == 0 && right[19] == 1);
    // Balance leaves a centred stereo signal alone.
    b: Panner(float64);
    init(*b, 1000, .BALANCE);
    a := float64.[0.5, -0.25];
    c := float64.[0.1, 0.2];
    process_stereo(*b, a, c);
    expect(a[0] == 0.5 && a[1] == -0.25 && c[0] == 0.1 && c[1] == 0.2);
} @test

stereo_width_keeps_the_mid :: (t: *Test) {
    l := float64.[1, 0.5, -0.3];
    r := float64.[0, 0.5, 0.7];
    for width: float64.[0, 1, 2, 0.5] {
        a := l;
        b := r;
        stereo_width(a, b, width);
        for i: 0..2 {
            assert_that(abs((a[i] + b[i]) - (l[i] + r[i])), less_than(1.0e-15));
            assert_that(abs((a[i] - b[i]) - width * (l[i] - r[i])), less_than(1.0e-15));
        }
    }
} @test

// An effect that only delays by 10 samples, mixed half and half: with the dry path delayed as much the output is the
// delayed input, with no comb. Without the latency it would be the average of two copies 10 apart.
dry_wet_lines_up_the_dry_path :: (t: *Test) {
    for law: Dsp_Mix_Law.[.LINEAR, .EQUAL_POWER] {
        m: Dry_Wet(float64);
        init(*m, 48000, 1, max_latency = 16, max_block = 64, law = law, smoothing_ms = 0);
        defer close(*m);
        set_mix(*m, 0.5);
        set_latency(*m, 10);
        effect: Delay_Line(float64);
        init(*effect, 10);
        defer close(*effect);
        gain: float64 = 1;
        if law == .EQUAL_POWER gain = 2 * cos(PI64 / 4); // dry + wet of the same signal
        input_at :: (n: int) -> float64 { return sin(0.05 * n) + 0.3 * sin(0.7 * n); }
        block := NewArray(64, float64,, temp);
        channels := ([] float64).[block];
        worst: float64;
        for b: 0..9 {
            for *block it.* = input_at(b * 64 + it_index);
            push_dry(*m, channels);
            for *block it.* = tick(*effect, it.*, 10);
            mix_wet(*m, channels);
            for block {
                n := b * 64 + it_index;
                want: float64 = 0;
                if n >= 10 want = gain * input_at(n - 10);
                worst = max_or_nan(worst, abs(it - want));
            }
        }
        if !assert_that(worst, less_than(1.0e-12)) print("%: off by %\n", law, worst);
    }
    // The mix is smoothed: from wet to dry in a straight line over the smoothing time.
    m: Dry_Wet(float64);
    init(*m, 1000, 1, 0, 16, .LINEAR, smoothing_ms = 8);
    defer close(*m);
    set_mix(*m, 0);
    block := NewArray(16, float64,, temp);
    channels := ([] float64).[block];
    for *block it.* = 1; // dry 1
    push_dry(*m, channels);
    for *block it.* = 0; // wet 0
    mix_wet(*m, channels);
    for block assert_that(abs(it - cast(float64) min(it_index + 1, 8) / 8), less_than(1.0e-12));
    // Equal power: dry cos(mix π/2) and wet sin(mix π/2), told apart by a dry of 1 and a wet of 0.
    e: Dry_Wet(float64);
    init(*e, 1000, 1, 0, 16, .EQUAL_POWER, smoothing_ms = 0);
    defer close(*e);
    set_mix(*e, 0.25);
    for *block it.* = 1;
    push_dry(*e, channels);
    for *block it.* = 0;
    mix_wet(*e, channels);
    assert_that(abs(block[0] - cos(PI64 / 8)), less_than(1.0e-15));
} @test
