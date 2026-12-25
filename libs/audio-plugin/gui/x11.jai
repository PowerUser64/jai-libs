// The few Xlib calls an editor needs, loaded with dlopen when an editor first opens, so a plugin doesn't link
// libX11 and still loads in a host or test with no X server. Layouts are Xlib's on LP64 (Linux x64 and arm64).

X11 :: struct {
    loaded: bool;
    tried: bool;
    OpenDisplay: (name: *u8) -> *void #c_call;
    CloseDisplay: (d: *void) -> s32 #c_call;
    DefaultScreen: (d: *void) -> s32 #c_call;
    DefaultVisual: (d: *void, screen: s32) -> *void #c_call;
    DefaultDepth: (d: *void, screen: s32) -> s32 #c_call;
    DefaultGC: (d: *void, screen: s32) -> *void #c_call;
    RootWindow: (d: *void, screen: s32) -> u64 #c_call;
    CreateSimpleWindow: (d: *void, parent: u64, x: s32, y: s32, w: u32, h: u32, border_width: u32, border: u64, background: u64) -> u64 #c_call;
    DestroyWindow: (d: *void, w: u64) -> s32 #c_call;
    MapWindow: (d: *void, w: u64) -> s32 #c_call;
    UnmapWindow: (d: *void, w: u64) -> s32 #c_call;
    ResizeWindow: (d: *void, w: u64, width: u32, height: u32) -> s32 #c_call;
    SelectInput: (d: *void, w: u64, mask: s64) -> s32 #c_call;
    Pending: (d: *void) -> s32 #c_call;
    NextEvent: (d: *void, event: *X_Event) -> s32 #c_call;
    SendEvent: (d: *void, w: u64, propagate: s32, mask: s64, event: *X_Event) -> s32 #c_call;
    Flush: (d: *void) -> s32 #c_call;
    Sync: (d: *void, discard: s32) -> s32 #c_call;
    CreateImage: (d: *void, visual: *void, depth: u32, format: s32, offset: s32, data: *u8, w: u32, h: u32, pad: s32, bytes_per_line: s32) -> *void #c_call;
    PutImage: (d: *void, drawable: u64, gc: *void, image: *void, sx: s32, sy: s32, dx: s32, dy: s32, w: u32, h: u32) -> s32 #c_call;
    QueryTree: (d: *void, w: u64, root: *u64, parent: *u64, children: **u64, count: *u32) -> s32 #c_call;
    Free: (p: *void) -> s32 #c_call;
    // For the scale (scale.jai), and for tests standing in for xrdb and an XSETTINGS manager.
    ResourceManagerString: (d: *void) -> *u8 #c_call;
    InternAtom: (d: *void, name: *u8, only_if_exists: s32) -> u64 #c_call;
    GetSelectionOwner: (d: *void, selection: u64) -> u64 #c_call;
    SetSelectionOwner: (d: *void, selection: u64, owner: u64, time: u64) -> s32 #c_call;
    GetWindowProperty: (d: *void, w: u64, property: u64, offset: s64, length: s64, delete: s32, req_type: u64, actual_type: *u64, actual_format: *s32, count: *u64, bytes_after: *u64, data: **u8) -> s32 #c_call;
    ChangeProperty: (d: *void, w: u64, property: u64, type: u64, format: s32, mode: s32, data: *u8, count: s32) -> s32 #c_call;
    DeleteProperty: (d: *void, w: u64, property: u64) -> s32 #c_call;
    SetErrorHandler: (handler: *void) -> *void #c_call;
    TranslateCoordinates: (d: *void, from: u64, to: u64, x: s32, y: s32, to_x: *s32, to_y: *s32, child: *u64) -> s32 #c_call;
    GetGeometry: (d: *void, drawable: u64, root: *u64, x: *s32, y: *s32, w: *u32, h: *u32, border: *u32, depth: *u32) -> s32 #c_call;
    // The keyboard: an input method (XIM) for typed text, with XLookupString where there's none, and the focus.
    OpenIM: (d: *void, db: *void, res_name: *u8, res_class: *u8) -> *void #c_call;
    CloseIM: (im: *void) -> s32 #c_call;
    // XCreateIC is variadic: declared here with the arguments the editor passes, three name and value pairs and the
    // null at the end, which x64 and arm64 Linux pass as they would to a function with these fixed arguments (and no
    // floating-point ones, so x64's %al count doesn't matter).
    CreateIC: (im: *void, n1: *u8, v1: s64, n2: *u8, v2: u64, n3: *u8, v3: u64, end: *void) -> *void #c_call;
    DestroyIC: (ic: *void) #c_call;
    SetICFocus: (ic: *void) #c_call;
    UnsetICFocus: (ic: *void) #c_call;
    FilterEvent: (event: *X_Event, w: u64) -> s32 #c_call;
    utf8LookupString: (ic: *void, event: *X_Event, buffer: *u8, bytes: s32, keysym: *u64, status: *s32) -> s32 #c_call;
    LookupString: (event: *X_Event, buffer: *u8, bytes: s32, keysym: *u64, compose: *void) -> s32 #c_call;
    SetInputFocus: (d: *void, w: u64, revert_to: s32, time: u64) -> s32 #c_call;
    GetInputFocus: (d: *void, w: *u64, revert_to: *s32) -> s32 #c_call;
    KeysymToKeycode: (d: *void, keysym: u64) -> u8 #c_call;
    // The clipboard (the CLIPBOARD selection).
    ConvertSelection: (d: *void, selection: u64, target: u64, property: u64, requestor: u64, time: u64) -> s32 #c_call;
}

