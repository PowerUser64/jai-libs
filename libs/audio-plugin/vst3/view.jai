// The editor as a VST3 IPlugView, from IEditController::createView("editor"): attached to the host's HWND, NSView or
// X11 window, with IPlugViewContentScaleSupport for HiDPI on Windows and Linux, and on Linux a timer from the host's
// IRunLoop (found through the IPlugFrame) to drive the X11 window. Edits go to the host through the
// IComponentHandler's beginEdit, performEdit and endEdit, and to the core at once.

#if OS == .LINUX        VIEW_PLATFORM :: Vst3.kPlatformTypeX11EmbedWindowID;
else #if OS == .WINDOWS VIEW_PLATFORM :: Vst3.kPlatformTypeHWND;
else #if OS == .MACOS   VIEW_PLATFORM :: Vst3.kPlatformTypeNSView;
else                    VIEW_PLATFORM :: "";

Vst3_View :: struct {
    view: Vst3.IPlugView;
    scale: Vst3.IPlugViewContentScaleSupport;
    timer: Vst3.Linux_ITimerHandler;
    refs: s32;
    plugin: *Vst3_Plugin;
    editor: *Editor;
    frame: *Vst3.IPlugFrame;
    run_loop: *Vst3.Linux_IRunLoop;
    scale_factor: float64 = 1;
    host_scale: float64;    // what the host said with setContentScaleFactor, or 0
    detected: bool;         // scale_factor is decided: see [decide_scale]
}

view_vtable: Vst3.IPlugViewVtbl;
scale_vtable: Vst3.IPlugViewContentScaleSupportVtbl;
timer_vtable: Vst3.Linux_ITimerHandlerVtbl;

// IEditController::createView: a new view holding a reference to the plugin, or null for any name but "editor".
create_view :: (p: *Vst3_Plugin, name: *u8) -> *Vst3.IPlugView #c_call {
    if !name || !c_string_is(name, Vst3.ViewType_kEditor) || VIEW_PLATFORM == "" return null;
    v: *Vst3_View;
    with_main_context(#code {
        if !view_vtable.queryInterface {
            view_vtable = vtable(view_methods());
            scale_vtable = vtable(scale_methods());
            timer_vtable = vtable(timer_methods());
        }
        v = New(Vst3_View,, plugin_heap());
        v.view.lpVtbl = *view_vtable;
        v.scale.lpVtbl = *scale_vtable;
        v.timer.lpVtbl = *timer_vtable;
        v.refs = 1;
        v.plugin = p;
    });
    add_ref_plugin(p);
    return *v.view;
}

#scope_file

c_string_is :: (a: *u8, b: string) -> bool #no_context {
    for 0..b.count - 1 if a[it] != b[it] return false;
    return a[b.count] == 0;
}

view_query :: (v: *Vst3_View, iid: *Tuid, obj: **void) -> Vst3.tresult #no_context {
    if !obj return Vst3.kInvalidArgument;
    found: *void;
    if tuid_equal(iid, Vst3.FUnknown_iid) || tuid_equal(iid, Vst3.IPlugView_iid) found = *v.view;
    else if tuid_equal(iid, Vst3.IPlugViewContentScaleSupport_iid) && OS != .MACOS found = *v.scale;
    else if tuid_equal(iid, Vst3.Linux_ITimerHandler_iid) && OS == .LINUX found = *v.timer;
    obj.* = found;
    if !found return Vst3.kNoInterface;
    add_s32(*v.refs, 1);
    return Vst3.kResultOk;
}

view_add_ref :: (v: *Vst3_View) -> u32 #no_context { return cast(u32) (add_s32(*v.refs, 1) + 1); }

view_release :: (v: *Vst3_View) -> u32 #c_call {
    refs := add_s32(*v.refs, -1) - 1;
    if refs == 0 {
        detach(v);
        p := v.plugin;
        with_main_context(#code { free(v,, plugin_heap()); });
        release_plugin(p);
    }
    return cast(u32) ifx refs < 0 then 0 else refs;
}

