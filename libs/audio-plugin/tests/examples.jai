// The example plugins, examples/faust_lowpass and examples/synth, through the test host: fully as CLAP, and as VST3
// and (on macOS) AU for the values that show the same DSP is behind every format. One test per plugin (see
// PLUGIN_OWNERS in tests/clap.jai).
//
// Independent values, worked out in Python:
// - the lowpass is the bilinear transform of 1/(1 + s/wc) prewarped at wc (Faust's fi.lowpass(1, fc): tf1s in
//   filters.lib), so |H(f)| = 1/sqrt(1 + (tan(pi f/SR) / tan(pi fc/SR))^2). At SR 48000 and fc 1000: 0.99505111 at
//   100 Hz, 0.70710678 (-3.0103 dB) at 1000 Hz, 0.23760624 at 4000 Hz, 0.06540313 at 12000 Hz;
// - equal temperament with A4 = 440 Hz: key 60 is 261.6256 Hz, 64 is 329.6276 Hz, 67 is 391.9954 Hz, 81 is 880 Hz.

faust_lowpass_in_every_format :: (t: *Test) {
    begin_building(t);
    lowpass_follows_the_analytic_response();
    lowpass_cutoff_moves_with_its_parameter();
    lowpass_in_other_formats();
    lowpass_cutoff_is_logarithmic_in_every_format();
    example_editor_has_its_size(lowpass_path(), "org.jai-libs.audio-plugin.faust-lowpass", 120, 152);
} @test

synth_in_every_format :: (t: *Test) {
    begin_building(t);
    synth_plays_in_tune();
    synth_notes_start_and_stop_on_their_samples();
    synth_release_lasts_its_time();
    synth_steals_the_oldest_voice();
    synth_is_modulated_by_note();
    synth_keeps_an_offset_to_its_note();
    synth_says_how_many_voices_it_has();
    synth_in_other_formats();
    example_editor_has_its_size(synth_path(), "org.jai-libs.audio-plugin.synth", 488, 150);
    a_plugin_with_no_presets_is_as_it_was("examples/synth/Synth");      // tests/presets.jai
} @test

parameter_scales_in_every_format :: (t: *Test) {
    begin_building(t);
    every_scale_in_every_format();
} @test

#scope_file

SR :: 48000.0;
BLOCK :: 512;

lowpass_path :: () -> string { return build("examples/faust_lowpass/build.jai", "examples/faust_lowpass/Lowpass.clap"); }
synth_path :: () -> string { return build("examples/synth/build.jai", "examples/synth/Synth.clap"); }

response :: (f: float64, fc: float64) -> float64 {
    r := tan(PI64 * f / SR) / tan(PI64 * fc / SR);
    return 1 / sqrt(1 + r * r);
}

// The amplitude of the component at `f` Hz in `x`, by a Hann-windowed DFT at exactly that frequency.
amplitude_at :: (x: [] float, f: float64) -> float64 {
    re, im, weights: float64;
    n := x.count;
    for 0..n - 1 {
        w := 0.5 - 0.5 * cos(TAU64 * it / n);
        a := TAU64 * f * it / SR;
        re += w * x[it] * cos(a);
        im -= w * x[it] * sin(a);
        weights += w;
    }
    return 2 * sqrt(re * re + im * im) / weights;
}

// The frequency of `x` from its rising zero crossings, placed between samples by linear interpolation.
zero_crossing_frequency :: (x: [] float) -> float64 {
    first, last: float64 = -1;
    count := 0;
    for 1..x.count - 1 {
        if x[it - 1] < 0 && x[it] >= 0 {
            t := (it - 1) + x[it - 1] / (x[it - 1] - x[it]);
            if first < 0 first = t;
            last = t;
            count += 1;
        }
    }
    if count < 2 return 0;
    return (count - 1) * SR / (last - first);
}

sine :: (frames: int, f: float64) -> [] float {
    x := NewArray(frames, float,, temp);
    for * x it.* = cast(float) sin(TAU64 * f * it_index / SR);
    return x;
}

// Runs `input` (stereo, the same on both channels) through a CLAP plugin in blocks, and gives the left output.
run_clap :: (plugin: Clap_Instance, input: [] float, frames: int) -> [] float {
    out := NewArray(frames, float,, temp);
    right := NewArray(BLOCK, float,, temp);
    at := 0;
    while at < frames {
        n := min(BLOCK, frames - at);
        in := array_view(input, at, n);
        o := array_view(out, at, n);
        r := array_view(right, 0, n);
        expect(process(plugin, .[in, in], .[o, r]));
        at += n;
    }
    return out;
}

open_lowpass :: (library: *Clap_Library) -> Clap_Instance {
    lib, error := open_clap(lowpass_path());
    assert(error == "", "%", error);
    library.* = lib;
    plugin, plugin_error := create_plugin(library, "org.jai-libs.audio-plugin.faust-lowpass", SR, BLOCK);
    assert(plugin_error == "", "%", plugin_error);
    return plugin;
}

