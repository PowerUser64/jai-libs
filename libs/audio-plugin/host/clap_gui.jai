// The test host's side of CLAP's gui extension: a parent window for the editor, the host's timers, synthetic mouse
// input, and params.flush to collect the editor's edits. Linux (X11), Windows (Win32) and macOS (Cocoa).

#if OS == .LINUX {
    #load "../gui/x11.jai";

    Host_Editor_Window :: struct {
        display: *void;
        parent: u64;
        child: u64;
    }
}
else #if OS == .WINDOWS {
    #load "../gui/win32.jai";

    Host_Editor_Window :: struct {
        parent: HWND;
        child: HWND;
    }

    host_parent_proc :: (hwnd: HWND, message: u32, wparam: u64, lparam: s64) -> s64 #c_call {
        return DefWindowProcW(hwnd, message, wparam, lparam);
    }
    host_class_registered: bool;
}
else #if OS == .MACOS {
    #load "../gui/cocoa.jai";

    Host_Editor_Window :: struct {
        window: *void;      // an NSWindow
        parent: *void;      // its content view
        child: *void;       // the editor's view
    }

    // What a test needs from AppKit: an application object, so windows can be made.
    host_application_ready: bool;
    ensure_application :: () {
        if host_application_ready return;
        send(cls("NSApplication"), "sharedApplication");
        host_application_ready = true;
    }

    // A mouse event as AppKit makes one, at `p` in the window's coordinates.
    make_ns_mouse_event :: (window: *void, type: u64, p: NS_Point, time_s: float64) -> *void {
        f := cast(#type (r: *void, s: *void, type: u64, location: NS_Point, flags: u64, time: float64, window_number: s64, graphics_context: *void, event_number: s64, clicks: s64, pressure: float32) -> *void #c_call) cast(*void) objc_msgSend;
        number := cast(s64) send(window, "windowNumber");
        return f(cls("NSEvent"), sel("mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:"), type, p, 0, time_s, number, null, 0, 1, 1);
    }

    run_loop_for :: (seconds: float64) {
        f := cast(#type (r: *void, s: *void, t: float64) -> *void #c_call) cast(*void) objc_msgSend;
        until := f(cls("NSDate"), sel("dateWithTimeIntervalSinceNow:"), seconds);
        send(send(cls("NSRunLoop"), "currentRunLoop"), "runUntilDate:", until);
    }
}
else {
    Host_Editor_Window :: struct { handle: *void; }
}

host_gui := C.clap_host_gui.{
    resize_hints_changed = (host: *C.clap_host) #c_call {},
    request_resize = (host: *C.clap_host, w: u32, h: u32) -> bool #c_call {
        s := cast(*Clap_Instance_State) host.host_data;
        s.resize_requests += 1;
        s.resize_width = w;
        s.resize_height = h;
        return false;
    },
    request_show = (host: *C.clap_host) -> bool #c_call { return false; },
    request_hide = (host: *C.clap_host) -> bool #c_call { return false; },
    closed = (host: *C.clap_host, was_destroyed: bool) #c_call {},
};

host_timer_support := C.clap_host_timer_support.{
    register_timer = (host: *C.clap_host, period_ms: u32, id: *C.clap_id) -> bool #c_call {
        s := cast(*Clap_Instance_State) host.host_data;
        if s.timer_count >= s.timers.count return false;
        new_id := cast(u32) (s.timer_count + 1);
        s.timers[s.timer_count] = .{new_id, period_ms};
        s.timer_count += 1;
        id.* = new_id;
        return true;
    },
    unregister_timer = (host: *C.clap_host, id: C.clap_id) -> bool #c_call {
        s := cast(*Clap_Instance_State) host.host_data;
        for 0..s.timer_count - 1 if s.timers[it].id == id { s.timers[it] = s.timers[s.timer_count - 1]; s.timer_count -= 1; return true; }
        return false;
    },
};

// The plugin's gui extension, or null.
gui_extension :: (instance: Clap_Instance) -> *C.clap_plugin_gui {
    return cast(*C.clap_plugin_gui) instance.plugin.get_extension(instance.plugin, C.CLAP_EXT_GUI.data);
}

