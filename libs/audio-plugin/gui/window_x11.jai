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
    // The keyboard and the clipboard.
    im: *void;              // the input method, if the X server's locale has one
    ic: *void;
    clipboard_atom: u64;
    utf8_atom: u64;
    targets_atom: u64;
    paste_atom: u64;        // the property a paste arrives in
    last_time: u64;         // the latest event's time, for the selection calls
    focus_before: u64;      // the window that had X's keyboard focus before the editor took it for typing
    gone: bool;             // the window was destroyed by someone else, as when a host destroys its own first: no more requests for it
}

// X errors and a host's windows. Xlib's default error handler ends the process, and a host that destroys its window
// before it closes the editor destroys the editor's window with it, so the editor's next request for it is an error
// that would take the host down. Two things stop that:
// - Each call into this file that talks to X runs under [X_Guard]: an error handler of its own, installed for the call
//   and put back after it, with an XSync before that so the call's errors come while it's there. It takes only errors
//   of the editor's own display connection and hands any other to the handler that was there (the host's, or Xlib's),
//   so a host's handler is never replaced for longer than the editor's own call, and never loses its own errors. The
//   handler is process-wide, but Xlib calls it only while the editor's call is reading its own connection.
// - The window asks for StructureNotify, so its DestroyNotify says it's gone, and an error about it says so too; then
//   the editor makes no more requests for it, and closing it just closes the connection.
// The errors are ignored, not shown: the editor can do nothing else about a window that isn't there.
X_Guard :: struct {
    active: bool;
    previous: *void;            // the handler before this call's
    outer_display: *void;       // an enclosing guard's, for guards inside guards of other editors
    outer_previous: *void;
}

x_guard_display: *void;         // the display whose errors the guard takes, while a call runs
x_guard_previous: *void;        // the handler that was there before
x_guard_bad_resource: u64;      // the resource of the last error taken: the editor's window tells it's gone

begin_x_guard :: (w: *Native_Window) -> X_Guard {
    g: X_Guard;
    if !w.display || x_guard_display == w.display return g;      // already guarded, by the call that called this one
    g.active = true;
    x_guard_bad_resource = 0;
    g.outer_display, g.outer_previous = x_guard_display, x_guard_previous;
    g.previous = x11.SetErrorHandler(cast(*void) x_guard_handler);
    x_guard_display = w.display;
    x_guard_previous = g.previous;
    return g;
}

// `sync` false when the connection is already closed.
end_x_guard :: (w: *Native_Window, g: X_Guard, sync := true) {
    if !g.active return;
    if sync && w.display {
        x11.Sync(w.display, 0);
        if x_guard_bad_resource && x_guard_bad_resource == w.window w.gone = true;
    }
    x_guard_bad_resource = 0;
    x11.SetErrorHandler(g.previous);
    x_guard_display, x_guard_previous = g.outer_display, g.outer_previous;
}

