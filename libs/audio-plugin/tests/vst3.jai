// The VST3 adapter, through the test host's VST3 half, on the same two plugins as tests/clap.jai: the gain example
// and tests/probe, which export both formats from one source. The checks are CLAP's, in VST3's terms: parameters
// are normalized 0 to 1 at the interface, and points come in per-parameter queues.
//
// Worked out independently, in Python:
// - 10^(-6.0206/20) = 0.49999999501, and -6.0206 dB normalized in -60 to 24 is (60 - 6.0206) / 84 = 0.6426119047619048;
// - the parameter ids, FNV-1a of the field names with the top bit cleared: gain_db 0x046C1BF5, level 0x1B99E7DD
//   (0x9B99E7DD before), mode 0x6C6EE012 (0xEC6EE012 before), steps 0x2C35B134, enabled 0x02F3B39E, spare
//   0x312F0B60;
// - the class ids, four FNV-1a hashes of "vst3-<n>:<Plugin_Info.id>": gain A1D5BA925E9A346BFD130A1C4B02CD85, probe
//   539C277D6D340312D5D3888748D9004C;
// - the state bytes, as in tests/clap.jai.
//
// Called from tests/clap.jai's tests of the two plugins, after their CLAP checks.
#import "Basic";
#import "Math";
#import "String";
#import "File";
#import "File_Utilities";
#import "Process";
#import "Extensions/Testing";
#import "vst3";
#import "audio-plugin/host";

VST3_GAIN_CID :: "A1D5BA925E9A346BFD130A1C4B02CD85";
VST3_PROBE_CID :: "539C277D6D340312D5D3888748D9004C";
VST3_GAIN_PARAM :: 0x046C1BF5;
MINUS_6_DB_NORMALIZED :: 0.6426119047619048;

vst3_gain_checks :: () {
    vst3_bundle_is_laid_out();
    vst3_lists_the_gain_class();
    vst3_moduleinfo_matches_the_factory(vst3_gain_path());
    vst3_gain_parameter_is_described();
    vst3_minus_six_db_halves_the_signal();
    vst3_an_automation_point_lands_on_its_sample();
    vst3_a_value_set_before_a_block_applies_to_all_of_it();
    vst3_values_read_back_as_text();
    vst3_state_is_the_documented_bytes();
    vst3_state_round_trips();
    vst3_bad_states_are_refused();
}

vst3_probe_checks :: () {
    vst3_moduleinfo_matches_the_factory(vst3_probe_path());
    vst3_probe_parameters_come_from_notes();
    vst3_notes_land_on_their_samples();
    vst3_allocating_on_the_audio_thread_stops_the_plugin();
}

// The bundles beside the .clap files tests/clap.jai builds: one build makes every format.
vst3_gain_path :: () -> string { return vst3_beside(gain_path()); }
vst3_probe_path :: () -> string { return vst3_beside(probe_path()); }
vst3_beside :: (clap: string) -> string { return tprint("%.vst3", slice(clap, 0, clap.count - 5)); }

vst3_cid :: (text: string) -> Tuid {
    id, ok := tuid_from_text(text);
    assert(ok);
    return id;
}

vst3_open_gain :: (library: *Vst3_Library, max_frames := 512) -> Vst3_Instance {
    lib, error := open_vst3(vst3_gain_path());
    assert(error == "", "%", error);
    library.* = lib;
    plugin, plugin_error := create_plugin(library, vst3_cid(VST3_GAIN_CID), 48000, max_frames);
    assert(plugin_error == "", "%", plugin_error);
    return plugin;
}

vst3_ramp :: (frames: int, scale: float = 1) -> [] float {
    r := NewArray(frames, float,, temp);
    for * r it.* = scale * (it_index + 1) / cast(float) frames;
    return r;
}

