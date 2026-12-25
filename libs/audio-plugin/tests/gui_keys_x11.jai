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

        // A key that another program sent (send_event) and the editor doesn't use isn't sent on: no loop with a host
        // that forwards keys. Real keys are below, through XTest.
        send_key(plugin, 0x20);
        run_timers(plugin);
        presses, releases := drain(d);
        expect(presses == 0 && releases == 0, tprint("the host's window got % presses and % releases of a sent Space back", presses, releases));
        real_input_checks(plugin);
        drain(d);
        before := gain();
        send_key(plugin, 0xFF09);       // Tab
        send_key(plugin, 0xFF52);       // Up
        run_timers(plugin);
        presses, releases = drain(d);
        expect(presses == 0 && releases == 0, tprint("the host's window got % presses and % releases of keys the editor used", presses, releases));
        expect(below(abs(gain() - (before + 0.84)), 1.0e-6), tprint("after Tab and Up Gain is %, want % + 0.84", gain(), before));
        // Another window of the host's has X's focus, such as its main window.
        other := H.x11.CreateSimpleWindow(d, H.x11.RootWindow(d, 0), 300, 0, 50, 50, 0, 0, 0);
        H.x11.MapWindow(d, other);
        H.x11.Sync(d, 0);
        H.x11.SetInputFocus(d, other, H.X_REVERT_TO_PARENT, 0);
        H.x11.Sync(d, 0);

        // Enter opens the box for typing Gain's value, with the keyboard: typed through X's input method or
        // XLookupString, "-12" and Return set -12 dB and give the keyboard back to the window that had it.
        send_key(plugin, 0xFF0D);
        run_timers(plugin);
        expect_equal(input_focus(d), w.child);
        for u64.[0x2D, 0x31, 0x32] send_key(plugin, it);      // minus, 1, 2
        send_key(plugin, 0xFF0D);
        run_timers(plugin);
        expect(below(abs(gain() - -12), 1.0e-6), tprint("after typing -12 Gain is %", gain()));
        expect_equal(input_focus(d), other);
        // If that window is gone meanwhile, the host's window that holds the editor gets it.
        send_key(plugin, 0xFF0D);
        run_timers(plugin);
        expect_equal(input_focus(d), w.child);
        H.x11.DestroyWindow(d, other);
        H.x11.Sync(d, 0);
        send_key(plugin, 0xFF1B);       // Escape: no change
        run_timers(plugin);
        expect_equal(input_focus(d), w.parent);
        H.x11.SetInputFocus(d, w.parent, H.X_REVERT_TO_PARENT, 0);
        H.x11.Sync(d, 0);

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

        // STRING is Latin-1: "é" pasted in and copied again comes as the one byte E9; "€" has none, and STRING is
        // refused while UTF8_STRING gives it.
        send_mouse(plugin, .PRESS, 60, 84, 90000, state = 4);
        send_mouse(plugin, .RELEASE, 60, 84, 90010, state = 4);
        run_timers(plugin);
        expect(paste_from_host(plugin, "\xC3\xA9"), "no paste of é");
        send_key(plugin, 0x61, state = 4);
        send_key(plugin, 0x63, state = 4);
        run_timers(plugin);
        text, refused := ask_clipboard(plugin, H.X_XA_STRING);
        expect(!refused && text == "\xE9", tprint("STRING of é: % (refused %)", cast([] u8) text, refused));
        expect(paste_from_host(plugin, "\xE2\x82\xAC"), "no paste of €");
        send_key(plugin, 0x61, state = 4);
        send_key(plugin, 0x63, state = 4);
        run_timers(plugin);
        text, refused = ask_clipboard(plugin, H.X_XA_STRING);
        expect(refused && text == "", tprint("STRING of €: % (refused %)", cast([] u8) text, refused));
        text, refused = ask_clipboard(plugin, utf8);
        expect(!refused && text == "\xE2\x82\xAC", tprint("UTF8_STRING of €: % (refused %)", cast([] u8) text, refused));
        send_key(plugin, 0xFF1B);
        run_timers(plugin);
    }
}

