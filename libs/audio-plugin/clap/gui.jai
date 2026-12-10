// CLAP's gui and timer-support extensions: the editor, embedded in the host's window (not floating).
//
// Edits from the editor, on the main thread, go to the core at once (request_param) and to the host as
// PARAM_GESTURE_BEGIN, PARAM_VALUE and PARAM_GESTURE_END events, through a queue that process or params.flush
// empties; the editor asks for a flush when it adds to it. On Linux the host's timer drives the X11 window.

#if OS == .LINUX        GUI_API :: C.CLAP_WINDOW_API_X11;
else #if OS == .WINDOWS GUI_API :: C.CLAP_WINDOW_API_WIN32;
else #if OS == .MACOS   GUI_API :: C.CLAP_WINDOW_API_COCOA;
else                    GUI_API :: "";

GUI_TIMER_MS :: 30;

Gui_Edit_Kind :: enum u8 { BEGIN; VALUE; END; }

Gui_Edit :: struct {
    kind: Gui_Edit_Kind;
    param_id: u32;
    value: float64;
}

GUI_QUEUE :: 256;

// The editor's state on a Clap_Plugin. The queue has one writer, the main thread, and one reader, whichever thread
// runs process or flush; `head` and `tail` count edits written and read, atomically.
Clap_Gui :: struct {
    editor: *Editor;
    host_gui: *C.clap_host_gui;
    host_timer: *C.clap_host_timer_support;
    timer_id: C.clap_id = C.CLAP_INVALID_ID;
    queue: [GUI_QUEUE] Gui_Edit;
    head: u64;
    tail: u64;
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
        if !p.gui.editor || scale <= 0 return false;
        // The host's scale wins over the system's (gui/scale.jai); the host asks for the size after this.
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
    can_resize = (plugin: *C.clap_plugin) -> bool #c_call { return editor_can_resize(class); },
    get_resize_hints = (plugin: *C.clap_plugin, hints: *C.clap_gui_resize_hints) -> bool #c_call {
        if !hints || !editor_can_resize(class) return false;
        hints.can_resize_horizontally = true;
        hints.can_resize_vertically = true;
        hints.preserve_aspect_ratio = false;
        return true;
    },
    adjust_size = (plugin: *C.clap_plugin, width: *u32, height: *u32) -> bool #c_call {
        p := from(plugin);
        if !p.gui.editor || !width || !height || !editor_can_resize(class) return false;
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
        if !p.gui.editor || !editor_can_resize(class) return false;
        with_main_context(#code {
            w, h := host_to_logical(p.gui.editor, width, height);
            set_editor_size(p.gui.editor, w, h);
        });
        return true;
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
    queue_edit(p, .{.BEGIN, class.params[index].id, 0});
}

editor_perform :: (data: *void, index: int, value: float64) {
    p := cast(*Clap_Plugin) data;
    request_param(p.instance, index, value);
    queue_edit(p, .{.VALUE, class.params[index].id, param_value(p.instance, index)});
}

editor_end :: (data: *void, index: int) {
    p := cast(*Clap_Plugin) data;
    queue_edit(p, .{.END, class.params[index].id, 0});
}

queue_edit :: (p: *Clap_Plugin, edit: Gui_Edit) {
    g := *p.gui;
    head := atomic_load(*g.head);
    if head - atomic_load(*g.tail) >= GUI_QUEUE return;     // full: the host isn't processing or flushing
    g.queue[head % GUI_QUEUE] = edit;
    atomic_store(*g.head, head + 1);
    if p.host_params && p.host_params.request_flush p.host_params.request_flush(p.host);
}

// Sends the queued edits to the host as events at time 0, from process or flush.
send_gui_edits :: (p: *Clap_Plugin, out: *C.clap_output_events) #no_context {
    if !out return;
    g := *p.gui;
    tail := atomic_load(*g.tail);
    head := atomic_load(*g.head);
    while tail < head {
        edit := g.queue[tail % GUI_QUEUE];
        if edit.kind == .VALUE {
            e: C.clap_event_param_value;
            e.header = .{size_of(C.clap_event_param_value), 0, C.CLAP_CORE_EVENT_SPACE_ID, xx C.CLAP_EVENT.PARAM_VALUE, 0};
            e.param_id = edit.param_id;
            e.note_id = -1; e.port_index = -1; e.channel = -1; e.key = -1;
            e.value = edit.value;
            if !out.try_push(out, *e.header) break;
        } else {
            e: C.clap_event_param_gesture;
            type := ifx edit.kind == .BEGIN then C.CLAP_EVENT.PARAM_GESTURE_BEGIN else C.CLAP_EVENT.PARAM_GESTURE_END;
            e.header = .{size_of(C.clap_event_param_gesture), 0, C.CLAP_CORE_EVENT_SPACE_ID, xx type, 0};
            e.param_id = edit.param_id;
            if !out.try_push(out, *e.header) break;
        }
        tail += 1;
    }
    atomic_store(*g.tail, tail);
}