vst3_bundle_is_laid_out :: () {
    bundle := vst3_gain_path();
    #if OS == .MACOS {
        expect(file_exists(tprint("%/Contents/MacOS/Gain", bundle)));
        plist := read_entire_file(tprint("%/Contents/Info.plist", bundle),, temp);
        expect(contains(plist, "<key>CFBundleExecutable</key>\n\t<string>Gain</string>"));
        expect(contains(plist, "<string>BNDL</string>"));
        expect_equal(read_entire_file(tprint("%/Contents/PkgInfo", bundle),, temp), "BNDL????");
    } else #if OS == .WINDOWS {
        expect(file_exists(tprint("%/Contents/x86_64-win/Gain.vst3", bundle)));
    } else #if CPU == .ARM64 {
        expect(file_exists(tprint("%/Contents/aarch64-linux/Gain.so", bundle)));
    } else {
        expect(file_exists(tprint("%/Contents/x86_64-linux/Gain.so", bundle)));
    }
    expect(file_exists(tprint("%/Contents/Resources/moduleinfo.json", bundle)));
}

vst3_lists_the_gain_class :: () {
    library, error := open_vst3(vst3_gain_path());
    defer close(*library);
    expect_equal(error, "");
    expect_equal(read_c_string(library.factory_info.vendor), "jai-libs");
    expect_equal(read_c_string(library.factory_info.url), "https://github.com/PowerUser64/jai-libs");
    expect_equal(library.factory_info.flags, 16);    // kUnicode
    expect_equal(library.classes.count, 1);
    if !library.classes.count return;
    c := library.classes[0];
    expect_equal(tuid_to_text(c.cid), VST3_GAIN_CID);
    expect_equal(c.category, "Audio Module Class");
    expect_equal(c.name, "Jai Gain");
    expect_equal(c.vendor, "jai-libs");
    expect_equal(c.version, "1.0.0");
    expect_equal(c.sdk_version, "VST 3.8.1");
    expect_equal(c.subcategories, "Fx|Tools|Stereo");
    expect_equal(c.cardinality, 0x7FFFFFFF);
    close(*library);
    close(*library);   // twice is safe

    // A class it doesn't have.
    library2, error2 := open_vst3(vst3_gain_path());
    defer close(*library2);
    expect_equal(error2, "");
    plugin, plugin_error := create_plugin(*library2, vst3_cid(VST3_PROBE_CID));
    expect(plugin_error != "");
    close(*plugin);
    missing, missing_error := open_vst3("no/such/Plugin.vst3");
    expect(missing_error != "");
    close(*missing);
}

// The same class, as moduleinfo.json describes it for hosts that read it instead of loading the library.
vst3_moduleinfo_matches_the_factory :: (bundle: string) {
    json, ok := read_entire_file(tprint("%/Contents/Resources/moduleinfo.json", bundle),, temp);
    expect(ok);
    library, error := open_vst3(bundle);
    defer close(*library);
    expect_equal(error, "");
    if !library.classes.count return;
    c := library.classes[0];
    expect(contains(json, tprint("\"CID\": \"%\"", tuid_to_text(c.cid))), tprint("% has no CID % in\n%", bundle, tuid_to_text(c.cid), json));
    expect(contains(json, tprint("\"Name\": \"%\"", c.name)));
    expect(contains(json, "\"Category\": \"Audio Module Class\""));
    expect(contains(json, tprint("\"Vendor\": \"%\"", c.vendor)));
    expect(contains(json, tprint("\"SDKVersion\": \"%\"", c.sdk_version)));
    expected := tprint("\"Sub Categories\": [\"%\"]", join(..split(c.subcategories, "|",, temp), "\", \"",, temp));
    expect(contains(json, expected), tprint("% hasn't % in\n%", bundle, expected, json));
}

