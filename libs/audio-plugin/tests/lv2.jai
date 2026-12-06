// The LV2 adapter, through the test host's LV2 side (host/lv2.jai), on the LV2 builds of the gain example, the probe
// and the delay, built by tests/clap.jai's `build` (run from there, so each plugin is built once). On every platform,
// Windows included, where no lilv host runs in CI; tests/lv2_c_host checks the same bundles through lilv.
//
// Values worked out independently: 10^(-6.0206/20) = 0.49999999501 and FNV-1a("gain_db") = 0x046C1BF5 (Python); the
// state bytes from state.jai's layout; the delay is floor(rate / 1000) samples.

#import "Basic";
#import "Math";
#import "String";
#import "File";
#import "File_Utilities";
#import "Extensions/Testing";
#import "audio-plugin/host";
#import "lv2";

lv2_checks :: () {
    lv2_bundle_has_the_files();
    lv2_ports_come_from_the_params();
    lv2_gain_halves_and_splits_long_runs();
    lv2_control_changes_apply_from_the_next_run();
    lv2_state_is_the_core_bytes();
    lv2_works_without_features();
    lv2_probe_notes_land_on_their_frames();
    lv2_delay_reports_latency();
    lv2_runtime_params_are_ports();
    lv2_editor_writes_the_port();
}

#scope_file

#if OS == .WINDOWS      LV2_BINARY :: "Gain.dll";
else #if OS == .MACOS   LV2_BINARY :: "Gain.dylib";
else                    LV2_BINARY :: "Gain.so";

GAIN_URI :: "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain";

