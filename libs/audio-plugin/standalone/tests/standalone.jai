// Standalone programs, end to end: tests/gain and tests/keys are built with build_plugin as a user would, then run
// as programs on miniaudio's null device (no sound card), with a known signal in from a file and the output written
// out and read back here.
//
// Values worked out independently: 10^(-6.0206/20) = 0.49999999501 (Python); FNV-1a of "gain_db" = 0x046C1BF5
// (Python, as in tests/clap.jai); the state bytes from the layout in state.jai; MIDI ticks to frames at 48 kHz:
// 480 ticks a quarter at 120 bpm (500000 us) is 0.5 s, 24000 frames; at 60 bpm, 48000.
#import "Basic";
#import "File";
#import "Math";
#import "File_Utilities";
#import "String";
#import "Process";
#import "Extensions/Testing";
#import "audio-plugin";
#import "audio-plugin/standalone";
#load "../../tests/helper/near.jai";

#if OS == .WINDOWS EXE :: ".exe"; else EXE :: "";

ROOT :: #run tprint("%../..", #filepath);     // libs/audio-plugin

built: [..] string;

// One test, running the checks below in order: the programs are built once, and two builds of one at a time would
// clash.
standalone_programs :: (t: *Test) {
    run(t, "gain_processes_a_file_end_to_end", gain_processes_a_file_end_to_end);
    run(t, "bad_input_is_refused", bad_input_is_refused);
    run(t, "notes_from_a_midi_file_land_on_their_samples", notes_from_a_midi_file_land_on_their_samples);
    run(t, "midi_inputs_from_the_command_line", midi_inputs_from_the_command_line);
    run(t, "editor_opens_in_a_window", editor_opens_in_a_window);
    run(t, "the_window_follows_the_users_scale", the_window_follows_the_users_scale);
} @test

// Builds a test plugin once per run, with the jaic on PATH, and gives its program's path.
build :: (name: string, program: string) -> string {
    path := tprint("%/standalone/tests/%/%%", ROOT, name, program, EXE);
    for built if it == path return path;
    result, out, err := run_command("jaic", tprint("standalone/tests/%/build.jai", name), "-import_dir", "..", working_directory = ROOT, capture_and_return_output = true,, temp);
    assert(result.type == .EXITED && result.exit_code == 0, "building % failed:\n%\n%", name, out, err);
    array_add(*built, copy_string(path,, temp),, temp);
    return path;
}

Ran :: struct { code: s32; out: string; }

// The longest run asked for is 3.3 s, so one that goes on for 60 is stopped, and fails.
run_program :: (args: ..string) -> Ran {
    result, out, err := run_command(..args, capture_and_return_output = true, timeout_ms = 60_000,, temp);
    code: s32 = ifx result.type == .EXITED then result.exit_code else -1;
    if result.type != .EXITED return .{code, tprint("% didn't run to an exit: %\n%3%4", args[0], result, out, err)};
    return .{code, tprint("%1%2", out, err)};
}

// A 16-bit stereo WAV: left a ramp, right its negative times 3/4, so a swapped or shifted channel shows.
write_input :: (path: string, frames: int) -> [] float {
    samples := NewArray(frames * 2, float,, temp);
    b: String_Builder;
    b.allocator = temp;
    put32 :: (b: *String_Builder, v: int) { for 0..3 append(b, cast(u8) ((v >> (8 * it)) & 0xff)); }
    put16 :: (b: *String_Builder, v: int) { for 0..1 append(b, cast(u8) ((v >> (8 * it)) & 0xff)); }
    append(*b, "RIFF"); put32(*b, 36 + frames * 4); append(*b, "WAVE");
    append(*b, "fmt "); put32(*b, 16); put16(*b, 1); put16(*b, 2); put32(*b, 48000); put32(*b, 48000 * 4); put16(*b, 4); put16(*b, 16);
    append(*b, "data"); put32(*b, frames * 4);
    for f: 0..frames - 1 {
        left := cast(s16) ((f % 1000) * 32 - 16000);
        right := cast(s16) (-(cast(int) left) * 3 / 4);
        put16(*b, cast(int) cast,no_check(u16) left);
        put16(*b, cast(int) cast,no_check(u16) right);
        samples[f * 2] = left / 32768.0;
        samples[f * 2 + 1] = right / 32768.0;
    }
    assert(write_entire_file(path, builder_to_string(*b,, temp)));
    return samples;
}