vst3_gain_parameter_is_described :: () {
    library: Vst3_Library;
    plugin := vst3_open_gain(*library);
    defer { close(*plugin); close(*library); }
    expect(!plugin.separate_controller);      // one object is component and controller
    expect_equal(plugin.input_channels, 2);
    expect_equal(plugin.output_channels, 2);
    expect_equal(plugin.event_inputs, 0);
    expect_equal(plugin.event_outputs, 0);
    expect_equal(plugin.params.count, 1);
    if plugin.params.count != 1 return;
    p := plugin.params[0];
    expect_equal(p.id, VST3_GAIN_PARAM);
    expect_equal(p.title, "Gain");
    expect_equal(p.units, "dB");
    expect_equal(p.step_count, 0);
    expect(below(abs(p.default_normalized - 60.0 / 84.0), 1.0e-15), tprint("default %", p.default_normalized));
    expect_equal(p.flags, 1);    // kCanAutomate, and nothing else
    expect(below(abs(param_normalized(plugin, VST3_GAIN_PARAM) - 60.0 / 84.0), 1.0e-15));
    expect(below(abs(normalized_to_plain(plugin, VST3_GAIN_PARAM, MINUS_6_DB_NORMALIZED) - -6.0206), 1.0e-12));
    expect(below(abs(plain_to_normalized(plugin, VST3_GAIN_PARAM, -6.0206) - MINUS_6_DB_NORMALIZED), 1.0e-15));
    expect_equal(plain_to_normalized(plugin, VST3_GAIN_PARAM, 1000), 1.0);
}

vst3_minus_six_db_halves_the_signal :: () {
    library: Vst3_Library;
    plugin := vst3_open_gain(*library);
    defer { close(*plugin); close(*library); }
    left := vst3_ramp(256);
    right := vst3_ramp(256, -0.5);
    out_left := NewArray(256, float,, temp);
    out_right := NewArray(256, float,, temp);

    expect(process(plugin, .[left, right], .[out_left, out_right]));
    for 0..255 if !(out_left[it] == left[it]) || !(out_right[it] == right[it]) { expect(false, tprint("0 dB changed sample %", it)); break; }

    set_param(plugin, VST3_GAIN_PARAM, MINUS_6_DB_NORMALIZED);
    expect(process(plugin, .[left, right], .[out_left, out_right]));
    worst := 0.0;
    for 0..255 {
        worst = worse(worst, abs(out_left[it] - 0.5 * left[it]));
        worst = worse(worst, abs(out_right[it] - 0.5 * right[it]));
    }
    expect(below(worst, 1.0e-6), tprint("off by % from half", worst));
    value := param_normalized(plugin, VST3_GAIN_PARAM);
    expect(below(abs(value - MINUS_6_DB_NORMALIZED), 1.0e-12), tprint("the controller reads %", value));
}

vst3_an_automation_point_lands_on_its_sample :: () {
    library: Vst3_Library;
    plugin := vst3_open_gain(*library);
    defer { close(*plugin); close(*library); }
    input := vst3_ramp(512);
    output := NewArray(512, float,, temp);
    set_param(plugin, VST3_GAIN_PARAM, MINUS_6_DB_NORMALIZED, time = 100);
    set_param(plugin, VST3_GAIN_PARAM, 60.0 / 84.0, time = 300);   // back to 0 dB
    expect(process(plugin, .[input, input], .[output, output]));   // in place
    expected := vst3_ramp(512);
    for 0..511 {
        want := ifx it >= 100 && it < 300 then expected[it] * 0.5 else expected[it];
        if !below(abs(output[it] - want), 1.0e-6) { expect(false, tprint("sample % is %, want %", it, output[it], want)); break; }
    }
    expect(below(abs(output[99] - expected[99]), 1.0e-7));
    expect(below(abs(output[100] - expected[100] * 0.5), 1.0e-6));
    expect(below(abs(output[299] - expected[299] * 0.5), 1.0e-6));
    expect(below(abs(output[300] - expected[300]), 1.0e-6));
}

