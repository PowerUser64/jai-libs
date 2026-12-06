// SPDX-License-Identifier: GPL-2.0-or-later
// The pitch-shift plugin, built from pitch_shift.jai with its build script and driven through libs/audio-plugin's
// test host in every format, against values known without the plugin:
//
// - the latency, worked out by hand from the formula in pitch_shift.jai's max_lag (in Python:
//   ceil(3075 * (2**(13/12) * 2/3 + 1/3)) + 1024 + 256 = 6649 at 44.1 and 48 kHz, and
//   ceil(6147 * (2**(13/12) * 2/3 + 1/3)) + 2048 + 512 = 13293 at 96 kHz), and the same in every format;
// - at 0 semitones, the output is the input exactly, that many samples later, so the measured delay is the reported
//   latency, and the error bound is zero;
// - a 440 Hz sine comes out at 440 * 2^(n/12) Hz, from zero crossings, within 0.01% (0.17 cents), and the strongest of
//   the expected and the original frequency is the expected one by at least 40 dB;
// - silence stays exactly silent;
// - sample for sample, the output is the port's own streaming API's (Stretcher, driven directly here with the same
//   changes at the same samples), delayed by the latency, with random block sizes and parameter changes; that also
//   shows the FIFO never ran dry, and the Stretcher's lag, measured here, stays within the latency.
#import "Basic";
#import "Math";
#import "String";
#import "Process";
#import "Extensions/Testing";
#import "audio-plugin/host";
#import "vst3";
#import "vst2";
Stretch :: #import "staffpad-timestretch";

RATE :: cast(float64) 48000;
LATENCY_48K :: 6649;
LATENCY_96K :: 13293;
MAX_FRAMES :: 512;
ID :: "org.jai-libs.staffpad-timestretch.pitch-shift";
SEMITONES :: 1;
CENTS :: 2;
FORMANTS :: 3;
REDUCE_IMAGING :: 4;

#if OS == .WINDOWS      VST2_SUFFIX :: ".dll";
else #if OS == .MACOS   VST2_SUFFIX :: ".vst";
else                    VST2_SUFFIX :: ".so";

