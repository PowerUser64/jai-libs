// The CLAP adapter, through the test host, on the gain example and on tests/probe, and the tests of those two plugins,
// which run the other formats' checks on them too. The plugins are built first, with the jaic on PATH, so what's
// checked is what the source makes now.
//
// Values worked out independently: 10^(-6.0206/20) = 0.49999999501 (Python); FNV-1a of "gain_db" = 0x046C1BF5
// (Python); and the state bytes below, written out by hand from the layout in state.jai.
#import "Basic";
#import "Math";
#import "String";
#import "Process";
#import "Extensions/Testing";
#import "audio-plugin/host";
AP :: #import "audio-plugin";
#load "helper/near.jai";

GAIN_ID :: "org.jai-libs.audio-plugin.gain";
PROBE_ID :: "org.jai-libs.audio-plugin.probe";
GAIN_PARAM :: 0x046C1BF5;     // FNV-1a of "gain_db"

// The tests that build plugins, one per plugin, so that they run side by side, each with a time limit of its own. Two
// builds of one plugin at once clash (they write the same files), and jacket runs each test in its own process, so each
// plugin has one test that builds it: every check that needs the plugin belongs there, and [build] refuses any other.
Plugin_Owner :: struct { script: string; test: string; }
PLUGIN_OWNERS :: Plugin_Owner.[
    .{"examples/gain/build.jai",                "gain_in_every_format"},
    .{"tests/probe/build.jai",                  "probe_in_every_format"},
    .{"examples/faust_lowpass/build.jai",       "faust_lowpass_in_every_format"},
    .{"examples/synth/build.jai",               "synth_in_every_format"},
    .{"tests/param_scales/build.jai",           "parameter_scales_in_every_format"},
    .{"examples/faust_reverb/build.jai",        "faust_reverb_in_every_format"},
    .{"tests/latency/build.jai",                "delay_in_every_format"},
    .{"tests/lv2_runtime/build.jai",            "lv2_runtime_parameters"},
    .{"tests/features/build.jai",               "features_through_the_formats"},
    .{"tests/features/storm/build.jai",         "a_burst_of_any_size_reaches_a_clap_host_whole"},
    .{"tests/features/clash/build.jai",         "a_parameter_in_the_midi_range_stops_the_factory"},
    .{"tests/features/resizing/build.jai",      "resizing_in_the_formats"},
    .{"tests/features/presets/build.jai",       "presets_through_the_formats"},
    .{"tests/features/presets/many/build.jai",  "presets_through_the_formats"},
    .{"tests/features/presets/names/build.jai", "presets_through_the_formats"},
];

// Alone, after the others: [scale_editor_checks] changes the X server's Xft.dpi and XSETTINGS, which the other tests'
// editors would take their scale from.
gain_in_every_format :: (t: *Test) {
    begin_building(t);
    lists_the_gain_plugin();
    a_missing_plugin_is_an_error();
    gain_parameter_is_described();
    minus_six_db_halves_the_signal();
    modulation_is_heard_and_changes_no_value();
    an_automation_point_lands_on_its_sample();
    values_read_back_as_text();
    state_is_the_documented_bytes();
    state_round_trips();
    bad_states_are_refused();
    denormals_flush_inside_the_plugin_only();
    vst3_gain_checks();                     // tests/vst3.jai
    #if OS == .MACOS au_gain_checks();      // tests/au.jai
    clap_editor_checks();                   // tests/gui_clap.jai
    keyboard_editor_checks();               // tests/gui_keys_x11.jai
    vst3_keyboard_checks();                 // tests/gui_keys_x11.jai
    destroyed_parent_checks();              // tests/gui_keys_x11.jai
    format_editor_checks();                 // tests/gui_clap.jai
    scale_editor_checks();                  // tests/gui_scale.jai
    gain_reports_no_latency();              // tests/latency.jai
    lv2_gain_checks();                      // tests/lv2.jai
    // tests/presets.jai: plugins with no presets are as they were, here and in the probe's and the synth's tests.
    no_presets_golden_has_every_plugin();
    a_plugin_with_no_presets_is_as_it_was("examples/gain/Gain");
    #if OS == .MACOS au_plugins_with_no_presets_have_no_list();
} @test @serial