// Through the controller, as a host's generic editor or a host thread would: request_param, not a queued point, so it
// reaches the audio thread at the start of the next block.
vst3_a_value_set_before_a_block_applies_to_all_of_it :: () {
    library: Vst3_Library;
    plugin := vst3_open_gain(*library);
    defer { close(*plugin); close(*library); }
    input := vst3_ramp(128);
    output := NewArray(128, float,, temp);
    expect(process(plugin, .[input, input], .[output, output]));
    c := plugin.controller;
    expect_equal(c.lpVtbl.setParamNormalized(c, VST3_GAIN_PARAM, 0), Vst3.kResultOk);   // -60 dB, set between blocks
    expect(process(plugin, .[input, input], .[output, output]));
    amplitude := pow(10.0, -60.0 / 20.0);
    expect(below(abs(output[0] - input[0] * amplitude), 1.0e-9), tprint("first sample %", output[0]));
    expect(below(abs(output[127] - input[127] * amplitude), 1.0e-9), tprint("last sample %", output[127]));
}

vst3_values_read_back_as_text :: () {
    library: Vst3_Library;
    plugin := vst3_open_gain(*library);
    defer { close(*plugin); close(*library); }
    text, ok := value_to_text(plugin, VST3_GAIN_PARAM, MINUS_6_DB_NORMALIZED);
    expect(ok);
    expect_equal(text, "-6.02 dB");
    value, ok2 := text_to_value(plugin, VST3_GAIN_PARAM, "-6.02 dB");
    expect(ok2 && below(abs(value - (60 - 6.02) / 84.0), 1.0e-15), tprint("%", value));
    value3, ok3 := text_to_value(plugin, VST3_GAIN_PARAM, "1000");   // clamped to the range
    expect(ok3 && value3 == 1);
    _, ok4 := text_to_value(plugin, VST3_GAIN_PARAM, "loud");
    expect(!ok4);
    _, ok5 := value_to_text(plugin, 12345, 0.5);
    expect(!ok5);
}

vst3_state_is_the_documented_bytes :: () {
    library: Vst3_Library;
    plugin := vst3_open_gain(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, VST3_GAIN_PARAM, 48.0 / 84.0);   // -12 dB
    frame: [1] float;
    expect(process(plugin, .[frame, frame], .[frame, frame], 1));
    bytes, ok := save_state(plugin);
    defer array_free(bytes);
    expect(ok);
    // The same bytes as CLAP's: "JAPS", format 1, state version 1, one value: id 0x046C1BF5, then -12.0.
    EXPECTED :: u8.[
        0x4A, 0x41, 0x50, 0x53,  0x01, 0, 0, 0,  0x01, 0, 0, 0,  0x01, 0, 0, 0,
        0xF5, 0x1B, 0x6C, 0x04,  0, 0, 0, 0, 0, 0, 0x28, 0xC0,
    ];
    expect_equal(bytes.count, EXPECTED.count);
    if bytes.count == EXPECTED.count for EXPECTED if bytes[it_index] != it { expect(false, tprint("byte % is %, want %", it_index, bytes[it_index], it)); break; }
}

vst3_state_round_trips :: () {
    library: Vst3_Library;
    a := vst3_open_gain(*library);
    defer { close(*a); close(*library); }
    set_param(a, VST3_GAIN_PARAM, (60 - 3.25) / 84.0);
    frame: [1] float;
    process(a, .[frame, frame], .[frame, frame], 1);
    saved, saved_ok := save_state(a, chunk = 3);     // a stream that takes three bytes at a time
    defer array_free(saved);
    expect(saved_ok);
    expect_equal(saved.count, 28);

    b, error := create_plugin(*library, vst3_cid(VST3_GAIN_CID));
    defer close(*b);
    expect_equal(error, "");
    expect(load_state(b, saved, chunk = 1));   // and one that gives one at a time
    expect(below(abs(normalized_to_plain(b, VST3_GAIN_PARAM, param_normalized(b, VST3_GAIN_PARAM)) - -3.25), 1.0e-12));
    // setState told the host that values changed: restartComponent(kParamValuesChanged).
    expect_equal(b.restarts.count, 1);
    if b.restarts.count expect_equal(b.restarts[0], 4);
    input := vst3_ramp(64);
    output := NewArray(64, float,, temp);
    process(b, .[input, input], .[output, output]);
    amplitude := pow(10.0, -3.25 / 20.0);
    expect(below(abs(output[63] - input[63] * amplitude), 1.0e-6), tprint("% after loading", output[63]));
    resaved, resaved_ok := save_state(b);
    defer array_free(resaved);
    expect(resaved_ok);
    expect(cast(string) resaved == cast(string) saved, "saving a loaded state gives other bytes");
}

