// The Faust reverb, examples/faust_reverb, through the test host: fully as CLAP, and as VST3, VST 2 and (on macOS) AU
// for what shows the same DSP is behind every format. Run from tests/clap.jai's one test, after the other examples.
//
// What's known independently of Faust's code, from zita-rev1's design as reverbs.lib documents it and plain algebra:
// - the eight loops of the feedback delay network are tdelay(i) = floor(0.5 + SR t_i) samples for the eight loop
//   times t_i (0.153129 ... 0.219991 s). Each loop's gain is gM = 10^(-3 tdelay/(SR T60m)), which falls 60 dB in
//   T60m seconds, times a low shelf (1 + (g0/gM - 1) H1(z), H1 the bilinear one-pole lowpass at the crossover, g0
//   the same for T60dc) and a unity-DC one-pole lowpass with gain gM at the damping frequency. The loops are mixed by
//   a Hadamard matrix scaled by 1/sqrt(8), which is orthogonal, so the network's decay at a frequency lies between
//   the slowest and fastest of its loops' there. The tests work out each loop's T60 at the measured frequencies
//   from those formulas (t60_of_loop below) and check the measured decay against that range, widened by 5% for
//   the measurement.
// - the input is delayed by (pre-delay - 20) ms before the network, so the reverberation is exactly silent until then;
// - the mix is linear: dry (1 - m) + wet m, so at 0 the output is the input to the bit, and at 100 it holds no dry.
//
// The decay checks are a loose check of the design (see T60_TOLERANCE); the strict check that the archives are
// reverb.dsp is tests/faust_aot_check, against libfaust's own compilers, sample for sample.
//
// The decay is measured as ISO 3382 does: the impulse response through an octave-wide bandpass (an RBJ biquad, Q
// 1.41), its energy integrated backwards from the end (Schroeder), and a line fitted to the dB curve from -5 to -35 dB;
// T60 is -60 dB over its slope.

faust_reverb_checks :: () {
    reverb_parameters_are_described();
    reverb_is_dry_at_mix_0();
    reverb_has_no_dry_signal_at_mix_100();
    reverb_mix_changes_on_its_sample();
    reverb_decays_in_its_mid_decay_time();
    reverb_low_band_decays_in_its_low_decay_time();
    reverb_damping_shortens_the_high_band();
    reverb_silence_in_is_silence_out();
    reverb_tail_ends_clean();
    reverb_reports_its_tail();
    reverb_in_other_formats();
}

#scope_file

SR : float64 : 48000;
BLOCK :: 512;
REVERB_ID :: "org.jai-libs.audio-plugin.faust-reverb";

// zita-rev1's loops add 1e-20 a sample against denormals (reverbs.lib line 359, `staynormal = 10.0^(-20)`, added
// in each loop's filter, line 370), so its output is never exactly 0 for long; everything else is exact. That offset
// first reaches the output 4618 samples after the state is cleared: round the shortest feedback path, line 3's
// 6136 - 1517 = 4619 samples, less the one-sample delay of Faust's `~`, which is counted in the loop's length but
// comes before the offset is added. After that it's below STAYNORMAL_BOUND: 1e-20 in each of 8 loops, through a
// unit-gain network and a wet gain under 1, can't reach 1e-18.
STAYNORMAL_FROM :: 4618;
STAYNORMAL_BOUND :: 1.0e-18;

TDELAYS :: float64.[0.153129, 0.210389, 0.127837, 0.256891, 0.174713, 0.192303, 0.125000, 0.219991];

reverb_path :: () -> string { return build("examples/faust_reverb/build.jai", "examples/faust_reverb/Reverb.clap"); }

open_reverb :: (library: *Clap_Library) -> Clap_Instance {
    lib, error := open_clap(reverb_path());
    assert(error == "", "%", error);
    library.* = lib;
    plugin, plugin_error := create_plugin(library, REVERB_ID, SR, BLOCK);
    assert(plugin_error == "", "%", plugin_error);
    return plugin;
}