lowpass_follows_the_analytic_response :: () {
    library: Clap_Library;
    plugin := open_lowpass(*library);
    defer { close(*plugin); close(*library); }
    expect_equal(plugin.params.count, 1);
    if plugin.params.count != 1 return;
    p := plugin.params[0];
    expect(p.name == "Cutoff" && p.min == 20 && p.max == 20000 && p.default_value == 1000, tprint("%", p));
    expect_equal(value_to_text(plugin, p.id, 1000), "1000.0 Hz");
    // A second of each sine; the second half, an integer number of cycles, is measured after the filter settles.
    for f: float64.[100, 1000, 4000, 12000] {
        out := run_clap(plugin, sine(48000, f), 48000);
        got := amplitude_at(array_view(out, 24000, 24000), f);
        want := response(f, 1000);
        expect(below(abs(got - want), 2.0e-4), tprint("at % Hz the gain is %, the formula says %", f, got, want));
        reset_plugin(plugin);
    }
}

// Starts the plugin's state over between measurements, through deactivate and activate.
reset_plugin :: (plugin: Clap_Instance) {
    plugin.plugin.stop_processing(plugin.plugin);
    plugin.plugin.reset(plugin.plugin);
    plugin.plugin.start_processing(plugin.plugin);
}

lowpass_cutoff_moves_with_its_parameter :: () {
    library: Clap_Library;
    plugin := open_lowpass(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, plugin.params[0].id, 4000);
    out := run_clap(plugin, sine(48000, 4000), 48000);
    got := amplitude_at(array_view(out, 24000, 24000), 4000);
    db := 20 * log(got) / log(10.0);
    expect(below(abs(db - -3.0103), 0.003), tprint("at its 4000 Hz cutoff the gain is % dB", db));
}

open_synth :: (library: *Clap_Library) -> Clap_Instance {
    lib, error := open_clap(synth_path());
    assert(error == "", "%", error);
    library.* = lib;
    plugin, plugin_error := create_plugin(library, "org.jai-libs.audio-plugin.synth", SR, BLOCK);
    assert(plugin_error == "", "%", plugin_error);
    return plugin;
}

param :: (plugin: Clap_Instance, name: string) -> u32 {
    i := find_param(plugin, name);
    assert(i >= 0, "the synth has no % parameter", name);
    return plugin.params[i].id;
}

// Renders `frames` of the synth's left output, with the queued events going into the first block, so their times
// must be under BLOCK.
render_synth :: (plugin: Clap_Instance, frames: int, ends: *[..] Received_Event = null) -> [] float {
    out := NewArray(frames, float,, temp);
    right := NewArray(BLOCK, float,, temp);
    at := 0;
    while at < frames {
        n := min(BLOCK, frames - at);
        expect(process(plugin, .[], .[array_view(out, at, n), array_view(right, 0, n)]));
        if ends for plugin.received {
            e := it;
            e.time += cast(u32) at;     // as a sample of the whole render
            array_add(ends, e,, temp);
        }
        at += n;
    }
    return out;
}

synth_plays_in_tune :: () {
    library: Clap_Library;
    plugin := open_synth(*library);
    defer { close(*plugin); close(*library); }
    expect_equal(plugin.input_channels, 0);
    expect_equal(plugin.output_channels, 2);
    set_param(plugin, param(plugin, "Attack"), 0);
    set_param(plugin, param(plugin, "Release"), 0);
    for key: int.[69, 81, 60] {
        send_note(plugin, key, 1);
        out := render_synth(plugin, 48000);
        want := 440 * pow(2.0, (key - 69) / 12.0);
        got := zero_crossing_frequency(out);
        expect(below(abs(got - want), 0.01), tprint("key % plays at % Hz, equal temperament says %", key, got, want));
        send_note(plugin, key, 0, on = false);
        render_synth(plugin, BLOCK);
    }
    // The saw, dsp's PolyBLEP oscillator, too.
    set_param(plugin, param(plugin, "Waveform"), 1);
    send_note(plugin, 69, 1);
    out := render_synth(plugin, 48000);
    got := zero_crossing_frequency(out);
    expect(below(abs(got - 440), 0.01), tprint("the saw plays A4 at % Hz", got));
    send_note(plugin, 69, 0, on = false);
    render_synth(plugin, BLOCK);
}

synth_notes_start_and_stop_on_their_samples :: () {
    library: Clap_Library;
    plugin := open_synth(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, param(plugin, "Attack"), 0);
    set_param(plugin, param(plugin, "Release"), 0);
    set_param(plugin, param(plugin, "Gain"), 0);
    send_note(plugin, 69, 1, time = 100);
    send_note(plugin, 69, 0, time = 300, on = false);
    ends: [..] Received_Event;
    out := render_synth(plugin, BLOCK, *ends);
    silent_before := true;
    for 0..99 if out[it] != 0 silent_before = false;
    expect(silent_before, "the synth sounded before the note's sample");
    // The sine starts at phase 0 on sample 100, so sample 101 is sin(2 pi 440 / 48000).
    expect(out[100] == 0 && below(abs(out[101] - sin(TAU64 * 440 / SR)), 1.0e-6), tprint("samples 100 and 101 are % and %", out[100], out[101]));
    expect(above(abs(out[299]), 0), "the note stopped early");
    silent_after := true;
    for 300..BLOCK - 1 if out[it] != 0 silent_after = false;
    expect(silent_after, "the synth sounded after the note off's sample");
    expect(ends.count == 1 && ends[0].type == 3 && ends[0].time == 300 && ends[0].key == 69, tprint("ends: %", ends));
}