// The samples of a 32-bit float WAV that the program wrote, after checking its header.
read_output :: (t: *Test, path: string, channels: int) -> [] float {
    bytes, ok := read_entire_file(path,, temp);
    if !expect(ok, tprint("no %", path)) return .[];
    if !expect(bytes.count >= 44 && slice(bytes, 0, 4) == "RIFF" && slice(bytes, 8, 4) == "WAVE") return .[];
    u16_at :: (s: string, i: int) -> int { return s[i] | ((cast(int) s[i + 1]) << 8); }
    u32_at :: (s: string, i: int) -> int { return u16_at(s, i) | (u16_at(s, i + 2) << 16); }
    expect_equal(u16_at(bytes, 20), 3);             // IEEE float
    expect_equal(u16_at(bytes, 22), channels);
    expect_equal(u32_at(bytes, 24), 48000);
    expect_equal(u16_at(bytes, 34), 32);
    data := u32_at(bytes, 40);
    expect_equal(data, bytes.count - 44, "the data size in the header");
    result: [] float;
    result.data = cast(*float) (bytes.data + 44);
    result.count = (bytes.count - 44) / 4;
    return result;
}

// A folder for one check's files, emptied first: under tests/.build, which git ignores.
scratch :: (t: *Test, name: string) -> string {
    dir := tprint("%/standalone/tests/.build/%", ROOT, name);
    if file_exists(dir) delete_directory_tree(dir);
    make_directory_if_it_does_not_exist(dir, recursive = true);
    return dir;
}

GAIN_STATE_MINUS_6 :: u8.[
    0x4A, 0x41, 0x50, 0x53,  1, 0, 0, 0,  1, 0, 0, 0,  1, 0, 0, 0,      // "JAPS", format 1, state_version 1, one value
    0xF5, 0x1B, 0x6C, 0x04,                                             // FNV-1a("gain_db")
    0xBE, 0x30, 0x99, 0x2A, 0x18, 0x15, 0x18, 0xC0,                     // -6.0206 as a float64
];

check_halved :: (t: *Test, input: [] float, output: [] float, input_frames: int, run_frames: int) {
    if !expect(output.count >= run_frames * 2, tprint("only % frames written", output.count / 2)) return;
    // From the very first frame: the input file starts with the device, and the output is written from the same calls.
    wrong := 0;
    first_wrong := -1;
    for i: 0..input.count - 1 {
        want := input[i] * 0.49999999501;
        if !below(abs(output[i] - want), 1.0e-6) { wrong += 1; if first_wrong < 0 first_wrong = i; }
    }
    expect_equal(wrong, 0, tprint("first wrong sample %: % for %", first_wrong, ifx first_wrong >= 0 then output[first_wrong] else 0, ifx first_wrong >= 0 then input[first_wrong] * 0.5 else 0));
    // Then silence, once the file has run out.
    loud := 0;
    for i: input.count..output.count - 1 if output[i] != 0 loud += 1;
    expect_equal(loud, 0, "sound after the input file ended");
}

gain_processes_a_file_end_to_end :: (t: *Test) {
    gain := build("gain", "Gain");
    dir := scratch(t, "gain");
    input := write_input(tprint("%/in.wav", dir), 24000);
    state := tprint("%/gain.state", dir);
    ran := run_program(gain, "--backend", "null", "--no-gui", "--seconds", "1", "--input-file", tprint("%/in.wav", dir),
                       "--output-file", tprint("%/out.wav", dir), "--set", "Gain=-6.0206", "--state", state);
    log(t, "%", ran.out);
    require(ran.code == 0, ran.out);
    expect(contains(ran.out, "on Null; 48000 Hz; periods of 256 frames"), ran.out);
    output := read_output(t, tprint("%/out.wav", dir), 2);
    // A second of the null device's clock: at least most of 48000 frames, and not much more than it fills ahead.
    frames := output.count / 2;
    expect(frames > 40000 && frames < 56000, tprint("% frames in a second", frames));
    check_halved(t, input, output, 24000, 30000);

    // The state it saved on exit: the documented bytes.
    bytes, ok := read_entire_file(state,, temp);
    require(ok, "no state written");
    expect_equal(cast([] u8) bytes, cast([] u8) GAIN_STATE_MINUS_6);

    // A second run with that state and no --set: halved again.
    again := run_program(gain, "--backend", "null", "--no-gui", "--seconds", "1", "--input-file", tprint("%/in.wav", dir),
                         "--output-file", tprint("%/out2.wav", dir), "--state", state);
    require(again.code == 0, again.out);
    expect(contains(again.out, "loaded the state"), again.out);
    check_halved(t, input, read_output(t, tprint("%/out2.wav", dir), 2), 24000, 30000);

    // Without either, unity gain: the input exactly.
    plain := run_program(gain, "--backend", "null", "--no-gui", "--seconds", "0.8", "--input-file", tprint("%/in.wav", dir),
                         "--output-file", tprint("%/out3.wav", dir));
    require(plain.code == 0, plain.out);
    unity := read_output(t, tprint("%/out3.wav", dir), 2);
    require(unity.count >= input.count);
    same := 0;
    for input if unity[it_index] == it same += 1;
    expect_equal(same, input.count);
}

