// The test host's Audio Unit side, macOS only: loads a .component's library, registers its factory with the system
// in this process (AudioComponentRegister), and drives an instance through Apple's AudioUnit calls, so what's tested
// is what a DAW reaches. Everything runs on the calling thread.

AU :: #import "audio-unit/c";
#import "audio-unit";

// What a .component's Info.plist says about its first AudioComponents entry.
Au_Component :: struct {
    type: string;
    subtype: string;
    manufacturer: string;
    name: string;
    version: u32;
    factory: string;
}

// An Audio Unit instance, initialized and ready to render. Release it with [close].
Au_Instance :: struct {
    using au: *Au_Instance_State;
}

Au_Instance_State :: struct {
    unit: AU.AudioUnit;
    shared: Shared_Library;
    component: Au_Component;
    params: [] Host_Param;
    input_channels: int;
    output_channels: int;
    sample_rate: float64;
    max_frames: int;
    sample_time: float64;
    registered_here: bool;      // registered by this process, rather than found installed
    inputs: [] [] float;        // what the render callback gives, during process
    allocator: Allocator;
}

// Reads a .component bundle's Info.plist. The strings are temporary.
read_au_component :: (path: string) -> Au_Component, error: string {
    plist, ok := read_entire_file(tprint("%/Contents/Info.plist", path), log_errors = false,, temp);
    if !ok return .{}, tprint("% has no Contents/Info.plist", path);
    at := find_index_from_left(plist, "<key>AudioComponents</key>");
    if at < 0 return .{}, tprint("%'s Info.plist has no AudioComponents", path);
    entry := slice(plist, at, plist.count - at);
    c: Au_Component;
    c.type = plist_value(entry, "type");
    c.subtype = plist_value(entry, "subtype");
    c.manufacturer = plist_value(entry, "manufacturer");
    c.name = plist_value(entry, "name");
    c.factory = plist_value(entry, "factoryFunction");
    v := find_index_from_left(entry, "<key>version</key>");
    if v >= 0 {
        rest := slice(entry, v, entry.count - v);
        i := find_index_from_left(rest, "<integer>");
        if i >= 0 { n, ok2 := string_to_int(slice(rest, i + 9, rest.count - i - 9)); if ok2 c.version = cast(u32) n; }
    }
    if c.type.count != 4 || c.subtype.count != 4 || c.manufacturer.count != 4 || !c.factory return .{}, tprint("%'s AudioComponents entry is incomplete", path);
    return c, "";
}