param :: (plugin: Clap_Instance, name: string) -> u32 {
    i := find_param(plugin, name);
    assert(i >= 0, "the reverb has no % parameter", name);
    return plugin.params[i].id;
}

Stereo :: struct { left: [] float; right: [] float; }

// Runs `left` and `right` through the plugin in blocks; the queued parameter changes go into the first block.
run :: (plugin: Clap_Instance, left: [] float, right: [] float) -> Stereo {
    frames := left.count;
    out := Stereo.{NewArray(frames, float,, temp), NewArray(frames, float,, temp)};
    at := 0;
    while at < frames {
        n := min(BLOCK, frames - at);
        expect(process(plugin, .[array_view(left, at, n), array_view(right, at, n)], .[array_view(out.left, at, n), array_view(out.right, at, n)]));
        at += n;
    }
    return out;
}

impulse :: (frames: int) -> [] float {
    x := NewArray(frames, float,, temp);
    x[0] = 1;
    return x;
}

// Uniform noise in [-0.5, 0.5) from a fixed xorshift, so a run is the same each time.
noise :: (frames: int, seed: u32) -> [] float {
    x := NewArray(frames, float,, temp);
    s := seed;
    for * x {
        s ^= s << 13; s ^= s >> 17; s ^= s << 5;
        it.* = cast(float) (s / 4294967296.0 - 0.5);
    }
    return x;
}

reset_plugin :: (plugin: Clap_Instance) {
    plugin.plugin.stop_processing(plugin.plugin);
    plugin.plugin.reset(plugin.plugin);
    plugin.plugin.start_processing(plugin.plugin);
}

// ---- the design's numbers

Complex :: struct { re: float64; im: float64; }
mul :: (a: Complex, b: Complex) -> Complex { return .{a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re}; }
div :: (a: Complex, b: Complex) -> Complex {
    d := b.re * b.re + b.im * b.im;
    return .{(a.re * b.re + a.im * b.im) / d, (a.im * b.re - a.re * b.im) / d};
}
magnitude :: (a: Complex) -> float64 { return sqrt(a.re * a.re + a.im * a.im); }

// The T60, in seconds, of loop `i` at `f` Hz, from the formulas at the top of this file.
t60_of_loop :: (i: int, f: float64, crossover: float64, damping: float64, t60dc: float64, t60m: float64) -> float64 {
    tdelay := floor(0.5 + SR * TDELAYS[i]);
    g0 := pow(10.0, -3 * tdelay / (SR * t60dc));
    gm := pow(10.0, -3 * tdelay / (SR * t60m));
    w := TAU64 * f / SR;
    z1 := Complex.{cos(w), -sin(w)};    // z^-1 on the unit circle
    // H1(z) = K (1 + z^-1) / ((1 + K) + (K - 1) z^-1), K = tan(pi fc/SR): the bilinear one-pole lowpass at fc.
    k := tan(PI64 * crossover / SR);
    h1 := div(Complex.{k * (1 + z1.re), k * z1.im}, Complex.{(1 + k) + (k - 1) * z1.re, (k - 1) * z1.im});
    shelf := magnitude(Complex.{1 + (g0 / gm - 1) * h1.re, (g0 / gm - 1) * h1.im});
    // The unity-DC one-pole (1 - p)/(1 - p z^-1) with gain gm at the damping frequency (at Nyquist above 0.49 SR).
    c := ifx damping > 0.49 * SR then -1.0 else cos(TAU64 * damping / SR);
    mbo2 := (1 - gm * gm * c) / (1 - gm * gm);
    p := mbo2 - sqrt(max(cast(float64) 0, mbo2 * mbo2 - 1));
    lowpass := (1 - p) / magnitude(Complex.{1 - p * z1.re, -p * z1.im});
    loop_gain := gm * shelf * lowpass;
    // 20 log10(loop_gain) dB every tdelay samples: -60 dB takes this long.
    return -60 * (tdelay / SR) / (20 * log(loop_gain) / log(10.0));
}