bad_input_is_refused :: (t: *Test) {
    gain := build("gain", "Gain");
    dir := scratch(t, "bad");
    bad_state := tprint("%/bad.state", dir);
    write_entire_file(bad_state, "not a state");
    ran := run_program(gain, "--backend", "null", "--no-gui", "--seconds", "0.1", "--state", bad_state);
    expect_equal(ran.code, 1);
    expect(contains(ran.out, "isn't a state of this plugin"), ran.out);
    expect_equal(run_program(gain, "--bogus").code, 2);
    expect_equal(run_program(gain, "--set", "Volume=3").code, 2);
    expect_equal(run_program(gain, "--set", "Gain=loud").code, 2);
    expect_equal(run_program(gain, "--backend", "nonesuch").code, 2);
    for string.["nan", "-nan", "inf", "-inf", "1e999", "0", "-1", "soon"] {
        refused := run_program(gain, "--backend", "null", "--no-gui", "--seconds", it);
        if !expect(refused.code == 2 && contains(refused.out, "--seconds takes a positive number"), tprint("--seconds %: % %", it, refused.code, refused.out)) break;     // one that's taken runs until it's stopped
    }
    missing := run_program(gain, "--backend", "null", "--no-gui", "--input-file", tprint("%/none.wav", dir), "--seconds", "0.1");
    expect_equal(missing.code, 1);
    expect(contains(missing.out, "FILE"), missing.out);
    help := run_program(gain, "--help");
    expect_equal(help.code, 0);
    expect(contains(help.out, "Gain (gain_db): -60.00 dB to 24.00 dB, default 0.00 dB"), help.out);
    list := run_program(gain, "--list", "--backend", "null");
    expect_equal(list.code, 0);
    expect(contains(list.out, "0  NULL Playback Device (default)"), list.out);
}

// A Standard MIDI File, format 0, 480 ticks a quarter: key 60 on at tick 480 and off at 960; then a tempo of 60 bpm
// from tick 960; key 72 on at 1440 and off at 1920.
midi_file :: () -> [] u8 {
    track := u8.[
        0x00, 0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20,       // tempo 500000
        0x83, 0x60, 0x90, 60, 100,                      // +480: note on 60
        0x83, 0x60, 60, 0,                              // +480: running status, velocity 0: off
        0x00, 0xFF, 0x51, 0x03, 0x0F, 0x42, 0x40,       // tempo 1000000
        0x83, 0x60, 0x90, 72, 90,                       // +480: note on 72
        0x83, 0x60, 0x80, 72, 0,                        // +480: note off 72
        0x00, 0xFF, 0x2F, 0x00,
    ];
    header := u8.[0x4D, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 0, 0, 1, 0x01, 0xE0, 0x4D, 0x54, 0x72, 0x6B, 0, 0, 0, cast(u8) track.count];
    bytes := NewArray(header.count + track.count, u8,, temp);
    memcpy(bytes.data, header.data, header.count);
    memcpy(bytes.data + header.count, track.data, track.count);
    return bytes;
}

midi_files_parse_with_their_tempo :: (t: *Test) {
    events, error := parse_midi(midi_file(), 48000);
    defer array_free(events);
    require(error == "", error);
    require(events.count == 4);
    expect_equal(events[0].frame, 24000);
    expect_equal(events[0].event.kind, Plugin_Event_Kind.NOTE_ON);
    expect_equal(events[0].event.note.key, 60);
    expect_equal(events[1].frame, 48000);
    expect_equal(events[1].event.kind, Plugin_Event_Kind.NOTE_OFF);
    // After the tempo halves: 480 ticks is a second.
    expect_equal(events[2].frame, 96000);
    expect_equal(events[2].event.note.key, 72);
    expect_near(events[2].event.note.velocity, 90.0 / 127.0, 1.0e-12);
    expect_equal(events[3].frame, 144000);

    _, junk := parse_midi(cast([] u8) "MThd but nothing else", 48000);
    expect(junk != "");
    cut := midi_file();
    cut.count -= 10;
    _, short := parse_midi(cut, 48000);
    expect(short != "", "a cut-short file parsed");
} @test