// Loads the .component at `path`, registers it, makes an instance, sets its formats and initializes it.
open_au :: (path: string, sample_rate: float64 = 48000, max_frames := 512) -> Au_Instance, error: string {
    component, error := read_au_component(path);
    if error return .{}, error;
    plist := read_entire_file(tprint("%/Contents/Info.plist", path),, temp);
    binary := tprint("%/Contents/MacOS/%", path, plist_value(plist, "CFBundleExecutable"));

    result: Au_Instance;
    result.au = New(Au_Instance_State);
    result.allocator = context.allocator;
    result.sample_rate = sample_rate;
    result.max_frames = max_frames;
    result.component = .{copy_string(component.type), copy_string(component.subtype), copy_string(component.manufacturer), copy_string(component.name), component.version, copy_string(component.factory)};

    shared, load_error := open_shared_library(binary);
    if load_error { close(*result); return .{}, load_error; }
    result.shared = shared;
    factory := cast(AU.AudioComponentFactoryFunction) find_symbol(shared, component.factory);
    if !factory { close(*result); return .{}, tprint("% doesn't export %", binary, component.factory); }

    description := AU.AudioComponentDescription.{four_char_code(component.type), four_char_code(component.subtype), four_char_code(component.manufacturer), 0, 0};
    name := cf_string(component.name);
    registered := AU.AudioComponentRegister(*description, name, component.version, factory);
    AU.CFRelease(name);
    result.registered_here = registered != null;
    if !registered {
        // Registering in-process can fail; then use the copy installed in ~/Library/Audio/Plug-Ins/Components, if any.
        registered = AU.AudioComponentFindNext(null, *description);
        if !registered { close(*result); return .{}, tprint("AudioComponentRegister failed, and no %/%/% is installed", component.type, component.subtype, component.manufacturer); }
    }
    unit: AU.AudioComponentInstance;
    status := AU.AudioComponentInstanceNew(registered, *unit);
    if status != 0 || !unit { close(*result); return .{}, tprint("AudioComponentInstanceNew failed: %", status); }
    result.unit = unit;

    channels :: (unit: AU.AudioUnit, scope: u32) -> int {
        count: u32;
        size: u32 = size_of(u32);
        if AU.AudioUnitGetProperty(unit, AU.kAudioUnitProperty_ElementCount, scope, 0, *count, *size) != 0 || count == 0 return 0;
        f: AU.AudioStreamBasicDescription;
        size = size_of(AU.AudioStreamBasicDescription);
        if AU.AudioUnitGetProperty(unit, AU.kAudioUnitProperty_StreamFormat, scope, 0, *f, *size) != 0 return 0;
        return f.mChannelsPerFrame;
    }
    result.input_channels = channels(unit, AU.kAudioUnitScope_Input);
    result.output_channels = channels(unit, AU.kAudioUnitScope_Output);

    set :: (unit: AU.AudioUnit, property: u32, scope: u32, data: *$T) -> s32 {
        return AU.AudioUnitSetProperty(unit, property, scope, 0, data, size_of(T));
    }
    for scope: u32.[AU.kAudioUnitScope_Input, AU.kAudioUnitScope_Output] {
        n := ifx scope == AU.kAudioUnitScope_Input then result.input_channels else result.output_channels;
        if n == 0 continue;
        f := AU.AudioStreamBasicDescription.{sample_rate, AU.kAudioFormatLinearPCM, AU.kAudioFormatFlagsNativeFloatPacked | AU.kAudioFormatFlagIsNonInterleaved, 4, 1, 4, cast(u32) n, 32, 0};
        status = set(unit, AU.kAudioUnitProperty_StreamFormat, scope, *f);
        if status != 0 { close(*result); return .{}, tprint("setting the stream format failed: %", status); }
    }
    frames := cast(u32) max_frames;
    status = set(unit, AU.kAudioUnitProperty_MaximumFramesPerSlice, AU.kAudioUnitScope_Global, *frames);
    if status != 0 { close(*result); return .{}, tprint("setting MaximumFramesPerSlice failed: %", status); }
    if result.input_channels {
        callback := AU.AURenderCallbackStruct.{give_input, result.au};
        status = set(unit, AU.kAudioUnitProperty_SetRenderCallback, AU.kAudioUnitScope_Input, *callback);
        if status != 0 { close(*result); return .{}, tprint("setting the render callback failed: %", status); }
    }
    status = AU.AudioUnitInitialize(unit);
    if status != 0 { close(*result); return .{}, tprint("AudioUnitInitialize failed: %", status); }

    size: u32;
    writable: AU.Boolean;
    AU.AudioUnitGetPropertyInfo(unit, AU.kAudioUnitProperty_ParameterList, AU.kAudioUnitScope_Global, 0, *size, *writable);
    ids := NewArray(size / 4, u32,, temp);
    if size AU.AudioUnitGetProperty(unit, AU.kAudioUnitProperty_ParameterList, AU.kAudioUnitScope_Global, 0, ids.data, *size);
    params := NewArray(ids.count, Host_Param);
    result.params = params;
    for ids {
        info: AU.AudioUnitParameterInfo;
        info_size: u32 = size_of(AU.AudioUnitParameterInfo);
        status = AU.AudioUnitGetProperty(unit, AU.kAudioUnitProperty_ParameterInfo, AU.kAudioUnitScope_Global, it, *info, *info_size);
        if status != 0 { close(*result); return .{}, tprint("no ParameterInfo for %: %", it, status); }
        name_text := ifx info.cfNameString then from_cf_string(info.cfNameString) else to_string(info.name.data);
        params[it_index] = .{id = it, name = copy_string(name_text), unit = copy_string(from_cf_string(info.unitName)), min = info.minValue, max = info.maxValue, default_value = info.defaultValue, flags = info.flags};
        if info.flags & AU.kAudioUnitParameterFlag_CFNameRelease AU.CFRelease(info.cfNameString);
    }
    return result, "";
} @Opens