// The slowest and fastest loops' T60 over the octave band around `f`, at its edges and centre.
t60_range :: (f: float64, crossover: float64, damping: float64, t60dc: float64, t60m: float64) -> lo: float64, hi: float64 {
    lo, hi: float64 = FLOAT64_MAX, 0;
    for edge: float64.[f / sqrt(2.0), f, f * sqrt(2.0)] for i: 0..7 {
        t := t60_of_loop(i, edge, crossover, damping, t60dc, t60m);
        lo = min(lo, t);
        hi = max(hi, t);
    }
    return lo, hi;
}

// ---- measurement

// `x` through an RBJ constant-0-dB-peak bandpass at `f0` with Q `q`.
bandpass :: (x: [] float, f0: float64, q := 1.41) -> [] float64 {
    w := TAU64 * f0 / SR;
    alpha := sin(w) / (2 * q);
    a0 := 1 + alpha;
    b0, b2 := alpha / a0, -alpha / a0;
    a1, a2 := -2 * cos(w) / a0, (1 - alpha) / a0;
    y := NewArray(x.count, float64,, temp);
    x1, x2, y1, y2: float64;
    for x {
        v := b0 * it + b2 * x2 - a1 * y1 - a2 * y2;
        x2, x1 = x1, it;
        y2, y1 = y1, v;
        y[it_index] = v;
    }
    return y;
}

// T60 of a stereo impulse response in the octave band at `f`: Schroeder's backward integral of both channels'
// energy (two decorrelated responses, which halves the spread of one), a least-squares line from -5 to -35 dB.
measure_t60 :: (ir: Stereo, f: float64) -> float64 {
    l := bandpass(ir.left, f);
    r := bandpass(ir.right, f);
    edc := NewArray(l.count, float64,, temp);
    sum: float64;
    for < l { sum += it * it + r[it_index] * r[it_index]; edc[it_index] = sum; }
    start := -1;
    end := -1;
    for edc {
        db := 10 * log(it / edc[0]) / log(10.0);
        if start < 0 && db <= -5 start = it_index;
        if db <= -35 { end = it_index; break; }
    }
    if start < 0 || end < 0 return -1;
    n, st, sd, stt, std: float64;
    for start..end {
        t := it / SR;
        d := 10 * log(edc[it] / edc[0]) / log(10.0);
        n += 1; st += t; sd += d; stt += t * t; std += t * d;
    }
    slope := (n * std - st * sd) / (n * stt - st * st);   // dB per second
    return -60 / slope;
}

set_decay :: (plugin: Clap_Instance, crossover: float64, damping: float64, t60dc: float64, t60m: float64) {
    set_param(plugin, param(plugin, "Low crossover"), crossover);
    set_param(plugin, param(plugin, "HF damping"), damping);
    set_param(plugin, param(plugin, "Low decay"), t60dc);
    set_param(plugin, param(plugin, "Mid decay"), t60m);
    set_param(plugin, param(plugin, "Mix"), 100);
}

check_decay :: (plugin: Clap_Instance, f: float64, crossover: float64, damping: float64, t60dc: float64, t60m: float64, loc := #caller_location) -> float64 {
    lo, hi := t60_range(f, crossover, damping, t60dc, t60m);
    frames := cast(int) (SR * (1.2 * hi + 0.5));
    got := measure_t60(run(plugin, impulse(frames), impulse(frames)), f);
    expect(got >= (1 - T60_TOLERANCE) * lo && got <= (1 + T60_TOLERANCE) * hi,
           tprint("at % Hz (crossover %, damping %, low % s, mid % s) T60 is % s; the loops give % to % s", f, crossover, damping, t60dc, t60m, got, lo, hi), loc = loc);
    print("T60 at % Hz (crossover %, damping %, low % s, mid % s): % s, the loops % to % s\n", f, crossover, damping, t60dc, t60m, got, lo, hi);
    return got;
}

