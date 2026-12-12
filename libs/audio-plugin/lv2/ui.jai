// The LV2 UI: the same editor as every format's (audio-plugin/gui), embedded in the host's window as an ui:X11UI on
// Linux, ui:WindowsUI on Windows and ui:CocoaUI on macOS, from the plugin's own library (`lv2ui_descriptor`).
//
// An LV2 UI talks to its plugin only through ports, so this needs no instance-access and works when a host runs the UI
// apart from the plugin: the editor draws from a table of values the host keeps it told of (port_event), and an edit
// goes to the host through its write function, as a new control port value, which the plugin reads at its next run.
// A gesture is the host's ui:touch, if it gives one. The editor runs on the host's UI thread; on Linux the host's
// idle calls (ui:idleInterface) poll the X11 window.

Lv2_Ui :: struct {
    editor: *Editor;
    shadow: *Plugin_Instance;       // for the editor's parameter list; it never processes
    values: [] float64;             // by parameter index: what the host last said, or the editor last wrote
    port_of: [] u32;                // by parameter index: its control port
    write: Lv2.UI_Write_Function;
    controller: Lv2.UI_Controller;
    touch: *Lv2.UI_Touch;
    resize: *Lv2.UI_Resize;         // the host's, to ask it for another size, or null
}

ui_descriptor := Lv2.UI_Descriptor.{
    instantiate = ui_instantiate,
    cleanup = (handle: Lv2.UI_Handle) #c_call {
        u := cast(*Lv2_Ui) handle;
        with_main_context(#code {
            destroy_editor(u.editor);
            destroy_instance(u.shadow);
            push_allocator(plugin_heap());
            array_free(u.values);
            array_free(u.port_of);
            free(u);
        });
    },
    port_event = (handle: Lv2.UI_Handle, port: u32, size: u32, format: u32, buffer: *void) #c_call {
        u := cast(*Lv2_Ui) handle;
        if format != 0 || size != 4 || !buffer || port >= cast(u32) ports.count return;
        index := ports[port].param;
        if index < 0 return;
        value := (cast(*float32) buffer).*;
        if !(value == value) return;        // a NaN is no change
        with_main_context(#code { u.values[index] = clamp_param(class.params[index], value); });
    },
    extension_data = (uri: *u8) -> *void #c_call {
        if c_string_is(uri, Lv2.UI__idleInterface) return *idle_interface;
        return null;
    },
};

idle_interface := Lv2.UI_Idle_Interface.{
    idle = (handle: Lv2.UI_Handle) -> s32 #c_call {
        u := cast(*Lv2_Ui) handle;
        with_main_context(#code { poll_window(u.editor); });
        return 0;
    },
};

// lv2ui_descriptor: the one UI, for index 0. The plugin's descriptor must have been asked for first, as hosts do; if
// not, it's made here.
ui_entry :: (index: u32, get_class: () -> *Plugin_Class #c_call) -> *Lv2.UI_Descriptor #c_call {
    if index != 0 || !LV2_UI_CLASS return null;
    entry(0, get_class);
    return *ui_descriptor;
}

#scope_file

ui_instantiate :: (d: *Lv2.UI_Descriptor, plugin_uri: *u8, bundle_path: *u8, write: Lv2.UI_Write_Function, controller: Lv2.UI_Controller, widget: *Lv2.UI_Widget, features: **Lv2.Feature) -> Lv2.UI_Handle #c_call {
    if !class || !c_string_is(plugin_uri, to_string(descriptor.URI)) return null;
    result: *Lv2_Ui;
    with_main_context(#code {
        parent, _ := find_feature(features, Lv2.UI__parent);
        u := New(Lv2_Ui,, plugin_heap());
        u.write = write;
        u.controller = controller;
        touch, has_touch := find_feature(features, Lv2.UI__touch);
        if has_touch u.touch = cast(*Lv2.UI_Touch) touch;
        u.shadow = create_instance(class);
        u.values = NewArray(class.params.count, float64,, plugin_heap());
        u.port_of = NewArray(class.params.count, u32,, plugin_heap());
        for class.params u.values[it_index] = it.default_value;
        for ports if it.param >= 0 u.port_of[it.param] = cast(u32) it_index;
        resize, _ := find_feature(features, Lv2.UI__resize);
        u.resize = cast(*Lv2.UI_Resize) resize;
        u.editor = create_editor(u.shadow, .{u, ui_begin, ui_perform, ui_end, ui_value});
        u.editor.resized = ui_resized;
        #if OS != .MACOS {      // there the view takes its window's own scale
            u.editor.host_scale = host_scale_option(features);
            use_system_scale(u.editor, parent);
        }
        opened := open_window(u.editor, parent);
        if !opened {
            print("audio-plugin: % couldn't open its editor in the host's window\n", class.info.name, to_standard_error = true);
            destroy_editor(u.editor);
            destroy_instance(u.shadow);
            push_allocator(plugin_heap());
            array_free(u.values);
            array_free(u.port_of);
            free(u);
        } else {
            if widget {
            #if OS == .LINUX        widget.* = cast(*void) u.editor.window.window;
            else #if OS == .WINDOWS widget.* = cast(*void) u.editor.window.hwnd;
            else #if OS == .MACOS   widget.* = u.editor.window.view;
        }
            ui_resized(u);
            result = u;
        }
    });
    return result;
}

// Tells the host the editor's size, as it opens and when its scale changes.
ui_resized :: (data: *void) {
    u := cast(*Lv2_Ui) data;
    if !u.resize return;
    w, h := physical_size(u.editor);
    #if OS == .MACOS { w = u.editor.width; h = u.editor.height; }   // points
    u.resize.ui_resize(u.resize.handle, cast(s32) w, cast(s32) h);
}

// The scale in the host's options, ui:scaleFactor, or 0. It's a float by the LV2 UI specification.
host_scale_option :: (features: **Lv2.Feature) -> float64 {
    options, has_options := find_feature(features, Lv2.OPTIONS__options);
    map, has_map := find_feature(features, Lv2.URID__map);
    if !has_options || !options || !has_map || !map return 0;
    m := cast(*Lv2.URID_Map) map;
    key  := m.map(m.handle, Lv2.UI__scaleFactor.data);
    type := m.map(m.handle, Lv2.ATOM__Float.data);
    option := cast(*Lv2.Options_Option) options;
    while option.key {
        if option.key == key && option.type == type && option.size == 4 && option.value {
            scale := cast(float64) (cast(*float32) option.value).*;
            if !is_number(scale) return 0;
            return ifx scale > 0 then scale else 0.0;
        }
        option += 1;
    }
    return 0;
}

ui_value :: (data: *void, index: int) -> float64 {
    return (cast(*Lv2_Ui) data).values[index];
}

ui_begin :: (data: *void, index: int) {
    u := cast(*Lv2_Ui) data;
    if u.touch u.touch.touch(u.touch.handle, u.port_of[index], true);
}

ui_perform :: (data: *void, index: int, value: float64) {
    u := cast(*Lv2_Ui) data;
    u.values[index] = clamp_param(class.params[index], value);
    v := cast(float32) u.values[index];
    if u.write u.write(u.controller, u.port_of[index], 4, 0, *v);
}

ui_end :: (data: *void, index: int) {
    u := cast(*Lv2_Ui) data;
    if u.touch u.touch.touch(u.touch.handle, u.port_of[index], false);
}
