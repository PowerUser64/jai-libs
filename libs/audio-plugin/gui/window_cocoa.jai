// The editor's window on macOS: an NSView subclass, made at run time through the Objective-C runtime, added to the
// host's view. It draws the canvas as a CGImage, takes the mouse, and an NSTimer redraws what the audio thread or host
// changed. All on the main thread, from the host's run loop.
//
// The class is named after this library's address, so two plugins built with this framework, loaded together, each
// get their own.

#load "cocoa.jai";

Native_Window :: struct {
    view: *void;
    timer: *void;
    owned_by_view: bool;    // a detached view (AU): the view, when the host frees it, frees the editor
    resizing: bool;         // the detached view is being given the size that the editor took
}

open_window :: (e: *Editor, parent: *void) -> bool {
    if e.window.view return true;
    if !parent || !make_view_class() return false;
    adopt_backing_scale(e, parent);
    frame := NS_Rect.{.{0, 0}, .{cast(float64) e.width, cast(float64) e.height}};
    view := send_rect(send(view_class, "alloc"), "initWithFrame:", frame);
    if !view return false;
    object_setIvar(view, editor_ivar, e);
    send(parent, "addSubview:", view);
    e.window.view = view;
    e.window.timer = scheduled_timer(0.03, view, "jaiTick:");
    render(e);
    send_bool(view, "setNeedsDisplay:", true);
    return true;
}

close_window :: (e: *Editor) {
    w := *e.window;
    if !w.view return;
    if w.timer send(w.timer, "invalidate");
    object_setIvar(w.view, editor_ivar, null);
    send(w.view, "removeFromSuperview");
    send(w.view, "release");
    w.* = .{};
}

show_window :: (e: *Editor, show: bool) {
    if e.window.view send_bool(e.window.view, "setHidden:", !show);
}

resize_window :: (e: *Editor) {
    if !e.window.view return;
    send_size(e.window.view, "setFrameSize:", .{cast(float64) e.width, cast(float64) e.height});
    send_bool(e.window.view, "setNeedsDisplay:", true);
}

// Nothing to poll: AppKit calls the view.
poll_window :: (e: *Editor) {}

#scope_module

// No keyboard or clipboard of AppKit's yet: keys come only from a host that gives them (VST3's onKeyDown), and copy
// and paste work within the editor.
window_keyboard :: (e: *Editor, wanted: bool) {}
window_keys_from_host :: (e: *Editor) {}
window_set_clipboard :: (e: *Editor) {}
window_get_clipboard :: (e: *Editor) -> string, bool { return e.clipboard, true; }

#scope_export

// The view of an open editor, for formats that hand the host a view rather than adding it to theirs (AU).
make_detached_view :: (e: *Editor) -> *void {
    if e.window.view return e.window.view;
    if !make_view_class() return null;
    frame := NS_Rect.{.{0, 0}, .{cast(float64) e.width, cast(float64) e.height}};
    view := send_rect(send(view_class, "alloc"), "initWithFrame:", frame);
    if !view return null;
    object_setIvar(view, editor_ivar, e);
    e.window.view = view;
    e.window.owned_by_view = true;
    // AU has no calls about an editor's size: a host sets the view's, or the view follows the one it's in, and it hears of a size that
    // the editor chose from the view's NSViewFrameDidChangeNotification.
    if editor_can_resize(e.class) send(view, "setAutoresizingMask:", cast(*void) VIEW_SIZABLE);
    render(e);
    return view;
}

// The backing scale of `view`'s window, or of the main screen with no view or window; 0 if neither says.
backing_scale_of :: (view: *void) -> float64 {
    window := ifx view then send(view, "window") else null;
    if window return send_f64(window, "backingScaleFactor");
    screen := send(cls("NSScreen"), "mainScreen");
    if screen return send_f64(screen, "backingScaleFactor");
    return 0;
}

#scope_file

view_class: *void;
editor_ivar: *void;