view_unknown :: (m: *Vst3_Methods($V, $Face), $field: string) {
    m.queryInterface = (this: *Face, iid: *Tuid, obj: **void) -> Vst3.tresult #c_call { return view_query(owner_of(this, Vst3_View, field), iid, obj); };
    m.addRef = (this: *Face) -> u32 #c_call { return view_add_ref(owner_of(this, Vst3_View, field)); };
    m.release = (this: *Face) -> u32 #c_call { return view_release(owner_of(this, Vst3_View, field)); };
}

detach :: (v: *Vst3_View) #c_call {
    if v.run_loop {
        v.run_loop.lpVtbl.unregisterTimer(v.run_loop, *v.timer);
        v.run_loop.lpVtbl.release(v.run_loop);
        v.run_loop = null;
    }
    if v.editor with_main_context(#code { destroy_editor(v.editor); v.editor = null; });
}

// The editor's size as VST3 wants it: points on macOS, pixels elsewhere.
view_size :: (v: *Vst3_View) -> s32, s32 {
    if !v.editor {
        if !v.detected {
            // Kept only once the system was asked: with no X server to ask, try again at the next call.
            s, source, read := decide_scale(v.host_scale);
            v.scale_factor = s;
            v.detected = read;
        }
        w, h := instance_editor_size(v.plugin.instance);
        #if OS == .MACOS return cast(s32) w, cast(s32) h;
        return cast(s32) floor(w * v.scale_factor + 0.5), cast(s32) floor(h * v.scale_factor + 0.5);
    }
    #if OS == .MACOS return cast(s32) v.editor.width, cast(s32) v.editor.height;
    w, h := physical_size(v.editor);
    return cast(s32) w, cast(s32) h;
}

// A size as VST3 gives it, pixels or on macOS points, in logical pixels.
view_to_logical :: (v: *Vst3_View, w: s32, h: s32) -> int, int {
    #if OS == .MACOS return w, h;
    scale := ifx v.editor then v.editor.scale else v.scale_factor;
    return cast(int) floor(w / scale + 0.5), cast(int) floor(h / scale + 0.5);
}