// Uninitializes and disposes of the instance. The library stays loaded, since the system keeps its factory. Safe
// twice, and on a zero value.
close :: (instance: *Au_Instance) {
    if !instance.au return;
    push_allocator(instance.allocator);
    if instance.unit {
        AU.AudioUnitUninitialize(instance.unit);
        AU.AudioComponentInstanceDispose(instance.unit);
    }
    for instance.params { free(it.name); free(it.unit); }
    array_free(instance.params);
    c := instance.component;
    free(c.type); free(c.subtype); free(c.manufacturer); free(c.name); free(c.factory);
    free(instance.au);
    instance.* = .{};
}

// The index of the parameter named `name`, or -1.
find_param :: (instance: Au_Instance, name: string) -> int {
    for instance.params if it.name == name return it_index;
    return -1;
} @UseResult

// The parameter's value, as the unit reports it.
param_value :: (instance: Au_Instance, id: u32) -> float64, ok: bool {
    v: float32;
    status := AU.AudioUnitGetParameter(instance.unit, id, AU.kAudioUnitScope_Global, 0, *v);
    return v, status == 0;
}

// kAudioUnitProperty_Latency, in seconds, and the unit's status.
latency :: (instance: Au_Instance) -> float64, s32 {
    seconds: float64;
    size: u32 = size_of(float64);
    status := AU.AudioUnitGetProperty(instance.unit, AU.kAudioUnitProperty_Latency, AU.kAudioUnitScope_Global, 0, *seconds, *size);
    return seconds, status;
}

// Schedules parameter `id` to become `value` at sample `time` of the next [process], as AudioUnitScheduleParameters
// does for automation. Returns the unit's status.
set_param :: (instance: Au_Instance, id: u32, value: float64, time := 0) -> s32 {
    e: AU.AudioUnitParameterEvent;
    e.scope = AU.kAudioUnitScope_Global;
    e.parameter = id;
    e.eventType = AU.kParameterEvent_Immediate;
    e.eventValues.immediate = .{cast(u32) time, cast(float32) value};
    return AU.AudioUnitScheduleParameters(instance.unit, *e, 1);
}

// Schedules a ramp of parameter `id` from `start` to `end` over `frames` samples from `time`.
ramp_param :: (instance: Au_Instance, id: u32, start: float64, end: float64, time: int, frames: int) -> s32 {
    e: AU.AudioUnitParameterEvent;
    e.scope = AU.kAudioUnitScope_Global;
    e.parameter = id;
    e.eventType = AU.kParameterEvent_Ramped;
    e.eventValues.ramp = .{cast(s32) time, cast(u32) frames, cast(float32) start, cast(float32) end};
    return AU.AudioUnitScheduleParameters(instance.unit, *e, 1);
}

// Sets parameter `id` at once, as a host's knob does (AudioUnitSetParameter).
set_param_now :: (instance: Au_Instance, id: u32, value: float64) -> s32 {
    return AU.AudioUnitSetParameter(instance.unit, id, AU.kAudioUnitScope_Global, 0, cast(float32) value, 0);
}

// Sends a MIDI message at sample `time` of the next [process]. Only instruments and note effects take MIDI.
send_midi :: (instance: Au_Instance, bytes: [3] u8, time := 0) -> s32 {
    return AU.MusicDeviceMIDIEvent(instance.unit, bytes[0], bytes[1], bytes[2], cast(u32) time);
}

