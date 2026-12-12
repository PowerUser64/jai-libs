// Where an editor's scale comes from, in the order of [decide_scale]:
// 1. The user's own choice, on Linux and Windows: user_scale.jai.
// 2. The host's: CLAP's gui.set_scale, VST3's IPlugViewContentScaleSupport::setContentScaleFactor, LV2's ui:scaleFactor option.
// 3. The system's, which the adapters ask when the editor is made, again when it opens in the host's window, and whenever the platform
//    says the scale changed while it's open.
// When the scale changes the size of an open editor, they ask the host for the new one (CLAP request_resize, VST3
// IPlugFrame::resizeView, LV2 ui:resize). A host that resizes the window itself scales the contents: see [take_window_size].
//
// From the system:
// - **X11** (Linux, and XWayland): [detect_x11_scale] on what the X server and environment say. The DPI is the
//   `Xft.dpi` resource (the root window's RESOURCE_MANAGER property, which XResourceManagerString gives and xrdb
//   sets), else `Xft/DPI` from the XSETTINGS manager (in 1024ths of a dot per inch), else 96; the scale is the DPI
//   over 96. Then, if `GDK_SCALE` (an integer) or `GDK_DPI_SCALE` is set, the scale is multiplied by both, as GTK
//   scales its windows by the first and its text's DPI by the second; else, if `QT_SCALE_FACTOR` is set, by that, as
//   Qt does on top of the screen's own factor. GTK's and Qt's aren't multiplied together: a desktop that exports both
//   for its two toolkits means one scale. X11 has no per-monitor scale, so this is one value for every screen.
//   If none of them says anything but 1, and no DPI is set at all, it's a guess from the monitor: [scale_from_monitor]. That's for desktops
//   where the compositor leaves X11 windows alone and tells them nothing, as Hyprland does with force_zero_scaling.
// - **Windows**: `GetDpiForWindow` of the host's window over 96, which is the DPI in that window's awareness
//   context, so it's right whether the host is per-monitor aware, system aware (the system DPI) or unaware (96, and
//   Windows stretches the host's whole window). Without a window yet, `GetDpiForSystem`.
// - **macOS**: the window's `backingScaleFactor`. The view's size stays in points; the canvas is that many times
//   larger, so it's drawn at the screen's own pixels.

#scope_file
#import "String";
#scope_export

Scale_Source :: enum u8 {
    DEFAULT;        // nothing said otherwise: 1
    HOST;           // the host's explicit scale
    XFT_DPI;        // X11: the Xft.dpi resource
    XSETTINGS;      // X11: Xft/DPI from the XSETTINGS manager
    GDK_ENV;        // X11: GDK_SCALE and GDK_DPI_SCALE, on top of the DPI
    QT_ENV;         // X11: QT_SCALE_FACTOR, on top of the DPI
    MONITOR;        // X11: a guess from the monitor's pixels and millimetres
    WINDOWS_DPI;    // Windows: GetDpiForWindow or GetDpiForSystem
    BACKING;        // macOS: backingScaleFactor
    USER;           // the user's own choice: user_scale.jai
    WINDOW;         // the size that the host, or the user dragging, gave the window
}

// What [detect_x11_scale] reads, so it can be given made-up values. Strings are as the system has them, "" for none.
X11_Scale_Inputs :: struct {
    resources: string;          // XResourceManagerString's text: lines of `name: value`
    xsettings: [] u8;           // the XSETTINGS manager's _XSETTINGS_SETTINGS property, as bytes
    gdk_scale: string;          // the environment's GDK_SCALE, GDK_DPI_SCALE and QT_SCALE_FACTOR
    gdk_dpi_scale: string;
    qt_scale_factor: string;
    monitor: X11_Monitor;       // the one that the editor is on, or will be
}

// A monitor as RandR describes it: its size in pixels, and in millimetres, or 0.
X11_Monitor :: struct { width: int; height: int; mm_width: int; mm_height: int; }

