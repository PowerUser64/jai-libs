// The LV2 adapter, through the test host's LV2 side (host/lv2.jai), on the LV2 builds of the gain example, the probe
// and the delay, run from those plugins' tests in tests/clap.jai and tests/latency.jai. On every platform,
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

lv2_gain_checks :: () {
    lv2_bundle_has_the_files();
    lv2_gain_ports_come_from_the_params();
    lv2_gain_halves_and_splits_long_runs();
    lv2_control_changes_apply_from_the_next_run();
    lv2_state_is_the_core_bytes();
    lv2_gain_works_without_features();
    lv2_gain_has_no_latency_port();
    lv2_editor_writes_the_port();
}

lv2_probe_checks :: () {
    lv2_probe_ports_come_from_the_params();
    lv2_probe_needs_the_urid_map();
    lv2_probe_notes_land_on_their_frames();
}

lv2_runtime_parameters :: (t: *Test) {
    begin_building(t);
    lv2_runtime_params_are_ports();
} @test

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
    for string.["manifest.ttl", "Gain.ttl", LV2_BINARY, "NotoSans-OFL.txt"] expect(file_exists(tprint("%/%", path, it)), tprint("Gain.lv2 has no %", it));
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

lv2_gain_ports_come_from_the_params :: () {
    library := open_lv2_or_fail(gain_lv2());
    defer close(*library);
    expect_equal(library.ports.count, 6);
    symbols := string.["in_1", "in_2", "out_1", "out_2", "gain_db", "freewheel"];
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
}

lv2_probe_ports_come_from_the_params :: () {
    probe := open_lv2_or_fail(probe_lv2());
    defer close(*probe);
    expect_equal(probe.ports.count, 10);   // 2 audio outs, MIDI in and out, 5 parameters, freewheeling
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
    for input worst = worse(worst, worse(abs(left[it_index] - it * 0.49999999501), abs(right[it_index] - it * 0.49999999501)));
    expect(below(worst, 1.0e-6), tprint("-6.0206 dB is off by % over a split run", worst));
    expect(above(abs(left[299]), 0), "the end of a long run wasn't processed");
    // In place, as hosts may: the input buffer is the output.
    a := ramp(100);
    b := ramp(100, 2);
    want_a, want_b := a[99] * 0.49999999501, b[99] * 0.49999999501;
    process(plugin, .[a, b], .[a, b]);
    expect(below(abs(a[99] - want_a), 1.0e-6) && below(abs(b[99] - want_b), 1.0e-6), tprint("in place: % and % for % and %", a[99], b[99], want_a, want_b));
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
    expect(below(abs(out[0] - input[0] * 0.001), 1.0e-9) && below(abs(out[63] - input[63] * 0.001), 1.0e-9), tprint("at -60 dB: % and %", out[0], out[63]));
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
    // Written out, as a float32 constant converted to float64 may keep its literal's own value on the official compiler.
    v: float64 = -6.020599842071533203125;
    want: [28] u8 = .[#char "J", #char "A", #char "P", #char "S", 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0xF5, 0x1B, 0x6C, 0x04, 0, 0, 0, 0, 0, 0, 0, 0];
    memcpy(want.data + 20, *v, 8);
    expect_equal(bytes.count, 28);
    if bytes.count == 28 for want expect_equal(bytes[it_index], it, tprint("state byte %", it_index));

    // Into a new instance whose port stays at its default: the state plays, until the host moves the port.
    other := create_lv2_plugin(*library);
    defer close(*other);
    expect_equal(restore_lv2_state(other, bytes, key, type), Lv2.State_Status.SUCCESS);
    process(other, .[input, input], .[out, out]);
    expect(below(abs(out[63] - input[63] * 0.49999999501), 1.0e-6), tprint("restored: % for %", out[63], input[63]));
    set_control(other, "gain_db", 6);
    process(other, .[input, input], .[out, out]);
    expect(below(abs(out[63] - input[63] * pow(10.0, 6.0 / 20)), 1.0e-5), "the port didn't win after it moved");

    // Refused: another type, another key, and bytes that aren't a state. Nothing changes.
    expect_equal(restore_lv2_state(other, bytes, key, Lv2.ATOM__String), Lv2.State_Status.ERR_BAD_TYPE);
    expect_equal(restore_lv2_state(other, bytes, "urn:something:else", type), Lv2.State_Status.ERR_NO_PROPERTY);
    bad := array_copy(bytes,, temp);
    bad[0] = #char "X";
    expect(restore_lv2_state(other, bad, key, type) != .SUCCESS, "a bad state was taken");
    process(other, .[input, input], .[out, out]);
    expect(below(abs(out[63] - input[63] * pow(10.0, 6.0 / 20)), 1.0e-5), "a refused state changed the value");
}

lv2_gain_works_without_features :: () {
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
    expect(below(abs(out[4999] - input[4999] * 0.49999999501), 1.0e-6));
    _, _, _, status := save_lv2_state(plugin);
    expect_equal(status, Lv2.State_Status.ERR_NO_FEATURE);
}

// The probe takes MIDI, which needs the map: it refuses to start without one.
lv2_probe_needs_the_urid_map :: () {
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

#scope_export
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
        for out if equals(it, 1) peak = it_index;
        expect_equal(peak, 10 + want);
    }
}