// How far outside the loops' range a measured T60 may be. Not 5%, as first written: the loops' formula counts each
// loop's allpass as a plain delay, but an allpass comb (coefficient 0.6) holds energy in a loop of its own, with
// no loss, longer at some frequencies than others, so the slowest modes outlast the formula; and one impulse
// response's band energy fluctuates. Measured on linux-x64, from 1 to 8 s: 0.97 to 1.07 times the loops' range
// with one channel, which both channels together narrow.
T60_TOLERANCE :: 0.10;

// ---- the checks

reverb_parameters_are_described :: () {
    library: Clap_Library;
    plugin := open_reverb(*library);
    defer { close(*plugin); close(*library); }
    expect_equal(plugin.params.count, 6);
    if plugin.params.count != 6 return;
    want := struct { name: string; min: float64; max: float64; default_value: float64; }.[
        .{"Pre-delay", 20, 100, 40}, .{"Low crossover", 50, 1000, 200}, .{"Low decay", 1, 8, 3},
        .{"Mid decay", 1, 8, 2}, .{"HF damping", 1500, 23520, 6000}, .{"Mix", 0, 100, 25},
    ];
    for want {
        p := plugin.params[it_index];
        expect(p.name == it.name && p.min == it.min && p.max == it.max && p.default_value == it.default_value, tprint("parameter %: %", it_index, p));
    }
    expect_equal(value_to_text(plugin, param(plugin, "Mid decay"), 2.5), "2.5 s");
    expect_equal(value_to_text(plugin, param(plugin, "Mix"), 30), "30 %");
}

reverb_is_dry_at_mix_0 :: () {
    library: Clap_Library;
    plugin := open_reverb(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, param(plugin, "Mix"), 0);
    left, right := noise(48000, 1), noise(48000, 2);
    out := run(plugin, left, right);
    same := true;
    for 0..left.count - 1 if out.left[it] != left[it] || out.right[it] != right[it] { same = false; break; }
    expect(same, "at mix 0 the output isn't the input");
}

reverb_has_no_dry_signal_at_mix_100 :: () {
    library: Clap_Library;
    plugin := open_reverb(*library);
    defer { close(*plugin); close(*library); }
    // At 20 ms the input delay is 0: an impulse's reverberation, with no dry impulse at sample 0.
    set_param(plugin, param(plugin, "Mix"), 100);
    set_param(plugin, param(plugin, "Pre-delay"), 20);
    short := run(plugin, impulse(24000), impulse(24000));
    reset_plugin(plugin);
    // At 100 ms it's 80 ms, 3840 samples: the same response, that much later, to within the loops' 1e-20 offsets,
    // which start at the clear, not at the impulse.
    set_param(plugin, param(plugin, "Mix"), 100);
    set_param(plugin, param(plugin, "Pre-delay"), 100);
    long := run(plugin, impulse(24000), impulse(24000));
    first := -1;
    for short.left if it != 0 || short.right[it_index] != 0 { first = it_index; break; }
    // The first echo comes out of the diffusion allpasses, the longest of which is 0.031604 s, 1517 samples.
    expect(first > 0 && first <= 1517, tprint("pre-delay 20 ms: the wet output starts at sample %", first));
    silent := true;
    worst: float64;
    for 0..3839 if long.left[it] != 0 || long.right[it] != 0 silent = false;
    for 3840..23999 worst = max(worst, abs(cast(float64) long.left[it] - short.left[it - 3840]), abs(cast(float64) long.right[it] - short.right[it - 3840]));
    shifted := worst < STAYNORMAL_BOUND;
    expect(silent, "pre-delay 100 ms: the output isn't silent for the 80 ms input delay");
    expect(shifted, tprint("pre-delay 100 ms: the response differs by up to % from pre-delay 20 ms's moved 3840 samples later", formatFloat(worst, mode = .SCIENTIFIC)));
    print("pre-delay 20 ms: the first wet sample is %\n", first);
}