// The scale X11 and the environment give, and which of them gave it. See the top of this file for the order.
detect_x11_scale :: (in: X11_Scale_Inputs) -> scale: float64, source: Scale_Source {
    source := Scale_Source.XFT_DPI;
    dpi := xft_dpi_from_resources(in.resources);
    if dpi <= 0 { dpi = xft_dpi_from_xsettings(in.xsettings); source = .XSETTINGS; }
    if dpi <= 0 { dpi = 96; source = .DEFAULT; }
    scale := dpi / 96;
    // With no DPI set, a 1 from the environment says no more than nothing does: many Wayland desktops export GDK_SCALE=1.
    guess := ifx source == .DEFAULT then scale_from_monitor(in.monitor) else 1.0;
    gdk_scale, has_gdk_scale := parse_whole_scale(in.gdk_scale);
    gdk_dpi, has_gdk_dpi := parse_scale(in.gdk_dpi_scale);
    if has_gdk_scale || has_gdk_dpi {
        if has_gdk_scale scale *= gdk_scale;
        if has_gdk_dpi scale *= gdk_dpi;
        if scale == 1 && guess > 1 return guess, .MONITOR;
        return scale, .GDK_ENV;
    }
    qt, has_qt := parse_scale(in.qt_scale_factor);
    if has_qt && !(qt == 1 && guess > 1) return scale * qt, .QT_ENV;
    if guess > 1 return guess, .MONITOR;
    return scale, source;
}

// A whole scale for a monitor: its dots per inch over 96, rounded, and at least 1. So 1 up to 143 dots per inch, which holds 1080p at 24
// inches (92) and 1440p at 27 (109), and 2 for 4K at 27 (163). 1 as well if the size isn't known or can't be right. It's a guess, as the
// right scale depends on the eyes and the distance: a user can choose another, see user_scale.jai.
scale_from_monitor :: (m: X11_Monitor) -> float64 {
    if m.width <= 0 || m.height <= 0 || m.mm_width <= 0 || m.mm_height <= 0 return 1;
    x := m.width * 25.4 / m.mm_width;
    y := m.height * 25.4 / m.mm_height;
    // Some monitors and projectors give their shape, such as 160 by 90, or nonsense. Then the two differ much, or are far too high.
    if x > y * 1.25 || y > x * 1.25 || x > 400 return 1;
    return clamp(floor((x + y) / 2 / 96 + 0.5), 1, 4);
}

// The value of `Xft.dpi` in a resource manager string, or 0. A tight `Xft.dpi` wins over the loose `Xft*dpi`, which
// wins over `*dpi`; of the same name, the last. `!` starts a comment.
xft_dpi_from_resources :: (text: string) -> float64 {
    best_rank := 0;
    best: float64;
    rest := text;
    while rest.count {
        line := rest;
        newline := find_index_from_left(rest, #char "\n");
        if newline >= 0 { line = slice(rest, 0, newline); rest = slice(rest, newline + 1, rest.count - newline - 1); }
        else rest = "";
        colon := find_index_from_left(line, #char ":");
        if colon < 0 continue;
        name := trim(slice(line, 0, colon));
        rank := ifx name == "Xft.dpi" then 3 else ifx name == "Xft*dpi" then 2 else ifx name == "*dpi" then 1 else 0;
        if rank == 0 || rank < best_rank continue;
        value, ok := parse_scale(trim(slice(line, colon + 1, line.count - colon - 1)));
        if !ok continue;
        best_rank = rank;
        best = value;
    }
    return best;
}

// The `Xft/DPI` integer in an XSETTINGS property, as dots per inch, or 0 if it isn't there, is -1 (the default), or
// the bytes are malformed. The layout is the XSETTINGS specification's: a byte order (0 LSB first, 1 MSB first),
// three unused bytes, a serial, a count, then the settings, each a type (0 integer, 1 string, 2 color), an unused
// byte, the name's length, the name padded to 4 bytes, a serial, and the value.
xft_dpi_from_xsettings :: (bytes: [] u8) -> float64 {
    if bytes.count < 12 || bytes[0] > 1 return 0;
    big := bytes[0] == 1;
    u16_at :: (at: int) -> u32 #expand {
        a := cast(u32) bytes[at]; b := cast(u32) bytes[at + 1];
        return ifx big then (a << 8) | b else (b << 8) | a;
    }
    u32_at :: (at: int) -> u32 #expand {
        a := cast(u32) bytes[at]; b := cast(u32) bytes[at + 1]; c := cast(u32) bytes[at + 2]; d := cast(u32) bytes[at + 3];
        return ifx big then (a << 24) | (b << 16) | (c << 8) | d else (d << 24) | (c << 16) | (b << 8) | a;
    }
    pad4 :: (n: int) -> int { return (n + 3) & ~3; }
    count := cast(int) u32_at(8);
    at := 12;
    for 1..count {
        if at + 4 > bytes.count return 0;
        type := bytes[at];
        name_length := cast(int) u16_at(at + 2);
        at += 4;
        if at + pad4(name_length) + 4 > bytes.count return 0;
        name := string.{name_length, bytes.data + at};
        at += pad4(name_length) + 4;       // the name, and the setting's last-change serial
        if type == 0 {
            if at + 4 > bytes.count return 0;
            value := cast,no_check(s32) u32_at(at);
            at += 4;
            if name == "Xft/DPI" return ifx value > 0 then value / 1024.0 else 0;
        } else if type == 1 {
            if at + 4 > bytes.count return 0;
            length := cast(int) u32_at(at);
            at += 4 + pad4(length);
        } else if type == 2 {
            at += 8;
        } else {
            return 0;
        }
    }
    return 0;
}