synth_release_lasts_its_time :: () {
    library: Clap_Library;
    plugin := open_synth(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, param(plugin, "Attack"), 0);
    set_param(plugin, param(plugin, "Release"), 100);   // 4800 samples at 48 kHz
    send_note(plugin, 64, 1, time = 0);
    first := render_synth(plugin, BLOCK);
    // The note off at sample 1000 of the whole render: 488 into the second block. Events belong to one block.
    send_note(plugin, 64, 0, time = 1000 - BLOCK, on = false);
    ends: [..] Received_Event;
    rest := render_synth(plugin, 8192 - BLOCK, *ends);
    for * ends it.time += BLOCK;
    out := NewArray(8192, float,, temp);
    memcpy(out.data, first.data, BLOCK * size_of(float));
    memcpy(out.data + BLOCK, rest.data, rest.count * size_of(float));
    expect_equal(ends.count, 1);
    if !ends.count return;
    // The level falls by 1/4800 a sample from the note off at 1000, reaching 0 on its 4800th sample.
    end := cast(int) ends[0].time;
    expect(end == 1000 + 4799 || end == 1000 + 4800, tprint("the release ended at %, want 5799 or 5800", end));
    quiet := true;
    for end..out.count - 1 if out[it] != 0 quiet = false;
    expect(quiet, "the synth sounded after its release ended");
    // Half way through the release, the 329.6 Hz sine is at about half its level.
    half := amplitude_at(array_view(out, 3400 - 600, 1200), 329.6275569128699);
    expect(below(abs(half - 0.25 * 0.5), 0.01), tprint("half way through the release the amplitude is %, want about 0.125", half));
}

synth_steals_the_oldest_voice :: () {
    library: Clap_Library;
    plugin := open_synth(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, param(plugin, "Attack"), 0);
    set_param(plugin, param(plugin, "Gain"), 0);
    set_param(plugin, param(plugin, "Voices"), 2);
    send_note(plugin, 60, 0.5, time = 0);
    send_note(plugin, 64, 0.5, time = 10);
    send_note(plugin, 67, 0.5, time = 20);   // no voice free: key 60's, the oldest, is taken
    ends: [..] Received_Event;
    out := render_synth(plugin, 48000, *ends);
    expect(ends.count == 1 && ends[0].type == 3 && ends[0].key == 60 && ends[0].time == 20, tprint("ends: %", ends));
    window := array_view(out, 24000, 24000);
    c4 := amplitude_at(window, 261.6255653005986);
    e4 := amplitude_at(window, 329.6275569128699);
    g4 := amplitude_at(window, 391.99543598174927);
    expect(below(c4, 1.0e-3), tprint("the stolen note still sounds, at %", c4));
    expect(below(abs(e4 - 0.5), 5.0e-3) && below(abs(g4 - 0.5), 5.0e-3), tprint("the two kept notes are at % and %, want 0.5", e4, g4));
}

A5_HZ :: 880.0;