notes_from_a_midi_file_land_on_their_samples :: (t: *Test) {
    keys := build("keys", "Keys");
    dir := scratch(t, "keys");
    write_entire_file(tprint("%/notes.mid", dir), cast(string) midi_file());
    ran := run_program(keys, "--backend", "null", "--no-gui", "--seconds", "3.3", "--midi-file", tprint("%/notes.mid", dir), "--output-file", tprint("%/keys.wav", dir));
    log(t, "%", ran.out);
    require(ran.code == 0, ran.out);
    out := read_output(t, tprint("%/keys.wav", dir), 1);
    require(out.count >= 150000, tprint("only % frames", out.count));
    expect_level :: (out: [] float, from: int, to: int, level: float, loc := #caller_location) {
        for from..to - 1 if out[it] != level { expect(false, tprint("frame % is %, not %", it, out[it], level), loc = loc); return; }
    }
    expect_level(out, 0, 24000, 0);
    expect_level(out, 24000, 48000, 60.0 / 127.0);
    expect_level(out, 48000, 96000, 0);
    expect_level(out, 96000, 144000, 72.0 / 127.0);
    expect_level(out, 144000, out.count, 0);
}

// --midi-in and --list, as far as a machine with no MIDI devices shows them: tests/live_midi.jai has the rest. On Linux
// with no sequencer (no /dev/snd/seq, as in containers) it says so and stops; with one, or on Windows, it runs
// waiting for the inputs to appear.
midi_inputs_from_the_command_line :: (t: *Test) {
    keys := build("keys", "Keys");
    list := run_program(keys, "--list", "--backend", "null");
    expect_equal(list.code, 0);
    expect(contains(list.out, "MIDI inputs"), list.out);
    ran := run_program(keys, "--backend", "null", "--no-gui", "--seconds", "0.3", "--midi-in", "all", "--midi-in", "no such keyboard");
    log(t, "%", ran.out);
    #if OS == .MACOS {
        expect(ran.code == 1 && contains(ran.out, "Keys: no MIDI input: live MIDI input isn't there on this platform yet"), ran.out);
    } else {
        if ran.code == 1 {
            #if OS == .LINUX expect(contains(ran.out, "Keys: no MIDI input: "), ran.out);
            else expect(false, ran.out);
        } else {
            expect_equal(ran.code, 0);
            expect(contains(ran.out, "Keys: no MIDI input \"no such keyboard\" yet; it's opened when it appears"), ran.out);
        }
    }
    expect_equal(run_program(keys, "--midi-in").code, 2);
    // An effect takes no notes.
    gain := build("gain", "Gain");
    effect := run_program(gain, "--backend", "null", "--no-gui", "--seconds", "0.1", "--midi-in", "all");
    expect(effect.code == 0 && contains(effect.out, "Gain: takes no notes, so --midi-in is ignored"), effect.out);
}

// The editor in a window of its own: X11 (under xvfb-run in CI), Win32 or AppKit. Opened, run for a second with the
// audio going, and closed when the time is up.
editor_opens_in_a_window :: (t: *Test) {
    #if OS == .LINUX {
        if !get_environment_variable("DISPLAY") { skip(t, "no X display: run under xvfb-run"); }
    }
    gain := build("gain", "Gain");
    use_configuration(scratch(t, "no-scale"));
    ran := run_program(gain, "--backend", "null", "--seconds", "1");
    log(t, "%", ran.out);
    expect_equal(ran.code, 0);
    expect(contains(ran.out, "editor open, 120 x 152"), ran.out);
}