#scope_file

// The gain has no latency procedure, and so no port.
lv2_gain_has_no_latency_port :: () {
    gain := open_lv2_or_fail(gain_lv2());
    defer close(*gain);
    expect(find_port(*gain, "latency") == null);
}

// A plugin whose parameter is known only at run time: build_plugin had the built library write its Turtle.
lv2_runtime_params_are_ports :: () {
    build("tests/lv2_runtime/build.jai", "tests/lv2_runtime/Runtime.lv2");
    library := open_lv2_or_fail(tprint("%../tests/lv2_runtime/Runtime.lv2", #filepath));
    defer close(*library);
    expect_equal(library.ports.count, 5);   // in, out, gain, the run-time Level, and freewheeling
    level := find_port(*library, "param_10");
    expect(level != null, "no port for the run-time parameter");
    if !level return;
    expect(level.index == 3 && level.default_value == 0.5 && level.max == 4 && contains(level.properties, "lv2:name \"Level\""));
    plugin := create_lv2_plugin(*library);
    defer close(*plugin);
    input := ramp(32);
    out := NewArray(32, float,, temp);
    process(plugin, .[input], .[out]);
    expect(below(abs(out[31] - input[31] * 0.5), 1.0e-7), tprint("at the default level 0.5: % for %", out[31], input[31]));
    set_control(plugin, "param_10", 2);
    process(plugin, .[input], .[out]);
    expect(below(abs(out[31] - input[31] * 2), 1.0e-7), tprint("at level 2: % for %", out[31], input[31]));
}

// The editor, as this platform's UI (X11 on Linux under Xvfb, Win32, Cocoa), in a window of the test host's. A drag
// moves Gain as the CLAP editor test's does (0 to 21 dB), which the UI sends to the host as port 4's new value, inside
// a touch; then the host tells it of -60 dB, and a drag starts from there.
lv2_editor_writes_the_port :: () {
    #if OS == .LINUX {
        Posix :: #import "POSIX";
        if !Posix.getenv("DISPLAY") {
            expect(Posix.getenv("CI") == null, "no X server in CI: the tests should run under xvfb-run");
            print("lv2_editor_writes_the_port: skipped, no X server (DISPLAY isn't set)\n");
            return;
        }
    }
    library := open_lv2_or_fail(gain_lv2());
    defer close(*library);
    u := library.ui_descriptor;
    if !u { expect(false, "no UI"); return; }
    window, error := open_ui_parent();
    expect_equal(error, "");
    if error return;
    defer close_ui_parent(*window);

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
    f_parent := Lv2.Feature.{Lv2.UI__parent.data, window.parent_handle};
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
    window.child = widget;
    expect(host.width == 120 && host.height == 152, tprint("the UI asked for % x %, want 120 x 152", host.width, host.height));
    idle := cast(*Lv2.UI_Idle_Interface) u.extension_data(Lv2.UI__idleInterface.data);
    expect(idle != null, "no idle interface");
    if !idle return;
    poll :: () #expand { pump_ui_parent(*window); idle.idle(ui); pump_ui_parent(*window); }
    poll(); poll();
    ui_mouse(*window, .PRESS, 60, 84, 1000);
    poll();
    ui_mouse(*window, .MOVE, 60, 64, 1050);
    ui_mouse(*window, .MOVE, 62, 34, 1100);
    poll();
    ui_mouse(*window, .RELEASE, 62, 34, 1150);
    poll(); poll();
    expect(host.writes.count >= 1, "the UI wrote nothing");
    if host.writes.count {
        expect(below(abs(host.writes[host.writes.count - 1] - 21), 1.0e-5), tprint("the last write was %, want 21", host.writes[host.writes.count - 1]));
        for host.ports expect_equal(it, 4);
    }
    expect(host.touches.count == 2 && host.touches[0] == "4 grab" && host.touches[1] == "4 release", tprint("touches: %", host.touches));
    // The host tells the UI of a new value; a drag then starts from there: up 50 pixels from -60 is -39 dB.
    v: float32 = -60;
    u.port_event(ui, 4, 4, 0, *v);
    // A NaN after it is no change. Taken for the default, 0 dB, the drag would end at 21.
    zero: float32 = 0;
    nan := zero / zero;
    u.port_event(ui, 4, 4, 0, *nan);
    poll();
    host.writes.count = 0;
    // Windows' editor tells a double click (back to the default) by GetMessageTime, not the times given here: the time
    // of the last message taken from the queue. ui_mouse's SendMessage goes round the queue, so the press sees only what
    // was last pumped: wait past the 400 ms of a double click, then take the timer's message that came due meanwhile, as
    // a host's event loop would, so this press starts a drag.
    sleep_milliseconds(700);
    poll();
    ui_mouse(*window, .PRESS, 60, 84, 5000);
    ui_mouse(*window, .MOVE, 60, 34, 5050);
    ui_mouse(*window, .RELEASE, 60, 34, 5100);
    poll(); poll();
    if host.writes.count expect(below(abs(host.writes[host.writes.count - 1] + 39), 1.0e-5), tprint("after port_event, the drag ended at %, want -39", host.writes[host.writes.count - 1]));
    else expect(false, "the second drag wrote nothing");
    u.cleanup(ui);
}

// A window of the host's for the UI to open in, per platform, with the same means of input as tests/gui_clap.jai's.
H :: #import "audio-plugin/host";   // its window-system declarations; the GUI module has the same ones

Ui_Parent :: struct {
    parent_handle: *void;   // what ui:parent gives: an X11 window id, an HWND, an NSView
    child: *void;           // the UI's widget
    display: *void;         // X11
    window: *void;          // macOS: the NSWindow
}

open_ui_parent :: () -> Ui_Parent, error: string {
    w: Ui_Parent;
    #if OS == .LINUX {
        if !H.load_x11() return w, "no libX11";
        w.display = H.x11.OpenDisplay(null);
        if !w.display return w, "can't open the X display";
        screen := H.x11.DefaultScreen(w.display);
        parent := H.x11.CreateSimpleWindow(w.display, H.x11.RootWindow(w.display, screen), 0, 0, 400, 300, 0, 0, 0);
        H.x11.MapWindow(w.display, parent);
        H.x11.Sync(w.display, 0);
        w.parent_handle = cast(*void) parent;
    } else #if OS == .WINDOWS {
        if !H.host_class_registered {
            c: H.W_WNDCLASSEXW;
            c.cbSize = size_of(H.W_WNDCLASSEXW);
            c.lpfnWndProc = H.host_parent_proc;
            c.lpszClassName = H.wide("JaiAudioPluginTestHost");
            if !H.RegisterClassExW(*c) return w, "can't register the host's window class";
            H.host_class_registered = true;
        }
        parent := H.CreateWindowExW(0, H.wide("JaiAudioPluginTestHost"), H.wide("test host"), H.WS_OVERLAPPEDWINDOW | H.WS_VISIBLE, 0, 0, 400, 300, null, null, null, null);
        if !parent return w, "can't make the host's window";
        w.parent_handle = cast(*void) parent;
    } else #if OS == .MACOS {
        H.ensure_application();
        init := cast(#type (r: *void, s: *void, rect: H.NS_Rect, style: u64, backing: u64, defer_: s8) -> *void #c_call) cast(*void) H.objc_msgSend;
        w.window = init(H.send(H.cls("NSWindow"), "alloc"), H.sel("initWithContentRect:styleMask:backing:defer:"), .{.{100, 100}, .{400, 300}}, 1, 2, 0);
        if !w.window return w, "can't make an NSWindow";
        H.send(w.window, "orderFront:", null);
        w.parent_handle = H.send(w.window, "contentView");
    } else {
        return w, "the test host can't open editors on this platform";
    }
    return w, "";
}