gain_lv2 :: () -> string { build("examples/gain/build.jai", "examples/gain/Gain.clap"); return tprint("%../examples/gain/Gain.lv2", #filepath); }
probe_lv2 :: () -> string { build("tests/probe/build.jai", "tests/probe/Probe.clap"); return tprint("%../tests/probe/Probe.lv2", #filepath); }
delay_lv2 :: () -> string { build("tests/latency/build.jai", "tests/latency/Delay.clap"); return tprint("%../tests/latency/Delay.lv2", #filepath); }

open_lv2_or_fail :: (path: string) -> Lv2_Library {
    library, error := open_lv2(path);
    assert(error == "", "%", error);
    return library;
}

lv2_bundle_has_the_files :: () {
    path := gain_lv2();
    for string.["manifest.ttl", "Gain.ttl", LV2_BINARY] expect(file_exists(tprint("%/%", path, it)), tprint("Gain.lv2 has no %", it));
    library := open_lv2_or_fail(path);
    defer close(*library);
    expect_equal(library.binary, LV2_BINARY);
    expect_equal(library.uri, GAIN_URI);
    expect(contains(library.manifest, tprint("<%>\n    a lv2:Plugin ;", GAIN_URI)));
    #if OS == .LINUX expect(contains(library.manifest, "a ui:X11UI"));
    #if OS == .WINDOWS expect(contains(library.manifest, "a ui:WindowsUI"));
    #if OS == .MACOS expect(contains(library.manifest, "a ui:CocoaUI"));
    expect(library.ui_descriptor != null, "no lv2ui_descriptor");
    if library.ui_descriptor expect_equal(to_string(library.ui_descriptor.URI), tprint("%#ui", GAIN_URI));
    // The state extension, and nothing it doesn't have.
    expect(library.descriptor.extension_data(Lv2.STATE__interface.data) != null);
    expect(library.descriptor.extension_data(Lv2.WORKER__interface.data) == null);
}

lv2_ports_come_from_the_params :: () {
    library := open_lv2_or_fail(gain_lv2());
    defer close(*library);
    expect_equal(library.ports.count, 5);
    symbols := string.["in_1", "in_2", "out_1", "out_2", "gain_db"];
    for library.ports {
        expect_equal(it.index, it_index);
        if it_index < symbols.count expect_equal(it.symbol, symbols[it_index]);
    }
    g := find_port(*library, "gain_db");
    if !g return;
    expect(g.control && g.input);
    expect(g.min == -60 && g.max == 24 && g.default_value == 0, tprint("gain_db's range: % to %, default %", g.min, g.max, g.default_value));
    expect(contains(g.properties, "units:unit units:db"));
    expect(contains(g.properties, "lv2:name \"Gain\""));
    expect(contains(library.ttl, "lv2:optionalFeature urid:map"), "an effect with no MIDI shouldn't need urid:map");
    expect(!contains(library.ttl, "lv2:requiredFeature urid:map"));

    probe := open_lv2_or_fail(probe_lv2());
    defer close(*probe);
    expect_equal(probe.ports.count, 9);   // 2 audio outs, MIDI in and out, 5 parameters
    expect(contains(probe.ttl, "lv2:requiredFeature urid:map"), "the probe takes MIDI, which needs urid:map");
    mode := find_port(*probe, "mode");
    if mode {
        expect(contains(mode.properties, "lv2:integer, lv2:enumeration"));
        expect(contains(mode.properties, "[ rdfs:label \"Hard Clip\" ; rdf:value 2.0 ]"));
        expect(mode.default_value == 1, "mode's default isn't WARM, 1");
    }
    steps := find_port(*probe, "steps");
    if steps expect(contains(steps.properties, "units:render \"%.0f steps\""), "the custom unit");
    spare := find_port(*probe, "spare");
    if spare expect(contains(spare.properties, "lv2:toggled, pprops:notOnGUI, pprops:notAutomatic"));
    events := find_port(*probe, "events_in");
    if events expect(events.atom && events.input && contains(events.properties, "atom:supports midi:MidiEvent"));
}

lv2_gain_halves_and_splits_long_runs :: () {
    library := open_lv2_or_fail(gain_lv2());
    defer close(*library);
    plugin, error := create_lv2_plugin(*library, 48000, max_frames = 64);
    expect_equal(error, "");
    if error return;
    defer close(*plugin);
    set_control(plugin, "gain_db", -6.0206);
    // 300 frames with a block size of 64: the adapter splits the run, and every sample is halved.
    input := ramp(300);
    left := NewArray(300, float,, temp);
    right := NewArray(300, float,, temp);
    process(plugin, .[input, input], .[left, right]);
    worst: float64 = 0;
    for input worst = max(worst, abs(left[it_index] - it * 0.49999999501), abs(right[it_index] - it * 0.49999999501));
    expect(worst < 1.0e-6, tprint("-6.0206 dB is off by % over a split run", worst));
    expect(left[299] != 0, "the end of a long run wasn't processed");
    // In place, as hosts may: the input buffer is the output.
    a := ramp(100);
    b := ramp(100, 2);
    want_a, want_b := a[99] * 0.49999999501, b[99] * 0.49999999501;
    process(plugin, .[a, b], .[a, b]);
    expect(abs(a[99] - want_a) < 1.0e-6 && abs(b[99] - want_b) < 1.0e-6, tprint("in place: % and % for % and %", a[99], b[99], want_a, want_b));
}

lv2_control_changes_apply_from_the_next_run :: () {
    library := open_lv2_or_fail(gain_lv2());
    defer close(*library);
    plugin := create_lv2_plugin(*library);
    defer close(*plugin);
    input := ramp(64);
    out := NewArray(64, float,, temp);
    process(plugin, .[input, input], .[out, out]);
    expect(out[63] == input[63], "0 dB changed the signal");
    set_control(plugin, "gain_db", -60);
    process(plugin, .[input, input], .[out, out]);
    // LV2 control ports have no sample offsets: the whole run is at the new value, from its first sample.
    expect(abs(out[0] - input[0] * 0.001) < 1.0e-9 && abs(out[63] - input[63] * 0.001) < 1.0e-9, tprint("at -60 dB: % and %", out[0], out[63]));
}

lv2_state_is_the_core_bytes :: () {
    library := open_lv2_or_fail(gain_lv2());
    defer close(*library);
    plugin := create_lv2_plugin(*library);
    defer close(*plugin);
    set_control(plugin, "gain_db", -6.0206);
    input := ramp(64);
    out := NewArray(64, float,, temp);
    process(plugin, .[input, input], .[out, out]);
    bytes, key, type, status := save_lv2_state(plugin);
    expect_equal(status, Lv2.State_Status.SUCCESS);
    expect_equal(key, tprint("%#state", GAIN_URI));
    expect_equal(type, Lv2.ATOM__Chunk);
    // "JAPS", format 1, state_version 1, one value: id 0x046C1BF5 and the port's float as a double.
    v: float64 = cast(float32) -6.0206;
    want: [28] u8 = .[#char "J", #char "A", #char "P", #char "S", 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0xF5, 0x1B, 0x6C, 0x04, 0, 0, 0, 0, 0, 0, 0, 0];
    memcpy(want.data + 20, *v, 8);
    expect_equal(bytes.count, 28);
    if bytes.count == 28 for want expect_equal(bytes[it_index], it, tprint("state byte %", it_index));

    // Into a new instance whose port stays at its default: the state plays, until the host moves the port.
    other := create_lv2_plugin(*library);
    defer close(*other);
    expect_equal(restore_lv2_state(other, bytes, key, type), Lv2.State_Status.SUCCESS);
    process(other, .[input, input], .[out, out]);
    expect(abs(out[63] - input[63] * 0.49999999501) < 1.0e-6, tprint("restored: % for %", out[63], input[63]));
    set_control(other, "gain_db", 6);
    process(other, .[input, input], .[out, out]);
    expect(abs(out[63] - input[63] * pow(10.0, 6.0 / 20)) < 1.0e-5, "the port didn't win after it moved");

    // Refused: another type, another key, and bytes that aren't a state. Nothing changes.
    expect_equal(restore_lv2_state(other, bytes, key, Lv2.ATOM__String), Lv2.State_Status.ERR_BAD_TYPE);
    expect_equal(restore_lv2_state(other, bytes, "urn:something:else", type), Lv2.State_Status.ERR_NO_PROPERTY);
    bad := array_copy(bytes,, temp);
    bad[0] = #char "X";
    expect(restore_lv2_state(other, bad, key, type) != .SUCCESS, "a bad state was taken");
    process(other, .[input, input], .[out, out]);
    expect(abs(out[63] - input[63] * pow(10.0, 6.0 / 20)) < 1.0e-5, "a refused state changed the value");
}

lv2_works_without_features :: () {
    // As lv2apply runs a plugin: no urid:map, no options. Audio works; the state says it can't.
    library := open_lv2_or_fail(gain_lv2());
    defer close(*library);
    plugin, error := create_lv2_plugin(*library, with_map = false);
    expect_equal(error, "");
    if error return;
    defer close(*plugin);
    set_control(plugin, "gain_db", -6.0206);
    input := ramp(5000);
    out := NewArray(5000, float,, temp);
    process(plugin, .[input, input], .[out, out]);    // longer than the default block of 4096: split
    expect(abs(out[4999] - input[4999] * 0.49999999501) < 1.0e-6);
    _, _, _, status := save_lv2_state(plugin);
    expect_equal(status, Lv2.State_Status.ERR_NO_FEATURE);

    // The probe takes MIDI, which needs the map: it refuses to start without one.
    probe := open_lv2_or_fail(probe_lv2());
    defer close(*probe);
    _, probe_error := create_lv2_plugin(*probe, with_map = false);
    expect_equal(probe_error, "instantiate returned null");
}

lv2_probe_notes_land_on_their_frames :: () {
    library := open_lv2_or_fail(probe_lv2());
    defer close(*library);
    plugin := create_lv2_plugin(*library);
    defer close(*plugin);
    set_control(plugin, "level", 0.25);
    send_lv2_midi(plugin, .[0x90, 60, 100], 40);
    send_lv2_midi(plugin, .[0x80, 60, 0], 90);
    send_lv2_midi(plugin, .[0x90, 64, 100], 150);
    send_lv2_midi(plugin, .[0x90, 64, 0], 200);    // a note on with velocity 0 is a note off
    send_lv2_midi(plugin, .[0xB0, 7, 99], 220);
    out0 := NewArray(256, float,, temp);
    out1 := NewArray(256, float,, temp);
    process(plugin, .[], .[out0, out1], 256);
    expect(out0[0] == 0.25 && out0[255] == 0.25, tprint("level shows %", out0[0]));
    expect(out1[39] == 0 && out1[40] == 60 / 128.0 && out1[89] == 60 / 128.0 && out1[90] == 0, tprint("the first note: % % % %", out1[39], out1[40], out1[89], out1[90]));
    expect(out1[149] == 0 && out1[150] == 64 / 128.0 && out1[199] == 64 / 128.0 && out1[200] == 0, tprint("the second note: % % % %", out1[149], out1[150], out1[199], out1[200]));
    // The control change comes back at its frame; the NOTE_ENDs have no MIDI form, so they don't.
    expect_equal(plugin.received.count, 1);
    if plugin.received.count {
        r := plugin.received[0];
        expect(r.frame == 220 && r.size == 3 && r.bytes[0] == 0xB0 && r.bytes[1] == 7 && r.bytes[2] == 99, tprint("received %", r));
    }
    // The next run sends nothing back, and the output sequence is empty, not stale.
    process(plugin, .[], .[out0, out1], 64);
    expect_equal(plugin.received.count, 0);
}

lv2_delay_reports_latency :: () {
    library := open_lv2_or_fail(delay_lv2());
    defer close(*library);
    port := find_port(*library, "latency");
    expect(port != null, "Delay.lv2 has no latency port");
    if port expect(contains(port.properties, "lv2:designation lv2:latency") && contains(port.properties, "lv2:reportsLatency"));
    for rate: float64.[48000, 44100] {
        plugin := create_lv2_plugin(*library, rate);
        defer close(*plugin);
        want := cast(int) floor(rate / 1000);
        input := NewArray(256, float,, temp);
        input[10] = 1;
        out := NewArray(256, float,, temp);
        process(plugin, .[input, input], .[out, out]);
        expect_equal(cast(int) control(plugin, "latency"), want);
        peak := -1;
        for out if it == 1 peak = it_index;
        expect_equal(peak, 10 + want);
    }
    // The gain has no latency procedure, and so no port.
    gain := open_lv2_or_fail(gain_lv2());
    defer close(*gain);
    expect(find_port(*gain, "latency") == null);
}

// A plugin whose parameter is known only at run time: build_plugin had the built library write its Turtle.
lv2_runtime_params_are_ports :: () {
    build("tests/lv2_runtime/build.jai", "tests/lv2_runtime/Runtime.lv2");
    library := open_lv2_or_fail(tprint("%../tests/lv2_runtime/Runtime.lv2", #filepath));
    defer close(*library);
    expect_equal(library.ports.count, 4);   // in, out, gain, and the run-time Level
    level := find_port(*library, "param_10");
    expect(level != null, "no port for the run-time parameter");
    if !level return;
    expect(level.index == 3 && level.default_value == 0.5 && level.max == 4 && contains(level.properties, "lv2:name \"Level\""));
    plugin := create_lv2_plugin(*library);
    defer close(*plugin);
    input := ramp(32);
    out := NewArray(32, float,, temp);
    process(plugin, .[input], .[out]);
    expect(abs(out[31] - input[31] * 0.5) < 1.0e-7, tprint("at the default level 0.5: % for %", out[31], input[31]));
    set_control(plugin, "param_10", 2);
    process(plugin, .[input], .[out]);
    expect(abs(out[31] - input[31] * 2) < 1.0e-7, tprint("at level 2: % for %", out[31], input[31]));
}

// The editor, as an X11 UI in a window of the test host's, on Linux under Xvfb. A drag moves Gain as the CLAP editor
// test's does (0 to 21 dB), which the UI sends to the host as port 4's new value, inside a touch.
lv2_editor_writes_the_port :: () {
    #if OS != .LINUX {
        print("lv2_editor_writes_the_port: not run here; the test host opens LV2 editors only on Linux\n");
        return;
    } else {
        Posix :: #import "POSIX";
        H :: #import "audio-plugin/host";   // its X11 declarations; the GUI module has the same ones
        if !Posix.getenv("DISPLAY") {
            expect(Posix.getenv("CI") == null, "no X server in CI: the tests should run under xvfb-run");
            print("lv2_editor_writes_the_port: skipped, no X server (DISPLAY isn't set)\n");
            return;
        }
        library := open_lv2_or_fail(gain_lv2());
        defer close(*library);
        u := library.ui_descriptor;
        if !u { expect(false, "no UI"); return; }
        if !H.load_x11() { expect(false, "no libX11"); return; }
        d := H.x11.OpenDisplay(null);
        if !d { expect(false, "can't open the X display"); return; }
        defer H.x11.CloseDisplay(d);
        screen := H.x11.DefaultScreen(d);
        parent := H.x11.CreateSimpleWindow(d, H.x11.RootWindow(d, screen), 0, 0, 400, 300, 0, 0, 0);
        H.x11.MapWindow(d, parent);
        H.x11.Sync(d, 0);

        Ui_Host :: struct { writes: [..] float32; ports: [..] u32; touches: [..] string; width, height: s32; }
        host: Ui_Host;
        write := (controller: *void, port: u32, size: u32, protocol: u32, buffer: *void) #c_call {
            h := cast(*Ui_Host) controller;
            push_context,defer_pop;
            if size == 4 && protocol == 0 { array_add(*h.writes, (cast(*float32) buffer).*,, temp); array_add(*h.ports, port,, temp); }
        };
        touch := Lv2.UI_Touch.{*host, (handle: *void, port: u32, grabbed: bool) #c_call {
            h := cast(*Ui_Host) handle;
            push_context,defer_pop;
            array_add(*h.touches, tprint("% %", port, ifx grabbed then "grab" else "release"),, temp);
        }};
        resize := Lv2.UI_Resize.{*host, (handle: *void, w: s32, h: s32) -> s32 #c_call {
            (cast(*Ui_Host) handle).width = w;
            (cast(*Ui_Host) handle).height = h;
            return 0;
        }};
        f_parent := Lv2.Feature.{Lv2.UI__parent.data, cast(*void) parent};
        f_touch := Lv2.Feature.{Lv2.UI__touch.data, *touch};
        f_resize := Lv2.Feature.{Lv2.UI__resize.data, *resize};
        features := (*Lv2.Feature).[*f_parent, *f_touch, *f_resize, null];
        widget: *void;
        // A UI for another plugin's URI is refused.
        expect(u.instantiate(u, "urn:other".data, "".data, write, *host, *widget, features.data) == null);
        ui := u.instantiate(u, temp_c_string(library.uri), "".data, write, *host, *widget, features.data);
        expect(ui != null, "the UI didn't instantiate");
        if !ui return;
        expect(widget != null, "the UI gave no widget");
        expect(host.width == 120 && host.height == 152, tprint("the UI asked for % x %, want 120 x 152", host.width, host.height));
        idle := cast(*Lv2.UI_Idle_Interface) u.extension_data(Lv2.UI__idleInterface.data);
        expect(idle != null, "no idle interface");
        if !idle return;
        child := cast(u64) widget;
        poll :: () #expand { H.x11.Sync(d, 0); idle.idle(ui); sleep_milliseconds(5); }
        mouse :: (type: s32, x: int, y: int, button: u32, time: u64, mask: s64) #expand {
            e := H.make_x_event(type, child, x, y, button, time);
            H.x11.SendEvent(d, child, 0, mask, *e);
            H.x11.Sync(d, 0);
        }
        poll(); poll();
        mouse(H.X_BUTTON_PRESS, 60, 84, 1, 1000, H.X_BUTTON_PRESS_MASK);
        poll();
        mouse(H.X_MOTION_NOTIFY, 60, 64, 0, 1050, H.X_POINTER_MOTION_MASK);
        mouse(H.X_MOTION_NOTIFY, 62, 34, 0, 1100, H.X_POINTER_MOTION_MASK);
        poll();
        mouse(H.X_BUTTON_RELEASE, 62, 34, 1, 1150, H.X_BUTTON_RELEASE_MASK);
        poll(); poll();
        expect(host.writes.count >= 1, "the UI wrote nothing");
        if host.writes.count {
            expect(abs(host.writes[host.writes.count - 1] - 21) < 1.0e-5, tprint("the last write was %, want 21", host.writes[host.writes.count - 1]));
            for host.ports expect_equal(it, 4);
        }
        expect(host.touches.count == 2 && host.touches[0] == "4 grab" && host.touches[1] == "4 release", tprint("touches: %", host.touches));
        // The host tells the UI of a new value; a drag then starts from there: up 50 pixels from -60 is -39 dB.
        v: float32 = -60;
        u.port_event(ui, 4, 4, 0, *v);
        poll();
        host.writes.count = 0;
        mouse(H.X_BUTTON_PRESS, 60, 84, 1, 5000, H.X_BUTTON_PRESS_MASK);
        mouse(H.X_MOTION_NOTIFY, 60, 34, 0, 5050, H.X_POINTER_MOTION_MASK);
        mouse(H.X_BUTTON_RELEASE, 60, 34, 1, 5100, H.X_BUTTON_RELEASE_MASK);
        poll(); poll();
        if host.writes.count expect(abs(host.writes[host.writes.count - 1] + 39) < 1.0e-5, tprint("after port_event, the drag ended at %, want -39", host.writes[host.writes.count - 1]));
        else expect(false, "the second drag wrote nothing");
        u.cleanup(ui);
        H.x11.DestroyWindow(d, parent);
    }
}