// Mix goes from 0 to 100 at sample 300, with a 100 ms pre-delay (80 ms, 3840 samples, of input delay): before 300 the
// output is the input exactly, and from 300 until the reverberation starts, exactly silent.
reverb_mix_changes_on_its_sample :: () {
    library: Clap_Library;
    plugin := open_reverb(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, param(plugin, "Pre-delay"), 100);
    set_param(plugin, param(plugin, "Mix"), 0);
    set_param(plugin, param(plugin, "Mix"), 100, time = 300);
    left, right := noise(BLOCK, 3), noise(BLOCK, 4);
    out := Stereo.{NewArray(BLOCK, float,, temp), NewArray(BLOCK, float,, temp)};
    expect(process(plugin, .[left, right], .[out.left, out.right]));
    dry_before, silent_after := true, true;
    for 0..299 if out.left[it] != left[it] || out.right[it] != right[it] dry_before = false;
    for 300..BLOCK - 1 if out.left[it] != 0 || out.right[it] != 0 silent_after = false;
    expect(dry_before, "before the mix's change at sample 300 the output isn't the input");
    expect(silent_after, "after the mix's change to 100 at sample 300 the dry signal is still there");
}

reverb_decays_in_its_mid_decay_time :: () {
    library: Clap_Library;
    plugin := open_reverb(*library);
    defer { close(*plugin); close(*library); }
    // One decay time everywhere, the damping at its top (as good as Nyquist): every loop falls 60 dB in about T60.
    for t60: float64.[1, 2.5, 8] {
        set_decay(plugin, 200, 23520, t60, t60);
        check_decay(plugin, 1000, 200, 23520, t60, t60);
        reset_plugin(plugin);
    }
}

reverb_low_band_decays_in_its_low_decay_time :: () {
    library: Clap_Library;
    plugin := open_reverb(*library);
    defer { close(*plugin); close(*library); }
    // 6 s at 0 Hz, 1.5 s in the middle, crossing over at 500 Hz: the 63 Hz band rings much longer than the 2 kHz band.
    set_decay(plugin, 500, 23520, 6, 1.5);
    check_decay(plugin, 63, 500, 23520, 6, 1.5);
    reset_plugin(plugin);
    set_decay(plugin, 500, 23520, 6, 1.5);
    check_decay(plugin, 2000, 500, 23520, 6, 1.5);
}

reverb_damping_shortens_the_high_band :: () {
    library: Clap_Library;
    plugin := open_reverb(*library);
    defer { close(*plugin); close(*library); }
    // At the damping frequency the loops' gain is squared: T60 halves, from 3 s at 500 Hz to about 1.5 s at 4 kHz.
    set_decay(plugin, 100, 4000, 3, 3);
    mid := check_decay(plugin, 500, 100, 4000, 3, 3);
    reset_plugin(plugin);
    set_decay(plugin, 100, 4000, 3, 3);
    high := check_decay(plugin, 4000, 100, 4000, 3, 3);
    // The octave around 4 kHz spans 1.2 to 1.9 s of loop T60s; at 4 kHz itself they're near 1.5 s, half of 3.
    expect(abs(t60_of_loop(0, 4000, 100, 4000, 3, 3) - 1.5) < 0.1, tprint("the formula gives % s at the damping frequency", t60_of_loop(0, 4000, 100, 4000, 3, 3)));
    expect(high < 0.7 * mid, tprint("damping at 4 kHz: T60 is % s at 4 kHz against % s at 500 Hz", high, mid));
}