make_view_class :: () -> bool {
    if view_class return true;
    name := tprint("JaiAudioPluginView_%", formatInt(cast(u64) cast(*void) make_view_class, base = 16));
    c := objc_allocateClassPair(cls("NSView"), temp_c_string(name), 0);
    if !c {
        // Made before, by this same library: reuse it.
        view_class = objc_lookUpClass(temp_c_string(name));
        if view_class editor_ivar = class_getInstanceVariable(view_class, "jaiEditor");
        return view_class != null;
    }
    class_addIvar(c, "jaiEditor", 8, 3, "^v");
    class_addMethod(c, sel("isFlipped"), cast(*void) view_is_flipped, "c@:");
    class_addMethod(c, sel("acceptsFirstMouse:"), cast(*void) view_accepts_first_mouse, "c@:@");
    class_addMethod(c, sel("drawRect:"), cast(*void) view_draw_rect, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}");
    class_addMethod(c, sel("mouseDown:"), cast(*void) view_mouse_down, "v@:@");
    class_addMethod(c, sel("mouseDragged:"), cast(*void) view_mouse_dragged, "v@:@");
    class_addMethod(c, sel("mouseUp:"), cast(*void) view_mouse_up, "v@:@");
    class_addMethod(c, sel("scrollWheel:"), cast(*void) view_scroll_wheel, "v@:@");
    class_addMethod(c, sel("setFrameSize:"), cast(*void) view_set_frame_size, "v@:{CGSize=dd}");
    class_addMethod(c, sel("resizeWithOldSuperviewSize:"), cast(*void) view_resize_with_superview, "v@:{CGSize=dd}");
    class_addMethod(c, sel("jaiTick:"), cast(*void) view_tick, "v@:@");
    class_addMethod(c, sel("viewDidMoveToWindow"), cast(*void) view_did_move_to_window, "v@:");
    class_addMethod(c, sel("viewDidChangeBackingProperties"), cast(*void) view_did_change_backing, "v@:");
    class_addMethod(c, sel("jaiScale"), cast(*void) view_scale, "d@:");
    class_addMethod(c, sel("dealloc"), cast(*void) view_dealloc, "v@:");
    objc_registerClassPair(c);
    view_class = c;
    editor_ivar = class_getInstanceVariable(c, "jaiEditor");
    return true;
}

editor_of :: (view: *void) -> *Editor #c_call { return cast(*Editor) object_getIvar(view, editor_ivar); }

// The window's backing scale: 2 on a Retina screen. The view stays the same size in points; the canvas is drawn
// that many times larger, at the screen's pixels.
adopt_backing_scale :: (e: *Editor, view: *void) {
    window := send(view, "window");
    if !window return;
    scale := send_f64(window, "backingScaleFactor");
    if scale <= 0 return;
    e.scale_source = .BACKING;
    if scale != e.scale set_editor_scale(e, scale);
}

view_is_flipped :: (self: *void, _cmd: *void) -> s8 #c_call { return 0; }

Objc_Super :: struct { receiver: *void; super_class: *void; }
objc_msgSendSuper :: () #foreign objc_lib;

// Calls NSView's own version of a method that takes a size.
super_with_size :: (self: *void, selector: string, size: NS_Size) {
    s := Objc_Super.{self, cls("NSView")};
    f := cast(#type (s: *Objc_Super, op: *void, size: NS_Size) #c_call) cast(*void) objc_msgSendSuper;
    f(*s, sel(selector), size);
}

// Whether the host sets the size of this editor through its view.
sized_by_view :: (e: *Editor) -> bool {
    return e && e.window.owned_by_view && editor_can_resize(e.class);
}

// Gives the view a size from outside: the editor takes the nearest it can have, and so does the view. Until the host has set its window up, the
// size isn't remembered as the user's.
give_view_size :: (self: *void, e: *Editor, size: NS_Size, following: bool) {
    taken: NS_Size;
    e.window.resizing = true;       // set_editor_size comes back through resize_window
    taken.width, taken.height = take_view_size(e, size.width, size.height, following);
    e.window.resizing = false;
    super_with_size(self, "setFrameSize:", taken);
    send_bool(self, "setNeedsDisplay:", true);
}

view_set_frame_size :: (self: *void, _cmd: *void, size: NS_Size) #c_call {
    e := editor_of(self);
    with_main_context(#code {
        if sized_by_view(e) && !e.window.resizing give_view_size(self, e, size, false);
        else super_with_size(self, "setFrameSize:", size);
    });
}

// The view this one is in changed its size. NSView would add the difference to this one's from the moment it's in there, also while the host
// arranges them: in an empty view that then gets its size, the editor would be twice as large. So it follows only once that's over.
view_resize_with_superview :: (self: *void, _cmd: *void, old: NS_Size) #c_call {
    e := editor_of(self);
    with_main_context(#code {
        parent := send(self, "superview");
        if sized_by_view(e) && parent && cast(u64) send(self, "autoresizingMask") == VIEW_SIZABLE {
            now := send_for_rect(parent, "bounds").size;
            w, h := view_size_after(e, old.width, old.height, now.width, now.height);
            give_view_size(self, e, .{w, h}, true);
        } else {
            super_with_size(self, "resizeWithOldSuperviewSize:", old);
        }
    });
}