// Renders `frames` samples into `outputs`, pulling `inputs` through the render callback. Returns the unit's status.
process :: (instance: Au_Instance, inputs: [] [] float, outputs: [] [] float, frames := -1) -> s32 {
    n := frames;
    if n < 0 n = ifx outputs.count then outputs[0].count else 0;
    state := instance.au;
    state.inputs = inputs;
    storage: [8 + 32 * size_of(AU.AudioBuffer)] u8 #align 8;
    list := cast(*AU.AudioBufferList) storage.data;
    list.mNumberBuffers = cast(u32) outputs.count;
    buffers := list.mBuffers.data;
    for outputs buffers[it_index] = .{1, cast(u32) (n * 4), it.data};
    stamp: AU.AudioTimeStamp;
    stamp.mSampleTime = state.sample_time;
    stamp.mFlags = 1;    // kAudioTimeStampSampleTimeValid
    flags: AU.AudioUnitRenderActionFlags;
    status := AU.AudioUnitRender(instance.unit, *flags, *stamp, 0, cast(u32) n, list);
    // A unit may render into its own buffers when given none; these were given, so they must still be ours.
    for outputs if buffers[it_index].mData != it.data && status == 0 memcpy(it.data, buffers[it_index].mData, n * 4);
    state.sample_time += n;
    state.inputs = .[];
    return status;
}

// The unit's ClassInfo, its saved state: the "data" bytes in it, from `context.allocator`. False on failure.
save_state :: (instance: Au_Instance) -> [] u8, ok: bool {
    list: AU.CFPropertyListRef;
    size: u32 = size_of(AU.CFPropertyListRef);
    if AU.AudioUnitGetProperty(instance.unit, AU.kAudioUnitProperty_ClassInfo, AU.kAudioUnitScope_Global, 0, *list, *size) != 0 || !list return .[], false;
    defer AU.CFRelease(list);
    key := cf_string("data");
    data := AU.CFDictionaryGetValue(list, key);
    AU.CFRelease(key);
    if !data return .[], false;
    bytes := NewArray(AU.CFDataGetLength(data), u8);
    memcpy(bytes.data, AU.CFDataGetBytePtr(data), bytes.count);
    return bytes, true;
}

// Sets ClassInfo to a dictionary with this unit's codes and `bytes` as its "data". Returns the unit's status.
load_state :: (instance: Au_Instance, bytes: [] u8, type_override := "") -> s32 {
    d := AU.CFDictionaryCreateMutable(null, 0, *AU.kCFTypeDictionaryKeyCallBacks, *AU.kCFTypeDictionaryValueCallBacks);
    defer AU.CFRelease(d);
    put :: (d: *void, name: string, value: *void) { key := cf_string(name); AU.CFDictionarySetValue(d, key, value); AU.CFRelease(key); AU.CFRelease(value); }
    number :: (code: string) -> *void { v := cast(s32) four_char_code(code); return AU.CFNumberCreate(null, AU.kCFNumberSInt32Type, *v); }
    put(d, "type", number(ifx type_override then type_override else instance.component.type));
    put(d, "subtype", number(instance.component.subtype));
    put(d, "manufacturer", number(instance.component.manufacturer));
    put(d, "data", AU.CFDataCreate(null, bytes.data, bytes.count));
    list := d;
    return AU.AudioUnitSetProperty(instance.unit, AU.kAudioUnitProperty_ClassInfo, AU.kAudioUnitScope_Global, 0, *list, size_of(AU.CFPropertyListRef));
}

// One of the unit's factory presets. The name is temporary.
Au_Factory_Preset :: struct { number: s32; name: string; }

// kAudioUnitProperty_FactoryPresets, in temporary storage, and the unit's status: an error for a unit with none.
factory_presets :: (instance: Au_Instance) -> [] Au_Factory_Preset, s32 {
    array: AU.CFArrayRef;
    size: u32 = size_of(AU.CFArrayRef);
    status := AU.AudioUnitGetProperty(instance.unit, AU.kAudioUnitProperty_FactoryPresets, AU.kAudioUnitScope_Global, 0, *array, *size);
    if status != 0 || !array return .[], status;
    defer AU.CFRelease(array);
    result := NewArray(AU.CFArrayGetCount(array), Au_Factory_Preset,, temp);
    for * result {
        preset := cast(*AU.AUPreset) AU.CFArrayGetValueAtIndex(array, it_index);
        it.* = .{preset.presetNumber, copy_string(from_cf_string(preset.presetName),, temp)};
    }
    return result, 0;
}

