// The editor's window on Linux: an X11 child of the host's window, on the editor's own display connection. X has no
// callbacks into the plugin, so a host's timer (CLAP's timer-support, VST3's IRunLoop) calls
// [poll_window], which handles what X has queued and redraws.

#load "x11.jai";

Native_Window :: struct {
    display: *void;
    window: u64;
    parent: u64;
    gc: *void;
    visual: *void;
    depth: s32;
    image: *void;           // an XImage over the canvas's pixels
    image_w: int;
    image_h: int;
    image_data: *void;      // the pixels it was made over: the canvas's, until a scale change makes new ones
    // Where a change of scale shows (scale.jai): the root's RESOURCE_MANAGER and the XSETTINGS manager's settings.
    root: u64;
    settings_window: u64;
    resource_atom: u64;
    settings_atom: u64;
}

// Opens the editor in `parent`, an X11 window id. False if there's no X server or library.
open_window :: (e: *Editor, parent: *void) -> bool {
    if e.window.display return true;
    if !load_x11() return false;
    d := x11.OpenDisplay(null);
    if !d return false;
    w := *e.window;
    w.display = d;
    screen := x11.DefaultScreen(d);
    w.visual = x11.DefaultVisual(d, screen);
    w.depth = x11.DefaultDepth(d, screen);
    w.gc = x11.DefaultGC(d, screen);
    w.parent = cast(u64) parent;
    if !w.parent w.parent = x11.RootWindow(d, screen);
    pw, ph := physical_size(e);
    w.window = x11.CreateSimpleWindow(d, w.parent, 0, 0, cast(u32) pw, cast(u32) ph, 0, 0, e.ui.theme.background);
    x11.SelectInput(d, w.window, X_EXPOSURE_MASK | X_BUTTON_PRESS_MASK | X_BUTTON_RELEASE_MASK | X_POINTER_MOTION_MASK);
    x11.MapWindow(d, w.window);
    watch_scale(w);
    render(e);
    blit(e);
    return true;
}

close_window :: (e: *Editor) {
    w := *e.window;
    if !w.display return;
    drop_image(w);
    x11.DestroyWindow(w.display, w.window);
    x11.CloseDisplay(w.display);
    w.* = .{};
}

// Shows or hides the window, as a host asks.
show_window :: (e: *Editor, show: bool) {
    w := *e.window;
    if !w.display return;
    if show x11.MapWindow(w.display, w.window); else x11.UnmapWindow(w.display, w.window);
    x11.Flush(w.display);
}

// After a scale change: the window takes the canvas's new size.
resize_window :: (e: *Editor) {
    w := *e.window;
    if !w.display return;
    pw, ph := physical_size(e);
    x11.ResizeWindow(w.display, w.window, cast(u32) pw, cast(u32) ph);
    drop_image(w);
    blit(e);
}

// Handles X's queued events, one widget pass each, and redraws if a value changed elsewhere. On the main thread.
poll_window :: (e: *Editor) {
    w := *e.window;
    if !w.display return;
    drew := false;
    scale_changed := false;
    while x11.Pending(w.display) {
        xe: X_Event;
        x11.NextEvent(w.display, *xe);
        if xe.type == X_PROPERTY_NOTIFY {
            window := x_event_window(*xe);
            atom := x_event_atom(*xe);
            if (window == w.root && atom == w.resource_atom) || (window == w.settings_window && atom == w.settings_atom) scale_changed = true;
            continue;
        }
        if x_event_window(*xe) != w.window continue;
        ev: Ui_Event;
        ev.x = x_event_x(*xe) / e.scale;
        ev.y = x_event_y(*xe) / e.scale;
        ev.time_ms = cast(s64) x_event_time(*xe);
        if xe.type == {
            case X_BUTTON_PRESS;
                b := x_event_button(*xe);
                if b == 1      ev.kind = .PRESS;
                else if b == 3 ev.kind = .MENU;
                else if b == 4 { ev.kind = .WHEEL; ev.wheel = 1; }
                else if b == 5 { ev.kind = .WHEEL; ev.wheel = -1; }
                else continue;
            case X_BUTTON_RELEASE;
                if x_event_button(*xe) != 1 continue;
                ev.kind = .RELEASE;
            case X_MOTION_NOTIFY;
                ev.kind = .MOVE;
            case X_EXPOSE;
                e.dirty = true;
                continue;
            case;
                continue;
        }
        render(e, *ev);
        drew = true;
    }
    if scale_changed {
        system_scale_changed(e);
        drew = true;
    }
    if e.dirty || values_changed(e) { render(e); drew = true; }
    if drew || !w.image blit(e);
}

#scope_file

// Asks X for PropertyNotify on the root window (xrdb changing Xft.dpi) and on the XSETTINGS manager's window, so
// poll_window sees the scale change. A manager that starts later isn't watched.
watch_scale :: (w: *Native_Window) {
    d := w.display;
    w.root = x11.RootWindow(d, 0);
    w.resource_atom = x11.InternAtom(d, "RESOURCE_MANAGER", 0);
    w.settings_atom = x11.InternAtom(d, "_XSETTINGS_SETTINGS", 0);
    x11.SelectInput(d, w.root, X_PROPERTY_CHANGE_MASK);
    w.settings_window = xsettings_owner(d);
    if w.settings_window {
        old := x11.SetErrorHandler(cast(*void) ignore_x_error_window);
        x11.SelectInput(d, w.settings_window, X_PROPERTY_CHANGE_MASK);
        x11.Sync(d, 0);
        x11.SetErrorHandler(old);
    }
}

ignore_x_error_window :: (d: *void, event: *void) -> s32 #c_call { return 0; }

blit :: (e: *Editor) {
    w := *e.window;
    if !w.image || w.image_w != e.canvas.width || w.image_h != e.canvas.height || w.image_data != e.canvas.pixels.data {
        drop_image(w);
        w.image = x11.CreateImage(w.display, w.visual, cast(u32) w.depth, X_ZPIXMAP, 0, cast(*u8) e.canvas.pixels.data, cast(u32) e.canvas.width, cast(u32) e.canvas.height, 32, cast(s32) (e.canvas.width * 4));
        w.image_w = e.canvas.width;
        w.image_h = e.canvas.height;
        w.image_data = e.canvas.pixels.data;
    }
    if !w.image return;
    x11.PutImage(w.display, w.window, w.gc, w.image, 0, 0, 0, 0, cast(u32) e.canvas.width, cast(u32) e.canvas.height);
    x11.Flush(w.display);
}

// Frees the XImage but not the pixels, which are the canvas's: XDestroyImage (the image's own destroy_image, at
// offset 96 of an XImage) would free its data too, so the data pointer (at 16) is cleared first.
drop_image :: (w: *Native_Window) {
    if !w.image return;
    (cast(**void) ((cast(*u8) w.image) + 16)).* = null;
    destroy := (cast(*(image: *void) -> s32 #c_call) ((cast(*u8) w.image) + 96)).*;
    destroy(w.image);
    w.image = null;
}