// A detached view (AU) frees its editor when the host lets go of it; then NSView's own dealloc.
view_dealloc :: (self: *void, _cmd: *void) #c_call {
    e := editor_of(self);
    with_main_context(#code {
        if e && e.window.owned_by_view {
            if e.window.timer send(e.window.timer, "invalidate");
            e.window = .{};             // so close_window doesn't release the view a second time
            object_setIvar(self, editor_ivar, null);
            destroy_editor(e);
        }
        s := Objc_Super.{self, cls("NSView")};
        f := cast(#type (s: *Objc_Super, op: *void) #c_call) cast(*void) objc_msgSendSuper;
        f(*s, sel("dealloc"));
    });
}
view_accepts_first_mouse :: (self: *void, _cmd: *void, event: *void) -> s8 #c_call { return 1; }

view_did_move_to_window :: (self: *void, _cmd: *void) #c_call {
    e := editor_of(self);
    if !e return;
    with_main_context(#code {
        // The timer holds the view, so it runs only while the view is in a window: else the view could never be freed.
        if e.window.owned_by_view {
            in_window := send(self, "window") != null;
            e.settled = false;      // until the timer's first turn: see view_tick
            if in_window && !e.window.timer e.window.timer = scheduled_timer(0.03, self, "jaiTick:");
            if !in_window && e.window.timer { send(e.window.timer, "invalidate"); e.window.timer = null; }
        }
        before := e.scale;
        adopt_backing_scale(e, self);
        if e.scale != before { render(e); send_bool(self, "setNeedsDisplay:", true); }
    });
}

// The window moved to a screen with another backing scale.
view_did_change_backing :: (self: *void, _cmd: *void) #c_call {
    e := editor_of(self);
    if !e return;
    with_main_context(#code {
        before := e.scale;
        adopt_backing_scale(e, self);
        if e.scale != before { render(e); send_bool(self, "setNeedsDisplay:", true); }
    });
}

// The scale the editor draws at, for a test to compare with the window's backing scale.
view_scale :: (self: *void, _cmd: *void) -> float64 #c_call {
    e := editor_of(self);
    return ifx e then e.scale else 0;
}

view_draw_rect :: (self: *void, _cmd: *void, dirty: NS_Rect) #c_call {
    e := editor_of(self);
    if !e return;
    with_main_context(#code {
        graphics := send(cls("NSGraphicsContext"), "currentContext");
        ctx := ifx graphics then send(graphics, "CGContext") else null;
        c := *e.canvas;
        if ctx {
        space := CGColorSpaceCreateDeviceRGB();
        provider := CGDataProviderCreateWithData(null, c.pixels.data, cast(u64) (c.pixels.count * 4), null);
        image := CGImageCreate(cast(u64) c.width, cast(u64) c.height, 8, 32, cast(u64) (c.width * 4), space, CANVAS_BITMAP_INFO, provider, null, 0, 0);
        if image {
            CGContextDrawImage(ctx, .{.{0, 0}, .{cast(float64) e.width, cast(float64) e.height}}, image);
            CGImageRelease(image);
        }
        CGDataProviderRelease(provider);
        CGColorSpaceRelease(space);
        }
    });
}

mouse :: (self: *void, event: *void, kind: Ui_Event_Kind) #c_call {
    e := editor_of(self);
    if !e return;
    with_main_context(#code {
        p := send_convert_point(self, send_point(event, "locationInWindow"), null);
        ev: Ui_Event;
        ev.kind = kind;
        ev.x = p.x;
        ev.y = e.height - p.y;      // the view isn't flipped: y counts up from the bottom
        ev.time_ms = cast(s64) (send_f64(event, "timestamp") * 1000);
        if kind == .WHEEL {
            dy := send_f64(event, "scrollingDeltaY");
            precise := send_s8(event, "hasPreciseScrollingDeltas") != 0;
            ev.wheel = ifx precise then dy / 10 else dy;
        }
        if kind != .WHEEL || ev.wheel != 0 {
            render(e, *ev);
            send_bool(self, "setNeedsDisplay:", true);
        }
    });
}

view_mouse_down :: (self: *void, _cmd: *void, event: *void) #c_call { mouse(self, event, .PRESS); }
view_mouse_dragged :: (self: *void, _cmd: *void, event: *void) #c_call { mouse(self, event, .MOVE); }
view_mouse_up :: (self: *void, _cmd: *void, event: *void) #c_call { mouse(self, event, .RELEASE); }
view_scroll_wheel :: (self: *void, _cmd: *void, event: *void) #c_call { mouse(self, event, .WHEEL); }

view_tick :: (self: *void, _cmd: *void, timer: *void) #c_call {
    e := editor_of(self);
    if !e return;
    with_main_context(#code {
        // The timer runs from the host's run loop, so whatever put the view into this window has returned.
        if e.window.owned_by_view && !e.settled {
            window := send(self, "window");
            if window && send_s8(window, "isVisible") != 0 e.settled = true;
        }
        if e.dirty || values_changed(e) { render(e); send_bool(self, "setNeedsDisplay:", true); }
    });
}