// Creates the plugin's embedded editor in a window of the host's, and shows it. The error is temporary text.
open_editor :: (instance: Clap_Instance) -> error: string {
    g := gui_extension(instance);
    if !g return "the plugin has no gui extension";
    #if OS == .LINUX {
        api := C.CLAP_WINDOW_API_X11;
        if !g.is_api_supported(instance.plugin, api.data, false) return "the plugin doesn't support an embedded X11 editor";
        if !load_x11() return "no libX11";
        d := x11.OpenDisplay(null);
        if !d return "no X display (set DISPLAY, or run under xvfb-run)";
        if !g.create(instance.plugin, api.data, false) { x11.CloseDisplay(d); return "gui.create failed"; }
        w, h: u32;
        if !g.get_size(instance.plugin, *w, *h) { x11.CloseDisplay(d); return "gui.get_size failed"; }
        screen := x11.DefaultScreen(d);
        parent := x11.CreateSimpleWindow(d, x11.RootWindow(d, screen), 0, 0, w, h, 0, 0, 0);
        x11.MapWindow(d, parent);
        x11.Sync(d, 0);
        window: C.clap_window;
        window.api = api.data;
        window.x11 = parent;
        if !g.set_parent(instance.plugin, *window) { x11.CloseDisplay(d); return "gui.set_parent failed"; }
        g.show(instance.plugin);
        x11.Sync(d, 0);
        // The editor's window is the parent's one child.
        root, up: u64;
        children: *u64;
        count: u32;
        x11.QueryTree(d, parent, *root, *up, *children, *count);
        child := ifx count >= 1 then children[0] else 0;
        if children x11.Free(children);
        if !child { x11.CloseDisplay(d); return "the editor made no child window"; }
        instance.state.editor = .{d, parent, child};
        return "";
    } else #if OS == .WINDOWS {
        api := C.CLAP_WINDOW_API_WIN32;
        if !g.is_api_supported(instance.plugin, api.data, false) return "the plugin doesn't support an embedded Win32 editor";
        if !host_class_registered {
            c: W_WNDCLASSEXW;
            c.cbSize = size_of(W_WNDCLASSEXW);
            c.lpfnWndProc = host_parent_proc;
            c.lpszClassName = wide("JaiAudioPluginTestHost");
            if !RegisterClassExW(*c) return "can't register the host's window class";
            host_class_registered = true;
        }
        if !g.create(instance.plugin, api.data, false) return "gui.create failed";
        w, h: u32;
        if !g.get_size(instance.plugin, *w, *h) return "gui.get_size failed";
        parent := CreateWindowExW(0, wide("JaiAudioPluginTestHost"), wide("test host"), WS_OVERLAPPEDWINDOW | WS_VISIBLE, 0, 0, cast(s32) w + 40, cast(s32) h + 60, null, null, null, null);
        if !parent return "can't make the host's window";
        window: C.clap_window;
        window.api = api.data;
        window.win32 = parent;
        if !g.set_parent(instance.plugin, *window) { DestroyWindow(parent); return "gui.set_parent failed"; }
        g.show(instance.plugin);
        child := GetWindow(parent, GW_CHILD);
        if !child { DestroyWindow(parent); return "the editor made no child window"; }
        instance.state.editor = .{parent, child};
        return "";
    } else #if OS == .MACOS {
        api := C.CLAP_WINDOW_API_COCOA;
        if !g.is_api_supported(instance.plugin, api.data, false) return "the plugin doesn't support an embedded Cocoa editor";
        ensure_application();
        if !g.create(instance.plugin, api.data, false) return "gui.create failed";
        w, h: u32;
        if !g.get_size(instance.plugin, *w, *h) return "gui.get_size failed";
        init := cast(#type (r: *void, s: *void, rect: NS_Rect, style: u64, backing: u64, defer_: s8) -> *void #c_call) cast(*void) objc_msgSend;
        window := init(send(cls("NSWindow"), "alloc"), sel("initWithContentRect:styleMask:backing:defer:"), .{.{100, 100}, .{cast(float64) w, cast(float64) h}}, 1, 2, 0);
        if !window return "can't make an NSWindow";
        send(window, "orderFront:", null);
        parent := send(window, "contentView");
        window_ref: C.clap_window;
        window_ref.api = api.data;
        window_ref.cocoa = parent;
        if !g.set_parent(instance.plugin, *window_ref) { send(window, "close"); return "gui.set_parent failed"; }
        g.show(instance.plugin);
        subviews := send(parent, "subviews");
        child := ifx subviews then send(subviews, "firstObject") else null;
        if !child { send(window, "close"); return "the editor added no view"; }
        instance.state.editor = .{window, parent, child};
        return "";
    } else {
        return "the test host can't open editors on this platform";
    }
}