// Silence into a fresh instance: exact zeros until the loops' 1e-20 offset comes round (STAYNORMAL_FROM), then under
// STAYNORMAL_BOUND, with no NaN, infinity or denormal. Then a second of loud noise and a reset: silence in gives the
// same output to the bit, so the reset clears all 2 MB of state.
reverb_silence_in_is_silence_out :: () {
    library: Clap_Library;
    plugin := open_reverb(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, param(plugin, "Mix"), 100);
    set_param(plugin, param(plugin, "Mid decay"), 8);
    set_param(plugin, param(plugin, "Low decay"), 8);
    zeros := NewArray(cast(int) SR * 2, float,, temp);
    fresh := run(plugin, zeros, zeros);
    exact, bounded, clean := true, true, true;
    peak: float64;
    for ch: [] float.[fresh.left, fresh.right] for ch {
        if it_index < STAYNORMAL_FROM && it != 0 exact = false;
        peak = max(peak, abs(cast(float64) it));
        if !is_clean(it) clean = false;
    }
    expect(exact, tprint("silence into a fresh instance isn't exactly 0 for its first % samples", STAYNORMAL_FROM));
    expect(peak < STAYNORMAL_BOUND, tprint("silence into a fresh instance gives up to % out", formatFloat(peak, mode = .SCIENTIFIC)));
    expect(clean, "silence in gives a NaN, infinity or denormal out");
    print("silence in: exact 0 for % samples, then up to %\n", STAYNORMAL_FROM, formatFloat(peak, mode = .SCIENTIFIC));

    run(plugin, noise(cast(int) SR, 7), noise(cast(int) SR, 8));
    reset_plugin(plugin);
    again := run(plugin, zeros, zeros);
    same := true;
    for 0..zeros.count - 1 if again.left[it] != fresh.left[it] || again.right[it] != fresh.right[it] { same = false; break; }
    expect(same, "after sound and a reset, silence in doesn't give what it gave a fresh instance");
}

// A second of loud noise, then 30 s of silence at the longest decays: the tail falls away (8 s to fall 60 dB, so
// under -150 dB after 30 s) with no NaN, infinity or denormal on the way.
reverb_tail_ends_clean :: () {
    library: Clap_Library;
    plugin := open_reverb(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, param(plugin, "Mix"), 100);
    set_param(plugin, param(plugin, "Mid decay"), 8);
    set_param(plugin, param(plugin, "Low decay"), 8);
    set_param(plugin, param(plugin, "HF damping"), 23520);
    frames := cast(int) (SR * 31);
    left, right := NewArray(frames, float,, temp), NewArray(frames, float,, temp);
    loud_l, loud_r := noise(cast(int) SR, 5), noise(cast(int) SR, 6);
    for 0..loud_l.count - 1 { left[it] = 2 * loud_l[it]; right[it] = 2 * loud_r[it]; }
    out := run(plugin, left, right);
    clean := true;
    for ch: [] float.[out.left, out.right] for ch if !is_clean(it) clean = false;
    expect(clean, "the tail has a NaN, infinity or denormal");
    early, late: float64;
    for cast(int) SR..cast(int) (2 * SR) - 1 early = max(early, abs(cast(float64) out.left[it]));
    for frames - cast(int) SR..frames - 1 late = max(late, abs(cast(float64) out.left[it]));
    expect(early > 0.01, tprint("just after the noise the tail peaks at only %", early));
    expect(late < 1.0e-6, tprint("after 30 s the tail still peaks at %", late));
    print("tail: % just after, % after 30 s\n", early, formatFloat(late, mode = .SCIENTIFIC));
}

is_clean :: (x: float) -> bool {
    a := abs(x);
    if a != a || a > FLOAT32_MAX return false;      // NaN, infinity
    return a == 0 || a >= FLOAT32_MIN;               // FLOAT32_MIN: the smallest normal float
}

reverb_reports_its_tail :: () {
    library: Clap_Library;
    plugin := open_reverb(*library);
    defer { close(*plugin); close(*library); }
    tail := cast(*C.clap_plugin_tail) plugin.plugin.get_extension(plugin.plugin, C.CLAP_EXT_TAIL.data);
    expect(tail != null, "no clap.tail extension");
    if tail expect_equal(tail.get(plugin.plugin), cast(u32) 580800);    // 12.1 s at 48 kHz
}

