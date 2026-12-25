// The keyboard and the clipboard through real windows (X11, under xvfb-run in CI), and VST3's onKeyDown: run from the
// gain's test in tests/clap.jai. Gain is -60 to 24 dB (84), default 0, so an arrow key (1% of the travel) is 0.84 dB.
// The same with no window, in detail, is in tests/gui_keys.jai.

Key_Host :: #import "audio-plugin/host";

keyboard_editor_checks :: () {
    #if OS != .LINUX {
        print("keyboard_editor_checks: X11 only; Windows and macOS are compile-checked\n");
    } else {
        H :: Key_Host;
        if !key_display() {
            expect(!key_in_ci(), "no X server in CI: the tests should run under xvfb-run");
            print("keyboard_editor_checks: skipped, no X server (DISPLAY isn't set)\n");
            return;
        }
        H.resources_display();
        library: Clap_Library;
        plugin := open_gain(*library);
        defer { close(*plugin); close(*library); }
        error := open_editor(plugin);
        if begins_with(error, "no X display") && !key_in_ci() { print("keyboard_editor_checks: skipped, the X server can't be reached\n"); return; }
        expect_equal(error, "");
        if error return;
        defer close_editor(plugin);
        run_timers(plugin, 2);
        w := plugin.editor;
        d := w.display;
        H.x11.SelectInput(d, w.parent, H.X_KEY_PRESS_MASK | H.X_KEY_RELEASE_MASK);
        H.x11.Sync(d, 0);
        drain(d);
        gain :: () -> float64 #expand { v := param_value(plugin, GAIN_PARAM); return v; }

        // Space with nothing that uses it goes back to the host's window, as do letters; Tab and the arrows are used.
        send_key(plugin, 0x20);
        run_timers(plugin);
        presses, releases := drain(d);
        expect(presses == 1 && releases == 1, tprint("the host's window got % presses and % releases of Space", presses, releases));
        send_key(plugin, 0xFF09);       // Tab
        send_key(plugin, 0xFF52);       // Up
        run_timers(plugin);
        presses, releases = drain(d);
        expect(presses == 0 && releases == 0, tprint("the host's window got % presses and % releases of keys the editor used", presses, releases));
        expect(below(abs(gain() - 0.84), 1.0e-6), tprint("after Tab and Up Gain is %, want 0.84", gain()));

        // Enter opens the box for typing Gain's value, with the keyboard: typed through X's input method or
        // XLookupString, "-12" and Return set -12 dB and give the keyboard back to the host's window.
        send_key(plugin, 0xFF0D);
        run_timers(plugin);
        expect_equal(input_focus(d), w.child);
        for u64.[0x2D, 0x31, 0x32] send_key(plugin, it);      // minus, 1, 2
        send_key(plugin, 0xFF0D);
        run_timers(plugin);
        expect(below(abs(gain() - -12), 1.0e-6), tprint("after typing -12 Gain is %", gain()));
        expect_equal(input_focus(d), w.parent);

        // Control-click opens it too. Ctrl-A and Ctrl-C copy "-12.00 dB": the editor owns CLIPBOARD, and gives the
        // text to another program that asks for UTF8_STRING.
        send_mouse(plugin, .PRESS, 60, 84, 50000, state = 4);
        send_mouse(plugin, .RELEASE, 60, 84, 50010, state = 4);
        run_timers(plugin);
        send_key(plugin, 0x61, state = 4);
        send_key(plugin, 0x63, state = 4);
        run_timers(plugin);
        clipboard := H.x11.InternAtom(d, "CLIPBOARD", 0);
        utf8 := H.x11.InternAtom(d, "UTF8_STRING", 0);
        property := H.x11.InternAtom(d, "TEST_HOST_PASTE", 0);
        expect_equal(H.x11.GetSelectionOwner(d, clipboard), w.child);
        H.x11.ConvertSelection(d, clipboard, utf8, property, w.parent, 0);
        H.x11.Sync(d, 0);
        copied := "";
        for 1..20 {
            run_timers(plugin);
            while H.x11.Pending(d) {
                xe: H.X_Event;
                H.x11.NextEvent(d, *xe);
                if xe.type == H.X_SELECTION_NOTIFY && H.x_event_long(*xe, 56) == property copied = read_property(d, w.parent, property);
            }
            if copied break;
        }
        expect_equal(copied, "-12.00 dB");

        // The host's window owns CLIPBOARD with "6": Ctrl-V asks for it, and the editor types what comes.
        H.x11.SetSelectionOwner(d, clipboard, w.parent, 0);
        H.x11.Sync(d, 0);
        send_key(plugin, 0x61, state = 4);      // all selected again
        send_key(plugin, 0x76, state = 4);      // Ctrl-V
        answered := false;
        for 1..20 {
            run_timers(plugin);
            while H.x11.Pending(d) {
                xe: H.X_Event;
                H.x11.NextEvent(d, *xe);
                if xe.type == H.X_SELECTION_REQUEST && H.x_event_long(*xe, 56) == utf8 {
                    requestor := H.x_event_long(*xe, 40);
                    p := H.x_event_long(*xe, 64);
                    H.x11.ChangeProperty(d, requestor, p, utf8, 8, H.X_PROP_MODE_REPLACE, "6".data, 1);
                    reply: H.X_Event;
                    reply.type = H.X_SELECTION_NOTIFY;
                    H.set_x_event_long(*reply, 32, requestor);
                    H.set_x_event_long(*reply, 40, clipboard);
                    H.set_x_event_long(*reply, 48, utf8);
                    H.set_x_event_long(*reply, 56, p);
                    H.x11.SendEvent(d, requestor, 0, 0, *reply);
                    H.x11.Sync(d, 0);
                    answered = true;
                }
            }
            if answered { run_timers(plugin, 2); break; }
        }
        expect(answered, "the editor didn't ask the host's window for the clipboard");
        send_key(plugin, 0xFF0D);
        run_timers(plugin);
        expect(below(abs(gain() - 6), 1.0e-6), tprint("after pasting 6 Gain is %", gain()));
    }
}