// Runs the plugin's timers `times` times, as a host's event loop would, with `ms` milliseconds between.
run_timers :: (instance: Clap_Instance, times := 1, ms := 5) {
    t := cast(*C.clap_plugin_timer_support) instance.plugin.get_extension(instance.plugin, C.CLAP_EXT_TIMER_SUPPORT.data);
    if !t return;
    for 1..times {
        #if OS == .LINUX if instance.editor.display x11.Sync(instance.editor.display, 0);
        for 0..instance.timer_count - 1 t.on_timer(instance.plugin, instance.timers[it].id);
        #if OS == .WINDOWS {
            // The editor's own timer and paints come through the thread's message queue.
            msg: W_MSG;
            while PeekMessageW(*msg, null, 0, 0, PM_REMOVE) { TranslateMessage(*msg); DispatchMessageW(*msg); }
        }
        #if OS == .MACOS {
            if instance.editor.child send(instance.editor.child, "display");
            run_loop_for(ms / 1000.0);
        } else {
            if ms sleep_milliseconds(cast(s32) ms);
        }
    }
}

// Mouse input to the editor, at (x, y) in its pixels: as a window system delivers it. `button` 1 is the left button.
Mouse :: enum u8 { PRESS; MOVE; RELEASE; WHEEL_UP; WHEEL_DOWN; }

// `state` is X's modifier state (Shift 1, Control 4, Mod1 8), on Linux only.
send_mouse :: (instance: Clap_Instance, what: Mouse, x: int, y: int, time_ms: u64 = 0, state: u32 = 0) {
    #if OS == .LINUX {
        w := instance.editor;
        if !w.display return;
        e: X_Event;
        if what == {
            case .PRESS;      e = make_x_event(X_BUTTON_PRESS, w.child, x, y, 1, time_ms);
            case .RELEASE;    e = make_x_event(X_BUTTON_RELEASE, w.child, x, y, 1, time_ms);
            case .MOVE;       e = make_x_event(X_MOTION_NOTIFY, w.child, x, y, 0, time_ms);
            case .WHEEL_UP;   e = make_x_event(X_BUTTON_PRESS, w.child, x, y, 4, time_ms);
            case .WHEEL_DOWN; e = make_x_event(X_BUTTON_PRESS, w.child, x, y, 5, time_ms);
        }
        (cast(*u32) ((cast(*u8) *e) + 80)).* = state;
        mask := ifx what == .MOVE then X_POINTER_MOTION_MASK else ifx what == .RELEASE then X_BUTTON_RELEASE_MASK else X_BUTTON_PRESS_MASK;
        x11.SendEvent(w.display, w.child, 0, mask, *e);
        x11.Sync(w.display, 0);
    } else #if OS == .WINDOWS {
        w := instance.editor;
        if !w.child return;
        if what == {
            case .PRESS;   SendMessageW(w.child, WM_LBUTTONDOWN, MK_LBUTTON, make_lparam(x, y));
            case .RELEASE; SendMessageW(w.child, WM_LBUTTONUP, 0, make_lparam(x, y));
            case .MOVE;    SendMessageW(w.child, WM_MOUSEMOVE, MK_LBUTTON, make_lparam(x, y));
            case .WHEEL_UP; #through;
            case .WHEEL_DOWN;
                p := W_POINT.{cast(s32) x, cast(s32) y};
                ClientToScreen(w.child, *p);
                delta: u64 = cast(u64) (ifx what == .WHEEL_UP then 120 else 0xFF88);   // -120 as a 16-bit word
                SendMessageW(w.child, WM_MOUSEWHEEL, delta << 16, make_lparam(p.x, p.y));
        }
    } else #if OS == .MACOS {
        w := instance.editor;
        if !w.child return;
        // AppKit's window coordinates count up from the bottom; (x, y) count down from the top, in points.
        frame_h := send_frame_height(w.child);
        p := NS_Point.{cast(float64) x, frame_h - y};
        if what == .WHEEL_UP || what == .WHEEL_DOWN {
            // No public way to make a scroll event with a delta; the wheel is checked on Linux and Windows.
            return;
        }
        type: u64 = cast(u64) (ifx what == .PRESS then 1 else ifx what == .RELEASE then 2 else 6);   // NSEventTypeLeftMouseDown, Up, Dragged
        e := make_ns_mouse_event(w.window, type, p, time_ms / 1000.0);
        selector := ifx what == .PRESS then "mouseDown:" else ifx what == .RELEASE then "mouseUp:" else "mouseDragged:";
        send(w.child, selector, e);
    }
}

