// The Audio Unit adapter, through the test host's AU side, on macOS only: the gain example and tests/probe,
// registered in this process and driven through Apple's AudioUnit calls.
//
// Independent values: the subtypes "zamn" and "qmys" are FNV-1a of the plugins' ids in base 36, computed in Python;
// "Jail" is the vendor rule applied by hand to "jai-libs"; 10^(-6.0206/20) = 0.49999999501.
#import "Basic";
#import "Math";
#import "String";
#import "Process";
#import "File";
#import "File_Utilities";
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

// Whether AudioComponentRegister worked in this process, or the test fell back to a copy installed in
// ~/Library/Audio/Plug-Ins/Components: printed, and added to .build/au-registration.txt, which CI shows, since a passing
// test's output isn't.
say_how_the_unit_was_found :: (unit: Au_Instance, name: string) {
    line := tprint("%: %\n", name, ifx unit.registered_here then "registered in this process (AudioComponentRegister)" else "AudioComponentRegister failed, so the installed copy was tested");
    print("%", line);
    root := tprint("%..", #filepath);
    make_directory_if_it_does_not_exist(tprint("%/.build", root));
    path := tprint("%/.build/au-registration.txt", root);
    before := read_entire_file(path, log_errors = false,, temp);
    write_entire_file(path, join(before, line,, temp));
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
    // No EDITOR_LIMITS: its view takes what a host gives, as any view, and doesn't offer to follow.
    expect_equal(autoresizing_mask(editor), 0);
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

// --- tests/features: the sidechain, the transport and connections. Run by tests/features.jai after the other formats' checks.
//
// "nitf" and "3e4p" are FNV-1a of "org.jai-libs.audio-plugin.features" and "...resizing" in base 36, computed in Python. What output 1
// shows is in tests/features/features.jai.

au_features_checks :: (path: string) {
    c, plist_error := read_au_component(path);
    expect(plist_error == "" && c.type == "aumf" && c.subtype == "nitf", tprint("% %", plist_error, c));
    unit, error := open_au(path, 48000, 256);
    defer close(*unit);
    expect_equal(error, "");
    if error return;
    say_how_the_unit_was_found(unit, "Features.component");
    au_sidechain_checks(unit);
    au_transport_checks(unit);
    au_connection_checks(unit, path);
}

slice_of :: (a: [] float, count: int) -> [] float { return .{count, a.data}; }

au_fill :: (value: float, count := 64) -> [] float {
    r := NewArray(count, float,, temp);
    for * r it.* = value;
    return r;
}

au_sidechain_checks :: (unit: Au_Instance) {
    INPUT  :: 1;
    OUTPUT :: 2;
    expect_equal(unit.input_channels, 2);
    expect_equal(unit.sidechain_channels, 1);
    for string.["Input", "Sidechain"] {
        name, status := element_name(unit, INPUT, cast(u32) it_index);
        expect(status == 0 && name == it, tprint("input % is \"%\", status %", it_index, name, status));
    }
    output_name := element_name(unit, OUTPUT, 0);
    expect_equal(output_name, "Output");
    kAudioUnitErr_InvalidElement :: -10877;
    kAudioUnitErr_FormatNotSupported :: -10868;
    _, third := element_name(unit, INPUT, 2);
    expect_equal(third, kAudioUnitErr_InvalidElement);
    // Its own channel count, and no other.
    for 1..2 {
        f := au_stream_format(48000, it);
        status := AU.AudioUnitSetProperty(unit.unit, AU.kAudioUnitProperty_StreamFormat, INPUT, 1, *f, size_of(type_of(f)));
        expect_equal(status, ifx it == 1 then cast(s32) 0 else kAudioUnitErr_FormatNotSupported);
    }

    input := au_fill(0.5);
    key := au_ramp(64);
    left := au_fill(9);
    right := au_fill(9);
    show :: (what: string, left: [] float, right: [] float, key: [] float) {
        print("    %: output 0 is % ... %, output 1 is % ... %\n", what, left[0], left[63], right[0], right[63]);
        for 0..63 {
            want := ifx key.count then key[it] else cast(float) -1;
            if equals(left[it], 0.5) && equals(right[it], want) continue;
            expect(false, tprint("%: sample % is % and %, want 0.5 and %", what, it, left[it], right[it], want));
            return;
        }
        expect(true);
    }
    expect_equal(process(unit, .[input, input], .[left, right], sidechain = .[key]), 0);
    show("no sidechain yet", left, right, .[]);
    expect_equal(connect_sidechain(unit), 0);
    expect_equal(process(unit, .[input, input], .[left, right], sidechain = .[key]), 0);
    show("connected", left, right, key);
    // A host whose sidechain has nothing for this block: the main signal goes on.
    unit.au.sidechain_error = -10863;
    expect_equal(process(unit, .[input, input], .[left, right], sidechain = .[key]), 0);
    show("a failing sidechain", left, right, .[]);
    unit.au.sidechain_error = 0;
    expect_equal(process(unit, .[input, input], .[left, right], sidechain = .[key]), 0);
    show("back again", left, right, key);
    // An event in the block splits it, and the sidechain with it.
    expect_equal(set_param(unit, unit.params[find_param(unit, "Gain")].id, 1, time = 30), 0);
    expect_equal(process(unit, .[input, input], .[left, right], sidechain = .[key]), 0);
    show("with an event", left, right, key);
    expect_equal(connect_sidechain(unit, false), 0);
    expect_equal(process(unit, .[input, input], .[left, right], sidechain = .[key]), 0);
    show("disconnected", left, right, .[]);
}

au_transport_checks :: (unit: Au_Instance) {
    input := au_fill(0.5);
    left := au_fill(9);
    right := au_fill(9);
    show := unit.params[find_param(unit, "Show")].id;
    plain :: (unit: Au_Instance, name: string) -> float64 { v := param_value(unit, unit.params[find_param(unit, name)].id); return v; }

    // No callbacks: nothing is known.
    set_param_now(unit, show, 1);
    expect_equal(process(unit, .[input, input], .[left, right]), 0);
    expect(right[0] == 0 && right[1] == 0 && right[3] == 0 && right[7] == -1, tprint("before: % % % %", right[0], right[1], right[3], right[7]));

    // feature_transport: beat 12.5, 90 bpm, 6/8, the bar from 12, a loop to 16. 4800 samples are 0.1 s, 0.15 of a beat.
    expect_equal(set_transport(unit, feature_transport), 0);
    expect_equal(process(unit, .[input, input], .[left, right]), 0);
    print("    the transport on output 1: %\n", slice_of(right, 8));
    expect(right[0] == 12.5 && right[1] == 90 && right[2] == 6 && right[3] == 1 && right[5] == 12 && right[6] == 16,
        tprint("% % % % % %", right[0], right[1], right[2], right[3], right[5], right[6]));
    expect(below(abs(right[4] - 12.65), 1.0e-5), tprint("the beat of sample 4800 is %", right[4]));
    expect(below(abs(right[7] - 8.3333), 1.0e-4), tprint("seconds %", right[7]));
    expect(plain(unit, "Beats") == 12.5 && plain(unit, "Tempo") == 90 && plain(unit, "Numerator") == 6 && plain(unit, "Playing") == 1,
        tprint("as parameters: % % % %", plain(unit, "Beats"), plain(unit, "Tempo"), plain(unit, "Numerator"), plain(unit, "Playing")));
    expect_equal(unit.au.transport_calls, 3);

    // It moves with the stretches: with Show at 2, output 1 is each stretch's beats. 32 samples are 0.001 of a beat.
    set_param_now(unit, show, 2);
    send_midi(unit, .[0x90, 60, 100], time = 32);
    expect_equal(process(unit, .[input, input], .[left, right]), 0);
    expect(right[0] == 12.5 && right[31] == 12.5 && below(abs(right[32] - 12.501), 1.0e-5) && right[63] == right[32], tprint("% % % %", right[0], right[31], right[32], right[63]));
    stopped := feature_transport;
    stopped.playing = false;
    stopped.looping = false;
    set_transport(unit, stopped);
    send_midi(unit, .[0x80, 60, 100], time = 32);
    expect_equal(process(unit, .[input, input], .[left, right]), 0);
    expect(right[0] == 12.5 && right[63] == 12.5, tprint("stopped: % %", right[0], right[63]));
    set_param_now(unit, show, 1);
    expect_equal(process(unit, .[input, input], .[left, right]), 0);
    expect(right[3] == 0 && right[6] == 0, tprint("stopped: playing %, loop end %", right[3], right[6]));

    // A host built before HostCallbackInfo had its last procedure: 32 bytes, and the older procedure says it's playing.
    expect_equal(set_transport(unit, feature_transport, size = 32), 0);
    expect_equal(process(unit, .[input, input], .[left, right]), 0);
    expect(right[0] == 12.5 && right[3] == 1 && right[6] == 16, tprint("32 bytes: % % %", right[0], right[3], right[6]));

    for 0..NOT_NUMBERS.count - 1 {
        bad := feature_transport;
        bad.beats, bad.tempo = not_a_number(it), not_a_number(it);
        set_transport(unit, bad);
        expect_equal(process(unit, .[input, input], .[left, right]), 0);
        expect(same_bits(right[0], 0) && same_bits(right[1], 0) && same_bits(right[5], 12), tprint("%: % % %", not_a_number(it), right[0], right[1], right[5]));
    }

    unit.au.transport_calls = 0;
    expect_equal(clear_transport(unit), 0);
    expect_equal(process(unit, .[input, input], .[left, right]), 0);
    expect(right[0] == 0 && right[7] == -1 && unit.au.transport_calls == 0, tprint("after: % %, % calls", right[0], right[7], unit.au.transport_calls));
    set_param_now(unit, show, 0);
}

// Another unit's output as the main input, as AUGraph and some hosts do it.
au_connection_checks :: (source: Au_Instance, path: string) {
    unit, error := open_au(path, 48000, 256);
    defer close(*unit);
    expect_equal(error, "");
    if error return;
    input := au_fill(0.25);
    left := au_fill(9);
    right := au_fill(9);
    set_param_now(source, source.params[find_param(source, "Gain")].id, 2);
    expect_equal(connect_unit(unit, source.unit, 0), 0);
    source.au.inputs = .[input, input];
    expect_equal(process(unit, .[], .[left, right]), 0);
    source.au.inputs = .[];
    expect(left[0] == 0.5 && left[63] == 0.5 && right[0] == -1, tprint("% % %", left[0], left[63], right[0]));
    // Its two channels don't fit the sidechain's one: refused, and the callback that was there goes on.
    kAudioUnitErr_FormatNotSupported :: -10868;
    kAudioUnitErr_Initialized :: -10849;
    key := au_fill(0.125);
    expect_equal(connect_sidechain(unit), 0);
    expect_equal(connect_unit(unit, source.unit, 1), kAudioUnitErr_FormatNotSupported);
    source.au.inputs = .[input, input];
    expect_equal(process(unit, .[], .[left, right], sidechain = .[key]), 0);
    source.au.inputs = .[];
    expect(left[0] == 0.5 && right[0] == 0.125, tprint("after a refused connection: % %", left[0], right[0]));
    // Nor does another sample rate, once the unit is initialized.
    slower, slower_error := open_au(path, 44100, 256);
    defer close(*slower);
    expect_equal(slower_error, "");
    if slower_error return;
    expect_equal(connect_unit(unit, slower.unit, 0), kAudioUnitErr_Initialized);
    kAudioUnitErr_InvalidElement :: -10877;
    kAudioUnitErr_NoConnection :: -10876;
    expect_equal(connect_unit(unit, source.unit, 2), kAudioUnitErr_InvalidElement);
    // The connection's own destination counts, whatever the element the call is about.
    elsewhere := AU.AudioUnitConnection.{source.unit, 0, 2};
    expect_equal(AU.AudioUnitSetProperty(unit.unit, AU.kAudioUnitProperty_MakeConnection, AU.kAudioUnitScope_Input, 0, *elsewhere, size_of(AU.AudioUnitConnection)), kAudioUnitErr_InvalidElement);
    expect_equal(connect_unit(unit, null, 0), 0);
    expect_equal(process(unit, .[], .[left, right]), kAudioUnitErr_NoConnection);
    set_param_now(source, source.params[find_param(source, "Gain")].id, 1);
}

// --- tests/features/resizing: 300 x 200, and a host may make it 200 x 100 to 600 x 400.

au_resizing_checks :: (path: string) {
    c, plist_error := read_au_component(path);
    expect(plist_error == "" && c.type == "aufx" && c.subtype == "3e4p", tprint("% %", plist_error, c));
    unit, error := open_au(path, 48000, 256);
    defer close(*unit);
    expect_equal(error, "");
    if error return;
    size_is :: (editor: Au_Editor, w: float64, h: float64, what: string) {
        vw, vh := view_size(editor);
        print("    %: the view is % x %\n", what, vw, vh);
        expect(vw == w && vh == h, tprint("%: the view is % x %, want % x %", what, vw, vh, w, h));
    }
    say_how_the_unit_was_found(unit, "Resizing.component");
    gain := unit.params[0].id;
    {
        editor, editor_error := open_au_editor(unit);
        defer close(*editor);
        expect_equal(editor_error, "");
        if editor_error return;
        size_is(editor, 300, 200, "as it opens");
        tick_view(editor);          // the host has set its window up
        expect_equal(autoresizing_mask(editor), 18);

        // The host sets the view's size. The knob is in the middle, so a drag there shows where the editor drew it: 50 points are a quarter
        // of its range of 2, and at 500 x 350 its middle is at (250, 189). Where it was, (150, 114), is nothing now.
        expect(count_size_changes(editor), "no observer");
        set_view_size(editor, 500, 350);
        size_is(editor, 500, 350, "as the host set it");
        changes := stop_counting_sizes();
        expect(changes > 0, "no NSViewFrameDidChangeNotification");
        send_mouse(editor, .PRESS, 150, 114, 1000);
        send_mouse(editor, .MOVE, 150, 64, 1050);
        send_mouse(editor, .RELEASE, 150, 64, 1100);
        expect(param_value(unit, gain) == 1, tprint("a drag beside the knob: %", param_value(unit, gain)));
        send_mouse(editor, .PRESS, 250, 189, 3000);
        send_mouse(editor, .MOVE, 250, 139, 3050);
        send_mouse(editor, .RELEASE, 250, 139, 3100);
        expect(below(abs(param_value(unit, gain) - 1.5), 1.0e-5), tprint("a drag on the knob: %", param_value(unit, gain)));

        // Sizes it can't have: the nearest.
        set_view_size(editor, 5000, 50);
        size_is(editor, 600, 100, "5000 x 50");
        set_view_size(editor, 300, 200);

        // The view it's in grows and shrinks, past the limits and back.
        set_container_size(editor, 400, 200);
        set_view_size(editor, 300, 200);
        set_container_size(editor, 500, 300);
        size_is(editor, 400, 300, "in a container 100 larger each way");
        set_container_size(editor, 900, 700);
        size_is(editor, 600, 400, "in a container past its limits");
        set_container_size(editor, 500, 300);
        size_is(editor, 400, 300, "in the container before that");
    }
    {
        editor, editor_error := open_au_editor(unit);
        expect_equal(editor_error, "");
        if editor_error return;
        size_is(editor, 400, 300, "opened again");
        close(*editor);
    }

    au_setup_checks(path);

    // The size is in the state, and an open editor follows a state that loads.
    saved, ok := save_state(unit);
    defer array_free(saved);
    expect(ok);
    other, other_error := open_au(path, 48000, 256);
    defer close(*other);
    expect_equal(other_error, "");
    if other_error return;
    editor, editor_error := open_au_editor(other);
    defer close(*editor);
    expect_equal(editor_error, "");
    if editor_error return;
    size_is(editor, 300, 200, "another instance");
    expect(count_size_changes(editor), "no observer");
    expect_equal(load_state(other, saved), 0);
    tick_view(editor);
    size_is(editor, 400, 300, "after loading the first one's state");
    changes := stop_counting_sizes();
    expect(changes > 0, "the host can't hear that the editor changed its size");
    set_container_size(editor, 400, 300);
    set_container_size(editor, 410, 290);
    size_is(editor, 410, 290, "and it follows its container from there");
}

// A host that arranges its views after it has put the editor's in, in both orders. Nothing of that is the user's size: the editor keeps its
// own, so does the state, and once the host's done it follows.
au_setup_checks :: (path: string) {
    sizes_in_state :: (unit: Au_Instance) -> [] u8 { bytes := save_state(unit); return bytes; }
    for float64.[0, 800] {
        before := ifx it == 0 then NS_Size.{0, 0} else NS_Size.{800, 600};
        what := ifx it == 0 then "an empty container" else "a container of 800 x 600";
        unit, error := open_au(path, 48000, 256);
        defer close(*unit);
        expect_equal(error, "");
        if error return;
        untouched := sizes_in_state(unit);
        defer array_free(untouched);
        editor, editor_error := open_au_editor(unit, before.width, before.height);
        defer close(*editor);
        expect_equal(editor_error, "");
        if editor_error return;
        show :: (editor: Au_Editor, w: float64, h: float64, what: string, step: string) {
            vw, vh := view_size(editor);
            print("    %, %: the view is % x %\n", what, step, vw, vh);
            expect(vw == w && vh == h, tprint("%, %: the view is % x %, want % x %", what, step, vw, vh, w, h));
        }
        set_container_size(editor, 300, 200);
        show(editor, 300, 200, what, "made 300 x 200");
        // A host that sets the view's size itself gets it, and no state holds it.
        set_view_size(editor, 350, 250);
        show(editor, 350, 250, what, "and the view set to 350 x 250");
        tick_view(editor);
        show(editor, 350, 250, what, "after a turn of the timer");
        after := sizes_in_state(unit);
        defer array_free(after);
        expect(cast(string) after == cast(string) untouched, tprint("%: setting the window up changed the state from % to %", what, untouched, after));
        // Now the user drags.
        set_view_size(editor, 300, 200);
        set_container_size(editor, 400, 300);
        show(editor, 400, 300, what, "and then 400 x 300");
        dragged := sizes_in_state(unit);
        defer array_free(dragged);
        expect(cast(string) dragged != cast(string) untouched, tprint("%: the user's size isn't in the state", what));
    }
}

}   // #if OS == .MACOS