// At the defaults (mix 25, pre-delay 40 ms: 960 samples of input delay) an impulse gives 0.75 at once and then silence
// until the reverberation, through every format's host.
reverb_in_other_formats :: () {
    #if OS == .WINDOWS      suffix := ".dll";
    else #if OS == .MACOS   suffix := ".vst";
    else                    suffix := ".so";
    reverb_path();
    root := tprint("%../examples/faust_reverb", #filepath);
    check :: (format: string, l: [] float, r: [] float) #expand {
        ok := l[0] == 0.75 && r[0] == 0.75;
        for 1..959 if l[it] != 0 || r[it] != 0 ok = false;
        expect(ok, tprint("%: an impulse at the defaults gives % and %, then not silence until 960", format, l[0], r[0]));
        late: float;
        for 960..l.count - 1 late = max(late, abs(l[it]));
        expect(late > 1.0e-4, tprint("%: no reverberation", format));
    }
    frames := 8 * BLOCK;
    {
        library, error := open_vst2(tprint("%/Reverb%", root, suffix));
        defer close(*library);
        expect_equal(error, "");
        plugin, plugin_error := create_vst2_plugin(*library, SR, BLOCK);
        defer close(*plugin);
        expect_equal(plugin_error, "");
        if !plugin_error {
            expect_equal(dispatch(plugin.instance, .GET_TAIL_SAMPLES), 580800);
            input := impulse(frames);
            l, r := NewArray(frames, float,, temp), NewArray(frames, float,, temp);
            for at: 0..frames / BLOCK - 1 {
                in := array_view(input, at * BLOCK, BLOCK);
                expect(process(plugin, .[in, in], .[array_view(l, at * BLOCK, BLOCK), array_view(r, at * BLOCK, BLOCK)]));
            }
            check("VST 2", l, r);
        }
    }
    {
        library, error := open_vst3(tprint("%/Reverb.vst3", root));
        defer close(*library);
        expect_equal(error, "");
        if !error && library.classes.count {
            plugin, plugin_error := create_plugin(*library, library.classes[0].cid, SR, BLOCK);
            defer close(*plugin);
            expect_equal(plugin_error, "");
            if !plugin_error {
                expect_equal(plugin.processor.lpVtbl.getTailSamples(plugin.processor), cast(u32) 580800);
                input := impulse(frames);
                l, r := NewArray(frames, float,, temp), NewArray(frames, float,, temp);
                for at: 0..frames / BLOCK - 1 {
                    in := array_view(input, at * BLOCK, BLOCK);
                    expect(process(plugin, .[in, in], .[array_view(l, at * BLOCK, BLOCK), array_view(r, at * BLOCK, BLOCK)]));
                }
                check("VST3", l, r);
            }
        }
    }
    #if OS == .MACOS {
        unit, error := open_au(tprint("%/Reverb.component", root), SR, BLOCK);
        defer close(*unit);
        expect_equal(error, "");
        if !error {
            tail: float64;
            size: u32 = size_of(float64);
            expect_equal(AU.AudioUnitGetProperty(unit.unit, AU.kAudioUnitProperty_TailTime, AU.kAudioUnitScope_Global, 0, *tail, *size), 0);
            want: float64 = 12.1;     // typed: a bare 12.1 would reach expect_equal as float32
            expect_equal(tail, want);
            input := impulse(frames);
            l, r := NewArray(frames, float,, temp), NewArray(frames, float,, temp);
            for at: 0..frames / BLOCK - 1 {
                in := array_view(input, at * BLOCK, BLOCK);
                expect_equal(process(unit, .[in, in], .[array_view(l, at * BLOCK, BLOCK), array_view(r, at * BLOCK, BLOCK)]), 0);
            }
            check("AU", l, r);
        }
    }
}