// A host's offsets, for one note, a key, a channel and all, on Gain (sound levels) and on the filter's Cutoff. In every case the parameter's own
// value, the saved state and what the plugin sends back are as without them.
synth_is_modulated_by_note :: () {
    library: Clap_Library;
    plugin := open_synth(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, param(plugin, "Attack"), 0);
    set_param(plugin, param(plugin, "Release"), 0);
    gain, cutoff := param(plugin, "Gain"), param(plugin, "Cutoff");
    set_param(plugin, gain, -12);
    for plugin.params {
        per_voice := it.name == "Gain" || it.name == "Cutoff";
        want: u32 = ifx per_voice then 32 + 1024 + 2048 + 4096 + 8192 + 16384 else 32 + 1024;       // automatable, modulatable, and per note id, key, channel and port
        if it.name == "Voices" || it.name == "Waveform" continue;
        expect(it.flags == want, tprint("%: flags %, want %", it.name, it.flags, want));
    }
    render_synth(plugin, BLOCK);
    before, saved := save_state(plugin,, temp);
    expect(saved);

    // A4 on channel 0 with id 1, A5 on channel 3 with id 2, each at the level of -12 dB.
    levels :: (plugin: Clap_Instance) -> a4: float64, a5: float64 {
        out := render_synth(plugin, 48000);
        for plugin.received expect(it.type != xx C.CLAP_EVENT.PARAM_VALUE, tprint("the plugin sent %", it));
        window := array_view(out, 24000, 24000);
        return 20 * log(amplitude_at(window, 440) + 1.0e-9) / LN10, 20 * log(amplitude_at(window, A5_HZ) + 1.0e-9) / LN10;
    }
    check :: (plugin: Clap_Instance, what: string, want4: float64, want5: float64) {
        a4, a5 := levels(plugin);
        expect(below(abs(a4 - want4), 0.02) && below(abs(a5 - want5), 0.02), tprint("%: A4 % dB and A5 % dB, want % and %", what, a4, a5, want4, want5));
    }
    send_note(plugin, 69, 1, note_id = 1);
    send_note(plugin, 81, 1, note_id = 2, channel = 3);
    check(plugin, "no offset", -12, -12);
    send_modulation(plugin, gain, -6, note_id = 1);
    check(plugin, "-6 for note 1", -18, -12);
    send_modulation(plugin, gain, -3, key = 81);
    check(plugin, "-3 for key 81", -18, -15);
    send_modulation(plugin, gain, 4, channel = 3);
    check(plugin, "4 for channel 3", -18, -8);
    // For all: both have one of their own, which takes its place.
    send_modulation(plugin, gain, 7);
    check(plugin, "7 for all", -18, -8);
    send_modulation(plugin, gain, 0, note_id = 1);
    check(plugin, "0 for note 1", -12, -8);
    send_modulation(plugin, gain, 100, note_id = 1);
    check(plugin, "100 for note 1: the range's end", 0, -8);
    // The value moves under an offset.
    send_modulation(plugin, gain, -6, note_id = 1);
    set_param(plugin, gain, -20);
    check(plugin, "the value at -20", -26, -16);
    value, has := param_value(plugin, gain);
    expect(has && value == -20, tprint("get_value says %", value));
    set_param(plugin, gain, -12);
    render_synth(plugin, BLOCK);
    during, saved_again := save_state(plugin,, temp);
    expect(saved_again && cast(string) during == cast(string) before, "the state changed with the modulation");
    // New notes have the one for all, 7 dB.
    send_note(plugin, 69, 0, on = false, note_id = 1);
    send_note(plugin, 81, 0, on = false, note_id = 2, channel = 3);
    send_note(plugin, 69, 1, note_id = 3, time = 5);
    send_note(plugin, 81, 1, note_id = 4, channel = 3, time = 5);
    check(plugin, "new notes", -5, -5);
    send_modulation(plugin, gain, 0);
    check(plugin, "none for all", -12, -12);
    // All notes of port 0, before they start.
    send_note(plugin, 69, 0, on = false, note_id = 3);
    send_note(plugin, 81, 0, on = false, note_id = 4, channel = 3);
    send_modulation(plugin, gain, -9, port = 0, time = 1);
    render_synth(plugin, BLOCK);
    send_note(plugin, 69, 1, note_id = 3);
    send_note(plugin, 81, 1, note_id = 4, channel = 3);
    check(plugin, "-9 for port 0, and later notes", -21, -21);
    send_modulation(plugin, gain, 0);

    // The filter: two octaves below A5, at A4's key less 12, a two-pole lowpass takes about 24 dB of it. The other note stays.
    send_modulation(plugin, cutoff, 57 - 136, note_id = 4);
    a4, a5 := levels(plugin);
    expect(below(abs(a4 + 12), 0.02), tprint("the open note is at % dB", a4));
    // 1 / sqrt(1 + (880/220)^4) = -24.10 dB, and less by the bilinear transform's bend at 48 kHz: within 0.1.
    expect(below(abs(a5 + 12 + 24.10), 0.1), tprint("A5 through a filter at A3 is at % dB, want -36.1", a5));
}

// Synth has two voices here. A third note takes the first one's, and plays without the offset that the first one had, as does a note of the same
// key and no id that starts again.
synth_keeps_an_offset_to_its_note :: () {
    library: Clap_Library;
    plugin := open_synth(*library);
    defer { close(*plugin); close(*library); }
    for string.["Attack", "Release"] set_param(plugin, param(plugin, it), 0);
    gain := param(plugin, "Gain");
    set_param(plugin, gain, -12);
    set_param(plugin, param(plugin, "Voices"), 2);
    send_note(plugin, 60, 1, note_id = 1);
    send_note(plugin, 64, 1, note_id = 2, time = 10);
    send_modulation(plugin, gain, -30, note_id = 1, time = 20);
    render_synth(plugin, BLOCK);
    send_note(plugin, 69, 1, note_id = 3);
    out := render_synth(plugin, 48000);
    stolen := amplitude_at(array_view(out, 24000, 24000), 440);
    expect(below(abs(stolen - 0.251189), 1.0e-3), tprint("the note in a stolen voice is at %, want 0.2512 (-12 dB)", stolen));
    // A late offset for the note that's gone reaches nobody.
    send_modulation(plugin, gain, -30, note_id = 1);
    out = render_synth(plugin, 48000);
    stolen = amplitude_at(array_view(out, 24000, 24000), 440);
    expect(below(abs(stolen - 0.251189), 1.0e-3), tprint("after an offset for the stolen note: %", stolen));
    send_note(plugin, 64, 0, on = false, note_id = 2);
    send_note(plugin, 69, 0, on = false, note_id = 3);
    render_synth(plugin, BLOCK);

    // One key twice, with no ids: the second start has no offset, and the first one's end isn't told once the second sounds, as the host
    // would take it for the second's.
    set_param(plugin, param(plugin, "Voices"), 1);
    send_note(plugin, 69, 1);
    send_modulation(plugin, gain, -30, key = 69, time = 1);
    render_synth(plugin, BLOCK);
    send_note(plugin, 69, 1);
    ends: [..] Received_Event;
    out = render_synth(plugin, 48000, *ends);
    again := amplitude_at(array_view(out, 24000, 24000), 440);
    expect(below(abs(again - 0.251189), 1.0e-3), tprint("the same key again is at %, want 0.2512", again));
    expect(ends.count == 0, tprint("the restarted key's end was told: %", ends));
    send_note(plugin, 69, 0, on = false);
    render_synth(plugin, BLOCK, *ends);
    expect(ends.count == 1 && ends[0].key == 69, tprint("at its own end: %", ends));
}