view_methods :: () -> Vst3_Methods(Vst3.IPlugViewVtbl, Vst3.IPlugView) {
    m: Vst3_Methods(Vst3.IPlugViewVtbl, Vst3.IPlugView);
    view_unknown(*m, "view");
    m.isPlatformTypeSupported = (this: *Vst3.IPlugView, type: *u8) -> Vst3.tresult #c_call {
        return ifx type && c_string_is(type, VIEW_PLATFORM) then Vst3.kResultTrue else Vst3.kResultFalse;
    };
    m.attached = (this: *Vst3.IPlugView, parent: *void, type: *u8) -> Vst3.tresult #c_call {
        v := owner_of(this, Vst3_View, "view");
        if !parent || !type || !c_string_is(type, VIEW_PLATFORM) return Vst3.kResultFalse;
        ok := false;
        with_main_context(#code {
            if !v.editor {
                v.editor = create_editor(v.plugin.instance, .{v, editor_begin, editor_perform, editor_end, editor_value}, v.scale_factor);
                v.editor.rendered = (data: *void) { tell_host_of_latency((cast(*Vst3_View) data).plugin); };
                v.editor.resized = editor_resized;
                v.editor.host_scale = v.host_scale;
            }
            // The parent's own scale may differ from what getSize said.
            changed := use_system_scale(v.editor, parent);
            ok = open_window(v.editor, parent);
            if ok && changed editor_resized(v);
        });
        if !ok return Vst3.kResultFalse;
        #if OS == .LINUX {
            // X11 needs polling: the host's run loop, from the frame, calls the timer.
            loop: *void;
            if v.frame && v.frame.lpVtbl.queryInterface(v.frame, *Vst3.Linux_IRunLoop_iid, *loop) == Vst3.kResultOk && loop {
                v.run_loop = cast(*Vst3.Linux_IRunLoop) loop;
                v.run_loop.lpVtbl.registerTimer(v.run_loop, *v.timer, 30);
            }
        }
        return Vst3.kResultOk;
    };
    m.removed = (this: *Vst3.IPlugView) -> Vst3.tresult #c_call {
        detach(owner_of(this, Vst3_View, "view"));
        return Vst3.kResultOk;
    };
    m.onWheel = (this: *Vst3.IPlugView, distance: float32) -> Vst3.tresult #c_call { return Vst3.kResultFalse; };
    // Keys from the host, which VST3 prefers to the platform's: kResultTrue only for a key a widget used, so the host's
    // shortcuts keep working (gui/keys.jai). From the first, the editor's window leaves the keyboard to the host.
    m.onKeyDown = (this: *Vst3.IPlugView, key: u16, code: s16, modifiers: s16) -> Vst3.tresult #c_call {
        return view_key(owner_of(this, Vst3_View, "view"), true, key, code, modifiers);
    };
    m.onKeyUp = (this: *Vst3.IPlugView, key: u16, code: s16, modifiers: s16) -> Vst3.tresult #c_call {
        return view_key(owner_of(this, Vst3_View, "view"), false, key, code, modifiers);
    };
    m.getSize = (this: *Vst3.IPlugView, size: *Vst3.ViewRect) -> Vst3.tresult #c_call {
        v := owner_of(this, Vst3_View, "view");
        if !size return Vst3.kInvalidArgument;
        with_main_context(#code {
            w, h := view_size(v);
            size.* = .{0, 0, w, h};
        });
        return Vst3.kResultOk;
    };
    // With EDITOR_LIMITS the editor takes the host's size. Otherwise it scales to it, except on macOS, where it's accepted and the editor
    // keeps drawing at its own.
    m.onSize = (this: *Vst3.IPlugView, size: *Vst3.ViewRect) -> Vst3.tresult #c_call {
        v := owner_of(this, Vst3_View, "view");
        if !size return Vst3.kInvalidArgument;
        result := Vst3.kResultOk;
        if v.editor && editor_scales_with_window(class) with_main_context(#code {
            if !take_window_size(v.editor, size.right - size.left, size.bottom - size.top) result = Vst3.kResultFalse;
        });
        if v.editor && editor_can_resize(class) with_main_context(#code {
            w, h := view_to_logical(v, size.right - size.left, size.bottom - size.top);
            set_editor_size(v.editor, w, h);
            // It takes the nearest it can have, and says so if that isn't what the host gave.
            if v.editor.width != w || v.editor.height != h result = Vst3.kResultFalse;
        });
        return result;
    };
    m.onFocus = (this: *Vst3.IPlugView, state: u8) -> Vst3.tresult #c_call { return Vst3.kResultOk; };
    m.setFrame = (this: *Vst3.IPlugView, frame: *Vst3.IPlugFrame) -> Vst3.tresult #c_call {
        owner_of(this, Vst3_View, "view").frame = frame;
        return Vst3.kResultOk;
    };
    m.canResize = (this: *Vst3.IPlugView) -> Vst3.tresult #c_call { return ifx editor_can_resize(class) || editor_scales_with_window(class) then Vst3.kResultTrue else Vst3.kResultFalse; };
    m.checkSizeConstraint = (this: *Vst3.IPlugView, rect: *Vst3.ViewRect) -> Vst3.tresult #c_call {
        v := owner_of(this, Vst3_View, "view");
        if !rect return Vst3.kInvalidArgument;
        with_main_context(#code {
            w, h := view_size(v);
            if editor_can_resize(class) {
                lw, lh := view_to_logical(v, rect.right - rect.left, rect.bottom - rect.top);
                lw, lh = fit_editor_size(class, lw, lh);
                scale := ifx v.editor then v.editor.scale else v.scale_factor;
                #if OS == .MACOS scale = 1;
                w = cast(s32) floor(lw * scale + 0.5);
                h = cast(s32) floor(lh * scale + 0.5);
            }
            if editor_scales_with_window(class) {
                // `w` and `h` are its own size, which it can always have.
                if rect.right - rect.left != w || rect.bottom - rect.top != h {
                    fw, fh := fit_window_size(class, rect.right - rect.left, rect.bottom - rect.top);
                    w = cast(s32) fw;
                    h = cast(s32) fh;
                }
            }
            rect.right = rect.left + w;
            rect.bottom = rect.top + h;
        });
        return Vst3.kResultTrue;
    };
    return m;
}