// kAudioUnitProperty_PresentPreset: its number, and its name in temporary storage.
present_preset :: (instance: Au_Instance) -> s32, string {
    preset: AU.AUPreset;
    size: u32 = size_of(AU.AUPreset);
    if AU.AudioUnitGetProperty(instance.unit, AU.kAudioUnitProperty_PresentPreset, AU.kAudioUnitScope_Global, 0, *preset, *size) != 0 return -1, "";
    name := copy_string(from_cf_string(preset.presetName),, temp);
    AU.CFRelease(preset.presetName);    // the caller's, as Apple's header says
    return preset.presetNumber, name;
}

// Sets kAudioUnitProperty_PresentPreset to factory preset `number`, as a host's preset menu does. The unit's status.
set_present_preset :: (instance: Au_Instance, number: s32) -> s32 {
    preset := AU.AUPreset.{presetNumber = number};
    return AU.AudioUnitSetProperty(instance.unit, AU.kAudioUnitProperty_PresentPreset, AU.kAudioUnitScope_Global, 0, *preset, size_of(AU.AUPreset));
}

// The "name" kept in the unit's ClassInfo, in temporary storage.
class_info_name :: (instance: Au_Instance) -> string {
    list: AU.CFPropertyListRef;
    size: u32 = size_of(AU.CFPropertyListRef);
    if AU.AudioUnitGetProperty(instance.unit, AU.kAudioUnitProperty_ClassInfo, AU.kAudioUnitScope_Global, 0, *list, *size) != 0 || !list return "";
    defer AU.CFRelease(list);
    key := cf_string("name");
    name := AU.CFDictionaryGetValue(list, key);
    AU.CFRelease(key);
    if !name return "";
    return copy_string(from_cf_string(name),, temp);
}

// The unit's text for a value of parameter `id`, in temporary storage.
value_to_text :: (instance: Au_Instance, id: u32, value: float64) -> string, ok: bool {
    v := cast(float32) value;
    s := AU.AudioUnitParameterStringFromValue.{id, *v, null};
    size: u32 = size_of(type_of(s));
    if AU.AudioUnitGetProperty(instance.unit, AU.kAudioUnitProperty_ParameterStringFromValue, AU.kAudioUnitScope_Global, 0, *s, *size) != 0 || !s.outString return "", false;
    defer AU.CFRelease(s.outString);
    return from_cf_string(s.outString), true;
}

// The value names of an enum parameter, in temporary storage.
value_strings :: (instance: Au_Instance, id: u32) -> [] string {
    array: AU.CFArrayRef;
    size: u32 = size_of(AU.CFArrayRef);
    if AU.AudioUnitGetProperty(instance.unit, AU.kAudioUnitProperty_ParameterValueStrings, AU.kAudioUnitScope_Global, id, *array, *size) != 0 || !array return .[];
    defer AU.CFRelease(array);
    result := NewArray(AU.CFArrayGetCount(array), string,, temp);
    for * result it.* = from_cf_string(AU.CFArrayGetValueAtIndex(array, it_index));
    return result;
}

#scope_file

give_input :: (ref: *void, flags: *AU.AudioUnitRenderActionFlags, stamp: *AU.AudioTimeStamp, bus: u32, frames: u32, data: *AU.AudioBufferList) -> AU.OSStatus #c_call {
    state := cast(*Au_Instance_State) ref;
    buffers := data.mBuffers.data;
    for c: 0..cast(int) data.mNumberBuffers - 1 {
        out := cast(*float) buffers[c].mData;
        if !out continue;
        for i: 0..cast(int) frames - 1 out[i] = ifx c < state.inputs.count && i < state.inputs[c].count then state.inputs[c][i] else 0;
    }
    return 0;
}