vst3_bad_states_are_refused :: () {
    library: Vst3_Library;
    plugin := vst3_open_gain(*library);
    defer { close(*plugin); close(*library); }
    set_param(plugin, VST3_GAIN_PARAM, 66.0 / 84.0);   // +6 dB
    frame: [1] float;
    process(plugin, .[frame, frame], .[frame, frame], 1);
    expect(!load_state(plugin, .[]));
    expect(!load_state(plugin, cast([] u8) "not a state at all, just text"));
    good, good_ok := save_state(plugin);
    defer array_free(good);
    expect(good_ok);
    expect(!load_state(plugin, array_view(good, 0, good.count - 1)));
    newer := array_copy(good,, temp);
    newer[8] = 2;
    expect(!load_state(plugin, newer));
    expect(below(abs(normalized_to_plain(plugin, VST3_GAIN_PARAM, param_normalized(plugin, VST3_GAIN_PARAM)) - 6), 1.0e-12));
    expect_equal(plugin.restarts.count, 0);
}

vst3_probe_parameters_come_from_notes :: () {
    library, error := open_vst3(vst3_probe_path());
    defer close(*library);
    expect_equal(error, "");
    if library.classes.count expect_equal(library.classes[0].subcategories, "Instrument|Stereo");
    plugin, plugin_error := create_plugin(*library, vst3_cid(VST3_PROBE_CID));
    defer close(*plugin);
    expect_equal(plugin_error, "");
    expect_equal(plugin.input_channels, 0);   // an instrument, with no audio input
    expect_equal(plugin.event_inputs, 16);
    expect_equal(plugin.event_outputs, 16);
    expect_equal(plugin.params.count, 5);
    if plugin.params.count != 5 return;
    // kCanAutomate 1, kIsList 8, kIsHidden 16.
    level := plugin.params[0];
    expect(level.id == 0x1B99E7DD && level.title == "Level" && level.step_count == 0 && level.default_normalized == 0.75 && level.flags == 1, tprint("%", level));
    mode := plugin.params[1];
    expect(mode.id == 0x6C6EE012 && mode.title == "Mode" && mode.step_count == 2 && mode.default_normalized == 0.5 && mode.flags == 1 | 8, tprint("%", mode));
    steps := plugin.params[2];
    expect(steps.id == 0x2C35B134 && steps.step_count == 10 && steps.units == "steps" && below(abs(steps.default_normalized - 0.3), 1.0e-15) && steps.flags == 1, tprint("%", steps));
    enabled := plugin.params[3];
    expect(enabled.id == 0x02F3B39E && enabled.step_count == 1 && enabled.default_normalized == 1 && enabled.flags == 1, tprint("%", enabled));
    spare := plugin.params[4];
    expect(spare.id == 0x312F0B60 && spare.title == "Spare" && spare.step_count == 1 && spare.default_normalized == 0 && spare.flags == 16, tprint("%", spare));

    // Stepped values take equal shares of 0 to 1, as the SDK's RangeParameter does: Mode's three are below 1/3,
    // below 2/3, and the rest.
    expect_equal(normalized_to_plain(plugin, mode.id, 0.33), 0.0);
    expect_equal(normalized_to_plain(plugin, mode.id, 0.34), 1.0);
    expect_equal(normalized_to_plain(plugin, mode.id, 1.0), 2.0);
    expect_equal(plain_to_normalized(plugin, mode.id, 1), 0.5);
    expect_equal(value_to_text(plugin, mode.id, 1.0), "Hard Clip");
    expect_equal(value_to_text(plugin, steps.id, 0.7), "7 steps");
    expect_equal(value_to_text(plugin, enabled.id, 0), "Off");
    expect_equal(value_to_text(plugin, level.id, 0.625), "0.250");
    v, ok := text_to_value(plugin, mode.id, "Warm");
    expect(ok && v == 0.5);
}