#if OS == .LINUX {
    // The host's window owns CLIPBOARD with `text` (UTF8_STRING), and Ctrl-V in the editor asks for it.
    paste_from_host :: (plugin: Clap_Instance, text: string) -> answered: bool {
        H :: Key_Host;
        w := plugin.editor;
        d := w.display;
        clipboard := H.x11.InternAtom(d, "CLIPBOARD", 0);
        utf8 := H.x11.InternAtom(d, "UTF8_STRING", 0);
        H.x11.SetSelectionOwner(d, clipboard, w.parent, 0);
        H.x11.Sync(d, 0);
        send_key(plugin, 0x61, state = 4);
        send_key(plugin, 0x76, state = 4);
        for 1..20 {
            run_timers(plugin);
            while H.x11.Pending(d) {
                xe: H.X_Event;
                H.x11.NextEvent(d, *xe);
                if xe.type == H.X_SELECTION_REQUEST && H.x_event_long(*xe, 56) == utf8 {
                    requestor := H.x_event_long(*xe, 40);
                    p := H.x_event_long(*xe, 64);
                    H.x11.ChangeProperty(d, requestor, p, utf8, 8, H.X_PROP_MODE_REPLACE, text.data, cast(s32) text.count);
                    reply: H.X_Event;
                    reply.type = H.X_SELECTION_NOTIFY;
                    H.set_x_event_long(*reply, 32, requestor);
                    H.set_x_event_long(*reply, 40, clipboard);
                    H.set_x_event_long(*reply, 48, utf8);
                    H.set_x_event_long(*reply, 56, p);
                    H.x11.SendEvent(d, requestor, 0, 0, *reply);
                    H.x11.Sync(d, 0);
                    run_timers(plugin, 2);
                    return true;
                }
            }
        }
        return false;
    }

    // What the editor, owning CLIPBOARD, answers another client asking for `target`; `refused` if the property is None.
    ask_clipboard :: (plugin: Clap_Instance, target: u64) -> text: string, refused: bool {
        H :: Key_Host;
        w := plugin.editor;
        d := w.display;
        clipboard := H.x11.InternAtom(d, "CLIPBOARD", 0);
        property := H.x11.InternAtom(d, "TEST_HOST_PASTE", 0);
        H.x11.ConvertSelection(d, clipboard, target, property, w.parent, 0);
        H.x11.Sync(d, 0);
        for 1..20 {
            run_timers(plugin);
            while H.x11.Pending(d) {
                xe: H.X_Event;
                H.x11.NextEvent(d, *xe);
                if xe.type == H.X_SELECTION_NOTIFY {
                    if H.x_event_long(*xe, 56) == 0 return "", true;
                    return read_property(d, w.parent, property), false;
                }
            }
        }
        return "", true;
    }

    Host_Errors :: struct { host_display: *void; host: int; others: int; }
    host_errors: Host_Errors;
    host_error_handler :: (d: *void, event: *void) -> s32 #c_call {
        if d == host_errors.host_display host_errors.host += 1; else host_errors.others += 1;
        return 0;
    }
}

// A host that destroys its window before it closes the editor (which destroys the editor's window with it): the host
// lives on, whatever handler of X errors it has, and the editor closes cleanly. First with Xlib's own handler, which ends
// the process on any error that reaches it, while something is being typed; then with the host's own handler, which must
// see none of the editor's errors, stay installed, and still get the host's.
destroyed_parent_checks :: () {
    #if OS == .LINUX {
        H :: Key_Host;
        if !key_display() return;
        for with_handler: bool.[false, true] {
            library: Clap_Library;
            plugin := open_gain(*library);
            defer { close(*plugin); close(*library); }
            error := open_editor(plugin);
            expect_equal(error, "");
            if error return;
            g := gui_extension(plugin);
            w := plugin.editor;
            d := w.display;
            run_timers(plugin, 2);
            host_errors = .{host_display = d};
            if with_handler H.x11.SetErrorHandler(cast(*void) host_error_handler);
            installed := H.x11.SetErrorHandler(null);
            H.x11.SetErrorHandler(installed);
            if !with_handler {
                send_key(plugin, 0xFF09);
                send_key(plugin, 0xFF0D);       // typing Gain's value, with X's focus
                run_timers(plugin);
            }
            H.x11.DestroyWindow(d, w.parent);
            H.x11.Sync(d, 0);
            // Before the editor has read the DestroyNotify: a new scale resizes and redraws its window, which is gone.
            g.set_scale(plugin.plugin, 1.5);
            run_timers(plugin, 3);
            g.set_scale(plugin.plugin, 1);
            g.hide(plugin.plugin);
            g.destroy(plugin.plugin);
            now := H.x11.SetErrorHandler(null);
            H.x11.SetErrorHandler(now);
            expect(now == installed, tprint("the error handler was % and is % after the editor closed", installed, now));
            if with_handler {
                expect_equal(host_errors.others, 0);
                H.x11.MapWindow(d, w.parent);       // the host's own mistake: its handler hears it
                H.x11.Sync(d, 0);
                expect_equal(host_errors.host, 1);
                H.x11.SetErrorHandler(null);        // Xlib's again
            }
            H.x11.CloseDisplay(d);
            plugin.state.editor = .{};
        }
    }
}