built := false;
plugin_path :: (suffix: string) -> string {
    here := tprint("%..", #filepath);
    if !built {
        result, out, err := run_command("jaic", "build.jai", "-import_dir", "../../../../libs", working_directory = here, capture_and_return_output = true,, temp);
        assert(result.exit_code == 0, "building the plugin failed:\n%\n%", out, err);
        built = true;
    }
    return tprint("%/PitchShift%", here, suffix);
}

// --- Signals

sine :: (frequency: float64, frames: int, amplitude := 0.5, sample_rate := RATE) -> [] float {
    s := NewArray(frames, float,, temp);
    for * s it.* = cast(float) (amplitude * sin(TAU64 * frequency * it_index / sample_rate));
    return s;
}

// Deterministic noise in -0.5 to 0.5.
noise :: (frames: int, seed: u64) -> [] float {
    s := NewArray(frames, float,, temp);
    x := seed;
    for * s {
        x = x * 6364136223846793005 + 1442695040888963407;
        it.* = (cast(float) (x >> 40) / cast(float) (1 << 24)) - 0.5;
    }
    return s;
}

// Frequency from upward zero crossings in [start, end), interpolated between samples.
zero_crossing_frequency :: (s: [] float, start: int, end: int, sample_rate := RATE) -> float64 {
    first, last: float64 = -1, -1;
    count := 0;
    for i: start..end - 2 {
        if s[i] < 0 && s[i + 1] >= 0 {
            at := i + s[i] / (s[i] - s[i + 1]);
            if first < 0 first = at;
            last = at;
            count += 1;
        }
    }
    if count < 2 return 0;
    return (count - 1) * sample_rate / (last - first);
}

// Magnitude at `frequency` over [start, start + n), Hann-windowed.
magnitude_at :: (s: [] float, start: int, n: int, frequency: float64, sample_rate := RATE) -> float64 {
    re, im: float64;
    for i: 0..n - 1 {
        w := 0.5 - 0.5 * cos(TAU64 * i / n);
        a := TAU64 * frequency * i / sample_rate;
        re += w * s[start + i] * cos(a);
        im -= w * s[start + i] * sin(a);
    }
    return sqrt(re * re + im * im);
}

// --- The reference: the port's Stretcher, given the changes the plugin gets, the way the plugin applies them

Change :: struct {
    time: int;
    semitones: s32;
    cents: float;
    formants: bool;
    reduce_imaging := true;
}

pitch_of :: (c: Change) -> float64 {
    return pow(2.0, (cast(float64) c.semitones + cast(float64) c.cents / 100) / 12);
}

// Its output, aligned with the input, and the most its output lagged its input.
reference :: (left_in: [] float, right_in: [] float, changes: [] Change, sample_rate := RATE, window := 4096, step := 0) -> [2][] float, int {
    s: Stretch.Stretcher;
    ok, error := Stretch.init(*s, 2, 1.0, 1.0, cast(int) sample_rate, preserve_formants = true, fft_size = window);
    assert(ok, "%", error);
    defer Stretch.deinit(*s);
    out: [2][] float;
    for * out it.* = NewArray(left_in.count, float,, temp);
    pitch: float64 = 1;
    pushed, pulled, max_lag := 0, 0, 0;
    next := 0;
    while pushed < left_in.count {
        while next < changes.count && changes[next].time <= pushed {
            c := changes[next];
            p := pitch_of(c);
            if p != pitch { Stretch.set_ratio(*s, 1.0, p); pitch = p; }
            s.core.shift_formants = c.formants && pitch != 1;
            s.core.reduce_imaging = c.reduce_imaging;
            next += 1;
        }
        until := ifx next < changes.count then changes[next].time else left_in.count;
        while pushed < until {
            // With `step`, a few samples at a time, so the lag is seen at every point a host block could end.
            n := ifx step then min(step, until - pushed) else until - pushed;
            consumed := Stretch.push(*s, .{n, left_in.data + pushed}, .{n, right_in.data + pushed});
            pushed += consumed;
            while true {
                n := Stretch.pull(*s, .{out[0].count - pulled, out[0].data + pulled}, .{out[1].count - pulled, out[1].data + pulled});
                if !n break;
                pulled += n;
            }
            max_lag = max(max_lag, pushed - pulled);
        }
    }
    return out, max_lag;
}

// --- Through the CLAP host, in blocks of `sizes` (cycled), with the changes queued at their samples

run_clap :: (left_in: [] float, right_in: [] float, changes: [] Change, sizes: [] int = .[MAX_FRAMES], sample_rate := RATE) -> [2][] float, reported: int {
    library, error := open_clap(plugin_path(".clap"));
    assert(error == "", "%", error);
    defer close(*library);
    plugin, plugin_error := create_plugin(*library, ID, sample_rate, MAX_FRAMES);
    assert(plugin_error == "", "%", plugin_error);
    defer close(*plugin);
    reported, has := latency(plugin);
    assert(has, "no latency extension");
    out: [2][] float;
    for * out it.* = NewArray(left_in.count, float,, temp);
    at, block, next := 0, 0, 0;
    while at < left_in.count {
        n := min(sizes[block % sizes.count], left_in.count - at);
        block += 1;
        while next < changes.count && changes[next].time < at + n {
            c := changes[next];
            time := max(c.time - at, 0);
            set_param(plugin, SEMITONES, cast(float64) c.semitones, time);
            set_param(plugin, CENTS, c.cents, time);
            set_param(plugin, FORMANTS, ifx c.formants then 1.0 else 0.0, time);
            set_param(plugin, REDUCE_IMAGING, ifx c.reduce_imaging then 1.0 else 0.0, time);
            next += 1;
        }
        ins := pair(.{n, left_in.data + at}, .{n, right_in.data + at});
        outs := pair(.{n, out[0].data + at}, .{n, out[1].data + at});
        assert(process(plugin, ins, outs));
        at += n;
    }
    return out, reported;
}

// The aligned reference must equal the plugin's output `latency` samples later, exactly; before that, silence.
expect_delayed_copy :: (output: [2][] float, expected: [2][] float, latency: int, what: string) {
    for ch: 0..1 {
        first_bad := -1;
        for t: 0..output[ch].count - 1 {
            want := ifx t < latency then 0.0 else expected[ch][t - latency];
            if output[ch][t] != want { first_bad = t; break; }
        }
        expect(first_bad < 0, tprint("%: channel % differs first at sample % (% against %)", what, ch, first_bad, output[ch][max(first_bad, 0)], ifx first_bad >= latency then expected[ch][first_bad - latency] else 0.0));
    }
}

// --- The tests

// One test, running the checks in order, since they share one build of the plugin.
pitch_shift_plugin :: (t: *Test) {
    reports_its_latency_in_every_format();
    zero_semitones_is_the_input_exactly_after_the_latency();
    a_sine_comes_out_at_the_shifted_frequency();
    silence_stays_silent();
    matches_the_port_streaming_api_sample_for_sample();
    the_latency_covers_the_worst_lag();
    every_format_gives_the_same_audio();
} @test


reports_its_latency_in_every_format :: () {
    for rate: float64.[44100, 48000, 96000] {
        expected := ifx rate == 96000 then LATENCY_96K else LATENCY_48K;
        library, error := open_clap(plugin_path(".clap"));
        assert(error == "", "%", error);
        plugin, plugin_error := create_plugin(*library, ID, rate, MAX_FRAMES);
        assert(plugin_error == "", "%", plugin_error);
        reported, has := latency(plugin);
        expect(has && reported == expected, tprint("CLAP at % Hz: % (extension: %), not %", rate, reported, has, expected));
        close(*plugin);
        close(*library);

        vst3, vst3_error := open_vst3(plugin_path(".vst3"));
        assert(vst3_error == "", "%", vst3_error);
        instance, instance_error := create_plugin(*vst3, vst3.classes[0].cid, rate, MAX_FRAMES);
        assert(instance_error == "", "%", instance_error);
        expect_equal(latency(instance), expected);
        close(*instance);
        close(*vst3);

        vst2, vst2_error := open_vst2(plugin_path(VST2_SUFFIX));
        assert(vst2_error == "", "%", vst2_error);
        effect, effect_error := create_vst2_plugin(*vst2, rate, MAX_FRAMES);
        assert(effect_error == "", "%", effect_error);
        expect_equal(latency(effect), expected);
        close(*effect);
        close(*vst2);

        #if OS == .MACOS {
            unit, unit_error := open_au(plugin_path(".component"), rate, MAX_FRAMES);
            assert(unit_error == "", "%", unit_error);
            seconds, status := latency(unit);
            expect(status == 0 && abs(seconds * rate - expected) < 1.0e-6, tprint("AU at % Hz: % s, status %", rate, seconds, status));
            close(*unit);
        }
    }
}