synth_says_how_many_voices_it_has :: () {
    library: Clap_Library;
    plugin := open_synth(*library);
    defer { close(*plugin); close(*library); }
    count, capacity, ok := voice_info(plugin);
    expect(ok && count == 8 && capacity == 16, tprint("% of %", count, capacity));
    render_synth(plugin, BLOCK);
    expect(plugin.callback_requests == 0 && plugin.voice_info_changes == 0, "told of no change");
    set_param(plugin, param(plugin, "Voices"), 3);
    render_synth(plugin, BLOCK * 3);
    expect_equal(plugin.callback_requests, 1);
    expect_equal(plugin.voice_info_changes, 0);     // only on the main thread
    run_callback(plugin);
    run_callback(plugin);
    expect_equal(plugin.voice_info_changes, 1);
    count, capacity, ok = voice_info(plugin);
    expect(ok && count == 3 && capacity == 16, tprint("% of %", count, capacity));
    // Changed while the plugin isn't active: the host hears of it as it's activated, once. Without a change it hears nothing.
    restart(plugin);
    expect_equal(plugin.voice_info_changes, 1);
    plugin.plugin.stop_processing(plugin.plugin);
    plugin.plugin.deactivate(plugin.plugin);
    set_param(plugin, param(plugin, "Voices"), 5);
    flush_params(plugin, queued = true);
    expect(plugin.plugin.activate(plugin.plugin, SR, 1, BLOCK) && plugin.plugin.start_processing(plugin.plugin));
    expect_equal(plugin.voice_info_changes, 2);
    count, capacity, ok = voice_info(plugin);
    expect(ok && count == 5, tprint("% of %", count, capacity));
    render_synth(plugin, BLOCK);
    expect(plugin.callback_requests == 1 && plugin.voice_info_changes == 2, tprint("told again: % %", plugin.callback_requests, plugin.voice_info_changes));
}

// The same DSP through the other formats' hosts, at their defaults: the lowpass -3.01 dB at its cutoff, the synth's
// A4 at 440 Hz (after its 5 ms attack).
lowpass_in_other_formats :: () {
    lowpass_path();
    root := tprint("%../examples", #filepath);

    {
        library, error := open_vst3(tprint("%/faust_lowpass/Lowpass.vst3", root));
        defer close(*library);
        expect_equal(error, "");
        if !error && library.classes.count {
            plugin, plugin_error := create_plugin(*library, library.classes[0].cid, SR, BLOCK);
            defer close(*plugin);
            expect_equal(plugin_error, "");
            if !plugin_error {
                input := sine(48000, 1000);
                out := NewArray(48000, float,, temp);
                r := NewArray(BLOCK, float,, temp);
                for at: 0..48000 / BLOCK - 1 {
                    in := array_view(input, at * BLOCK, BLOCK);
                    expect(process(plugin, .[in, in], .[array_view(out, at * BLOCK, BLOCK), r]));
                }
                got := amplitude_at(array_view(out, 24000, 24000 - 384), 1000);
                expect(below(abs(got - 0.7071067811865475), 2.0e-4), tprint("VST3: at the cutoff the gain is %", got));
            }
        }
    }
    #if OS == .MACOS {
        {
            unit, error := open_au(tprint("%/faust_lowpass/Lowpass.component", root), SR, BLOCK);
            defer close(*unit);
            expect_equal(error, "");
            if !error {
                input := sine(48000, 1000);
                out := NewArray(48000, float,, temp);
                r := NewArray(BLOCK, float,, temp);
                for at: 0..48000 / BLOCK - 1 {
                    in := array_view(input, at * BLOCK, BLOCK);
                    expect_equal(process(unit, .[in, in], .[array_view(out, at * BLOCK, BLOCK), r]), 0);
                }
                got := amplitude_at(array_view(out, 24000, 24000 - 384), 1000);
                expect(below(abs(got - 0.7071067811865475), 2.0e-4), tprint("AU: at the cutoff the gain is %", got));
            }
        }
    }
}