#if OS == .MACOS {
    send_frame_height :: (view: *void) -> float64 { return send_for_rect(view, "frame").size.height; }
}

// Calls params.flush with no input, collecting what the plugin sends into `received`, as a host does when the
// plugin asks while it isn't processing. With `queued`, it gets the queued events as well, and they're used up.
#if OS == .LINUX {
    // A key going down and up in the editor's window, as X would send it with the keyboard's focus there: `keysym`
    // such as 0xFF09 for Tab or 0x61 for a, `state` X's modifier state (Shift 1, Control 4).
    send_key :: (instance: Clap_Instance, keysym: u64, state: u32 = 0, time_ms: u64 = 0, down := true, up := true) {
        w := instance.editor;
        if !w.display return;
        code := x11.KeysymToKeycode(w.display, keysym);
        if down {
            e := make_x_key_event(X_KEY_PRESS, w.child, code, state, time_ms);
            x11.SendEvent(w.display, w.child, 0, X_KEY_PRESS_MASK, *e);
        }
        if up {
            e := make_x_key_event(X_KEY_RELEASE, w.child, code, state, time_ms);
            x11.SendEvent(w.display, w.child, 0, X_KEY_RELEASE_MASK, *e);
        }
        x11.Sync(w.display, 0);
    }
}

flush_params :: (instance: Clap_Instance, queued := false) {
    if !instance.params_extension return;
    in := C.clap_input_events.{
        ctx = instance.state,
        size = (l: *C.clap_input_events) -> u32 #c_call { return cast(u32) (cast(*Clap_Instance_State) l.ctx).queued.count; },
        get = (l: *C.clap_input_events, i: u32) -> *C.clap_event_header #c_call { return *(cast(*Clap_Instance_State) l.ctx).queued[i].header; },
    };
    if !queued in = .{ctx = null, size = (l: *C.clap_input_events) -> u32 #c_call { return 0; }, get = (l: *C.clap_input_events, i: u32) -> *C.clap_event_header #c_call { return null; }};
    if queued sort_events(instance.state.queued);
    defer if queued instance.state.queued.count = 0;
    out := C.clap_output_events.{ctx = instance.state, try_push = collect_out_event};
    instance.state.received.count = 0;
    instance.params_extension.flush(instance.plugin, *in, *out);
}

// Hides and destroys the editor, and closes the host's window.
close_editor :: (instance: Clap_Instance) {
    g := gui_extension(instance);
    if g { g.hide(instance.plugin); g.destroy(instance.plugin); }
    #if OS == .LINUX {
        w := instance.editor;
        if w.display {
            x11.DestroyWindow(w.display, w.parent);
            x11.CloseDisplay(w.display);
        }
    } else #if OS == .WINDOWS {
        if instance.editor.parent DestroyWindow(instance.editor.parent);
    } else #if OS == .MACOS {
        if instance.editor.window send(instance.editor.window, "close");
    }
    instance.state.editor = .{};
}