probe_in_every_format :: (t: *Test) {
    begin_building(t);
    probe_parameters_come_from_notes();
    notes_and_midi_land_on_their_samples();
    a_midi_control_change_comes_back_on_its_sample();
    allocating_on_the_audio_thread_stops_the_plugin();
    vst3_probe_checks();                    // tests/vst3.jai
    #if OS == .MACOS au_probe_checks();     // tests/au.jai
    lv2_probe_checks();                     // tests/lv2.jai
    a_plugin_with_no_presets_is_as_it_was("tests/probe/Probe");
} @test

#if OS == .WINDOWS EXE :: ".exe"; else EXE :: "";

// Builds a plugin with its build script, once per test, in every format, and gives the path to `plugin`, one of the files
// it makes. Only the plugin's test in PLUGIN_OWNERS may.
build :: (script: string, plugin: string) -> string {
    owner: string;
    for PLUGIN_OWNERS if it.script == script owner = it.test;
    assert(owner != "", "% has no test in PLUGIN_OWNERS (tests/clap.jai)", script);
    assert(owner == building_test, "% is built by the test %, and this is \"%\": two tests building it at once would clash", script, owner, building_test);
    root := tprint("%..", #filepath);
    path := tprint("%/%", root, plugin);
    for built if it == script return path;
    result, out, err := run_command("jaic", script, "-import_dir", "..", working_directory = root, capture_and_return_output = true,, temp);
    assert(result.exit_code == 0, "building % failed:\n%\n%", script, out, err);
    array_add(*built, copy_string(script,, temp),, temp);
    return path;
}
built: [..] string;
building_test: string;      // the running test's name

// First in each test that builds. Its editors mustn't follow a scale that the person running this has chosen, either.
begin_building :: (t: *Test) {
    building_test = t.name;
    use_configuration(copy_string(temp_dir(t),, temp));
}

gain_path :: () -> string { return build("examples/gain/build.jai", "examples/gain/Gain.clap"); }
probe_path :: () -> string { return build("tests/probe/build.jai", "tests/probe/Probe.clap"); }

open_gain :: (library: *Clap_Library, max_frames := 512) -> Clap_Instance {
    lib, error := open_clap(gain_path());
    assert(error == "", "%", error);
    library.* = lib;
    plugin, plugin_error := create_plugin(library, GAIN_ID, 48000, max_frames);
    assert(plugin_error == "", "%", plugin_error);
    return plugin;
}

// A ramp, so each sample is different and a misplaced sample shows.
ramp :: (frames: int, scale: float = 1) -> [] float {
    r := NewArray(frames, float,, temp);
    for * r it.* = scale * (it_index + 1) / cast(float) frames;
    return r;
}

lists_the_gain_plugin :: () {
    library, error := open_clap(gain_path());
    defer close(*library);
    expect_equal(error, "");
    expect_equal(library.plugins.count, 1);
    if !library.plugins.count return;
    p := library.plugins[0];
    expect_equal(p.id, GAIN_ID);
    expect_equal(p.name, "Jai Gain");
    expect_equal(p.vendor, "jai-libs");
    expect_equal(p.version, "1.0.0");
    expect_equal(p.features.count, 3);
    if p.features.count == 3 {
        expect_equal(p.features[0], "audio-effect");
        expect_equal(p.features[1], "utility");
        expect_equal(p.features[2], "stereo");
    }
    close(*library);
    close(*library);   // twice is safe
}

a_missing_plugin_is_an_error :: () {
    library, error := open_clap("no/such/plugin.clap");
    expect(error != "");
    close(*library);
    library2, error2 := open_clap(gain_path());
    defer close(*library2);
    plugin, plugin_error := create_plugin(*library2, "org.example.missing");
    expect(plugin_error != "");
    close(*plugin);
}

gain_parameter_is_described :: () {
    library: Clap_Library;
    plugin := open_gain(*library);
    defer { close(*plugin); close(*library); }
    expect_equal(plugin.params.count, 1);
    expect_equal(plugin.input_channels, 2);
    expect_equal(plugin.output_channels, 2);
    if plugin.params.count != 1 return;
    p := plugin.params[0];
    expect_equal(p.id, GAIN_PARAM);
    expect_equal(p.name, "Gain");
    expect_equal(p.min, -60.0);
    expect_equal(p.max, 24.0);
    expect_equal(p.default_value, 0.0);
    expect_equal(p.flags, 32 + 1024);    // CLAP_PARAM_IS_AUTOMATABLE and IS_MODULATABLE, and nothing else
    value, ok := param_value(plugin, GAIN_PARAM);
    expect(ok && value == 0.0);
    _, ok2 := param_value(plugin, 12345);
    expect(!ok2);
}

// A host's modulation through CLAP's own event, in process and in flush: it's heard from its sample on, and the value that the host reads, and
// the state, are as before.
modulation_is_heard_and_changes_no_value :: () {
    library: Clap_Library;
    plugin := open_gain(*library);
    defer { close(*plugin); close(*library); }
    input := ramp(256);
    out, right := NewArray(256, float,, temp), NewArray(256, float,, temp);
    before, _ := save_state(plugin,, temp);
    heard :: (out: [] float, input: [] float, from: int, to: int, level: float) -> bool {
        worst := 0.0;
        for from..to - 1 worst = worse(worst, abs(out[it] - level * input[it]));
        return below(worst, 1.0e-6);
    }
    send_modulation(plugin, GAIN_PARAM, -6.0206, time = 100);
    expect(process(plugin, .[input, input], .[out, right]));
    expect(heard(out, input, 0, 100, 1) && heard(out, input, 100, 256, 0.5), tprint("samples 99 and 100: % and % of % and %", out[99], out[100], input[99], input[100]));
    expect(plugin.received.count == 0, tprint("the plugin answered with %", plugin.received));
    value := param_value(plugin, GAIN_PARAM);
    expect(value == 0, tprint("the host reads %", value));
    during, _ := save_state(plugin,, temp);
    expect(cast(string) during == cast(string) before, "the state changed");
    // The value changes under it: -6.0206 and -6.0206 is a quarter.
    set_param(plugin, GAIN_PARAM, -6.0206);
    expect(process(plugin, .[input, input], .[out, right]));
    expect(heard(out, input, 0, 256, 0.25), tprint("sample 100: % of %", out[100], input[100]));
    // In flush, while active, it counts too.
    send_modulation(plugin, GAIN_PARAM, 0);
    flush_params(plugin, queued = true);
    expect(process(plugin, .[input, input], .[out, right]));
    expect(heard(out, input, 0, 256, 0.5), tprint("after a flush: % of %", out[100], input[100]));
    // It doesn't outlast a stop. It does a reset, which leaves values alone.
    send_modulation(plugin, GAIN_PARAM, -6.0206);
    expect(process(plugin, .[input, input], .[out, right]));
    restart(plugin);
    expect(process(plugin, .[input, input], .[out, right]));
    expect(heard(out, input, 0, 256, 0.5), tprint("after a restart: % of %", out[100], input[100]));
    send_modulation(plugin, GAIN_PARAM, -6.0206);
    expect(process(plugin, .[input, input], .[out, right]));
    plugin.plugin.reset(plugin.plugin);
    expect(process(plugin, .[input, input], .[out, right]));
    expect(heard(out, input, 0, 256, 0.25), tprint("after a reset: % of %", out[100], input[100]));
    send_modulation(plugin, GAIN_PARAM, 0);
    // Another event space's event of the same number, and an id that isn't there.
    send_modulation(plugin, GAIN_PARAM, -6.0206);
    plugin.state.queued[1].header.space_id = 77;
    send_modulation(plugin, 12345, -6.0206);
    expect(process(plugin, .[input, input], .[out, right]));
    expect(heard(out, input, 0, 256, 0.5), tprint("events for others: % of %", out[100], input[100]));
}

minus_six_db_halves_the_signal :: () {
    library: Clap_Library;
    plugin := open_gain(*library);
    defer { close(*plugin); close(*library); }
    left := ramp(256);
    right := ramp(256, -0.5);
    out_left := NewArray(256, float,, temp);
    out_right := NewArray(256, float,, temp);

    // At its default of 0 dB the output is the input, exactly.
    expect(process(plugin, .[left, right], .[out_left, out_right]));
    for 0..255 if !(out_left[it] == left[it]) || !(out_right[it] == right[it]) { expect(false, tprint("0 dB changed sample %", it)); break; }

    set_param(plugin, GAIN_PARAM, -6.0206);
    expect(process(plugin, .[left, right], .[out_left, out_right]));
    worst := 0.0;
    for 0..255 {
        worst = worse(worst, abs(out_left[it] - 0.5 * left[it]));
        worst = worse(worst, abs(out_right[it] - 0.5 * right[it]));
    }
    expect(below(worst, 1.0e-6), tprint("off by % from half", worst));
    value := param_value(plugin, GAIN_PARAM);
    expect(below(abs(value - -6.0206), 1.0e-9), tprint("the host reads %", value));
}

an_automation_point_lands_on_its_sample :: () {
    library: Clap_Library;
    plugin := open_gain(*library);
    defer { close(*plugin); close(*library); }
    input := ramp(512);
    output := NewArray(512, float,, temp);
    set_param(plugin, GAIN_PARAM, -6.0206, time = 100);
    set_param(plugin, GAIN_PARAM, 0, time = 300);
    expect(process(plugin, .[input, input], .[output, output]));  // in place
    // In place, input and output are the same memory, so compare with a fresh ramp.
    expected := ramp(512);
    for 0..511 {
        want := ifx it >= 100 && it < 300 then expected[it] * 0.5 else expected[it];
        if !below(abs(output[it] - want), 1.0e-6) { expect(false, tprint("sample % is %, want %", it, output[it], want)); break; }
    }
    expect(below(abs(output[99] - expected[99]), 1.0e-7));
    expect(below(abs(output[100] - expected[100] * 0.5), 1.0e-6));
    expect(below(abs(output[299] - expected[299] * 0.5), 1.0e-6));
    expect(below(abs(output[300] - expected[300]), 1.0e-7));
}

values_read_back_as_text :: () {
    library: Clap_Library;
    plugin := open_gain(*library);
    defer { close(*plugin); close(*library); }
    text, ok := value_to_text(plugin, GAIN_PARAM, -6.0206);
    expect(ok);
    expect_equal(text, "-6.02 dB");
    value, ok2 := text_to_value(plugin, GAIN_PARAM, "-6.02 dB");
    expect(ok2 && value == -6.02);
    value3, ok3 := text_to_value(plugin, GAIN_PARAM, "  12.5 ");
    expect(ok3 && value3 == 12.5);
    value4, ok4 := text_to_value(plugin, GAIN_PARAM, "1000");    // clamped to the range
    expect(ok4 && value4 == 24);
    _, ok5 := text_to_value(plugin, GAIN_PARAM, "loud");
    expect(!ok5);
    zero := value_to_text(plugin, GAIN_PARAM, -0.0);
    expect_equal(zero, "0.00 dB");
}

state_is_the_documented_bytes :: () {
    library: Clap_Library;
    plugin := open_gain(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, GAIN_PARAM, -12);
    frame: [1] float;
    expect(process(plugin, .[frame, frame], .[frame, frame], 1));
    bytes, ok := save_state(plugin);
    defer array_free(bytes);
    expect(ok);
    // "JAPS", format 1, state version 1, one value: id 0x046C1BF5, then -12.0 as a little-endian double.
    EXPECTED :: u8.[
        0x4A, 0x41, 0x50, 0x53,  0x01, 0, 0, 0,  0x01, 0, 0, 0,  0x01, 0, 0, 0,
        0xF5, 0x1B, 0x6C, 0x04,  0, 0, 0, 0, 0, 0, 0x28, 0xC0,
    ];
    expect_equal(bytes.count, EXPECTED.count);
    if bytes.count == EXPECTED.count for EXPECTED if bytes[it_index] != it { expect(false, tprint("byte % is %, want %", it_index, bytes[it_index], it)); break; }
}

state_round_trips :: () {
    library: Clap_Library;
    a := open_gain(*library);
    defer { close(*a); close(*library); }
    set_param(a, GAIN_PARAM, -3.25);
    frame: [1] float;
    process(a, .[frame, frame], .[frame, frame], 1);
    saved := save_state(a, chunk = 3);     // a stream that takes three bytes at a time
    defer array_free(saved);
    expect_equal(saved.count, 28);

    b, error := create_plugin(*library, GAIN_ID);
    defer close(*b);
    expect_equal(error, "");
    expect(load_state(b, saved, chunk = 1));   // and one that gives one at a time
    expect_equal(param_value(b, GAIN_PARAM), -3.25);
    expect_equal(b.rescans, 1);
    // The loaded value is what processing uses.
    input := ramp(64);
    output := NewArray(64, float,, temp);
    process(b, .[input, input], .[output, output]);
    amplitude := pow(10.0, -3.25 / 20.0);
    expect(below(abs(output[63] - input[63] * amplitude), 1.0e-6), tprint("% after loading", output[63]));
    resaved := save_state(b);
    defer array_free(resaved);
    expect(cast(string) resaved == cast(string) saved, "saving a loaded state gives other bytes");
}

bad_states_are_refused :: () {
    library: Clap_Library;
    plugin := open_gain(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, GAIN_PARAM, 6);
    frame: [1] float;
    process(plugin, .[frame, frame], .[frame, frame], 1);
    expect(!load_state(plugin, .[]));
    expect(!load_state(plugin, cast([] u8) "not a state at all, just text"));
    good := save_state(plugin);
    defer array_free(good);
    truncated := array_view(good, 0, good.count - 1);
    expect(!load_state(plugin, truncated));
    newer := array_copy(good,, temp);
    newer[8] = 2;   // state version 2, from a later plugin
    expect(!load_state(plugin, newer));
    expect_equal(param_value(plugin, GAIN_PARAM), 6.0);   // unchanged by any of them
}

probe_parameters_come_from_notes :: () {
    library, error := open_clap(probe_path());
    defer close(*library);
    expect_equal(error, "");
    plugin, plugin_error := create_plugin(*library, PROBE_ID);
    defer close(*plugin);
    expect_equal(plugin_error, "");
    expect_equal(plugin.params.count, 5);
    if plugin.params.count != 5 return;
    // CLAP_PARAM_IS_STEPPED 1, IS_HIDDEN 4, IS_AUTOMATABLE 32, IS_ENUM 65536.
    level := plugin.params[0];
    expect(level.name == "Level" && level.min == -1 && level.max == 1 && level.default_value == 0.5 && level.flags == 32 + 1024);
    mode := plugin.params[1];
    expect(mode.name == "Mode" && mode.min == 0 && mode.max == 2 && mode.default_value == 1 && mode.flags == 1 | 32 | 65536);
    steps := plugin.params[2];
    expect(steps.name == "Steps" && steps.min == 0 && steps.max == 10 && steps.default_value == 3 && steps.flags == 1 | 32);
    enabled := plugin.params[3];
    expect(enabled.name == "Enabled" && enabled.min == 0 && enabled.max == 1 && enabled.default_value == 1 && enabled.flags == 1 | 32);
    spare := plugin.params[4];
    expect(spare.name == "Spare" && spare.default_value == 0 && spare.flags == 1 | 4);

    expect_equal(value_to_text(plugin, mode.id, 2), "Hard Clip");
    expect_equal(value_to_text(plugin, steps.id, 7), "7 steps");
    expect_equal(value_to_text(plugin, enabled.id, 0), "Off");
    expect_equal(value_to_text(plugin, level.id, 0.25), "0.250");
    v, ok := text_to_value(plugin, mode.id, "Warm");
    expect(ok && v == 1);
    v2, ok2 := text_to_value(plugin, steps.id, "6.6");   // stepped, so rounded
    expect(ok2 && v2 == 7);
}

notes_and_midi_land_on_their_samples :: () {
    library, error := open_clap(probe_path());
    defer close(*library);
    plugin, plugin_error := create_plugin(*library, PROBE_ID);
    defer close(*plugin);
    expect_equal(plugin_error, "");
    level_id := plugin.params[0].id;
    l := NewArray(256, float,, temp);
    r := NewArray(256, float,, temp);
    silence := NewArray(256, float,, temp);
    set_param(plugin, level_id, 0.25, time = 10);
    send_note(plugin, 64, 0.8, time = 40);
    send_note(plugin, 64, 0, time = 90, on = false, note_id = 7);
    send_midi(plugin, .[0x90, 32, 100], time = 150);
    send_midi(plugin, .[0x80, 32, 0], time = 200);
    expect(process(plugin, .[silence, silence], .[l, r]));
    expect(l[9] == 0.5 && l[10] == 0.25 && l[255] == 0.25, tprint("level: % % %", l[9], l[10], l[255]));
    expect(r[39] == 0 && r[40] == 0.5 && r[89] == 0.5 && r[90] == 0, tprint("note: % % % %", r[39], r[40], r[89], r[90]));
    expect(r[149] == 0 && r[150] == 0.25 && r[199] == 0.25 && r[200] == 0, tprint("midi: % % % %", r[149], r[150], r[199], r[200]));
    // The note off came back as a NOTE_END (3) at its own sample.
    expect_equal(plugin.received.count, 1);
    if plugin.received.count {
        e := plugin.received[0];
        expect(e.type == 3 && e.time == 90 && e.key == 64, tprint("received %", e));
    }
}

// The plugin's raw MIDI out at its own sample, a note on of velocity 0 ending a note, and events lasting one block.
a_midi_control_change_comes_back_on_its_sample :: () {
    library, error := open_clap(probe_path());
    defer close(*library);
    plugin, plugin_error := create_plugin(*library, PROBE_ID);
    defer close(*plugin);
    expect_equal(plugin_error, "");
    if plugin_error return;
    l := NewArray(256, float,, temp);
    r := NewArray(256, float,, temp);
    silence := NewArray(256, float,, temp);
    send_midi(plugin, .[0x91, 32, 100], time = 150);
    send_midi(plugin, .[0x91, 32, 0], time = 200);    // velocity 0: a note off
    send_midi(plugin, .[0xB0, 7, 99], time = 220);    // a control change, which the probe sends back
    expect(process(plugin, .[silence, silence], .[l, r]));
    expect(r[149] == 0 && r[150] == 0.25 && r[199] == 0.25 && r[200] == 0, tprint("note: % % % %", r[149], r[150], r[199], r[200]));
    expect_equal(plugin.received.count, 1);
    if plugin.received.count {
        e := plugin.received[0];
        expect(e.type == xx C.CLAP_EVENT.MIDI && e.time == 220 && e.midi[0] == 0xB0 && e.midi[1] == 7 && e.midi[2] == 99, tprint("received %", e));
    }
    expect(process(plugin, .[silence, silence], .[l, r]));
    expect_equal(plugin.received.count, 0);
    expect(r[0] == 0 && r[255] == 0, tprint("after: % %", r[0], r[255]));
}

allocating_on_the_audio_thread_stops_the_plugin :: () {
    // Done in a separate program, since the plugin stops whatever process it's in.
    root := tprint("%..", #filepath);
    probe := probe_path();
    exe := tprint("%/tests/probe/allocates%", root, EXE);
    result, out, err := run_command("jaic", "tests/probe/allocates.jai", "-import_dir", "..", "-import_dir", "../../bindings", "-exe", exe, working_directory = root, capture_and_return_output = true,, temp);
    expect(result.exit_code == 0, tprint("building allocates.jai failed:\n%\n%", out, err));
    if result.exit_code != 0 return;
    // Without allocating, it runs to the end.
    ran, ran_out, ran_err := run_command(exe, probe, "no", capture_and_return_output = true,, temp);
    expect(ran.type == .EXITED && ran.exit_code == 0, tprint("without allocating: % %\n%%", ran.type, ran.exit_code, ran_out, ran_err));
    // Allocating, it stops, saying why on stderr, and never prints that process returned.
    stopped, stopped_out, stopped_err := run_command(exe, probe, "yes", capture_and_return_output = true,, temp);
    expect(!(stopped.type == .EXITED && stopped.exit_code == 0), "the process carried on after allocating");
    expect(contains(stopped_err, "Probe allocated") && contains(stopped_err, "on the audio thread"), tprint("stderr was: %", stopped_err));
    expect(!contains(stopped_out, "process returned"), tprint("stdout was: %", stopped_out));
}

// A built plugin, optimized, flushes denormal input to zero, and leaves the host's floating-point mode as it found it.
denormals_flush_inside_the_plugin_only :: () {
    library: Clap_Library;
    plugin := open_gain(*library);
    defer { close(*plugin); close(*library); }
    bits: u32 = 0x0000_1000;                 // a denormal float32, about 5.7e-42
    tiny := (cast(*float) *bits).*;
    input := NewArray(64, float,, temp);
    for * input it.* = tiny;
    output := NewArray(64, float,, temp);
    before := AP.float_mode();
    expect(process(plugin, .[input, input], .[output, output]));
    expect_equal(AP.float_mode() & AP.AUDIO_FLOAT_FLAGS, before & AP.AUDIO_FLOAT_FLAGS);
    expect(AP.AUDIO_FLOAT_FLAGS != 0);
    zeros := 0;
    for output if equals(it, 0) zeros += 1;
    expect_equal(zeros, 64, "denormals came out of the plugin");
    // Here, with the host's mode, the same multiplication keeps the denormal.
    one := 1.0;
    expect(above(abs(tiny * cast(float) one), 0));
}
