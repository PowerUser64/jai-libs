// The Audio Unit adapter, through the test host's AU side, on macOS only: the gain example and tests/probe,
// registered in this process and driven through Apple's AudioUnit calls.
//
// Independent values: the subtypes "zamn" and "qmys" are FNV-1a of the plugins' ids in base 36, computed in Python;
// "Jail" is the vendor rule applied by hand to "jai-libs"; 10^(-6.0206/20) = 0.49999999501.
#import "Basic";
#import "Math";
#import "String";
#import "Process";
#import "Extensions/Testing";
#import "audio-plugin/host";

#if OS == .MACOS {

// Run by tests/clap.jai's tests of the two plugins, after their CLAP and VST3 checks.
au_gain_checks :: () {
    au_gain_is_described_in_info_plist();
    au_gain_parameter_is_described();
    au_minus_six_db_halves_the_signal();
    au_an_automation_point_lands_on_its_sample();
    au_a_ramp_moves_between_its_ends();
    au_state_round_trips_through_class_info();
    au_foreign_and_bad_states_are_refused();
    au_properties_refuse_what_they_should();
    au_denormals_flush_and_presets_keep_their_name();
    au_editor_opens_and_drags();
}

au_probe_checks :: () {
    au_probe_is_described_in_info_plist();
    au_probe_parameters_and_midi();
}

au_GAIN_PARAM :: 0x046C1BF5;     // FNV-1a of "gain_db"

// The bundles beside the .clap files tests/clap.jai builds: one build makes every format.
au_gain_path :: () -> string { return au_beside(gain_path()); }
au_probe_path :: () -> string { return au_beside(probe_path()); }
au_beside :: (clap: string) -> string { return tprint("%.component", slice(clap, 0, clap.count - 5)); }

au_open_gain :: (max_frames := 512) -> Au_Instance {
    unit, error := open_au(au_gain_path(), 48000, max_frames);
    assert(error == "", "%", error);
    return unit;
}

au_ramp :: (frames: int, scale: float = 1) -> [] float {
    r := NewArray(frames, float,, temp);
    for * r it.* = scale * (it_index + 1) / cast(float) frames;
    return r;
}

au_gain_is_described_in_info_plist :: () {
    c, error := read_au_component(au_gain_path());
    expect_equal(error, "");
    expect_equal(c.type, "aufx");
    expect_equal(c.subtype, "zamn");
    expect_equal(c.manufacturer, "Jail");
    expect_equal(c.name, "jai-libs: Jai Gain");
    expect_equal(c.version, 0x10000);          // 1.0.0
    expect_equal(c.factory, "AudioPluginAUFactory");
}

au_probe_is_described_in_info_plist :: () {
    p, error2 := read_au_component(au_probe_path());
    expect_equal(error2, "");
    expect(p.type == "aumu" && p.subtype == "qmys" && p.manufacturer == "Jail" && p.version == 0x100, tprint("%", p));
}

au_gain_parameter_is_described :: () {
    unit := au_open_gain();
    defer close(*unit);
    print("Gain.component: % in this process\n", ifx unit.registered_here then "registered" else "not registered, so using the installed copy,");
    expect_equal(unit.input_channels, 2);
    expect_equal(unit.output_channels, 2);
    expect_equal(unit.params.count, 1);
    if unit.params.count != 1 return;
    p := unit.params[0];
    expect_equal(p.id, au_GAIN_PARAM);
    expect_equal(p.name, "Gain");
    expect(p.min == -60 && p.max == 24 && p.default_value == 0, tprint("%", p));
    // kAudioUnitParameterFlag_IsReadable | IsWritable | HasCFNameString | CanRamp
    expect_equal(p.flags, 0x4000_0000 | 0x8000_0000 | 0x0800_0000 | 0x0200_0000);   // not NonRealTime: it can be automated
    text, ok := value_to_text(unit, au_GAIN_PARAM, -6.0206);
    expect(ok);
    expect_equal(text, "-6.02 dB");
}

au_minus_six_db_halves_the_signal :: () {
    unit := au_open_gain();
    defer close(*unit);
    left := au_ramp(256);
    right := au_ramp(256, -0.5);
    out_left := NewArray(256, float,, temp);
    out_right := NewArray(256, float,, temp);
    expect_equal(process(unit, .[left, right], .[out_left, out_right]), 0);
    for 0..255 if !(out_left[it] == left[it]) || !(out_right[it] == right[it]) { expect(false, tprint("0 dB changed sample %", it)); break; }

    expect_equal(set_param_now(unit, au_GAIN_PARAM, -6.0206), 0);
    value := param_value(unit, au_GAIN_PARAM);
    expect(below(abs(value - -6.0206), 1.0e-5), tprint("reads back %", value));
    expect_equal(process(unit, .[left, right], .[out_left, out_right]), 0);
    worst := 0.0;
    for 0..255 {
        worst = worse(worst, abs(out_left[it] - 0.5 * left[it]));
        worst = worse(worst, abs(out_right[it] - 0.5 * right[it]));
    }
    expect(below(worst, 1.0e-6), tprint("off by % from half", worst));
}