synth_in_other_formats :: () {
    synth_path();
    root := tprint("%../examples", #filepath);

    {
        library, error := open_vst3(tprint("%/synth/Synth.vst3", root));
        defer close(*library);
        expect_equal(error, "");
        if !error && library.classes.count {
            plugin, plugin_error := create_plugin(*library, library.classes[0].cid, SR, BLOCK);
            defer close(*plugin);
            expect_equal(plugin_error, "");
            if !plugin_error {
                send_note(plugin, 69, 1);
                out := NewArray(48000, float,, temp);
                r := NewArray(BLOCK, float,, temp);
                for at: 0..48000 / BLOCK - 1 expect(process(plugin, .[], .[array_view(out, at * BLOCK, BLOCK), r]));
                got := zero_crossing_frequency(array_view(out, 480, 48000 - 480 - 384));
                expect(below(abs(got - 440), 0.01), tprint("VST3: A4 plays at % Hz", got));
            }
        }
    }
    #if OS == .MACOS {
        {
            unit, error := open_au(tprint("%/synth/Synth.component", root), SR, BLOCK);
            defer close(*unit);
            expect_equal(error, "");
            if !error {
                send_midi(unit, .[0x90, 69, 127]);
                out := NewArray(48000, float,, temp);
                r := NewArray(BLOCK, float,, temp);
                for at: 0..48000 / BLOCK - 1 expect_equal(process(unit, .[], .[array_view(out, at * BLOCK, BLOCK), r]), 0);
                got := zero_crossing_frequency(array_view(out, 480, 48000 - 480 - 384));
                expect(below(abs(got - 440), 0.01), tprint("AU: A4 plays at % Hz", got));
            }
        }
    }
}

// Each example's editor through CLAP's gui extension, without a window: the generic one for one knob, the synth's own.
example_editor_has_its_size :: (path: string, id: string, w: u32, h: u32) {
    library, error := open_clap(path);
    defer close(*library);
    plugin, plugin_error := create_plugin(*library, id, SR, BLOCK);
    defer close(*plugin);
    expect_equal(plugin_error, "");
    if plugin_error return;
    g := gui_extension(plugin);
    expect(g != null, tprint("% has no gui extension", id));
    if !g return;
    #if OS == .LINUX api := "x11"; else #if OS == .WINDOWS api := "win32"; else api := "cocoa";
    expect(g.create(plugin.plugin, api.data, false));
    gw, gh: u32;
    expect(g.get_size(plugin.plugin, *gw, *gh));
    expect(gw == w && gh == h, tprint("% has a % x % editor, want % x %", id, gw, gh, w, h));
    g.destroy(plugin.plugin);
}

// The lowpass's cutoff is scale=log (20 to 20000 Hz): a VST3 host's normalized 0.5 is the geometric mean,
// sqrt(20 x 20000) = 632.4555320336759 Hz (Python), and the filter is then -3.01 dB there, which a linear mapping
// (10010 Hz at 0.5) would put at a gain of 0.9980. CLAP keeps plain values: its range and text don't change. An old
// state, which holds plain values, loads to the same cutoff.
GEOMETRIC_MEAN: float64: 632.4555320336759;
CUTOFF_ID :: 0x6B62_F120;       // FNV-1a of "cutoff", from Python