zero_semitones_is_the_input_exactly_after_the_latency :: () {
    frames := 30000;
    left := noise(frames, 1);
    right := sine(1000, frames);
    output, latency := run_clap(left, right, .[]);
    expect_equal(latency, LATENCY_48K);
    expect_delayed_copy(output, .[left, right], latency, "0 semitones");
    // So the measured delay is the latency: the first sample out that isn't silence is the input's first, at it.
    first := -1;
    for output[0] if it != 0 { first = it_index; break; }
    expect_equal(first - latency, 0);   // noise(…)[0] isn't 0
}

a_sine_comes_out_at_the_shifted_frequency :: () {
    F :: 440.0;
    frames := 60000;
    for n: float.[-12, -7, -5, -1, 3, 7, 12, 4.5] {
        semitones := cast(s32) floor(n);
        cents := (n - semitones) * 100;
        input := sine(F, frames);
        output, latency := run_clap(input, input, .[.{time = 0, semitones = semitones, cents = cents}]);
        expected := F * pow(2.0, cast(float64) n / 12);
        // A steady stretch, well after the start-up.
        start := latency + 8192;
        measured := zero_crossing_frequency(output[0], start, frames);
        expect(abs(measured / expected - 1) < 0.0001, tprint("% semitones: % Hz, expected % Hz", n, measured, expected));
        wanted := magnitude_at(output[0], start, 16384, expected);
        original := magnitude_at(output[0], start, 16384, F);
        print("% semitones: % Hz, expected % Hz (% cents off); % dB over the original\n", n, measured, expected, 1200 * log(measured / expected) / log(2.0), 20 * log(wanted / original) / log(10.0));
        expect(wanted > 100 * original, tprint("% semitones: % at % Hz against % at the original %", n, wanted, expected, original, F));
        // And stereo channels, given the same, stay the same.
        same := true;
        for output[0] if it != output[1][it_index] { same = false; break; }
        expect(same, tprint("% semitones: the channels differ", n));
    }
}

silence_stays_silent :: () {
    frames := 30000;
    silence := NewArray(frames, float,, temp);
    for n: s32.[0, -12, 7, 12] {
        for formants: bool.[false, true] {
            output := run_clap(silence, silence, .[.{time = 0, semitones = n, formants = formants}]);
            loudest := 0.0;
            for ch: output for ch loudest = max(loudest, abs(it));
            expect(loudest == 0, tprint("% semitones, formants %: % in silence", n, formants, loudest));
        }
    }
}