#if OS == .LINUX {
    // Real input through XTest, as a user's: the host's window has X's focus and the pointer is over the editor, so X
    // gives the editor the keys. Gain is left at -9 dB.
    real_input_checks :: (plugin: Clap_Instance) {
        H :: Key_Host;
        w := plugin.editor;
        d := w.display;
        if !load_xtest() {
            expect(!key_in_ci(), "no libXtst in CI");
            print("keyboard_editor_checks: real input skipped, no libXtst\n");
            return;
        }
        gain :: () -> float64 #expand { v := param_value(plugin, GAIN_PARAM); return v; }
        H.x11.SetInputFocus(d, w.parent, H.X_REVERT_TO_PARENT, 0);
        pointer_to(d, w.child, 60, 84);
        run_timers(plugin);
        drain(d);
        // Space, unused, reaches the host's window once, down and up.
        tap(plugin, 0x20);
        presses, releases := drain(d);
        expect(presses == 1 && releases == 1, tprint("the host's window got % presses and % releases of Space", presses, releases));
        // A Ctrl-click over the knob takes X's focus with the pointer inside, which gives the editor's window a FocusOut
        // of detail NotifyPointer: typing goes on through it.
        ctrl := H.x11.KeysymToKeycode(d, 0xFFE3);
        xtest.FakeKeyEvent(d, ctrl, 1, 0);
        xtest.FakeButtonEvent(d, 1, 1, 0);
        xtest.FakeButtonEvent(d, 1, 0, 0);
        xtest.FakeKeyEvent(d, ctrl, 0, 0);
        H.x11.Sync(d, 0);
        run_timers(plugin, 2);
        for u64.[0x2D, 0x39, 0xFF0D] tap(plugin, it);       // "-9" and Return
        expect(below(abs(gain() - -9), 1.0e-6), tprint("after a Ctrl-click and typing -9 Gain is %", gain()));
        expect_equal(input_focus(d), w.parent);
        drain(d);
        // A used key whose release went elsewhere: Tab and Up down over the editor, the pointer out, Up up (to the host's
        // window), the pointer back, Escape. The next Up isn't used, and both its down and its up reach the host.
        tap(plugin, 0xFF09);
        up := H.x11.KeysymToKeycode(d, 0xFF52);
        xtest.FakeKeyEvent(d, up, 1, 0);
        H.x11.Sync(d, 0);
        run_timers(plugin);
        pointer_to(d, w.child, 500, 500);
        xtest.FakeKeyEvent(d, up, 0, 0);
        H.x11.Sync(d, 0);
        run_timers(plugin);
        pointer_to(d, w.child, 60, 84);
        run_timers(plugin);
        tap(plugin, 0xFF1B);
        drain(d);
        tap(plugin, 0xFF52);
        presses, releases = drain(d);
        expect(presses == 1 && releases == 1, tprint("the host's window got % presses and % releases of an unused Up after a lost release", presses, releases));
        pointer_to(d, w.child, 500, 500);
    }

    // The pointer at (x, y) of `window`, through XTest.
    pointer_to :: (d: *void, window: u64, x: s32, y: s32) {
        H :: Key_Host;
        root := H.x11.RootWindow(d, 0);
        rx, ry: s32;
        child: u64;
        H.x11.TranslateCoordinates(d, window, root, x, y, *rx, *ry, *child);
        xtest.FakeMotionEvent(d, -1, rx, ry, 0);
        H.x11.Sync(d, 0);
    }

    // A key down and up through XTest, to whichever window X gives it, and the plugin's timers.
    tap :: (plugin: Clap_Instance, keysym: u64) {
        H :: Key_Host;
        d := plugin.editor.display;
        code := H.x11.KeysymToKeycode(d, keysym);
        xtest.FakeKeyEvent(d, code, 1, 0);
        xtest.FakeKeyEvent(d, code, 0, 0);
        H.x11.Sync(d, 0);
        run_timers(plugin);
    }

    Xtest :: struct {
        tried, loaded: bool;
        FakeKeyEvent: (d: *void, keycode: u32, is_press: s32, delay: u64) -> s32 #c_call;
        FakeButtonEvent: (d: *void, button: u32, is_press: s32, delay: u64) -> s32 #c_call;
        FakeMotionEvent: (d: *void, screen: s32, x: s32, y: s32, delay: u64) -> s32 #c_call;
    }
    xtest: Xtest;

    load_xtest :: () -> bool {
        if xtest.tried return xtest.loaded;
        xtest.tried = true;
        Posix :: #import "POSIX";
        lib := Posix.dlopen("libXtst.so.6", Posix.RTLD_NOW | Posix.RTLD_LOCAL);
        if !lib return false;
        xtest.FakeKeyEvent = cast(type_of(xtest.FakeKeyEvent)) Posix.dlsym(lib, "XTestFakeKeyEvent");
        xtest.FakeButtonEvent = cast(type_of(xtest.FakeButtonEvent)) Posix.dlsym(lib, "XTestFakeButtonEvent");
        xtest.FakeMotionEvent = cast(type_of(xtest.FakeMotionEvent)) Posix.dlsym(lib, "XTestFakeMotionEvent");
        xtest.loaded = xtest.FakeKeyEvent != null && xtest.FakeButtonEvent != null && xtest.FakeMotionEvent != null;
        return xtest.loaded;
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
        if timer for 1..3 timer.lpVtbl.onTimer(timer);
        defer if timer timer.lpVtbl.release(timer);
        expect_equal(view.lpVtbl.onKeyDown(view, 0, 6, 0), Vst3.kResultTrue);       // KEY_ESCAPE: the focus was still there
        expect_equal(view.lpVtbl.onKeyDown(view, 0, 6, 0), Vst3.kResultFalse);      // and now it's gone: the host's
        // A host repeating a down and losing the up: the latest down decides. Enter after Tab is used; five repeats; then,
        // with nothing focused, Enter's down and up are the host's.
        view.lpVtbl.onKeyDown(view, 0, 2, 0);
        for 1..5 view.lpVtbl.onKeyDown(view, 0, 12, 0);
        view.lpVtbl.onKeyDown(view, 0, 6, 0);
        expect_equal(view.lpVtbl.onKeyDown(view, 0, 12, 0), Vst3.kResultFalse);
        expect_equal(view.lpVtbl.onKeyUp(view, 0, 12, 0), Vst3.kResultFalse);
        // Real keys with the pointer over the editor go to the host's window by X, now that the host gives the editor
        // its keys: the window doesn't take them.
        if load_xtest() {
            d := window.display;
            H.x11.SelectInput(d, window.parent, H.X_KEY_PRESS_MASK | H.X_KEY_RELEASE_MASK);
            H.x11.SetInputFocus(d, window.parent, H.X_REVERT_TO_PARENT, 0);
            pointer_to(d, child, 60, 84);
            drain(d);
            code := H.x11.KeysymToKeycode(d, 0x20);
            xtest.FakeKeyEvent(d, code, 1, 0);
            xtest.FakeKeyEvent(d, code, 0, 0);
            H.x11.Sync(d, 0);
            if timer for 1..3 timer.lpVtbl.onTimer(timer);
            presses, releases := drain(d);
            expect(presses == 1 && releases == 1, tprint("VST3: the host's window got % presses and % releases of Space over the editor", presses, releases));
            pointer_to(d, child, 500, 500);
        }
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