// A Windows DPI as a scale: 96 is 1. 0, which GetDpiForWindow returns for a bad window, is 1 too.
scale_from_dpi :: (dpi: u32) -> float64 {
    if dpi == 0 return 1;
    return dpi / 96.0;
}

// The system's scale for an editor about to open in `parent` (an X11 window id, HWND or NSView), or with no window
// yet when `parent` is null. With `e`'s own window open, its display connection is used. On X11, when no display can
// be opened (none, or a server resetting after its last client left, which refuses connections meanwhile), the
// environment's scale still counts, on 96 DPI, and `system_read` is false: the DPI wasn't read, so ask again later
// rather than keep the answer.
detect_system_scale :: (parent: *void = null, e: *Editor = null) -> scale: float64, source: Scale_Source, system_read: bool {
    #if OS == .LINUX {
        if e && e.window.display {
            s, source := detect_x11_scale(x11_scale_inputs(e.window.display, e.window.window));
            return s, source, true;
        }
        d: *void;
        if load_x11() d = x11.OpenDisplay(null);
        if !d {
            s, source := detect_x11_scale(environment_scale_inputs());
            return s, source, false;
        }
        defer x11.CloseDisplay(d);
        s, source := detect_x11_scale(x11_scale_inputs(d, cast(u64) parent));
        return s, source, true;
    } else #if OS == .WINDOWS {
        return scale_from_dpi(windows_dpi(parent)), .WINDOWS_DPI, true;
    } else #if OS == .MACOS {
        s := backing_scale_of(parent);
        if s > 0 return s, .BACKING, true;
        return 1, .DEFAULT, true;
    } else {
        return 1, .DEFAULT, true;
    }
}

// The scale for an editor whose host said `host_scale`, or 0 if it said none, and who decided. See the top of this file for the order, and
// [detect_system_scale] for `parent`, `e` and `system_read`.
decide_scale :: (host_scale: float64, parent: *void = null, e: *Editor = null) -> scale: float64, source: Scale_Source, system_read: bool {
    #if OS != .MACOS {
        chosen := ifx e && e.has_choice then e.choice else user_scale();
        if chosen > 0 return chosen, .USER, true;
    }
    if host_scale > 0 return host_scale, .HOST, true;
    s, source, read := detect_system_scale(parent, e);
    return s, source, read;
}

// The host's own scale: it wins over the system's from now on, and not over the user's choice. An open window takes the new size; the
// host, having said the scale, asks for the size itself. A host that says the same one again, as around a resize, changes nothing, so a window
// that was dragged keeps its size. Whether the size in pixels changed.
set_host_scale :: (e: *Editor, scale: float64) -> size_changed: bool {
    if e.host_scale != scale e.window_sized = false;
    e.host_scale = scale;
    return use_system_scale(e);
}