scale_methods :: () -> Vst3_Methods(Vst3.IPlugViewContentScaleSupportVtbl, Vst3.IPlugViewContentScaleSupport) {
    m: Vst3_Methods(Vst3.IPlugViewContentScaleSupportVtbl, Vst3.IPlugViewContentScaleSupport);
    view_unknown(*m, "scale");
    m.setContentScaleFactor = (this: *Vst3.IPlugViewContentScaleSupport, factor: float32) -> Vst3.tresult #c_call {
        v := owner_of(this, Vst3_View, "scale");
        if !is_number(factor) || factor <= 0 return Vst3.kInvalidArgument;
        with_main_context(#code {
            v.host_scale = factor;
            v.detected = false;     // decided again at the next getSize
            if v.editor && set_host_scale(v.editor, factor) editor_resized(v);
        });
        return Vst3.kResultOk;
    };
    return m;
}

timer_methods :: () -> Vst3_Methods(Vst3.Linux_ITimerHandlerVtbl, Vst3.Linux_ITimerHandler) {
    m: Vst3_Methods(Vst3.Linux_ITimerHandlerVtbl, Vst3.Linux_ITimerHandler);
    view_unknown(*m, "timer");
    m.onTimer = (this: *Vst3.Linux_ITimerHandler) #c_call {
        v := owner_of(this, Vst3_View, "timer");
        if v.editor with_main_context(#code { poll_window(v.editor); });
        if v.plugin tell_host_of_latency(v.plugin);
    };
    return m;
}

view_key :: (v: *Vst3_View, down: bool, key: u16, code: s16, modifiers: s16) -> Vst3.tresult #c_call {
    if !v.editor return Vst3.kResultFalse;
    used := false;
    with_main_context(#code {
        k, m, text := key_from_vst3(key, code, modifiers);
        editor_keys_from_host(v.editor);
        used = editor_key(v.editor, down, k, m, text);
    });
    return ifx used then Vst3.kResultTrue else Vst3.kResultFalse;
}

// The editor's size changed with the scale: ask the frame for it.
editor_resized :: (data: *void) {
    v := cast(*Vst3_View) data;
    if !v.frame return;
    w, h := view_size(v);
    rect := Vst3.ViewRect.{0, 0, w, h};
    v.frame.lpVtbl.resizeView(v.frame, *v.view, *rect);
}

editor_value :: (data: *void, index: int) -> float64 {
    return param_value((cast(*Vst3_View) data).plugin.instance, index);
}

editor_begin :: (data: *void, index: int) {
    h := (cast(*Vst3_View) data).plugin.handler;
    if h h.lpVtbl.beginEdit(h, param_ids[index]);
}

editor_perform :: (data: *void, index: int, value: float64) {
    v := cast(*Vst3_View) data;
    request_param(v.plugin.instance, index, value);
    h := v.plugin.handler;
    if h h.lpVtbl.performEdit(h, param_ids[index], to_normalized(class.params[index], param_value(v.plugin.instance, index)));
}

editor_end :: (data: *void, index: int) {
    h := (cast(*Vst3_View) data).plugin.handler;
    if h h.lpVtbl.endEdit(h, param_ids[index]);
}
