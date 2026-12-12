// CLAP's gui and timer-support extensions: the editor, embedded in the host's window (not floating).
//
// Edits from the editor, on the main thread, go to the core at once (request_param) and to the host as
// PARAM_GESTURE_BEGIN, PARAM_VALUE and PARAM_GESTURE_END events, through a slot per parameter that process or
// params.flush empties; the editor asks for a flush when it adds to one. On Linux the host's timer drives the X11 window.

#if OS == .LINUX        GUI_API :: C.CLAP_WINDOW_API_X11;
else #if OS == .WINDOWS GUI_API :: C.CLAP_WINDOW_API_WIN32;
else #if OS == .MACOS   GUI_API :: C.CLAP_WINDOW_API_COCOA;
else                    GUI_API :: "";

GUI_TIMER_MS :: 30;

// What the editor has to say to the host about one parameter. The main thread writes `open`, `value` and `has_value`;
// whichever thread runs process or flush reads them, and alone uses `host_open`.
Gui_Slot :: struct {
    value: u64;         // the latest edit's value, as a float64's bits
    has_value: u32;     // 1 while `value` waits for the host
    open: u32;          // 1 while the editor's gesture is going on
    host_open: bool;    // the host has heard a begin and no end
}

// The editor's state on a Clap_Plugin. There's one slot for each parameter, so edits can't overflow anything, whatever
// a preset sets: edits that come faster than the host takes them become the latest value of each, in one gesture.
Clap_Gui :: struct {
    editor: *Editor;
    host_gui: *C.clap_host_gui;
    host_timer: *C.clap_host_timer_support;
    timer_id: C.clap_id = C.CLAP_INVALID_ID;
    slots: [] Gui_Slot;     // by the class's parameter index
    any_edit: u32;          // 1 when some slot has something to send
}

gui_extension := C.clap_plugin_gui.{
    is_api_supported = (plugin: *C.clap_plugin, api: *u8, is_floating: bool) -> bool #c_call {
        return !is_floating && GUI_API != "" && clap_id_is(api, GUI_API);
    },
    get_preferred_api = (plugin: *C.clap_plugin, api: **u8, is_floating: *bool) -> bool #c_call {
        if GUI_API == "" return false;
        if api api.* = GUI_API.data;
        if is_floating is_floating.* = false;
        return true;
    },
    create = gui_create,
    destroy = gui_destroy,
    set_scale = (plugin: *C.clap_plugin, scale: float64) -> bool #c_call {
        // macOS gives the backing scale to the view itself, and CLAP says to ignore this there.
        #if OS == .MACOS return false;
        p := from(plugin);
        if !p.gui.editor || !is_number(scale) || scale <= 0 return false;
        // It wins over the system's, and not over the user's own choice (gui/scale.jai). The host asks for the size after this.
        with_main_context(#code { set_host_scale(p.gui.editor, scale); });
        return true;
    },
    get_size = (plugin: *C.clap_plugin, width: *u32, height: *u32) -> bool #c_call {
        p := from(plugin);
        if !p.gui.editor || !width || !height return false;
        // Points on macOS, pixels elsewhere, as CLAP says.
        #if OS == .MACOS {
            width.* = cast(u32) p.gui.editor.width;
            height.* = cast(u32) p.gui.editor.height;
        } else {
            with_main_context(#code {
                w, h := physical_size(p.gui.editor);
                width.* = cast(u32) w;
                height.* = cast(u32) h;
            });
        }
        return true;
    },
    can_resize = (plugin: *C.clap_plugin) -> bool #c_call { return editor_can_resize(class) || editor_scales_with_window(class); },
    get_resize_hints = (plugin: *C.clap_plugin, hints: *C.clap_gui_resize_hints) -> bool #c_call {
        if !hints || !(editor_can_resize(class) || editor_scales_with_window(class)) return false;
        hints.can_resize_horizontally = true;
        hints.can_resize_vertically = true;
        hints.preserve_aspect_ratio = editor_scales_with_window(class);
        if hints.preserve_aspect_ratio with_main_context(#code {
            w, h := editor_logical_size(class);
            hints.aspect_ratio_width = cast(u32) w;
            hints.aspect_ratio_height = cast(u32) h;
        });
        return true;
    },
    adjust_size = (plugin: *C.clap_plugin, width: *u32, height: *u32) -> bool #c_call {
        p := from(plugin);
        if !p.gui.editor || !width || !height return false;
        if editor_scales_with_window(class) {
            with_main_context(#code {
                w, h := fit_window_size(p.gui.editor, width.*, height.*);
                width.* = cast(u32) w;
                height.* = cast(u32) h;
            });
            return true;
        }
        if !editor_can_resize(class) return false;
        with_main_context(#code {
            lw, lh := host_to_logical(p.gui.editor, width.*, height.*);
            fw, fh := fit_editor_size(class, lw, lh);
            hw, hh := logical_to_host(p.gui.editor, fw, fh);
            width.* = hw;
            height.* = hh;
        });
        return true;
    },
    set_size = (plugin: *C.clap_plugin, width: u32, height: u32) -> bool #c_call {
        p := from(plugin);
        if !p.gui.editor return false;
        // CLAP's call says whether the plugin could take this size. If not, it stays as it was: hosts ask adjust_size.
        ok := false;
        if editor_scales_with_window(class) {
            with_main_context(#code {
                w, h := fit_window_size(p.gui.editor, width, height);
                ok = w == width && h == height;
                if ok take_window_size(p.gui.editor, w, h);
            });
            return ok;
        }
        if !editor_can_resize(class) return false;
        with_main_context(#code {
            w, h := host_to_logical(p.gui.editor, width, height);
            fw, fh := fit_editor_size(class, w, h);
            hw, hh := logical_to_host(p.gui.editor, fw, fh);
            ok = hw == width && hh == height;
            if ok set_editor_size(p.gui.editor, fw, fh);
        });
        return ok;
    },
    set_parent = gui_set_parent,
    set_transient = (plugin: *C.clap_plugin, window: *C.clap_window) -> bool #c_call { return false; },
    suggest_title = (plugin: *C.clap_plugin, title: *u8) #c_call {},
    show = (plugin: *C.clap_plugin) -> bool #c_call {
        p := from(plugin);
        if !p.gui.editor return false;
        with_main_context(#code { show_window(p.gui.editor, true); });
        return true;
    },
    hide = (plugin: *C.clap_plugin) -> bool #c_call {
        p := from(plugin);
        if !p.gui.editor return false;
        with_main_context(#code { show_window(p.gui.editor, false); });
        return true;
    },
};