matches_the_port_streaming_api_sample_for_sample :: () {
    frames := 90000;
    left := sine(330, frames);
    noisy := noise(frames, 7);
    right := NewArray(frames, float,, temp);
    for * right it.* = 0.6 * sin(TAU * 523.25 * it_index / cast(float) RATE) + 0.2 * noisy[it_index];
    // Changes of every parameter, at odd samples, inside blocks.
    changes := Change.[
        .{time = 0, semitones = 0},
        .{time = 7001, semitones = 5, cents = 12.5},
        .{time = 15999, semitones = 5, cents = 12.5, formants = true},
        .{time = 24123, semitones = -9, cents = -40, formants = true},
        .{time = 33333, semitones = -9, cents = -40, formants = true, reduce_imaging = false},
        .{time = 41000, semitones = 12, cents = 100},
        .{time = 52777, semitones = -12, cents = -100},
        .{time = 61000, semitones = 12, cents = 100, formants = true},
        .{time = 75000, semitones = 0, cents = 0},
    ];
    // Block sizes that aren't a divisor of anything, down to one sample.
    sizes := int.[512, 1, 37, 300, 511, 64, 2, 199];
    output, latency := run_clap(left, right, changes, sizes);
    expected, lag := reference(left, right, changes);
    expect(lag <= latency, tprint("the Stretcher lagged by %, past the latency %", lag, latency));
    expect_delayed_copy(output, expected, latency, "against Stretcher");

    // And from the start at the top of the range, where the Stretcher lags most: if the latency didn't cover that,
    // the FIFO would run dry and this would differ.
    from_the_top := Change.[.{time = 0, semitones = 12, cents = 100}, .{time = 30000, semitones = -12, cents = -100}, .{time = 45000, semitones = 12, cents = 100}];
    output, latency = run_clap(left, right, from_the_top, sizes);
    expected, lag = reference(left, right, from_the_top);
    expect(lag <= latency, tprint("from the top, the Stretcher lagged by %, past the latency %", lag, latency));
    expect_delayed_copy(output, expected, latency, "against Stretcher, from the top");

    // Automation every few samples, as pluginval's parameter tests do: this once stalled the Stretcher (see the port's
    // streaming_survives_fast_pitch_changes), which hung the plugin. 400 random changes in 60000 samples.
    fast: [..] Change;
    fast.allocator = temp;
    x: u64 = 5;
    random :: (x: *u64) -> float64 {
        x.* = x.* * 6364136223846793005 + 1442695040888963407;
        return (cast(float64) (x.* >> 11)) / (cast(float64) (1 << 53));
    }
    time := 0;
    while time < 60000 {
        array_add(*fast, .{time = time, semitones = cast(s32) (random(*x) * 25) - 12, cents = cast(float) (random(*x) * 200 - 100), formants = random(*x) < 0.5});
        time += 1 + cast(int) (random(*x) * 300);
    }
    short_left: [] float = .{60000, left.data};
    short_right: [] float = .{60000, right.data};
    output, latency = run_clap(short_left, short_right, fast, sizes);
    expected, lag = reference(short_left, short_right, fast, step = 1);
    print("% fast changes: the Stretcher lagged at most %\n", fast.count, lag);
    expect(lag <= latency, tprint("with fast changes, the Stretcher lagged by %, past the latency %", lag, latency));
    expect_delayed_copy(output, expected, latency, "against Stretcher, with fast changes");
}