// Decides the scale again, and takes it. Whether the editor's size in pixels changed. A window that was resized keeps its size.
use_system_scale :: (e: *Editor, parent: *void = null) -> size_changed: bool {
    if e.window_sized return false;
    s, source := decide_scale(e.host_scale, parent, e);
    e.scale_source = source;
    return apply_scale(e, s);
}

// The platform says the scale may have changed while the editor is open: detect it again and, if the size changed,
// ask the host for it through [Editor.resized].
system_scale_changed :: (e: *Editor, parent: *void = null) {
    if use_system_scale(e, parent) && e.resized e.resized(e.ui.host.data);
}

#scope_module

// The window of the XSETTINGS manager for screen 0, or 0.
xsettings_owner :: (d: *void) -> u64 {
    #if OS == .LINUX return x11.GetSelectionOwner(d, x11.InternAtom(d, "_XSETTINGS_S0", 0));
    else return 0;
}

#if OS == .WINDOWS {
    // The DPI of `hwnd`, or of the system with none; 96 on Windows before 10, which has neither call.
    windows_dpi :: (hwnd: HWND) -> u32 {
        user := GetModuleHandleW(wide("user32.dll"));
        if !user return 96;
        if hwnd {
            for_window := cast(#type (hwnd: HWND) -> u32 #c_call) GetProcAddress(user, "GetDpiForWindow");
            if for_window return for_window(hwnd);
        }
        for_system := cast(#type () -> u32 #c_call) GetProcAddress(user, "GetDpiForSystem");
        if for_system return for_system();
        return 96;
    }
}

#scope_file

apply_scale :: (e: *Editor, scale: float64) -> size_changed: bool {
    if clamp(scale, MIN_EDITOR_SCALE, MAX_EDITOR_SCALE) == e.scale return false;
    w, h := physical_size(e);
    set_editor_scale(e, scale);
    render(e);
    resize_window(e);
    nw, nh := physical_size(e);
    #if OS == .MACOS return false;     // sizes are points there
    return nw != w || nh != h;
}

#scope_module

// A positive number, all of `text`, or false.
parse_scale :: (text: string) -> float64, bool {
    t := trim(text);
    if !t return 0, false;
    value, ok, rest := string_to_float64(t);
    if !ok || rest.count || !(value == value && value > 0 && value <= 1000) return 0, false;
    return value, true;
}

#scope_file

// A whole number of at least 1, all of `text`, or false: GTK's GDK_SCALE.
parse_whole_scale :: (text: string) -> float64, bool {
    t := trim(text);
    if !t return 0, false;
    value, ok, rest := string_to_int(t);
    if !ok || rest.count || value < 1 || value > 16 return 0, false;
    return cast(float64) value, true;
}

#if OS == .LINUX {
    Posix :: #import "POSIX";

    env :: (name: string) -> string {
        v := Posix.getenv(temp_c_string(name));
        return ifx v then to_string(v) else "";
    }

    // Ignores X errors while it's installed: the XSETTINGS manager's window can go away between asking for it and
    // reading it, and Xlib's own handler would end the host's process.
    ignore_x_error :: (d: *void, event: *void) -> s32 #c_call { return 0; }

    // What detect_x11_scale reads, from display `d`, in temporary storage. The resources are the root window's
    // RESOURCE_MANAGER property, read each time: XResourceManagerString is Xlib's copy of the same text, made when the
    // display opened, so it wouldn't follow a change (xrdb -merge) while the editor is open.
    // `window` is the editor's own, or the one that it will open in, or 0.
    x11_scale_inputs :: (d: *void, window: u64 = 0) -> X11_Scale_Inputs {
        in: X11_Scale_Inputs;
        in.resources = cast(string) x11_property(d, x11.RootWindow(d, 0), x11.InternAtom(d, "RESOURCE_MANAGER", 0));
        owner := xsettings_owner(d);
        if owner {
            old := x11.SetErrorHandler(cast(*void) ignore_x_error);
            in.xsettings = x11_property(d, owner, x11.InternAtom(d, "_XSETTINGS_SETTINGS", 0));
            x11.Sync(d, 0);
            x11.SetErrorHandler(old);
        }
        in.monitor = x11_monitor_of(d, window);
        environment := environment_scale_inputs();
        in.gdk_scale = environment.gdk_scale;
        in.gdk_dpi_scale = environment.gdk_dpi_scale;
        in.qt_scale_factor = environment.qt_scale_factor;
        return in;
    }

    // RandR's list of monitors, from libXrandr, which is there wherever a desktop is. Without it, no monitor is known.
    Xrandr_Monitor :: struct {
        name: u64;
        primary: s32;
        automatic: s32;
        noutput: s32;
        x: s32; y: s32;
        width: s32; height: s32;
        mm_width: s32; mm_height: s32;
        outputs: *u64;
    }
    #assert size_of(Xrandr_Monitor) == 56;
    xrandr_tried: bool;
    xrandr_get_monitors: (d: *void, window: u64, only_active: s32, count: *s32) -> *Xrandr_Monitor #c_call;
    xrandr_free_monitors: (monitors: *Xrandr_Monitor) #c_call;

    // The monitor that the middle of `window` is on. With no window, or one that's on none, the primary monitor, or else the first.
    x11_monitor_of :: (d: *void, window: u64) -> X11_Monitor {
        if !xrandr_tried {
            xrandr_tried = true;
            lib := Posix.dlopen("libXrandr.so.2", Posix.RTLD_NOW | Posix.RTLD_LOCAL);
            if lib {
                xrandr_get_monitors  = xx Posix.dlsym(lib, "XRRGetMonitors");
                xrandr_free_monitors = xx Posix.dlsym(lib, "XRRFreeMonitors");
            }
        }
        result: X11_Monitor;
        if !xrandr_get_monitors || !xrandr_free_monitors return result;
        root := x11.RootWindow(d, 0);
        old := x11.SetErrorHandler(cast(*void) ignore_x_error);     // the window is the host's, and may be gone
        defer { x11.Sync(d, 0); x11.SetErrorHandler(old); }
        x, y: s32 = -1;
        if window {
            parent, child: u64;
            wx, wy: s32;
            w, h, border, depth: u32;
            if x11.GetGeometry(d, window, *parent, *wx, *wy, *w, *h, *border, *depth)
                if !x11.TranslateCoordinates(d, window, root, cast(s32) (w / 2), cast(s32) (h / 2), *x, *y, *child) { x = -1; y = -1; }
        }
        count: s32;
        monitors := xrandr_get_monitors(d, root, 1, *count);
        if !monitors return result;
        best := -1;
        for 0..count - 1 {
            m := monitors + it;
            on_it := x >= m.x && x < m.x + m.width && y >= m.y && y < m.y + m.height;
            if on_it { best = it; break; }
            if best < 0 || m.primary best = it;
        }
        if best >= 0 { m := monitors + best; result = .{m.width, m.height, m.mm_width, m.mm_height}; }
        xrandr_free_monitors(monitors);
        return result;
    }

    // The environment's part of what detect_x11_scale reads, with no X server's.
    environment_scale_inputs :: () -> X11_Scale_Inputs {
        in: X11_Scale_Inputs;
        in.gdk_scale = env("GDK_SCALE");
        in.gdk_dpi_scale = env("GDK_DPI_SCALE");
        in.qt_scale_factor = env("QT_SCALE_FACTOR");
        return in;
    }

    // A property's bytes (8-bit format), in temporary storage; empty if there's none.
    x11_property :: (d: *void, window: u64, property: u64) -> [] u8 {
        type: u64;
        format: s32;
        count, after: u64;
        data: *u8;
        if x11.GetWindowProperty(d, window, property, 0, 0x7FFFFFF, 0, 0, *type, *format, *count, *after, *data) != 0 return .[];
        if !data return .[];
        result: [] u8;
        if format == 8 && count {
            result = NewArray(cast(int) count, u8,, temp);
            memcpy(result.data, data, cast(int) count);
        }
        x11.Free(data);
        return result;
    }

}
