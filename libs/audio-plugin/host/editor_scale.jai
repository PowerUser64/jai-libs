// What a test needs to check an editor's scale through real windows on X11: a bare parent window for a VST 2 or
// VST3 editor, the size of a window, and standing in for xrdb (the root's RESOURCE_MANAGER property, which holds
// Xft.dpi) and for an XSETTINGS manager (which holds Xft/DPI). Linux only; elsewhere there's nothing here.

#if OS == .LINUX {
    // A top-level window of `w` by `h` for an editor to open in, on a display of its own. Close with
    // [close_host_window].
    open_host_window :: (w: u32, h: u32) -> Host_Editor_Window, error: string {
        if !load_x11() return .{}, "no libX11";
        d := x11.OpenDisplay(null);
        if !d return .{}, "no X display (set DISPLAY, or run under xvfb-run)";
        screen := x11.DefaultScreen(d);
        parent := x11.CreateSimpleWindow(d, x11.RootWindow(d, screen), 0, 0, w, h, 0, 0, 0);
        x11.MapWindow(d, parent);
        x11.Sync(d, 0);
        return .{d, parent, 0}, "";
    }

    close_host_window :: (window: *Host_Editor_Window) {
        if !window.display return;
        x11.DestroyWindow(window.display, window.parent);
        x11.CloseDisplay(window.display);
        window.* = .{};
    }

    // The editor's window: the parent's first child, or 0. Remembered in `window.child`.
    find_editor_child :: (window: *Host_Editor_Window) -> u64 {
        x11.Sync(window.display, 0);
        root, up: u64;
        children: *u64;
        count: u32;
        x11.QueryTree(window.display, window.parent, *root, *up, *children, *count);
        window.child = ifx count >= 1 then children[0] else 0;
        if children x11.Free(children);
        return window.child;
    }

    // A window's size in pixels, as the X server has it.
    x_window_size :: (d: *void, window: u64) -> width: u32, height: u32 {
        x11.Sync(d, 0);
        root: u64;
        x, y: s32;
        w, h, border, depth: u32;
        if !x11.GetGeometry(d, window, *root, *x, *y, *w, *h, *border, *depth) return 0, 0;
        return w, h;
    }

    // The root window's RESOURCE_MANAGER property, as xrdb sets it: "" removes it. Displays opened after this see
    // it; open ones get a PropertyNotify. The connection stays open: an X server with no clients left resets, which
    // clears the root's properties (Xvfb does, without -noreset).
    set_x_resources :: (text: string) {
        d := resources_display();
        if !d return;
        atom := x11.InternAtom(d, "RESOURCE_MANAGER", 0);
        root := x11.RootWindow(d, 0);
        if text x11.ChangeProperty(d, root, atom, X_XA_STRING, 8, X_PROP_MODE_REPLACE, text.data, cast(s32) text.count);
        else x11.DeleteProperty(d, root, atom);
        x11.Sync(d, 0);
    }

    // The RESOURCE_MANAGER property as it is, in temporary storage, to put back after a test.
    get_x_resources :: () -> string {
        d := resources_display();
        if !d return "";
        type: u64;
        format: s32;
        count, after: u64;
        data: *u8;
        atom := x11.InternAtom(d, "RESOURCE_MANAGER", 0);
        if x11.GetWindowProperty(d, x11.RootWindow(d, 0), atom, 0, 0x7FFFFFF, 0, 0, *type, *format, *count, *after, *data) != 0 || !data return "";
        result := copy_temporary_string(string.{cast(int) count, data});
        x11.Free(data);
        return result;
    }

    resources_display :: () -> *void {
        if !kept_display && load_x11() kept_display = x11.OpenDisplay(null);
        return kept_display;
    }
    kept_display: *void;

    // An XSETTINGS manager for screen 0, as a settings daemon is: it owns the _XSETTINGS_S0 selection with a window
    // whose _XSETTINGS_SETTINGS property holds the settings. Stop it with [stop_xsettings_manager].
    Xsettings_Manager :: struct {
        display: *void;
        window: u64;
        property: u64;
    }

    start_xsettings_manager :: (settings: [] u8) -> Xsettings_Manager, ok: bool {
        if !load_x11() return .{}, false;
        d := x11.OpenDisplay(null);
        if !d return .{}, false;
        m: Xsettings_Manager;
        m.display = d;
        m.window = x11.CreateSimpleWindow(d, x11.RootWindow(d, 0), 0, 0, 1, 1, 0, 0, 0);
        m.property = x11.InternAtom(d, "_XSETTINGS_SETTINGS", 0);
        set_xsettings(*m, settings);
        x11.SetSelectionOwner(d, x11.InternAtom(d, "_XSETTINGS_S0", 0), m.window, 0);
        x11.Sync(d, 0);
        return m, x11.GetSelectionOwner(d, x11.InternAtom(d, "_XSETTINGS_S0", 0)) == m.window;
    }

    set_xsettings :: (m: *Xsettings_Manager, settings: [] u8) {
        x11.ChangeProperty(m.display, m.window, m.property, m.property, 8, X_PROP_MODE_REPLACE, settings.data, cast(s32) settings.count);
        x11.Sync(m.display, 0);
    }

    stop_xsettings_manager :: (m: *Xsettings_Manager) {
        if !m.display return;
        x11.SetSelectionOwner(m.display, x11.InternAtom(m.display, "_XSETTINGS_S0", 0), 0, 0);
        x11.DestroyWindow(m.display, m.window);
        x11.CloseDisplay(m.display);
        m.* = .{};
    }
}

#if OS == .MACOS {
    // The scale the editor's view draws at (its jaiScale method) and its window's backingScaleFactor.
    editor_view_scales :: (instance: Clap_Instance) -> drawn: float64, backing: float64 {
        w := instance.editor;
        drawn := ifx w.child then send_f64(w.child, "jaiScale") else 0.0;
        backing := ifx w.window then send_f64(w.window, "backingScaleFactor") else 0.0;
        return drawn, backing;
    }
}