// The latency covers the Stretcher's worst lag: from the start at the highest pitch, jumps between the ends, and
// small blocks, at three rates.
the_latency_covers_the_worst_lag :: () {
    for rate: float64.[44100, 48000, 96000] {
        window := ifx rate == 96000 then 8192 else 4096;
        latency := ifx rate == 96000 then LATENCY_96K else LATENCY_48K;
        frames := cast(int) (rate * 2);
        input := noise(frames, 3);
        top := Change.{time = 0, semitones = 12, cents = 100};
        bottom := Change.{time = 0, semitones = -12, cents = -100};
        schedules: [4] [] Change;
        schedules[0] = .[top];
        schedules[1] = .[.{time = 0}, .{time = 20000, semitones = 12, cents = 100}];
        schedules[2] = .[bottom, .{time = 30000, semitones = 12, cents = 100}, .{time = 31000, semitones = -12, cents = -100}, .{time = 50000, semitones = 12, cents = 100}];
        schedules[3] = .[top, .{time = 25000, formants = true, semitones = 12, cents = 100}];
        worst := 0;
        for schedules {
            _, lag := reference(input, input, it, rate, window, step = 1);
            worst = max(worst, lag);
        }
        print("at % Hz: worst lag %, latency %\n", rate, worst, latency);
        expect(worst <= latency, tprint("at % Hz the Stretcher lagged %, past the latency %", rate, worst, latency));
        // And not by much less: the margin is a sixteenth of the window.
        expect(worst > latency - window / 16 - 64, tprint("at % Hz the worst lag % is far below the latency %", rate, worst, latency));
    }
}

// The same plugin through VST3, VST 2 and on macOS AU: an octave up, set before the first block, comes out the same
// as through CLAP, bit for bit, and so does 0 semitones.
every_format_gives_the_same_audio :: () {
    frames := 24000;
    input := sine(440, frames);
    for n: s32.[0, 12] {
        clap_out := run_clap(input, input, .[.{time = 0, semitones = n}]);
        normalized := (n + 12) / 24.0;

        vst3, error := open_vst3(plugin_path(".vst3"));
        assert(error == "", "%", error);
        instance, instance_error := create_plugin(*vst3, vst3.classes[0].cid, RATE, MAX_FRAMES);
        assert(instance_error == "", "%", instance_error);
        with_value := Vst3_With_Value.{instance, normalized};
        vst3_out := run_blocks(input, (ins: [2][] float, outs: [2][] float, first: bool, data: *void) -> bool {
            w := cast(*Vst3_With_Value) data;
            if first set_param(w.instance, SEMITONES, w.value, 0);
            return process(w.instance, ins, outs);
        }, *with_value);
        close(*instance);
        close(*vst3);
        expect_same(vst3_out, clap_out, tprint("VST3, % semitones", n));

        vst2, vst2_error := open_vst2(plugin_path(VST2_SUFFIX));
        assert(vst2_error == "", "%", vst2_error);
        effect, effect_error := create_vst2_plugin(*vst2, RATE, MAX_FRAMES);
        assert(effect_error == "", "%", effect_error);
        set_parameter(effect.instance, 0, cast(float32) normalized);
        vst2_out := run_blocks(input, (ins: [2][] float, outs: [2][] float, first: bool, data: *void) -> bool {
            return process((cast(*Vst2_Host_Plugin) data).*, ins, outs);
        }, *effect);
        close(*effect);
        close(*vst2);
        expect_same(vst2_out, clap_out, tprint("VST 2, % semitones", n));

        #if OS == .MACOS {
            unit, unit_error := open_au(plugin_path(".component"), RATE, MAX_FRAMES);
            assert(unit_error == "", "%", unit_error);
            set_param_now(unit, SEMITONES, cast(float64) n);
            au_out := run_blocks(input, (ins: [2][] float, outs: [2][] float, first: bool, data: *void) -> bool {
                return process((cast(*Au_Instance) data).*, ins, outs) == 0;
            }, *unit);
            close(*unit);
            expect_same(au_out, clap_out, tprint("AU, % semitones", n));
        }
    }
}

pair :: (a: [] float, b: [] float) -> [2][] float {
    result: [2][] float;
    result[0] = a;
    result[1] = b;
    return result;
}

Vst3_With_Value :: struct { instance: Vst3_Instance; value: float64; }

run_blocks :: (input: [] float, step: (ins: [2][] float, outs: [2][] float, first: bool, data: *void) -> bool, data: *void) -> [2][] float {
    out: [2][] float;
    for * out it.* = NewArray(input.count, float,, temp);
    at := 0;
    while at < input.count {
        n := min(MAX_FRAMES, input.count - at);
        ins := pair(.{n, input.data + at}, .{n, input.data + at});
        outs := pair(.{n, out[0].data + at}, .{n, out[1].data + at});
        assert(step(ins, outs, at == 0, data));
        at += n;
    }
    return out;
}

expect_same :: (a: [2][] float, b: [2][] float, what: string) {
    for ch: 0..1 {
        first := -1;
        for a[ch] if it != b[ch][it_index] { first = it_index; break; }
        expect(first < 0, tprint("%: channel % differs from CLAP first at sample %", what, ch, first));
    }
}