// VST3's onKeyDown: kResultTrue only for keys the editor used, and once the host has sent one, the window's own key
// events are left alone, as the VST3 SDK asks.
vst3_keyboard_checks :: () {
    #if OS != .LINUX {
        print("vst3_keyboard_checks: X11 only\n");
    } else {
        H :: Key_Host;
        if !key_display() return;
        library, error := open_vst3(tprint("%../examples/gain/Gain.vst3", #filepath));
        defer close(*library);
        expect_equal(error, "");
        if error || !library.classes.count return;
        plugin, plugin_error := create_plugin(*library, library.classes[0].cid, 48000, 512);
        defer close(*plugin);
        expect_equal(plugin_error, "");
        if plugin_error return;
        c := plugin.controller;
        view := c.lpVtbl.createView(c, "editor".data);
        if !view { expect(false, "no VST3 view"); return; }
        defer view.lpVtbl.release(view);
        // Before it's attached there's no editor to take keys.
        expect_equal(view.lpVtbl.onKeyDown(view, 0, 2, 0), Vst3.kResultFalse);
        window, window_error := H.open_host_window(120, 152);
        defer H.close_host_window(*window);
        expect_equal(window_error, "");
        if window_error return;
        expect_equal(view.lpVtbl.attached(view, cast(*void) window.parent, "X11EmbedWindowID".data), Vst3.kResultOk);
        defer view.lpVtbl.removed(view);
        child := H.find_editor_child(*window);
        GAIN :: 0x046C1BF5;
        normalized :: () -> float64 #expand { return c.lpVtbl.getParamNormalized(c, GAIN); }
        expect_equal(view.lpVtbl.onKeyDown(view, #char "a", 0, 0), Vst3.kResultFalse);     // nothing uses it
        expect_equal(view.lpVtbl.onKeyUp(view, #char "a", 0, 0), Vst3.kResultFalse);
        expect_equal(view.lpVtbl.onKeyDown(view, 0, 2, 0), Vst3.kResultTrue);       // KEY_TAB
        expect_equal(view.lpVtbl.onKeyUp(view, 0, 2, 0), Vst3.kResultTrue);
        expect_equal(view.lpVtbl.onKeyDown(view, 0, 12, 0), Vst3.kResultTrue);      // KEY_UP: +0.84 dB
        expect_equal(view.lpVtbl.onKeyUp(view, 0, 12, 0), Vst3.kResultTrue);
        expect(below(abs(normalized() - 60.84 / 84), 1.0e-6), tprint("after Tab and Up Gain is % normalized, want %", normalized(), 60.84 / 84));
        expect_equal(view.lpVtbl.onKeyDown(view, #char " ", 7, 0), Vst3.kResultFalse);   // a knob leaves Space to the host
        expect_equal(view.lpVtbl.onKeyDown(view, #char "s", 0, 4), Vst3.kResultFalse);   // and Ctrl-S
        // A typed value: Enter, "-6", Enter.
        expect_equal(view.lpVtbl.onKeyDown(view, 0, 4, 0), Vst3.kResultTrue);
        expect_equal(view.lpVtbl.onKeyDown(view, #char "-", 0, 0), Vst3.kResultTrue);
        expect_equal(view.lpVtbl.onKeyDown(view, #char "6", 0, 0), Vst3.kResultTrue);
        expect_equal(view.lpVtbl.onKeyDown(view, 0, 4, 0), Vst3.kResultTrue);
        expect(below(abs(normalized() - 54.0 / 84), 1.0e-6), tprint("after typing -6 Gain is % normalized, want %", normalized(), 54.0 / 84));
        // The host gives the keys now: an X key event to the window does nothing (Escape would take the focus away).
        code := H.x11.KeysymToKeycode(window.display, 0xFF1B);
        e := H.make_x_key_event(H.X_KEY_PRESS, child, code, 0);
        H.x11.SendEvent(window.display, child, 0, H.X_KEY_PRESS_MASK, *e);
        H.x11.Sync(window.display, 0);
        timer: *Vst3.Linux_ITimerHandler;        // what a host's IRunLoop calls
        view.lpVtbl.queryInterface(view, *Vst3.Linux_ITimerHandler_iid, cast(**void) *timer);
        if timer { for 1..3 timer.lpVtbl.onTimer(timer); timer.lpVtbl.release(timer); }
        expect_equal(view.lpVtbl.onKeyDown(view, 0, 6, 0), Vst3.kResultTrue);       // KEY_ESCAPE: the focus was still there
        expect_equal(view.lpVtbl.onKeyDown(view, 0, 6, 0), Vst3.kResultFalse);      // and now it's gone: the host's
    }
}

#scope_file

#if OS == .LINUX {
    // What the host's window got: key presses and releases, and the rest is dropped.
    drain :: (d: *void) -> presses: int, releases: int {
        H :: Key_Host;
        presses, releases := 0;
        H.x11.Sync(d, 0);
        while H.x11.Pending(d) {
            xe: H.X_Event;
            H.x11.NextEvent(d, *xe);
            if xe.type == H.X_KEY_PRESS presses += 1;
            if xe.type == H.X_KEY_RELEASE releases += 1;
        }
        return presses, releases;
    }

    input_focus :: (d: *void) -> u64 {
        H :: Key_Host;
        focus: u64;
        revert: s32;
        H.x11.GetInputFocus(d, *focus, *revert);
        return focus;
    }

    read_property :: (d: *void, window: u64, property: u64) -> string {
        H :: Key_Host;
        type: u64;
        format: s32;
        count, after: u64;
        data: *u8;
        if H.x11.GetWindowProperty(d, window, property, 0, 1024, 1, 0, *type, *format, *count, *after, *data) != 0 || !data return "";
        text := copy_temporary_string(.{cast(s64) count, data});
        H.x11.Free(data);
        return text;
    }
}

key_display :: () -> bool {
    #if OS == .LINUX {
        Posix :: #import "POSIX";
        return Posix.getenv("DISPLAY") != null;
    }
    return false;
}

key_in_ci :: () -> bool {
    #if OS != .WINDOWS {
        Posix :: #import "POSIX";
        return Posix.getenv("CI") != null;
    }
    return false;
}