// The user's choice of a scale, from its file and from the menu: the window around the editor has the editor's size. With real windows on
// Linux. On Windows only the scale that the program says is looked at, and macOS has no such choice.
the_window_follows_the_users_scale :: (t: *Test) {
    #if OS == .MACOS return;
    gain := build("gain", "Gain");
    conf := scratch(t, "scale");
    use_configuration(conf);
    #if OS == .WINDOWS {
        make_directory_if_it_does_not_exist(tprint("%/jai-audio-plugins", conf));
        write_entire_file(tprint("%/jai-audio-plugins/scale", conf), "2");
        ran := run_program(gain, "--backend", "null", "--seconds", "1");
        expect(contains(ran.out, tprint("editor open, 120 x 152, at 200%1", "%")), ran.out);
    }
    #if OS == .LINUX {
        if !get_environment_variable("DISPLAY") { skip(t, "no X display: run under xvfb-run"); }
        require(load_x11(), "no libX11");
        d := x11.OpenDisplay(null);
        require(d != null, "no X display");
        defer x11.CloseDisplay(d);
        for round: 0..1 {
            p: Process;
            require(create_process(*p, gain, "--backend", "null", "--seconds", "4"), "the program didn't start");
            defer deinit(*p);
            want_w, want_h := 120, 152;
            if round == 1 { want_w, want_h = 180, 228; }       // started again: the choice from the file
            top, editor := wait_for_windows(d, want_w, want_h);
            expect(editor != 0, tprint("start %: no window of % x % with an editor of that size in it: %", round + 1, want_w, want_h, sizes(d, top, editor)));
            if round == 0 && editor {
                press :: (d: *void, w: u64, x: int, y: int, button: u32) {
                    down := make_x_event(X_BUTTON_PRESS, w, x, y, button, 1000);
                    up := make_x_event(X_BUTTON_RELEASE, w, x, y, button, 1010);
                    x11.SendEvent(d, w, 0, X_BUTTON_PRESS_MASK, *down);
                    x11.SendEvent(d, w, 0, X_BUTTON_RELEASE_MASK, *up);
                    x11.Sync(d, 0);
                }
                press(d, editor, 3, 3, 3);
                press(d, editor, 60, 76, 1);        // 150%, in the fifth of nine rows
                top, editor = wait_for_windows(d, 180, 228);
                expect(editor != 0, tprint("after 150 in the menu: %", sizes(d, top, editor)));
            }
            _, result := get_process_result(*p, 20_000);
            expect(result.type == .EXITED && result.exit_code == 0, tprint("%", result));
        }
    }
}

// The person's own choice of a scale stays out of these tests, and nothing else says one.
use_configuration :: (dir: string) {
    #if OS == .WINDOWS { set("APPDATA", dir); set("JAI_PLUGIN_SCALE", ""); }
    else { set("XDG_CONFIG_HOME", dir); for string.["JAI_PLUGIN_SCALE", "GDK_SCALE", "GDK_DPI_SCALE", "QT_SCALE_FACTOR"] set(it, ""); }
}

set :: (name: string, value: string) {
    #if OS == .WINDOWS {
        kernel32 :: #system_library "kernel32";
        SetEnvironmentVariableA :: (name: *u8, value: *u8) -> s32 #c_call #foreign kernel32;
        SetEnvironmentVariableA(temp_c_string(name), ifx value then temp_c_string(value) else null);
    } else {
        Posix :: #import "POSIX";
        if value Posix.setenv(temp_c_string(name), temp_c_string(value), 1);
        else     Posix.unsetenv(temp_c_string(name));
    }
}

#if OS == .LINUX {
    #load "../../gui/x11.jai";

    window_size :: (d: *void, w: u64) -> int, int {
        root: u64;
        x, y: s32;
        width, height, border, depth: u32;
        if !w || !x11.GetGeometry(d, w, *root, *x, *y, *width, *height, *border, *depth) return 0, 0;
        return width, height;
    }

    sizes :: (d: *void, top: u64, editor: u64) -> string {
        a, b := window_size(d, top);
        c, e := window_size(d, editor);
        return tprint("a window of % x %, and % x % in it", a, b, c, e);
    }

    first_child :: (d: *void, w: u64) -> u64 {
        root, up: u64;
        children: *u64;
        count: u32;
        x11.QueryTree(d, w, *root, *up, *children, *count);
        child := ifx count >= 1 then children[count - 1] else 0;
        if children x11.Free(children);
        return child;
    }

    // The program's window and the editor in it, when both have this size, within about two seconds. Otherwise the window, and 0.
    wait_for_windows :: (d: *void, want_w: int, want_h: int) -> top: u64, editor: u64 {
        top: u64;
        for 1..40 {
            x11.Sync(d, 0);
            top = first_child(d, x11.RootWindow(d, x11.DefaultScreen(d)));
            editor := ifx top then first_child(d, top) else 0;
            if editor {
                w, h := window_size(d, top);
                ew, eh := window_size(d, editor);
                if w == want_w && h == want_h && ew == want_w && eh == want_h return top, editor;
            }
            sleep_milliseconds(50);
        }
        return top, 0;
    }
}

#scope_file
get_environment_variable :: (name: string) -> string {
    #if OS == .WINDOWS { return ""; }
    else {
        Posix :: #import "POSIX";
        value := Posix.getenv(temp_c_string(name));
        return ifx value then to_string(value) else "";
    }
}