vst3_notes_land_on_their_samples :: () {
    library, error := open_vst3(vst3_probe_path());
    defer close(*library);
    expect_equal(error, "");
    plugin, plugin_error := create_plugin(*library, vst3_cid(VST3_PROBE_CID));
    defer close(*plugin);
    expect_equal(plugin_error, "");
    if plugin_error return;
    level_id := plugin.params[0].id;
    l := NewArray(256, float,, temp);
    r := NewArray(256, float,, temp);
    silence := NewArray(256, float,, temp);
    // Queued out of order: the host sorts each queue and the event list, and the adapter merges them.
    send_note(plugin, 32, 0.5, time = 150);
    set_param(plugin, level_id, 0.625, time = 10);      // 0.25
    send_note(plugin, 64, 0.8, time = 40);
    send_note(plugin, 64, 0, time = 90, on = false, note_id = 7);
    send_note(plugin, 32, 0, time = 200, on = false);
    expect(process(plugin, .[silence, silence], .[l, r]));
    expect(l[9] == 0.5 && l[10] == 0.25 && l[255] == 0.25, tprint("level: % % %", l[9], l[10], l[255]));
    expect(r[39] == 0 && r[40] == 0.5 && r[89] == 0.5 && r[90] == 0, tprint("note: % % % %", r[39], r[40], r[89], r[90]));
    expect(r[149] == 0 && r[150] == 0.25 && r[199] == 0.25 && r[200] == 0, tprint("second note: % % % %", r[149], r[150], r[199], r[200]));
    // The probe answers each note off with a NOTE_END, which VST3 has no event for, so nothing comes back.
    expect_equal(plugin.received.count, 0);
}

vst3_allocating_on_the_audio_thread_stops_the_plugin :: () {
    root := tprint("%..", #filepath);
    probe := vst3_probe_path();
    #if OS == .WINDOWS exe := tprint("%/tests/probe/allocates_vst3.exe", root);
    else exe := tprint("%/tests/probe/allocates_vst3", root);
    by_build, program, problem := find_built("tests/probe/allocates_vst3");
    if by_build {
        expect(problem == "" && program != "", problem);
        if problem || !program return;
        exe = program;
    } else {
        result, out, err := run_command("jaic", "tests/probe/allocates_vst3.jai", "-import_dir", "..", "-import_dir", "../../bindings", "-exe", exe, working_directory = root, capture_and_return_output = true,, temp);
        expect(result.exit_code == 0, tprint("building allocates_vst3.jai failed:\n%\n%", out, err));
        if result.exit_code != 0 return;
    }
    ran, ran_out, ran_err := run_command(exe, probe, "no", capture_and_return_output = true,, temp);
    expect(ran.type == .EXITED && ran.exit_code == 0, tprint("without allocating: % %\n%%", ran.type, ran.exit_code, ran_out, ran_err));
    stopped, stopped_out, stopped_err := run_command(exe, probe, "yes", capture_and_return_output = true,, temp);
    expect(!(stopped.type == .EXITED && stopped.exit_code == 0), "the process carried on after allocating");
    expect(contains(stopped_err, "Probe allocated") && contains(stopped_err, "on the audio thread"), tprint("stderr was: %", stopped_err));
    expect(!contains(stopped_out, "process returned"), tprint("stdout was: %", stopped_out));
}
