// The editor through CLAP, in a real window: the test host makes a window, the plugin's editor opens in it, and
// synthetic mouse events go through the window system to the editor: X11 on Linux, where it needs an X server (CI
// runs the tests under xvfb-run), Win32 on Windows, AppKit on macOS. Run from tests/clap.jai's one test.

// VST 2 and VST3 say what an editor is and how big, the same as CLAP. pluginval opens them, with its GUI tests on.
format_editor_checks :: () {
    #if OS == .WINDOWS      suffix := ".dll";
    else #if OS == .MACOS   suffix := ".vst";
    else                    suffix := ".so";
    {
        library, error := open_vst2(tprint("%../examples/gain/Gain%", #filepath, suffix));
        defer close(*library);
        expect_equal(error, "");
        plugin, plugin_error := create_vst2_plugin(*library);
        defer close(*plugin);
        expect_equal(plugin_error, "");
        if !plugin_error {
            rect: *Vst2_Rect;
            expect_equal(dispatch(plugin.instance, .EDITOR_GET_RECT, ptr = *rect), 1);
            #if OS == .MACOS { W :: 120; H :: 152; } else { W :: 120; H :: 152; }   // points on macOS, pixels elsewhere, at scale 1
            expect(rect != null && rect.right - rect.left == W && rect.bottom - rect.top == H, tprint("VST 2 editor rect %", rect.*));
            expect_equal(dispatch(plugin.instance, .EDITOR_CLOSE), 1);
        }
    }
    {
        library, error := open_vst3(tprint("%../examples/gain/Gain.vst3", #filepath));
        defer close(*library);
        expect_equal(error, "");
        if !error && library.classes.count {
            plugin, plugin_error := create_plugin(*library, library.classes[0].cid, 48000, 512);
            defer close(*plugin);
            expect_equal(plugin_error, "");
            if !plugin_error {
                c := plugin.controller;
                view := c.lpVtbl.createView(c, "editor".data);
                expect(view != null, "the VST3 controller made no editor view");
                expect(c.lpVtbl.createView(c, "other".data) == null, "a view other than \"editor\" was made");
                if view {
                    #if OS == .LINUX        platform :: "X11EmbedWindowID";
                    else #if OS == .WINDOWS platform :: "HWND";
                    else                    platform :: "NSView";
                    expect_equal(view.lpVtbl.isPlatformTypeSupported(view, platform.data), Vst3.kResultTrue);
                    expect_equal(view.lpVtbl.isPlatformTypeSupported(view, "nothing".data), Vst3.kResultFalse);
                    size: Vst3.ViewRect;
                    expect_equal(view.lpVtbl.getSize(view, *size), Vst3.kResultOk);
                    expect(size.right - size.left == 120 && size.bottom - size.top == 152, tprint("VST3 view %", size));
                    view.lpVtbl.release(view);
                }
            }
        }
    }
}

clap_editor_checks :: () {

    if OS == .LINUX && !has_display() {
        expect(!running_in_ci(), "no X server in CI: the tests should run under xvfb-run");
        print("clap_editor_checks: skipped, no X server (DISPLAY isn't set)\n");
        return;
    }
    // An X server resets when its last client leaves, as Xvfb does without -noreset, and refuses connections meanwhile:
    // closing the editor and opening it again below would race with that, and lost under load. One connection, kept
    // open for the rest of the test, stops it; a desktop's X server always has other clients.
    #if OS == .LINUX resources_display();
    library: Clap_Library;
    plugin := open_gain(*library);
    defer { close(*plugin); close(*library); }

    g := gui_extension(plugin);
    expect(g != null, "Gain has no gui extension");
    if !g return;
    #if OS == .LINUX { API :: "x11"; OTHER :: "win32"; } else #if OS == .WINDOWS { API :: "win32"; OTHER :: "x11"; } else { API :: "cocoa"; OTHER :: "x11"; }
    expect(g.is_api_supported(plugin.plugin, API.data, false));
    expect(!g.is_api_supported(plugin.plugin, API.data, true), "floating editors aren't offered");
    expect(!g.is_api_supported(plugin.plugin, OTHER.data, false));

    error := open_editor(plugin);
    if begins_with(error, "no X display") && !running_in_ci() {
        print("clap_editor_checks: skipped, the X server at DISPLAY can't be reached\n");
        return;
    }
    expect_equal(error, "");
    if error return;
    w, h: u32;
    g.get_size(plugin.plugin, *w, *h);
    expect(w == 120 && h == 152, tprint("the editor is % x %, want 120 x 152 (one knob)", w, h));
    #if OS == .LINUX expect(plugin.timer_count == 1, "the editor registered no timer");
    run_timers(plugin, 2);

    // Gain's knob is centred at (60, 84). 0 dB is 60/84 of its range; 50 pixels up is a quarter more, 21 dB.
    send_mouse(plugin, .PRESS, 60, 84, 1000);
    run_timers(plugin);
    send_mouse(plugin, .MOVE, 60, 64, 1050);
    send_mouse(plugin, .MOVE, 62, 34, 1100);
    run_timers(plugin);
    send_mouse(plugin, .RELEASE, 62, 34, 1150);
    run_timers(plugin, 2);
    value := param_value(plugin, GAIN_PARAM);
    expect(abs(value - 21) < 1.0e-9, tprint("after the drag Gain is %, want 21", value));
    expect(plugin.flush_requests > 0, "the editor didn't ask for a flush");

    flush_params(plugin);
    got := plugin.received;
    expect(got.count >= 3, tprint("the flush sent %", got));
    if got.count >= 3 {
        // CLAP_EVENT_PARAM_GESTURE_BEGIN (7), PARAM_VALUE (5) for each move, PARAM_GESTURE_END (8).
        expect(got[0].type == 7 && got[0].param_id == GAIN_PARAM, tprint("first: %", got[0]));
        last := got[got.count - 1];
        expect(last.type == 8 && last.param_id == GAIN_PARAM, tprint("last: %", last));
        values := 0;
        for 1..got.count - 2 if got[it].type == 5 && got[it].param_id == GAIN_PARAM values += 1;
        expect(values == got.count - 2, tprint("between: %", got));
        expect(abs(got[got.count - 2].value - 21) < 1.0e-9, tprint("the last value sent was %", got[got.count - 2].value));
    }

    // A wheel notch is 0.02 of the range: 1.68 dB. (Not on macOS, where a test can't make a scroll event.)
    #if OS != .MACOS {
        send_mouse(plugin, .WHEEL_UP, 60, 84, 3000);
        run_timers(plugin, 2);
        value = param_value(plugin, GAIN_PARAM);
        expect(abs(value - 22.68) < 1.0e-9, tprint("after a wheel notch Gain is %, want 22.68", value));
    } else {
        flush_params(plugin);
        g.hide(plugin.plugin);
        g.show(plugin.plugin);
        set_param(plugin, GAIN_PARAM, 22.68);
        value = 22.68;
    }

    // The processor gets the edit: -0 dB would leave the ramp alone; 22.68 dB scales it.
    input := ramp(64);
    output := NewArray(64, float,, temp);
    process(plugin, .[input, input], .[output, output]);
    expect(abs(output[63] - input[63] * pow(10.0, 22.68 / 20)) < 1.0e-4, tprint("processed % from %", output[63], input[63]));

    // Closed and opened again.
    close_editor(plugin);
    expect_equal(plugin.timer_count, 0);
    error = open_editor(plugin);
    expect_equal(error, "");
    run_timers(plugin, 2);
    close_editor(plugin);
}

#scope_file
#import "String";

has_display :: () -> bool {
    #if OS == .LINUX {
        Posix :: #import "POSIX";
        return Posix.getenv("DISPLAY") != null;
    }
    return false;
}

running_in_ci :: () -> bool {
    #if OS != .WINDOWS {
        Posix :: #import "POSIX";
        return Posix.getenv("CI") != null;
    }
    return false;
}