// A size as CLAP's calls give it, pixels or on macOS points, in logical pixels, and back.
host_to_logical :: (e: *Editor, w: u32, h: u32) -> int, int {
    #if OS == .MACOS return w, h;
    return cast(int) floor(w / e.scale + 0.5), cast(int) floor(h / e.scale + 0.5);
}

logical_to_host :: (e: *Editor, w: int, h: int) -> u32, u32 {
    #if OS == .MACOS return cast(u32) w, cast(u32) h;
    return cast(u32) floor(w * e.scale + 0.5), cast(u32) floor(h * e.scale + 0.5);
}

timer_extension := C.clap_plugin_timer_support.{
    on_timer = (plugin: *C.clap_plugin, id: C.clap_id) #c_call {
        p := from(plugin);
        if !p.gui.editor || id != p.gui.timer_id return;
        with_main_context(#code { poll_window(p.gui.editor); });
    },
};

gui_create :: (plugin: *C.clap_plugin, api: *u8, is_floating: bool) -> bool #c_call {
    p := from(plugin);
    if is_floating || !clap_id_is(api, GUI_API) || p.gui.editor return false;
    with_main_context(#code {
        host := Editor_Host.{p, editor_begin, editor_perform, editor_end, editor_value};
        p.gui.editor = create_editor(p.instance, host);
        p.gui.editor.ui.preset_chosen = editor_preset_chosen;
        p.gui.editor.resized = editor_resized;
        // The system's scale, until the host sets one: many Linux hosts never call set_scale.
        use_system_scale(p.gui.editor);
        if p.host.get_extension {
            p.gui.host_gui = cast(*C.clap_host_gui) p.host.get_extension(p.host, C.CLAP_EXT_GUI.data);
            p.gui.host_timer = cast(*C.clap_host_timer_support) p.host.get_extension(p.host, C.CLAP_EXT_TIMER_SUPPORT.data);
        }
    });
    return true;
}

gui_destroy :: (plugin: *C.clap_plugin) #c_call {
    p := from(plugin);
    if !p.gui.editor return;
    if p.gui.timer_id != C.CLAP_INVALID_ID && p.gui.host_timer {
        p.gui.host_timer.unregister_timer(p.host, p.gui.timer_id);
        p.gui.timer_id = C.CLAP_INVALID_ID;
    }
    with_main_context(#code {
        destroy_editor(p.gui.editor);
        p.gui.editor = null;
        // A gesture can't outlive the editor that made it.
        for * p.gui.slots if atomic_load(*it.open) { atomic_store(*it.open, 0); mark_edit(p); }
    });
}