x_guard_handler :: (d: *void, event: *void) -> s32 #c_call {
    if d && d == x_guard_display {
        x_guard_bad_resource = (cast(*u64) ((cast(*u8) event) + 16)).*;     // XErrorEvent's resourceid
        return 0;
    }
    if x_guard_previous return (cast(#type (d: *void, event: *void) -> s32 #c_call) x_guard_previous)(d, event);
    return 0;
}

// What the editor's window asks X for, besides the keys, which it gives up once a host sends keys itself (VST3).
WINDOW_EVENTS :: X_EXPOSURE_MASK | X_BUTTON_PRESS_MASK | X_BUTTON_RELEASE_MASK | X_POINTER_MOTION_MASK | X_LEAVE_WINDOW_MASK | X_FOCUS_CHANGE_MASK | X_STRUCTURE_NOTIFY_MASK;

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
    guard := begin_x_guard(w);
    pw, ph := physical_size(e);
    w.window = x11.CreateSimpleWindow(d, w.parent, 0, 0, cast(u32) pw, cast(u32) ph, 0, 0, e.ui.theme.background);
    x11.SelectInput(d, w.window, WINDOW_EVENTS | X_KEY_PRESS_MASK | X_KEY_RELEASE_MASK);
    x11.MapWindow(d, w.window);
    // A parent that isn't a window (or is gone already): no editor, and no error for the host.
    x11.Sync(d, 0);
    if x_guard_bad_resource {
        end_x_guard(w, guard);
        x11.CloseDisplay(d);
        w.* = .{};
        return false;
    }
    watch_scale(w);
    // An input method for typed text (compose sequences, dead keys, IMEs), if there is one.
    w.im = x11.OpenIM(d, null, null, null);
    if w.im {
        XIM_PREEDIT_NOTHING :: 0x0008;
        XIM_STATUS_NOTHING :: 0x0400;
        w.ic = x11.CreateIC(w.im, "inputStyle".data, XIM_PREEDIT_NOTHING | XIM_STATUS_NOTHING, "clientWindow".data, w.window, "focusWindow".data, w.window, null);
    }
    w.clipboard_atom = x11.InternAtom(d, "CLIPBOARD", 0);
    w.utf8_atom = x11.InternAtom(d, "UTF8_STRING", 0);
    w.targets_atom = x11.InternAtom(d, "TARGETS", 0);
    w.paste_atom = x11.InternAtom(d, "JAI_AUDIO_PLUGIN_PASTE", 0);
    render(e);
    blit(e);
    end_x_guard(w, guard);
    return true;
}

close_window :: (e: *Editor) {
    w := *e.window;
    if !w.display return;
    guard := begin_x_guard(w);
    drop_image(w);
    if w.ic x11.DestroyIC(w.ic);
    if w.im x11.CloseIM(w.im);
    if !w.gone x11.DestroyWindow(w.display, w.window);
    x11.Sync(w.display, 0);         // this call's errors, while the guard is there
    end_x_guard(w, guard, sync = false);
    x11.CloseDisplay(w.display);
    w.* = .{};
}

// Shows or hides the window, as a host asks.
show_window :: (e: *Editor, show: bool) {
    w := *e.window;
    if !w.display || w.gone return;
    guard := begin_x_guard(w);
    defer end_x_guard(w, guard);
    if show x11.MapWindow(w.display, w.window); else x11.UnmapWindow(w.display, w.window);
}

// After a scale change: the window takes the canvas's new size.
resize_window :: (e: *Editor) {
    w := *e.window;
    if !w.display || w.gone return;
    guard := begin_x_guard(w);
    defer end_x_guard(w, guard);
    pw, ph := physical_size(e);
    x11.ResizeWindow(w.display, w.window, cast(u32) pw, cast(u32) ph);
    drop_image(w);
    blit(e);
}