x11: X11;

// An XEvent: a union of 24 longs. The fields the editor reads are at the same offsets in XButtonEvent and
// XMotionEvent: window at 32, time at 56, x and y at 64 and 68, button at 84.
X_Event :: struct {
    type: s32;
    pad: [188] u8;
}

X_KEY_PRESS :: 2;
X_KEY_RELEASE :: 3;
X_DESTROY_NOTIFY :: 17;
X_STRUCTURE_NOTIFY_MASK :: 1 << 17;
X_LEAVE_NOTIFY :: 8;
X_FOCUS_OUT :: 10;
X_SELECTION_CLEAR :: 29;
X_SELECTION_REQUEST :: 30;
X_SELECTION_NOTIFY :: 31;
X_KEY_PRESS_MASK :: 1 << 0;
X_KEY_RELEASE_MASK :: 1 << 1;
X_LEAVE_WINDOW_MASK :: 1 << 5;
X_FOCUS_CHANGE_MASK :: 1 << 21;
X_XA_ATOM :: 4;
X_REVERT_TO_PARENT :: 2;
X_BUTTON_PRESS :: 4;
X_BUTTON_RELEASE :: 5;
X_MOTION_NOTIFY :: 6;
X_EXPOSE :: 12;
X_PROPERTY_NOTIFY :: 28;

X_EXPOSURE_MASK :: 1 << 15;
X_BUTTON_PRESS_MASK :: 1 << 2;
X_BUTTON_RELEASE_MASK :: 1 << 3;
X_POINTER_MOTION_MASK :: 1 << 6;
X_ZPIXMAP :: 2;
X_PROPERTY_CHANGE_MASK :: 1 << 22;
X_XA_STRING :: 31;
X_PROP_MODE_REPLACE :: 0;

// A PropertyNotify's atom, at 40.
x_event_atom :: (e: *X_Event) -> u64 { return (cast(*u64) ((cast(*u8) e) + 40)).*; }

x_event_window :: (e: *X_Event) -> u64 { return (cast(*u64) ((cast(*u8) e) + 32)).*; }
x_event_time :: (e: *X_Event) -> u64 { return (cast(*u64) ((cast(*u8) e) + 56)).*; }
x_event_x :: (e: *X_Event) -> s32 { return (cast(*s32) ((cast(*u8) e) + 64)).*; }
x_event_y :: (e: *X_Event) -> s32 { return (cast(*s32) ((cast(*u8) e) + 68)).*; }
x_event_button :: (e: *X_Event) -> u32 { return (cast(*u32) ((cast(*u8) e) + 84)).*; }
// A key or button event's modifier state (80) and a key event's keycode (84, where a button event has its button).
x_event_state :: (e: *X_Event) -> u32 { return (cast(*u32) ((cast(*u8) e) + 80)).*; }
// A long of an event at a byte offset, for the selection events' fields.
x_event_long :: (e: *X_Event, offset: int) -> u64 { return (cast(*u64) ((cast(*u8) e) + offset)).*; }
set_x_event_long :: (e: *X_Event, offset: int, v: u64) { (cast(*u64) ((cast(*u8) e) + offset)).* = v; }

// A key event as Xlib lays it out, for sending: what a test uses to stand in for a keyboard.
make_x_key_event :: (type: s32, window: u64, keycode: u32, state: u32, time: u64 = 0) -> X_Event {
    e := make_x_event(type, window, 0, 0, 0, time);
    b := cast(*u8) *e;
    (cast(*u32) (b + 80)).* = state;
    (cast(*u32) (b + 84)).* = keycode;
    (cast(*s32) (b + 88)).* = 1;                    // same_screen
    return e;
}

// A button or motion event as Xlib lays it out, for sending: what a test uses to stand in for a mouse.
make_x_event :: (type: s32, window: u64, x: int, y: int, button: u32 = 0, time: u64 = 0) -> X_Event {
    e: X_Event;
    e.type = type;
    b := cast(*u8) *e;
    (cast(*s32) (b + 16)).* = 1;                    // send_event
    (cast(*u64) (b + 32)).* = window;
    (cast(*u64) (b + 56)).* = time;
    (cast(*s32) (b + 64)).* = cast(s32) x;
    (cast(*s32) (b + 68)).* = cast(s32) y;
    if type == X_BUTTON_PRESS || type == X_BUTTON_RELEASE {
        (cast(*u32) (b + 84)).* = button;
        (cast(*s32) (b + 88)).* = 1;                // same_screen
    } else {
        (cast(*s32) (b + 88)).* = 1;
    }
    return e;
}

// Loads libX11 once. False if there is none.
load_x11 :: () -> bool {
    if x11.tried return x11.loaded;
    x11.tried = true;
    Posix :: #import "POSIX";
    lib := Posix.dlopen("libX11.so.6", Posix.RTLD_NOW | Posix.RTLD_LOCAL);
    if !lib return false;
    ok := true;
    get :: (lib: *void, name: string, ok: *bool) -> *void #expand {
        p := Posix.dlsym(lib, temp_c_string(name));
        if !p ok.* = false;
        return p;
    }
    info := type_info(X11);
    for info.members {
        if it.type.type != .PROCEDURE continue;
        p := get(lib, tprint("X%", it.name), *ok);
        (cast(**void) ((cast(*u8) *x11) + it.offset_in_bytes)).* = p;
    }
    x11.loaded = ok;
    return ok;
}