gui_set_parent :: (plugin: *C.clap_plugin, window: *C.clap_window) -> bool #c_call {
    p := from(plugin);
    if !p.gui.editor || !window || !clap_id_is(window.api, GUI_API) return false;
    ok := false;
    with_main_context(#code {
        #if OS == .LINUX parent := cast(*void) window.x11;
        else             parent := window.ptr;
        // The parent's own scale (on Windows, its monitor's) may differ from what get_size reported.
        changed := use_system_scale(p.gui.editor, parent);
        ok = open_window(p.gui.editor, parent);
        if ok && changed editor_resized(p);
    });
    if !ok return false;
    // X11 has no callbacks: the host's timer polls it. Windows and macOS windows have timers of their own.
    #if OS == .LINUX {
        if !p.gui.host_timer || !p.gui.host_timer.register_timer(p.host, GUI_TIMER_MS, *p.gui.timer_id) {
            p.gui.timer_id = C.CLAP_INVALID_ID;
        }
    }
    return true;
}

// --- The editor's edits

editor_value :: (data: *void, index: int) -> float64 {
    return param_value((cast(*Clap_Plugin) data).instance, index);
}

// The system's scale changed the editor's size: ask the host for it, in get_size's units.
editor_resized :: (data: *void) {
    p := cast(*Clap_Plugin) data;
    if !p.gui.editor || !p.gui.host_gui || !p.gui.host_gui.request_resize return;
    w, h := physical_size(p.gui.editor);
    #if OS == .MACOS { w = p.gui.editor.width; h = p.gui.editor.height; }
    p.gui.host_gui.request_resize(p.host, cast(u32) w, cast(u32) h);
}

editor_begin :: (data: *void, index: int) {
    p := cast(*Clap_Plugin) data;
    atomic_store(*p.gui.slots[index].open, 1);
    mark_edit(p);
}

editor_perform :: (data: *void, index: int, value: float64) {
    p := cast(*Clap_Plugin) data;
    if class.params[index].flags & .READ_ONLY return;
    request_param(p.instance, index, value);
    slot := *p.gui.slots[index];
    v := param_value(p.instance, index);
    atomic_store(*slot.value, (cast(*u64) *v).*);
    atomic_store(*slot.has_value, 1);
    mark_edit(p);
}

editor_end :: (data: *void, index: int) {
    p := cast(*Clap_Plugin) data;
    atomic_store(*p.gui.slots[index].open, 0);
    mark_edit(p);
}

mark_edit :: (p: *Clap_Plugin) {
    if atomic_exchange(*p.gui.any_edit, 1) return;
    if p.host_params && p.host_params.request_flush p.host_params.request_flush(p.host);
}

// Sends what the editor did to the host, from process or flush, as events at time 0: for each parameter a begin if the
// host has no gesture open, the latest value, and an end if the editor's gesture is over. An event the host won't take
// stays for the next time, so pairs stay paired and the last value still arrives.
send_gui_edits :: (p: *Clap_Plugin, out: *C.clap_output_events) #no_context {
    if !out || !p.gui.slots.count || !atomic_exchange(*p.gui.any_edit, 0) return;
    for * slot, index: p.gui.slots {
        // `open` first: an end is written after its value, so seeing the end means seeing that value.
        open := atomic_load(*slot.open) != 0;
        has := atomic_exchange(*slot.has_value, 0) != 0;
        if !slot.host_open && (has || open) {
            if !push_gesture(out, C.CLAP_EVENT.PARAM_GESTURE_BEGIN, class.params[index].id) {
                if has atomic_store(*slot.has_value, 1);
                atomic_store(*p.gui.any_edit, 1);
                return;
            }
            slot.host_open = true;
        }
        if has {
            bits := atomic_load(*slot.value);
            e: C.clap_event_param_value;
            e.header = .{size_of(C.clap_event_param_value), 0, C.CLAP_CORE_EVENT_SPACE_ID, xx C.CLAP_EVENT.PARAM_VALUE, 0};
            e.param_id = class.params[index].id;
            e.note_id = -1; e.port_index = -1; e.channel = -1; e.key = -1;
            e.value = (cast(*float64) *bits).*;
            if !out.try_push(out, *e.header) {
                atomic_store(*slot.has_value, 1);
                atomic_store(*p.gui.any_edit, 1);
                return;
            }
        }
        if !open && slot.host_open {
            if !push_gesture(out, C.CLAP_EVENT.PARAM_GESTURE_END, class.params[index].id) {
                atomic_store(*p.gui.any_edit, 1);
                return;
            }
            slot.host_open = false;
        }
    }
}

push_gesture :: (out: *C.clap_output_events, type: C.CLAP_EVENT, id: u32) -> bool #no_context {
    e: C.clap_event_param_gesture;
    e.header = .{size_of(C.clap_event_param_gesture), 0, C.CLAP_CORE_EVENT_SPACE_ID, xx type, 0};
    e.param_id = id;
    return out.try_push(out, *e.header);
}