close_ui_parent :: (w: *Ui_Parent) {
    #if OS == .LINUX {
        if w.display { H.x11.DestroyWindow(w.display, cast(u64) w.parent_handle); H.x11.CloseDisplay(w.display); }
    } else #if OS == .WINDOWS {
        if w.parent_handle H.DestroyWindow(cast(H.HWND) w.parent_handle);
    } else #if OS == .MACOS {
        if w.window H.send(w.window, "close");
    }
    w.* = .{};
}

// What a host's event loop does between calls: the window system's queue, and a little time.
pump_ui_parent :: (w: *Ui_Parent) {
    #if OS == .LINUX {
        H.x11.Sync(w.display, 0);
        sleep_milliseconds(5);
    } else #if OS == .WINDOWS {
        msg: H.W_MSG;
        while H.PeekMessageW(*msg, null, 0, 0, H.PM_REMOVE) { H.TranslateMessage(*msg); H.DispatchMessageW(*msg); }
        sleep_milliseconds(5);
    } else #if OS == .MACOS {
        if w.child H.send(w.child, "display");
        H.run_loop_for(0.005);
    }
}

ui_mouse :: (w: *Ui_Parent, what: H.Mouse, x: int, y: int, time_ms: u64) {
    #if OS == .LINUX {
        child := cast(u64) w.child;
        e: H.X_Event;
        if what == {
            case .PRESS;   e = H.make_x_event(H.X_BUTTON_PRESS, child, x, y, 1, time_ms);
            case .RELEASE; e = H.make_x_event(H.X_BUTTON_RELEASE, child, x, y, 1, time_ms);
            case;          e = H.make_x_event(H.X_MOTION_NOTIFY, child, x, y, 0, time_ms);
        }
        mask := ifx what == .MOVE then H.X_POINTER_MOTION_MASK else ifx what == .RELEASE then H.X_BUTTON_RELEASE_MASK else H.X_BUTTON_PRESS_MASK;
        H.x11.SendEvent(w.display, child, 0, mask, *e);
        H.x11.Sync(w.display, 0);
    } else #if OS == .WINDOWS {
        child := cast(H.HWND) w.child;
        if what == {
            case .PRESS;   H.SendMessageW(child, H.WM_LBUTTONDOWN, H.MK_LBUTTON, H.make_lparam(x, y));
            case .RELEASE; H.SendMessageW(child, H.WM_LBUTTONUP, 0, H.make_lparam(x, y));
            case;          H.SendMessageW(child, H.WM_MOUSEMOVE, H.MK_LBUTTON, H.make_lparam(x, y));
        }
    } else #if OS == .MACOS {
        frame_h := H.send_frame_height(w.child);
        p := H.NS_Point.{cast(float64) x, frame_h - y};
        type: u64 = cast(u64) (ifx what == .PRESS then 1 else ifx what == .RELEASE then 2 else 6);
        e := H.make_ns_mouse_event(w.window, type, p, time_ms / 1000.0);
        selector := ifx what == .PRESS then "mouseDown:" else ifx what == .RELEASE then "mouseUp:" else "mouseDragged:";
        H.send(w.child, selector, e);
    }
}