lowpass_cutoff_is_logarithmic_in_every_format :: () {
    lowpass_path();
    root := tprint("%../examples", #filepath);
    gain_at_mean :: (out: [] float) -> float64 { return amplitude_at(array_view(out, 24000, 24000 - 384), GEOMETRIC_MEAN); }
    {
        library, error := open_vst3(tprint("%/faust_lowpass/Lowpass.vst3", root));
        defer close(*library);
        expect_equal(error, "");
        if !error && library.classes.count {
            plugin, plugin_error := create_plugin(*library, library.classes[0].cid, SR, BLOCK);
            defer close(*plugin);
            expect_equal(plugin_error, "");
            if !plugin_error && plugin.params.count == 1 {
                p := plugin.params[0];
                // 1000 Hz is at ln(50)/ln(1000) (Python); continuous, so no steps.
                expect(below(abs(p.default_normalized - 0.5663233347786729), 1.0e-12) && p.step_count == 0, tprint("VST3: %", p));
                half := normalized_to_plain(plugin, p.id, 0.5);
                expect(below(abs(half - GEOMETRIC_MEAN), 1.0e-9), tprint("VST3: normalized 0.5 is % Hz", half));
                expect(below(abs(plain_to_normalized(plugin, p.id, GEOMETRIC_MEAN) - 0.5), 1.0e-12));
                text, ok := value_to_text(plugin, p.id, 0.5);
                expect(ok && text == "632.5 Hz", tprint("VST3: 0.5 reads \"%\"", text));
                back, back_ok := text_to_value(plugin, p.id, "200 Hz");     // a third of the way: 20 x 1000^(1/3)
                expect(back_ok && below(abs(back - cast(float64) 1 / 3), 1.0e-12), tprint("VST3: 200 Hz is at %", back));
                set_param(plugin, p.id, 0.5);
                input := sine(48000, GEOMETRIC_MEAN);
                out := NewArray(48000, float,, temp);
                r := NewArray(BLOCK, float,, temp);
                for at: 0..48000 / BLOCK - 1 {
                    in := array_view(input, at * BLOCK, BLOCK);
                    expect(process(plugin, .[in, in], .[array_view(out, at * BLOCK, BLOCK), r]));
                }
                got := gain_at_mean(out);
                expect(below(abs(got - 0.7071067811865475), 2.0e-4), tprint("VST3: at normalized 0.5 the gain at % Hz is %", GEOMETRIC_MEAN, got));

                // A state as any build writes it (state.jai's layout, state_version 1), cutoff 4000 Hz: the same plain value comes back.
                OLD :: u8.[0x4A, 0x41, 0x50, 0x53, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0x20, 0xF1, 0x62, 0x6B, 0, 0, 0, 0, 0, 0x40, 0xAF, 0x40];
                expect(load_state(plugin, OLD));
                state_text := value_to_text(plugin, p.id, param_normalized(plugin, p.id));
                expect_equal(state_text, "4000.0 Hz");
                saved := save_state(plugin);
                defer array_free(saved);
                expect(saved.count == OLD.count && memcmp(saved.data, OLD.data, OLD.count) == 0, tprint("VST3: saved again, the state is %", saved));
            }
        }
    }
    {
        library: Clap_Library;
        plugin := open_lowpass(*library);
        defer { close(*plugin); close(*library); }
        p := plugin.params[0];
        expect(p.min == 20 && p.max == 20000 && p.default_value == 1000, tprint("CLAP: %", p));
        expect_equal(value_to_text(plugin, p.id, GEOMETRIC_MEAN), "632.5 Hz");
        OLD :: u8.[0x4A, 0x41, 0x50, 0x53, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0x20, 0xF1, 0x62, 0x6B, 0, 0, 0, 0, 0, 0x40, 0xAF, 0x40];
        expect(load_state(plugin, OLD));
        v, ok := param_value(plugin, CUTOFF_ID);
        expect(ok && v == 4000, tprint("CLAP: an old state's cutoff loads as %", v));
    }
    #if OS == .MACOS {
        unit, error := open_au(tprint("%/faust_lowpass/Lowpass.component", root), SR, BLOCK);
        defer close(*unit);
        expect_equal(error, "");
        if !error && unit.params.count == 1 {
            p := unit.params[0];
            // kAudioUnitParameterFlag_DisplayLogarithmic, 1 << 22 in Apple's AudioUnitProperties.h; the plain range stays.
            expect(p.flags & 0x0040_0000 != 0, tprint("AU: flags % have no DisplayLogarithmic", p.flags));
            expect(p.min == 20 && p.max == 20000 && p.default_value == 1000, tprint("AU: %", p));
        }
    }
}