// Handles X's queued events, one widget pass each, and redraws if a value changed elsewhere. On the main thread.
poll_window :: (e: *Editor) {
    w := *e.window;
    if !w.display return;
    guard := begin_x_guard(w);
    defer end_x_guard(w, guard);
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
        if xe.type == X_DESTROY_NOTIFY && x_event_long(*xe, 40) == w.window { w.gone = true; continue; }
        if w.gone continue;
        if w.ic && x11.FilterEvent(*xe, 0) continue;     // the input method's
        if x_event_window(*xe) != w.window continue;
        if xe.type == {
            case X_KEY_PRESS; #through;
            case X_KEY_RELEASE;
                w.last_time = x_event_time(*xe);
                if !e.keys_from_host key_event(e, *xe);
                drew = true;
                continue;
            case X_FOCUS_OUT;
                // Only a real change: not the focus moving with a grab (mode, at 40, not NotifyNormal), and not the detail
                // (at 44) NotifyInferior, NotifyPointer, NotifyPointerRoot or NotifyDetailNone, which X sends the window
                // under the pointer when the focus comes to the editor itself.
                mode := (cast(*s32) ((cast(*u8) *xe) + 40)).*;
                detail := (cast(*s32) ((cast(*u8) *xe) + 44)).*;
                real := detail == 0 || detail == 1 || detail == 3 || detail == 4;    // Ancestor, Virtual, Nonlinear, NonlinearVirtual
                if mode == 0 && real && e.has_keyboard {
                    fe := Ui_Event.{kind = .FOCUS_OUT};
                    render(e, *fe);
                    drew = true;
                }
                continue;
            case X_SELECTION_REQUEST;
                answer_selection_request(e, *xe);
                continue;
            case X_SELECTION_NOTIFY;
                if pasted(e, *xe) drew = true;
                continue;
            case X_SELECTION_CLEAR;
                continue;
        }
        ev: Ui_Event;
        ev.x = x_event_x(*xe) / e.scale;
        ev.y = x_event_y(*xe) / e.scale;
        ev.time_ms = cast(s64) x_event_time(*xe);
        if xe.type == {
            case X_BUTTON_PRESS;
                w.last_time = x_event_time(*xe);
                ev.modifiers = x_modifiers(x_event_state(*xe));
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
            case X_LEAVE_NOTIFY;
                ev.kind = .LEAVE;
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

#scope_module

// Takes the keyboard for typing, or gives it back to the host's window. X reports an error for a window that isn't
// showing, which is ignored.
window_keyboard :: (e: *Editor, wanted: bool) {
    w := *e.window;
    if !w.display || w.gone return;
    guard := begin_x_guard(w);
    defer end_x_guard(w, guard);
    old := x11.SetErrorHandler(cast(*void) ignore_x_error_window);
    focus: u64;
    revert: s32;
    x11.GetInputFocus(w.display, *focus, *revert);
    if wanted {
        // Remembered to give back: not None (0) or PointerRoot (1).
        w.focus_before = ifx focus > 1 && focus != w.window then focus else cast(u64) 0;
        x11.SetInputFocus(w.display, w.window, X_REVERT_TO_PARENT, w.last_time);
        if w.ic x11.SetICFocus(w.ic);
    } else {
        if w.ic x11.UnsetICFocus(w.ic);
        if focus == w.window {
            // Back to the window that had it, or, if that's gone, the host's window.
            if w.focus_before {
                x11.SetInputFocus(w.display, w.focus_before, X_REVERT_TO_PARENT, w.last_time);
                x11.Sync(w.display, 0);
                x11.GetInputFocus(w.display, *focus, *revert);
            }
            if focus == w.window x11.SetInputFocus(w.display, w.parent, X_REVERT_TO_PARENT, w.last_time);
        }
        w.focus_before = 0;
    }
    x11.Sync(w.display, 0);
    x11.SetErrorHandler(old);
}

// The host gives the keys now: the window stops asking X for them, so X gives those that reach it to the host's window.
window_keys_from_host :: (e: *Editor) {
    w := *e.window;
    if !w.display || w.gone return;
    guard := begin_x_guard(w);
    defer end_x_guard(w, guard);
    x11.SelectInput(w.display, w.window, WINDOW_EVENTS);
    x11.Flush(w.display);
}

// Owns the CLIPBOARD selection, so other programs can paste what the editor copied, while it's open.
window_set_clipboard :: (e: *Editor) {
    w := *e.window;
    if !w.display || w.gone return;
    guard := begin_x_guard(w);
    defer end_x_guard(w, guard);
    x11.SetSelectionOwner(w.display, w.clipboard_atom, w.window, w.last_time);
    x11.Flush(w.display);
}

// The editor's own copy if it owns the selection; otherwise asks the owner for it, which comes as a SelectionNotify.
window_get_clipboard :: (e: *Editor) -> string, bool {
    w := *e.window;
    if !w.display || w.gone return e.clipboard, true;
    guard := begin_x_guard(w);
    defer end_x_guard(w, guard);
    owner := x11.GetSelectionOwner(w.display, w.clipboard_atom);
    if owner == w.window return e.clipboard, true;
    if !owner return "", true;
    x11.ConvertSelection(w.display, w.clipboard_atom, w.utf8_atom, w.paste_atom, w.window, w.last_time);
    x11.Flush(w.display);
    return "", false;
}

#scope_export

// The keysym's Key, and the X modifier state's modifiers.
x_key :: (keysym: u64) -> Key {
    if keysym == 0x20 return .SPACE;
    if (keysym >= 0x30 && keysym <= 0x39) || (keysym >= 0x41 && keysym <= 0x5A) return cast(Key) keysym;
    if keysym >= 0x61 && keysym <= 0x7A return cast(Key) (keysym - 32);
    if keysym >= 0xFFBE && keysym <= 0xFFC9 return cast(Key) (cast(u64) Key.F1 + keysym - 0xFFBE);
    if keysym == {
        case 0xFF08; return .BACKSPACE;
        case 0xFF09; #through;
        case 0xFE20; return .TAB;                           // ISO_Left_Tab: Shift-Tab
        case 0xFF0D; #through;
        case 0xFF8D; return .ENTER;                         // and the keypad's
        case 0xFF1B; return .ESCAPE;
        case 0xFFFF; #through;
        case 0xFF9F; return .DELETE;
        case 0xFF51; #through;
        case 0xFF96; return .LEFT;
        case 0xFF52; #through;
        case 0xFF97; return .UP;
        case 0xFF53; #through;
        case 0xFF98; return .RIGHT;
        case 0xFF54; #through;
        case 0xFF99; return .DOWN;
        case 0xFF50; #through;
        case 0xFF95; return .HOME;
        case 0xFF57; #through;
        case 0xFF9C; return .END;
        case 0xFF55; #through;
        case 0xFF9A; return .PAGE_UP;
        case 0xFF56; #through;
        case 0xFF9B; return .PAGE_DOWN;
        case 0xFF63; #through;
        case 0xFF9E; return .INSERT;
    }
    return .OTHER;
}

x_modifiers :: (state: u32) -> Key_Modifiers {
    m: Key_Modifiers;
    if state & 1    m |= .SHIFT;
    if state & 4    m |= .CONTROL;
    if state & 8    m |= .ALT;          // Mod1
    if state & 0x40 m |= .SUPER;        // Mod4
    return m;
}

// The character a keysym types, for when there's no input method: Latin-1 is its own code, and keysyms from
// 0x1000000 are Unicode plus that. Others, 0.
keysym_character :: (keysym: u64) -> u32 {
    if (keysym >= 0x20 && keysym <= 0x7E) || (keysym >= 0xA0 && keysym <= 0xFF) return cast(u32) keysym;
    if keysym >= 0x1000100 && keysym <= 0x110FFFF return cast(u32) (keysym - 0x1000000);
    return 0;
}

#scope_file

// A key down or up: to the widgets, and back to the host's window if they don't use it.
key_event :: (e: *Editor, xe: *X_Event) {
    w := *e.window;
    down := xe.type == X_KEY_PRESS;
    buffer: [64] u8;
    keysym: u64;
    n: s32;
    if down && w.ic {
        XLOOKUP_CHARS :: 2;
        XLOOKUP_BOTH :: 4;
        status: s32;
        n = x11.utf8LookupString(w.ic, xe, buffer.data, buffer.count, *keysym, *status);
        if status != XLOOKUP_CHARS && status != XLOOKUP_BOTH n = 0;
    } else {
        x11.LookupString(xe, buffer.data, buffer.count, *keysym, null);
        n = 0;
        if down {
            c := keysym_character(keysym);
            if c n = cast(s32) utf8_encode(c, buffer.data);
        }
    }
    modifiers := x_modifiers(x_event_state(xe));
    text := ifx n > 0 && !(modifiers & (.CONTROL | .SUPER)) then string.{n, buffer.data} else "";
    used := editor_key(e, down, x_key(keysym), modifiers, text, cast(s64) x_event_time(xe));
    // A key that X made is sent on to the host's window, as if the editor weren't there. One that another program sent
    // (send_event, at 16) isn't, so a host that gives the editor keys that way can't have them come back to it for ever.
    synthetic := (cast(*s32) ((cast(*u8) xe) + 16)).* != 0;
    if !used && w.parent && !synthetic {
        copy := xe.*;
        set_x_event_long(*copy, 32, w.parent);
        old := x11.SetErrorHandler(cast(*void) ignore_x_error_window);
        x11.SendEvent(w.display, w.parent, 1, ifx down then X_KEY_PRESS_MASK else X_KEY_RELEASE_MASK, *copy);
        x11.Sync(w.display, 0);
        x11.SetErrorHandler(old);
    }
}

// Another program asks for what the editor copied: UTF8_STRING or STRING, or the list of those (TARGETS).
answer_selection_request :: (e: *Editor, xe: *X_Event) {
    w := *e.window;
    requestor := x_event_long(xe, 40);
    selection := x_event_long(xe, 48);
    target := x_event_long(xe, 56);
    property := x_event_long(xe, 64);
    time := x_event_long(xe, 72);
    if !property property = target;     // an old client
    if selection != w.clipboard_atom property = 0;
    else if target == w.targets_atom {
        targets: [3] u64;       // format 32 is an array of longs
        targets[0], targets[1], targets[2] = w.targets_atom, w.utf8_atom, X_XA_STRING;
        x11.ChangeProperty(w.display, requestor, property, X_XA_ATOM, 32, X_PROP_MODE_REPLACE, cast(*u8) targets.data, 3);
    } else if target == w.utf8_atom {
        x11.ChangeProperty(w.display, requestor, property, target, 8, X_PROP_MODE_REPLACE, e.clipboard.data, cast(s32) e.clipboard.count);
    } else if target == X_XA_STRING {
        // STRING is Latin-1 (ICCCM): refused for text that has characters past U+00FF.
        latin1, ok := utf8_to_latin1(e.clipboard);
        if ok x11.ChangeProperty(w.display, requestor, property, target, 8, X_PROP_MODE_REPLACE, latin1.data, cast(s32) latin1.count);
        else property = 0;
    } else {
        property = 0;
    }
    reply: X_Event;
    reply.type = X_SELECTION_NOTIFY;
    set_x_event_long(*reply, 32, requestor);
    set_x_event_long(*reply, 40, selection);
    set_x_event_long(*reply, 48, target);
    set_x_event_long(*reply, 56, property);
    set_x_event_long(*reply, 64, time);
    old := x11.SetErrorHandler(cast(*void) ignore_x_error_window);
    x11.SendEvent(w.display, requestor, 0, 0, *reply);
    x11.Sync(w.display, 0);
    x11.SetErrorHandler(old);
}

// What a paste asked for has come: typed into the field being typed into. Whether it did anything.
pasted :: (e: *Editor, xe: *X_Event) -> bool {
    w := *e.window;
    if x_event_long(xe, 56) != w.paste_atom return false;     // refused: the property is None
    type: u64;
    format: s32;
    count, after: u64;
    data: *u8;
    if x11.GetWindowProperty(w.display, w.window, w.paste_atom, 0, TEXT_FIELD_CAPACITY, 1, 0, *type, *format, *count, *after, *data) != 0 return false;
    defer if data x11.Free(data);
    if !data || format != 8 || (type != w.utf8_atom && type != X_XA_STRING) return false;
    text := string.{cast(s64) count, data};
    if type == X_XA_STRING {
        // Latin-1, as ICCCM says: to UTF-8.
        out := cast(*u8) talloc(2 * text.count);
        n := 0;
        for text n += utf8_encode(it, out + n);
        text = .{n, out};
    }
    editor_text(e, text);
    return true;
}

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
    if w.gone return;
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