#scope_export

// The unit's Cocoa editor, as a host gets it: kAudioUnitProperty_CocoaUI names a bundle and a class; NSBundle loads
// the class, which must conform to AUCocoaUIBase, and its uiViewForAudioUnit:withSize: gives the view. The view is put
// in a new window, so it can take mouse events. The error is temporary text.
Au_Editor :: struct {
    window: *void;
    view: *void;
    class_from_bundle: bool;    // NSBundle's classNamed: found the class, as hosts look it up
}

open_au_editor :: (instance: Au_Instance) -> Au_Editor, error: string {
    info: AU.AudioUnitCocoaViewInfo;
    size: u32 = size_of(AU.AudioUnitCocoaViewInfo);
    status := AU.AudioUnitGetProperty(instance.unit, AU.kAudioUnitProperty_CocoaUI, AU.kAudioUnitScope_Global, 0, *info, *size);
    if status != 0 return .{}, tprint("no CocoaUI property: %", status);
    defer { AU.CFRelease(info.mCocoaAUViewBundleLocation); AU.CFRelease(info.mCocoaAUViewClass[0]); }
    name := from_cf_string(info.mCocoaAUViewClass[0]);
    ensure_application();
    result: Au_Editor;
    bundle := send(cls("NSBundle"), "bundleWithURL:", info.mCocoaAUViewBundleLocation);
    factory_class: *void;
    if bundle factory_class = send(bundle, "classNamed:", info.mCocoaAUViewClass[0]);
    result.class_from_bundle = factory_class != null;
    if !factory_class factory_class = objc_lookUpClass(temp_c_string(name));
    if !factory_class return .{}, tprint("no class % at all", name);
    proto := objc_getProtocol("AUCocoaUIBase");
    if !proto || !class_conformsToProtocol(factory_class, proto) return .{}, tprint("% doesn't conform to AUCocoaUIBase", name);
    factory := send(send(factory_class, "alloc"), "init");
    defer send(factory, "release");
    make := cast(#type (r: *void, s: *void, unit: *void, size: NS_Size) -> *void #c_call) cast(*void) objc_msgSend;
    view := make(factory, sel("uiViewForAudioUnit:withSize:"), instance.unit, .{400, 300});
    if !view return .{}, "uiViewForAudioUnit:withSize: gave no view";
    height := send_frame_height(view);
    init := cast(#type (r: *void, s: *void, rect: NS_Rect, style: u64, backing: u64, defer_: s8) -> *void #c_call) cast(*void) objc_msgSend;
    window := init(send(cls("NSWindow"), "alloc"), sel("initWithContentRect:styleMask:backing:defer:"), .{.{100, 100}, .{400, height}}, 1, 2, 0);
    send(window, "setReleasedWhenClosed:", null);
    send(send(window, "contentView"), "addSubview:", view);
    send(window, "orderFront:", null);
    result.window = window;
    result.view = view;
    return result, "";
}

// Mouse input to the AU editor's view, at (x, y) in points from its top left.
send_mouse :: (editor: Au_Editor, what: Mouse, x: int, y: int, time_ms: u64 = 0) {
    if !editor.view || what == .WHEEL_UP || what == .WHEEL_DOWN return;
    p := NS_Point.{cast(float64) x, send_frame_height(editor.view) - y};
    type: u64 = cast(u64) (ifx what == .PRESS then 1 else ifx what == .RELEASE then 2 else 6);
    e := make_ns_mouse_event(editor.window, type, p, time_ms / 1000.0);
    selector := ifx what == .PRESS then "mouseDown:" else ifx what == .RELEASE then "mouseUp:" else "mouseDragged:";
    send(editor.view, selector, e);
}

// Closes the editor's window; the view, which the window held, is freed, and frees its editor.
close :: (editor: *Au_Editor) {
    if editor.window { send(editor.view, "removeFromSuperview"); send(editor.window, "close"); send(editor.window, "release"); }
    editor.* = .{};
}