au_an_automation_point_lands_on_its_sample :: () {
    unit := au_open_gain();
    defer close(*unit);
    input := au_ramp(512);
    output := NewArray(512, float,, temp);
    expect_equal(set_param(unit, au_GAIN_PARAM, -6.0206, time = 100), 0);
    expect_equal(set_param(unit, au_GAIN_PARAM, 0, time = 300), 0);
    expect_equal(process(unit, .[input, input], .[output, output]), 0);
    for 0..511 {
        want := ifx it >= 100 && it < 300 then input[it] * 0.5 else input[it];
        if !below(abs(output[it] - want), 1.0e-6) { expect(false, tprint("sample % is %, want %", it, output[it], want)); break; }
    }
    // Events are for one render: the next one has none, and keeps the last value.
    expect_equal(process(unit, .[input, input], .[output, output]), 0);
    expect_equal(output[0], input[0]);
}

au_a_ramp_moves_between_its_ends :: () {
    unit := au_open_gain();
    defer close(*unit);
    ones := NewArray(256, float,, temp);
    for * ones it.* = 1;
    output := NewArray(256, float,, temp);
    // From -60 dB to 0 dB over samples 64 to 192, in steps of 16 samples.
    set_param_now(unit, au_GAIN_PARAM, -60);
    expect_equal(ramp_param(unit, au_GAIN_PARAM, -60, 0, 64, 128), 0);
    expect_equal(process(unit, .[ones, ones], .[output, output]), 0);
    expect(below(abs(output[0] - 0.001), 1.0e-6), tprint("before: %", output[0]));
    // At sample 128, half way: -30 dB, 0.0316228.
    expect(below(abs(output[128] - 0.0316228), 1.0e-5), tprint("middle: %", output[128]));
    expect(below(abs(output[255] - 1), 1.0e-6), tprint("after: %", output[255]));
    rising := true;
    for 1..255 if output[it] < output[it - 1] rising = false;
    expect(rising, "the ramp went down somewhere");
    // From infinity and from a NaN, the end is still reached.
    inf := 1.0e308;
    inf *= 10;
    for start: float64.[inf, inf - inf] {
        set_param_now(unit, au_GAIN_PARAM, 0);
        expect_equal(ramp_param(unit, au_GAIN_PARAM, start, -60, 64, 128), 0);
        expect_equal(process(unit, .[ones, ones], .[output, output]), 0);
        expect(abs(output[255] - 0.001) < 1.0e-6, tprint("after a ramp from %: %", start, output[255]));
    }
}

au_state_round_trips_through_class_info :: () {
    a := au_open_gain();
    defer close(*a);
    set_param_now(a, au_GAIN_PARAM, -12);
    saved, ok := save_state(a);
    defer array_free(saved);
    expect(ok);
    // The same bytes as CLAP's state: "JAPS", format 1, version 1, one value, id 0x046C1BF5, then -12.0.
    EXPECTED :: u8.[
        0x4A, 0x41, 0x50, 0x53,  0x01, 0, 0, 0,  0x01, 0, 0, 0,  0x01, 0, 0, 0,
        0xF5, 0x1B, 0x6C, 0x04,  0, 0, 0, 0, 0, 0, 0x28, 0xC0,
    ];
    expect(cast(string) saved == cast(string) EXPECTED, tprint("saved %", saved));

    b := au_open_gain();
    defer close(*b);
    expect_equal(load_state(b, saved), 0);
    expect_equal(param_value(b, au_GAIN_PARAM), -12.0);
    input := au_ramp(64);
    output := NewArray(64, float,, temp);
    process(b, .[input, input], .[output, output]);
    expect(below(abs(output[63] - input[63] * pow(10.0, -12.0 / 20.0)), 1.0e-6), tprint("% after loading", output[63]));
}

au_foreign_and_bad_states_are_refused :: () {
    unit := au_open_gain();
    defer close(*unit);
    set_param_now(unit, au_GAIN_PARAM, 3);
    good := save_state(unit);
    defer array_free(good);
    kAudioUnitErr_InvalidPropertyValue :: -10851;
    expect_equal(load_state(unit, good, type_override = "aumu"), kAudioUnitErr_InvalidPropertyValue);
    expect_equal(load_state(unit, cast([] u8) "not a state"), kAudioUnitErr_InvalidPropertyValue);
    expect_equal(param_value(unit, au_GAIN_PARAM), 3.0);
}