// tests/param_scales has a parameter of each scale, and writes the skew and the exp to its outputs. The curves' values
// are from Python, as in tests/param_scale.jai: log over 20 to 20000 is 632.4555320336759 half way and 1000 Hz is at
// ln(50)/ln(1000) = 0.5663233347786729; skew over 0 to 10 with centre 1 is 1 half way and 0.1 a quarter of the way;
// exp over 0 to 1 is ln((1 + e)/2) = 0.6201145069582775 half way, and 0.5 is at (sqrt(e) - 1)/(e - 1) = 0.3775406687981455.
every_scale_in_every_format :: () {
    Scale_Case :: struct { title: string; symbol: string; default_normalized: float64; half_way: float64; }
    CASES :: Scale_Case.[
        .{"Cutoff", "cutoff", 0.5663233347786729, 632.4555320336759},
        .{"Amount", "amount", 0.5, 1},
        .{"Shape", "shape", 0.3775406687981455, 0.6201145069582775},
        .{"Mix", "mix", 0.5, 0.5},
    ];
    SKEW_QUARTER: float64: 0.1;
    EXP_HALF: float64: 0.6201145069582775;
    EXP_OF_HALF: float64: 0.3775406687981455;
    ONE_FRAME :: 64;

    build("tests/param_scales/build.jai", "tests/param_scales/Scales.clap");
    root := tprint("%../tests/param_scales", #filepath);
    input := NewArray(ONE_FRAME, float,, temp);

    // VST3: every direction of the controller, for every scale, and what the audio thread gets from a queue.
    {
        library, error := open_vst3(tprint("%/Scales.vst3", root));
        defer close(*library);
        expect_equal(error, "");
        if !error && library.classes.count {
            plugin, plugin_error := create_plugin(*library, library.classes[0].cid, SR, BLOCK);
            defer close(*plugin);
            expect_equal(plugin_error, "");
            if !plugin_error && plugin.params.count == CASES.count {
                for c: CASES {
                    at := find_param(plugin, c.title);
                    expect(at >= 0, tprint("VST3: no %", c.title));
                    if at < 0 continue;
                    p := plugin.params[at];
                    expect(below(abs(p.default_normalized - c.default_normalized), 1.0e-6), tprint("VST3 %: default is at %", c.title, p.default_normalized));
                    half := normalized_to_plain(plugin, p.id, 0.5);
                    expect(below(abs(half - c.half_way), 1.0e-9), tprint("VST3 %: normalized 0.5 is %", c.title, half));
                    expect(below(abs(plain_to_normalized(plugin, p.id, c.half_way) - 0.5), 1.0e-12), tprint("VST3 %: % isn't half way", c.title, c.half_way));
                    for i: 0..20 {
                        n := cast(float64) i / 20;
                        back := plain_to_normalized(plugin, p.id, normalized_to_plain(plugin, p.id, n));
                        expect(below(abs(back - n), 1.0e-12), tprint("VST3 %: normalized % comes back as %", c.title, n, back));
                        plugin.controller.lpVtbl.setParamNormalized(plugin.controller, p.id, n);
                        stored := param_normalized(plugin, p.id);
                        expect(below(abs(stored - n), 1.0e-12), tprint("VST3 %: the controller keeps normalized % as %", c.title, n, stored));
                    }
                }
                amount := plugin.params[1].id;
                shape := plugin.params[2].id;
                expect(plugin.params[1].title == "Amount" && plugin.params[2].title == "Shape", tprint("VST3: %", plugin.params));
                back, ok := text_to_value(plugin, amount, "0.1");
                expect(ok && below(abs(back - cast(float64) 0.25), 1.0e-12), tprint("VST3: amount 0.1 is at %", back));
                back, ok = text_to_value(plugin, shape, "0.5");
                expect(ok && below(abs(back - EXP_OF_HALF), 1.0e-12), tprint("VST3: shape 0.5 is at %", back));
                set_param(plugin, amount, 0.25);
                set_param(plugin, shape, 0.5);
                left := NewArray(ONE_FRAME, float,, temp);
                right := NewArray(ONE_FRAME, float,, temp);
                expect(process(plugin, .[input, input], .[left, right]));
                expect(below(abs(left[ONE_FRAME - 1] - SKEW_QUARTER), 1.0e-6), tprint("VST3: a quarter of amount's travel reaches the audio thread as %", left[ONE_FRAME - 1]));
                expect(below(abs(right[ONE_FRAME - 1] - EXP_HALF), 1.0e-6), tprint("VST3: half of shape's travel reaches the audio thread as %", right[ONE_FRAME - 1]));
            } else if !plugin_error expect_equal(plugin.params.count, CASES.count);
        }
    }

    // LV2: ports hold plain values, so a value goes to the audio thread as it is; only the log parameter says it's log,
    // and LV2 has no property for the other curves.
    {
        library, error := open_lv2(tprint("%/Scales.lv2", root));
        defer close(*library);
        expect_equal(error, "");
        if !error {
            expect(contains(library.ttl, "@prefix pprops: <http://lv2plug.in/ns/ext/port-props#> ."), "Scales.ttl doesn't declare pprops:");
            for c: CASES {
                port := find_port(*library, c.symbol);
                expect(port != null, tprint("LV2: no port %", c.symbol));
                if !port continue;
                logarithmic := contains(port.properties, "pprops:logarithmic");
                expect(logarithmic == (c.symbol == "cutoff"), tprint("LV2 %: pprops:logarithmic is %:\n%", c.symbol, logarithmic, port.properties));
            }
            cutoff := find_port(*library, "cutoff");
            if cutoff expect(cutoff.min == 20 && cutoff.max == 20000 && cutoff.default_value == 1000, tprint("LV2 cutoff: % to %, default %", cutoff.min, cutoff.max, cutoff.default_value));
            plugin, plugin_error := create_lv2_plugin(*library, SR, BLOCK);
            expect_equal(plugin_error, "");
            if !plugin_error {
                defer close(*plugin);
                set_control(plugin, "amount", SKEW_QUARTER);
                set_control(plugin, "shape", EXP_HALF);
                left := NewArray(ONE_FRAME, float,, temp);
                right := NewArray(ONE_FRAME, float,, temp);
                process(plugin, .[input, input], .[left, right]);
                expect(below(abs(left[ONE_FRAME - 1] - SKEW_QUARTER), 1.0e-6), tprint("LV2: amount % reaches the audio thread as %", SKEW_QUARTER, left[ONE_FRAME - 1]));
                expect(below(abs(right[ONE_FRAME - 1] - EXP_HALF), 1.0e-6), tprint("LV2: shape % reaches the audio thread as %", EXP_HALF, right[ONE_FRAME - 1]));
            }
        }
    }
}