au_probe_parameters_and_midi :: () {
    unit, error := open_au(au_probe_path());
    defer close(*unit);
    expect_equal(error, "");
    if error return;
    expect_equal(unit.input_channels, 0);
    expect_equal(unit.output_channels, 2);
    expect_equal(unit.params.count, 5);
    mode := find_param(unit, "Mode");
    steps := find_param(unit, "Steps");
    spare := find_param(unit, "Spare");
    expect(mode >= 0 && steps >= 0 && spare >= 0);
    if mode < 0 || steps < 0 || spare < 0 return;
    names := value_strings(unit, unit.params[mode].id);
    expect(names.count == 3 && names[2] == "Hard Clip", tprint("%", names));
    // Indexed with value strings, and steps a custom unit named "steps"; Spare is hidden (ExpertMode).
    expect((unit.params[mode].flags & 0x20_0000) != 0);
    expect_equal(unit.params[steps].unit, "steps");
    expect((unit.params[spare].flags & 0x400_0000) != 0);
    expect((unit.params[spare].flags & 0x100_0000) != 0, "Spare is no_automation, so it should be NonRealTime");

    level := unit.params[find_param(unit, "Level")].id;
    l := NewArray(256, float,, temp);
    r := NewArray(256, float,, temp);
    set_param(unit, level, 0.25, time = 10);
    send_midi(unit, .[0x90, 64, 100], time = 40);
    send_midi(unit, .[0x80, 64, 0], time = 90);
    send_midi(unit, .[0x90, 32, 100], time = 150);
    send_midi(unit, .[0x90, 32, 0], time = 200);    // note on at velocity 0 is a note off
    expect_equal(process(unit, .[], .[l, r]), 0);
    expect(l[9] == 0.5 && l[10] == 0.25 && l[255] == 0.25, tprint("level: % % %", l[9], l[10], l[255]));
    expect(r[39] == 0 && r[40] == 0.5 && r[89] == 0.5 && r[90] == 0, tprint("note: % % % %", r[39], r[40], r[89], r[90]));
    expect(r[149] == 0 && r[150] == 0.25 && r[199] == 0.25 && r[200] == 0, tprint("second note: % % % %", r[149], r[150], r[199], r[200]));
}

au_properties_refuse_what_they_should :: () {
    unit := au_open_gain(max_frames = 128);
    defer close(*unit);
    big := NewArray(256, float,, temp);
    kAudioUnitErr_TooManyFramesToProcess :: -10874;
    expect_equal(process(unit, .[big, big], .[big, big]), kAudioUnitErr_TooManyFramesToProcess);
    // A sample rate that isn't a number, in the stream format or as the property.
    for 0..NOT_NUMBERS.count - 1 {
        rate := not_a_number(it);
        refused, refusal := open_au(au_gain_path(), rate);
        close(*refused);
        expect(contains(refusal, "setting the stream format failed"), tprint("a sample rate of %: \"%\"", rate, refusal));
    }
    kAudioUnitErr_InvalidParameter :: -10878;
    expect_equal(set_param_now(unit, 12345, 1), kAudioUnitErr_InvalidParameter);
}

au_denormals_flush_and_presets_keep_their_name :: () {
    unit := au_open_gain();
    defer close(*unit);
    bits: u32 = 0x0000_1000;
    tiny := (cast(*float) *bits).*;
    input := NewArray(64, float,, temp);
    for * input it.* = tiny;
    output := NewArray(64, float,, temp);
    expect_equal(process(unit, .[input, input], .[output, output]), 0);
    zeros := 0;
    for output if it == 0 zeros += 1;
    expect_equal(zeros, 64, "denormals came out of the Audio Unit");
}

au_editor_opens_and_drags :: () {
    unit := au_open_gain();
    defer close(*unit);
    editor, error := open_au_editor(unit);
    defer close(*editor);
    expect_equal(error, "");
    if error return;
    expect(editor.class_from_bundle, "NSBundle's classNamed: didn't find the view factory class, as a host would look for it");
    expect_equal(send_frame_height(editor.view), 152.0);
    // Gain's knob at (60, 84) in points; 50 points up from 0 dB is 21 dB, as through CLAP.
    send_mouse(editor, .PRESS, 60, 84, 1000);
    send_mouse(editor, .MOVE, 60, 64, 1050);
    send_mouse(editor, .MOVE, 62, 34, 1100);
    send_mouse(editor, .RELEASE, 62, 34, 1150);
    value := param_value(unit, au_GAIN_PARAM);
    expect(below(abs(value - 21), 1.0e-4), tprint("after the drag the unit says Gain is %, want 21", value));
}

}   // #if OS == .MACOS
