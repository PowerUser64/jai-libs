// The test host's VST3 half: loads any `.vst3` bundle, lists its classes, and runs an audio effect or instrument
// class on known audio, parameter points and notes, all on the calling thread, which acts as both the main thread
// and the audio thread. It plays a host's part only through VST3's interfaces, so a plugin built from any framework
// can be checked with it.
//
// ```jai,ignore
// library, error := open_vst3("Gain.vst3");
// defer close(*library);
// plugin := create_plugin(*library, library.classes[0].cid, sample_rate = 48000, max_frames = 512);
// defer close(*plugin);
// set_param(*plugin, plugin.params[0].id, 0.642612);   // normalized
// process(*plugin, inputs, outputs);
// ```
//
// As for CLAP: what it returns comes from `context.allocator`, which [close] frees under, and errors are temporary.

#import "vst3";

// A loaded `.vst3` module. Release it with [close].
Vst3_Library :: struct {
    path: string;
    binary: string;                 // the shared library inside the bundle
    shared: Shared_Library;
    factory: *Vst3.IPluginFactory;
    factory2: *Vst3.IPluginFactory2;
    factory_info: Vst3.PFactoryInfo;
    classes: [] Vst3_Class_Description;
    entered: bool;                  // ModuleEntry, InitDll or bundleEntry succeeded
    allocator: Allocator;
}

// What the factory says about one class.
Vst3_Class_Description :: struct {
    cid: Tuid;
    category: string;
    name: string;
    vendor: string;          // from PClassInfo2; empty if the factory has no IPluginFactory2
    version: string;
    sdk_version: string;
    subcategories: string;
    class_flags: u32;
    cardinality: s32;
}

// What the controller says about one parameter.
Vst3_Param :: struct {
    id: u32;
    title: string;
    short_title: string;
    units: string;
    step_count: s32;
    default_normalized: float64;
    flags: s32;              // ParameterInfo flags: kCanAutomate 1, kIsReadOnly 2, kIsList 8, kIsHidden 16, kIsBypass 0x10000
}

// An instance, set up and processing. Release it with [close]. Its state is on the heap, because the host objects
// inside it are handed to the plugin; a copy of this is the same instance.
Vst3_Instance :: struct {
    using state: *Vst3_Instance_State;
}

Vst3_Instance_State :: struct {
    component: *Vst3.IComponent;
    processor: *Vst3.IAudioProcessor;
    controller: *Vst3.IEditController;
    separate_controller: bool;      // made from getControllerClassId's class, rather than queried from the component
    params: [] Vst3_Param;
    input_channels: s32;
    output_channels: s32;
    event_inputs: s32;
    event_outputs: s32;
    sample_rate: float64;
    max_frames: int;
    continuous_time: s64;
    active: bool;
    processing: bool;
    transport: Host_Transport;      // from [set_transport]
    has_transport: bool;
    sidechain_channels: s32;        // of the second audio input, 0 if there's none
    process_mode: s32;              // what each process call says, Vst3.ProcessModes: kRealtime unless [set_process_mode] changed it

    // Host objects the plugin is given.
    handler: Host_Component_Handler;
    application: Host_Application;

    queued_points: [..] Queued_Point;
    queued_events: [..] Vst3.Event;
    queued_bytes: [..] [] u8;       // the SysEx the queued events point to, the host's own
    received: [..] Vst3.Event;      // what the plugin sent in the last process call; a kDataEvent's bytes are the plugin's, until the next
    restarts: [..] s32;             // the flags of each restartComponent call
    allocator: Allocator;
}

Queued_Point :: struct {
    id: u32;
    offset: s32;
    value: float64;
    order: int;
}

// Loads the `.vst3` bundle at `path`, calls the platform's module entry, and lists the factory's classes.
open_vst3 :: (path: string) -> Vst3_Library, error: string {
    library: Vst3_Library;
    library.allocator = context.allocator;
    library.path = copy_string(path);
    base := path;
    while base.count && (base[base.count - 1] == #char "/" || base[base.count - 1] == #char "\\") base.count -= 1;
    slash := max(find_index_from_right(base, "/"), find_index_from_right(base, "\\"));
    name := slice(base, slash + 1, base.count - slash - 1);
    if ends_with(name, ".vst3") name.count -= 5;
    #if OS == .MACOS {
        plist, ok := read_entire_file(tprint("%/Contents/Info.plist", path), log_errors = false,, temp);
        if !ok { close(*library); return .{}, tprint("% has no Contents/Info.plist, so it isn't a bundle", path); }
        executable := vst3_plist_value(plist, "CFBundleExecutable");
        if !executable { close(*library); return .{}, tprint("%'s Info.plist has no CFBundleExecutable", path); }
        binary := tprint("%/Contents/MacOS/%", path, executable);
    } else #if OS == .WINDOWS {
        binary := tprint("%/Contents/x86_64-win/%.vst3", path, name);
    } else #if CPU == .ARM64 {
        binary := tprint("%/Contents/aarch64-linux/%.so", path, name);
    } else {
        binary := tprint("%/Contents/x86_64-linux/%.so", path, name);
    }
    library.binary = copy_string(binary);
    shared, error := open_shared_library(binary);
    if error { close(*library); return .{}, error; }
    library.shared = shared;

    #if OS == .WINDOWS {
        init := cast(#type () -> bool #c_call) find_symbol(shared, "InitDll");
        if init && !init() { close(*library); return .{}, tprint("%'s InitDll failed", path); }
    } else #if OS == .MACOS {
        entry := cast(#type (bundle: *void) -> bool #c_call) find_symbol(shared, "bundleEntry");
        if !entry { close(*library); return .{}, tprint("% exports no bundleEntry", binary); }
        if !entry(null) { close(*library); return .{}, tprint("%'s bundleEntry failed", path); }
    } else {
        entry := cast(#type (handle: *void) -> bool #c_call) find_symbol(shared, "ModuleEntry");
        if !entry { close(*library); return .{}, tprint("% exports no ModuleEntry", binary); }
        if !entry(shared.handle) { close(*library); return .{}, tprint("%'s ModuleEntry failed", path); }
    }
    library.entered = true;

    get_factory := cast(#type () -> *Vst3.IPluginFactory #c_call) find_symbol(shared, "GetPluginFactory");
    if !get_factory { close(*library); return .{}, tprint("% exports no GetPluginFactory", binary); }
    library.factory = get_factory();
    if !library.factory { close(*library); return .{}, tprint("%'s GetPluginFactory returned null", path); }
    f := library.factory;
    if f.lpVtbl.getFactoryInfo(f, *library.factory_info) != Vst3.kResultOk { close(*library); return .{}, tprint("%'s factory gave no info", path); }
    f2: *void;
    if f.lpVtbl.queryInterface(f, *Vst3.IPluginFactory2_iid, *f2) == Vst3.kResultOk library.factory2 = cast(*Vst3.IPluginFactory2) f2;

    count := f.lpVtbl.countClasses(f);
    classes := NewArray(count, Vst3_Class_Description);
    library.classes = classes;
    for 0..count - 1 {
        info: Vst3.PClassInfo;
        if f.lpVtbl.getClassInfo(f, it, *info) != Vst3.kResultOk { close(*library); return .{}, tprint("%'s factory gave no info for class %", path, it); }
        c := *classes[it];
        c.cid = info.cid;
        c.category = copy_string(read_c_string(info.category));
        c.name = copy_string(read_c_string(info.name));
        c.cardinality = info.cardinality;
        if library.factory2 {
            info2: Vst3.PClassInfo2;
            if library.factory2.lpVtbl.getClassInfo2(library.factory2, it, *info2) == Vst3.kResultOk {
                c.vendor = copy_string(read_c_string(info2.vendor));
                c.version = copy_string(read_c_string(info2.version));
                c.sdk_version = copy_string(read_c_string(info2.sdkVersion));
                c.subcategories = copy_string(read_c_string(info2.subCategories));
                c.class_flags = info2.classFlags;
            }
        }
    }
    return library, "";
} @Opens

// Releases the factory, calls the platform's module exit and unloads the library. Close its plugins first. Safe
// twice, and on a zero value.
close :: (library: *Vst3_Library) {
    if !library.allocator.proc return;
    push_allocator(library.allocator);
    if library.factory2 library.factory2.lpVtbl.release(library.factory2);
    if library.factory library.factory.lpVtbl.release(library.factory);
    if library.entered {
        #if OS == .WINDOWS      exit := cast(#type () -> bool #c_call) find_symbol(library.shared, "ExitDll");
        else #if OS == .MACOS   exit := cast(#type () -> bool #c_call) find_symbol(library.shared, "bundleExit");
        else                    exit := cast(#type () -> bool #c_call) find_symbol(library.shared, "ModuleExit");
        if exit exit();
    }
    close(*library.shared);
    for library.classes {
        free(it.category); free(it.name); free(it.vendor); free(it.version); free(it.sdk_version); free(it.subcategories);
    }
    array_free(library.classes);
    free(library.path);
    free(library.binary);
    library.* = .{};
}

// Creates class `cid` as an IComponent, finds its processor and controller, sets them up as hosts do (initialize,
// setComponentHandler, setupProcessing, buses on, setActive, setProcessing) and reads the parameters.
create_plugin :: (library: *Vst3_Library, cid: Tuid, sample_rate: float64 = 48000, max_frames := 512) -> Vst3_Instance, error: string {
    if !library.factory return .{}, "the library isn't open";
    f := library.factory;
    result: Vst3_Instance;
    result.state = New(Vst3_Instance_State);
    result.allocator = context.allocator;
    s := result.state;
    s.handler.lpVtbl = *handler_vtable;
    s.handler.state = s;
    s.application.lpVtbl = *application_vtable;
    setup_host_vtables();

    obj: *void;
    if f.lpVtbl.createInstance(f, cid.data, Vst3.IComponent_iid.data, *obj) != Vst3.kResultOk || !obj {
        close(*result);
        return .{}, tprint("the factory made no component of class %", tuid_to_text(cid));
    }
    s.component = cast(*Vst3.IComponent) obj;
    c := s.component;
    if c.lpVtbl.initialize(c, cast(*Vst3.FUnknown) *s.application) != Vst3.kResultOk { close(*result); return .{}, "the component failed to initialize"; }

    // The controller: a class of its own if getControllerClassId names one, else the component itself.
    controller_cid: Tuid;
    if c.lpVtbl.getControllerClassId(c, *controller_cid) == Vst3.kResultOk {
        if f.lpVtbl.createInstance(f, controller_cid.data, Vst3.IEditController_iid.data, *obj) == Vst3.kResultOk && obj {
            s.controller = cast(*Vst3.IEditController) obj;
            s.separate_controller = true;
            if s.controller.lpVtbl.initialize(s.controller, cast(*Vst3.FUnknown) *s.application) != Vst3.kResultOk { close(*result); return .{}, "the controller failed to initialize"; }
        }
    }
    if !s.controller {
        if c.lpVtbl.queryInterface(c, *Vst3.IEditController_iid, *obj) != Vst3.kResultOk || !obj { close(*result); return .{}, "the component has no edit controller"; }
        s.controller = cast(*Vst3.IEditController) obj;
    }
    if c.lpVtbl.queryInterface(c, *Vst3.IAudioProcessor_iid, *obj) != Vst3.kResultOk || !obj { close(*result); return .{}, "the component has no IAudioProcessor"; }
    s.processor = cast(*Vst3.IAudioProcessor) obj;
    s.controller.lpVtbl.setComponentHandler(s.controller, cast(*Vst3.IComponentHandler) *s.handler);

    audio :: cast(s32) Vst3.MediaTypes.kAudio;
    event :: cast(s32) Vst3.MediaTypes.kEvent;
    input :: cast(s32) Vst3.BusDirections.kInput;
    output :: cast(s32) Vst3.BusDirections.kOutput;
    bus_channels :: (c: *Vst3.IComponent, type: s32, dir: s32) -> s32 {
        if c.lpVtbl.getBusCount(c, type, dir) <= 0 return 0;
        info: Vst3.BusInfo;
        if c.lpVtbl.getBusInfo(c, type, dir, 0, *info) != Vst3.kResultOk return 0;
        c.lpVtbl.activateBus(c, type, dir, 0, 1);
        return info.channelCount;
    }
    s.input_channels = bus_channels(c, audio, input);
    if c.lpVtbl.getBusCount(c, audio, input) > 1 {
        info: Vst3.BusInfo;
        if c.lpVtbl.getBusInfo(c, audio, input, 1, *info) == Vst3.kResultOk s.sidechain_channels = info.channelCount;
    }
    s.output_channels = bus_channels(c, audio, output);
    s.event_inputs = bus_channels(c, event, input);
    s.event_outputs = bus_channels(c, event, output);

    count := s.controller.lpVtbl.getParameterCount(s.controller);
    params := NewArray(count, Vst3_Param);
    s.params = params;
    for 0..count - 1 {
        info: Vst3.ParameterInfo;
        if s.controller.lpVtbl.getParameterInfo(s.controller, it, *info) != Vst3.kResultOk { close(*result); return .{}, tprint("no info for parameter %", it); }
        params[it] = .{info.id, read_utf16(info.title), read_utf16(info.shortTitle), read_utf16(info.units), info.stepCount, info.defaultNormalizedValue, info.flags};
    }

    setup: Vst3.ProcessSetup;
    setup.processMode = cast(s32) Vst3.ProcessModes.kRealtime;
    setup.symbolicSampleSize = cast(s32) Vst3.SymbolicSampleSizes.kSample32;
    setup.maxSamplesPerBlock = cast(s32) max_frames;
    setup.sampleRate = sample_rate;
    if s.processor.lpVtbl.setupProcessing(s.processor, *setup) != Vst3.kResultOk { close(*result); return .{}, "setupProcessing failed"; }
    s.sample_rate = sample_rate;
    s.max_frames = max_frames;
    if c.lpVtbl.setActive(c, 1) != Vst3.kResultOk { close(*result); return .{}, "setActive failed"; }
    s.active = true;
    if s.processor.lpVtbl.setProcessing(s.processor, 1) != Vst3.kResultOk { close(*result); return .{}, "setProcessing failed"; }
    s.processing = true;
    return result, "";
} @Opens

// Stops processing, deactivates, terminates and releases everything. Safe twice, and on a zero value.
close :: (instance: *Vst3_Instance) {
    if !instance.state return;
    push_allocator(instance.allocator);
    s := instance.state;
    if s.processing s.processor.lpVtbl.setProcessing(s.processor, 0);
    if s.active s.component.lpVtbl.setActive(s.component, 0);
    if s.controller {
        s.controller.lpVtbl.setComponentHandler(s.controller, null);
        if s.separate_controller s.controller.lpVtbl.terminate(s.controller);
        s.controller.lpVtbl.release(s.controller);
    }
    if s.processor s.processor.lpVtbl.release(s.processor);
    if s.component {
        s.component.lpVtbl.terminate(s.component);
        s.component.lpVtbl.release(s.component);
    }
    for s.params { free(it.title); free(it.short_title); free(it.units); }
    array_free(s.params);
    array_free(s.queued_points);
    array_free(s.queued_events);
    for s.queued_bytes array_free(it);
    array_free(s.queued_bytes);
    array_free(s.received);
    array_free(s.restarts);
    free(s);
    instance.* = .{};
}

// The index of the parameter titled `title` in `instance.params`, or -1.
find_param :: (instance: Vst3_Instance, title: string) -> int {
    for instance.params if it.title == title return it_index;
    return -1;
} @UseResult

// The controller's normalized value of parameter `id`.
param_normalized :: (instance: Vst3_Instance, id: u32) -> float64 {
    return instance.controller.lpVtbl.getParamNormalized(instance.controller, id);
}

normalized_to_plain :: (instance: Vst3_Instance, id: u32, normalized: float64) -> float64 {
    return instance.controller.lpVtbl.normalizedParamToPlain(instance.controller, id, normalized);
}

plain_to_normalized :: (instance: Vst3_Instance, id: u32, plain: float64) -> float64 {
    return instance.controller.lpVtbl.plainParamToNormalized(instance.controller, id, plain);
}

// The controller's text for a normalized value, in temporary storage. False if it gives none.
value_to_text :: (instance: Vst3_Instance, id: u32, normalized: float64) -> string, ok: bool {
    text: Vst3.String128;
    if instance.controller.lpVtbl.getParamStringByValue(instance.controller, id, normalized, *text) != Vst3.kResultOk return "", false;
    return read_utf16(text,, temp), true;
}

// The normalized value the controller reads from `text`. False if it can't.
text_to_value :: (instance: Vst3_Instance, id: u32, text: string) -> float64, ok: bool {
    value: float64;
    units := to_utf16(text,, temp);
    if instance.controller.lpVtbl.getParamValueByString(instance.controller, id, units.data, *value) != Vst3.kResultOk return 0, false;
    return value, true;
}

// Queues a point for parameter `id`, at normalized `value`, at sample `time` of the next [process] call.
// What the processor's getLatencySamples reports.
latency :: (instance: Vst3_Instance) -> int {
    return instance.processor.lpVtbl.getLatencySamples(instance.processor);
}

// What the next process calls say of their mode, such as kOffline, as a host that exports does. Only the calls: the
// plugin's setupProcessing said kRealtime, which a host changes only while it's inactive.
set_process_mode :: (instance: Vst3_Instance, mode: Vst3.ProcessModes) {
    instance.state.process_mode = cast(s32) mode;
}

set_param :: (instance: Vst3_Instance, id: u32, value: float64, time := 0) {
    push_allocator(instance.allocator);
    array_add(*instance.queued_points, .{id, cast(s32) time, value, instance.queued_points.count});
}

// Queues a note on, or off with `on = false`, at sample `time` of the next [process] call.
send_note :: (instance: Vst3_Instance, key: int, velocity: float64, time := 0, on := true, channel := 0, note_id := -1) {
    e: Vst3.Event;
    e.busIndex = 0;
    e.sampleOffset = cast(s32) time;
    if on {
        e.type = cast(u16) Vst3.Event_EventTypes.kNoteOnEvent;
        e.noteOn = .{channel = cast(s16) channel, pitch = cast(s16) key, velocity = cast(float32) velocity, noteId = cast(s32) note_id};
    } else {
        e.type = cast(u16) Vst3.Event_EventTypes.kNoteOffEvent;
        e.noteOff = .{channel = cast(s16) channel, pitch = cast(s16) key, velocity = cast(float32) velocity, noteId = cast(s32) note_id};
    }
    push_allocator(instance.allocator);
    array_add(*instance.queued_events, e);
}

// Queues a System Exclusive message, F0 to F7 as given, at sample `time` of the next [process] call, as a kDataEvent of
// kMidiSysEx. The bytes are copied.
send_sysex :: (instance: Vst3_Instance, bytes: [] u8, time := 0) {
    push_allocator(instance.allocator);
    copy := array_copy(bytes);
    array_add(*instance.queued_bytes, copy);
    e: Vst3.Event;
    e.busIndex = 0;
    e.sampleOffset = cast(s32) time;
    e.type = cast(u16) Vst3.Event_EventTypes.kDataEvent;
    e.data = .{size = cast(u32) copy.count, type = cast(u32) Vst3.DataEvent_DataTypes.kMidiSysEx, bytes = copy.data};
    array_add(*instance.queued_events, e);
}

// Gives the next process calls this transport, through ProcessContext, with every part marked as valid.
set_transport :: (instance: Vst3_Instance, t: Host_Transport) {
    s := instance.state;
    s.transport = t;
    s.has_transport = true;
}

// Does what a host does after kLatencyChanged: stops processing, deactivates, activates and starts again.
restart :: (instance: Vst3_Instance) {
    s := instance.state;
    s.processor.lpVtbl.setProcessing(s.processor, 0);
    s.component.lpVtbl.setActive(s.component, 0);
    s.component.lpVtbl.setActive(s.component, 1);
    s.processor.lpVtbl.setProcessing(s.processor, 1);
}

// Turns the second audio input on or off, as a host does when a user routes a sidechain.
activate_sidechain :: (instance: Vst3_Instance, on := true) -> ok: bool {
    return instance.component.lpVtbl.activateBus(instance.component, cast(s32) Vst3.MediaTypes.kAudio, cast(s32) Vst3.BusDirections.kInput, 1, xx on) == Vst3.kResultOk;
}

// The parameter id IMidiMapping gives for `controller` on `channel`, as a host asks before it turns a controller into
// a parameter change. False if the plugin has no mapping, or none for this.
midi_assignment :: (instance: Vst3_Instance, channel: int, controller: int) -> id: u32, ok: bool {
    obj: *void;
    c := instance.controller;
    if c.lpVtbl.queryInterface(c, *Vst3.IMidiMapping_iid, *obj) != Vst3.kResultOk || !obj return 0, false;
    mapping := cast(*Vst3.IMidiMapping) obj;
    defer mapping.lpVtbl.release(mapping);
    id: Vst3.ParamID;
    if mapping.lpVtbl.getMidiControllerAssignment(mapping, 0, cast(s16) channel, cast(s16) controller, *id) != Vst3.kResultTrue return 0, false;
    return id, true;
}

// Runs one process call over `frames` samples, with the queued points and events, then clears them. As for CLAP:
// one slice per channel, at least `frames` long, the same slices for both to process in place; what the plugin
// sends back is in `instance.received`. False if the plugin returned an error.
process :: (instance: Vst3_Instance, given_inputs: [] [] float, given_outputs: [] [] float, frames := -1, sidechain: [] [] float = .[]) -> ok: bool {
    s := instance.state;
    // A bus only where the plugin has one: the probe, an instrument, has no audio input.
    inputs := ifx s.input_channels then given_inputs else .[];
    outputs := ifx s.output_channels then given_outputs else .[];
    n := frames;
    if n < 0 n = ifx outputs.count then outputs[0].count else ifx inputs.count then inputs[0].count else 0;
    assert(n <= s.max_frames, "host.process: % frames, but the plugin was set up for at most %", n, s.max_frames);
    in_pointers := NewArray(inputs.count, *float,, temp);
    out_pointers := NewArray(outputs.count, *float,, temp);
    for inputs in_pointers[it_index] = it.data;
    for outputs out_pointers[it_index] = it.data;
    // Every bus the plugin has, as VST3 says, with what a turned-off one holds left empty.
    in_buses: [2] Vst3.AudioBusBuffers;
    in_buses[0].numChannels = cast(s32) inputs.count;
    in_buses[0].channelBuffers32 = in_pointers.data;
    side_pointers := NewArray(sidechain.count, *float,, temp);
    for sidechain side_pointers[it_index] = it.data;
    in_buses[1].numChannels = cast(s32) sidechain.count;
    in_buses[1].channelBuffers32 = side_pointers.data;
    out_bus: Vst3.AudioBusBuffers;
    out_bus.numChannels = cast(s32) outputs.count;
    out_bus.channelBuffers32 = out_pointers.data;

    // One queue per parameter, its points in time order, as VST3 requires.
    sort_points(s.queued_points);
    changes: Host_Parameter_Changes;
    changes.lpVtbl = *changes_vtable;
    for point: s.queued_points {
        queue: *Host_Value_Queue;
        for * changes.queues if it.id == point.id queue = it;
        if !queue {
            queue = array_add(*changes.queues,, temp);
            queue.lpVtbl = *queue_vtable;
            queue.id = point.id;
            queue.points.allocator = temp;
        }
        array_add(*queue.points, .{point.offset, point.value});
    }

    sort_events(s.queued_events);
    in_events: Host_Event_List;
    in_events.lpVtbl = *events_vtable;
    in_events.events = s.queued_events;
    out_events: Host_Event_List;
    out_events.lpVtbl = *events_vtable;
    s.received.count = 0;
    out_events.events = s.received;
    if !out_events.events.allocator.proc out_events.events.allocator = instance.allocator;

    context_: Vst3.ProcessContext;
    context_.state = cast(u32) Vst3.ProcessContext_StatesAndFlags.kContTimeValid;
    context_.sampleRate = s.sample_rate;
    context_.continousTimeSamples = s.continuous_time;
    if s.has_transport {
        F :: Vst3.ProcessContext_StatesAndFlags;
        t := s.transport;
        // One at a time: `cast(u32) A | cast(u32) B` with enum members doesn't compile on the official compiler (round 10).
        context_.state |= cast(u32) F.kProjectTimeMusicValid;
        context_.state |= cast(u32) F.kTempoValid;
        context_.state |= cast(u32) F.kTimeSigValid;
        if !t.no_bar context_.state |= cast(u32) F.kBarPositionValid;
        if t.playing context_.state |= cast(u32) F.kPlaying;
        if t.recording context_.state |= cast(u32) F.kRecording;
        if t.looping context_.state |= cast(u32) F.kCycleActive;
        if t.looping && !t.no_cycle context_.state |= cast(u32) F.kCycleValid;
        if !(t.context_rate == 0) context_.sampleRate = t.context_rate;
        context_.tempo = t.tempo;
        context_.projectTimeMusic = t.beats;
        context_.projectTimeSamples = cast(s64) (t.seconds * s.sample_rate + 0.5);
        context_.barPositionMusic = t.bar_start;
        context_.cycleStartMusic = t.loop_start;
        context_.cycleEndMusic = t.loop_end;
        context_.timeSigNumerator = t.numerator;
        context_.timeSigDenominator = t.denominator;
    }

    data: Vst3.ProcessData;
    data.processMode = instance.process_mode;
    data.symbolicSampleSize = cast(s32) Vst3.SymbolicSampleSizes.kSample32;
    data.numSamples = cast(s32) n;
    data.numInputs = ifx s.sidechain_channels then cast(s32) 2 else ifx inputs.count then cast(s32) 1 else 0;
    data.numOutputs = ifx outputs.count then cast(s32) 1 else 0;
    data.inputs = ifx data.numInputs then in_buses.data else null;
    data.outputs = ifx outputs.count then *out_bus else null;
    data.inputParameterChanges = cast(*Vst3.IParameterChanges) *changes;
    data.inputEvents = ifx s.event_inputs then cast(*Vst3.IEventList) *in_events else null;
    data.outputEvents = ifx s.event_outputs then cast(*Vst3.IEventList) *out_events else null;
    data.processContext = *context_;
    result := s.processor.lpVtbl.process(s.processor, *data);

    s.received = out_events.events;
    s.queued_points.count = 0;
    s.queued_events.count = 0;
    for s.queued_bytes array_free(it,, instance.allocator);
    s.queued_bytes.count = 0;
    s.continuous_time += n;
    return result == Vst3.kResultOk;
}

// The component's state, through an IBStream that takes at most `chunk` bytes per write (0: all offered). From
// `context.allocator`; empty on failure.
save_state :: (instance: Vst3_Instance, chunk := 0) -> [] u8, ok: bool {
    stream: Host_Stream;
    stream.lpVtbl = *stream_vtable;
    stream.chunk = chunk;
    stream.bytes.allocator = context.allocator;
    if instance.component.lpVtbl.getState(instance.component, cast(*Vst3.IBStream) *stream) != Vst3.kResultOk {
        array_free(stream.bytes);
        return .[], false;
    }
    return stream.bytes, true;
}

// Loads `bytes` into the component, then gives them to the controller with setComponentState, as hosts do. Reads
// give at most `chunk` bytes (0: all asked for).
load_state :: (instance: Vst3_Instance, bytes: [] u8, chunk := 0) -> ok: bool {
    stream: Host_Stream;
    stream.lpVtbl = *stream_vtable;
    stream.chunk = chunk;
    stream.bytes.data = bytes.data;
    stream.bytes.count = bytes.count;
    stream.read_only = true;
    if instance.component.lpVtbl.setState(instance.component, cast(*Vst3.IBStream) *stream) != Vst3.kResultOk return false;
    stream.at = 0;
    return instance.controller.lpVtbl.setComponentState(instance.controller, cast(*Vst3.IBStream) *stream) == Vst3.kResultOk;
}

#scope_file

// The <string> after <key>name</key> in a property list, as temporary text; "" if there's none.
vst3_plist_value :: (plist: string, name: string) -> string {
    key := tprint("<key>%</key>", name);
    at := find_index_from_left(plist, key);
    if at < 0 return "";
    rest := slice(plist, at + key.count, plist.count - at - key.count);
    start := find_index_from_left(rest, "<string>");
    end := find_index_from_left(rest, "</string>");
    if start < 0 || end < start return "";
    return slice(rest, start + 8, end - start - 8);
}

sort_points :: (points: [] Queued_Point) {
    for i: 1..points.count - 1 {
        j := i;
        while j > 0 && (points[j - 1].offset > points[j].offset || (points[j - 1].offset == points[j].offset && points[j - 1].order > points[j].order)) {
            points[j - 1], points[j] = points[j], points[j - 1];
            j -= 1;
        }
    }
}

sort_events :: (events: [] Vst3.Event) {
    for i: 1..events.count - 1 {
        j := i;
        while j > 0 && events[j - 1].sampleOffset > events[j].sampleOffset {
            events[j - 1], events[j] = events[j], events[j - 1];
            j -= 1;
        }
    }
}

// --- Host objects. They live in the instance or on the stack of one call, so their counts are only for show.

unknown :: (m: *Vst3_Methods($V, $T), $iid: Tuid) {
    m.queryInterface = (this: *T, wanted: *Tuid, obj: **void) -> Vst3.tresult #c_call {
        if !obj return Vst3.kInvalidArgument;
        if tuid_equal(wanted, Vst3.FUnknown_iid) || tuid_equal(wanted, iid) { obj.* = this; return Vst3.kResultOk; }
        obj.* = null;
        return Vst3.kNoInterface;
    };
    m.addRef = (this: *T) -> u32 #c_call { return 1; };
    m.release = (this: *T) -> u32 #c_call { return 1; };
}

Host_Component_Handler :: struct {
    #as using iface: Vst3.IComponentHandler;
    state: *Vst3_Instance_State;
}

Host_Application :: struct {
    #as using iface: Vst3.IHostApplication;
}

Host_Value_Queue :: struct {
    #as using iface: Vst3.IParamValueQueue;
    id: u32;
    points: [..] Host_Point;
}

Host_Point :: struct { offset: s32; value: float64; }

Host_Parameter_Changes :: struct {
    #as using iface: Vst3.IParameterChanges;
    queues: [..] Host_Value_Queue;
}

Host_Event_List :: struct {
    #as using iface: Vst3.IEventList;
    events: [..] Vst3.Event;
}

Host_Stream :: struct {
    #as using iface: Vst3.IBStream;
    bytes: [..] u8;
    at: int;
    chunk: int;
    read_only: bool;
}

handler_vtable: Vst3.IComponentHandlerVtbl;
application_vtable: Vst3.IHostApplicationVtbl;
queue_vtable: Vst3.IParamValueQueueVtbl;
changes_vtable: Vst3.IParameterChangesVtbl;
events_vtable: Vst3.IEventListVtbl;
stream_vtable: Vst3.IBStreamVtbl;

setup_host_vtables :: () {
    if stream_vtable.queryInterface return;

    h: Vst3_Methods(Vst3.IComponentHandlerVtbl, Host_Component_Handler);
    unknown(*h, Vst3.IComponentHandler_iid);
    h.beginEdit = (this: *Host_Component_Handler, id: u32) -> Vst3.tresult #c_call { return Vst3.kResultOk; };
    h.performEdit = (this: *Host_Component_Handler, id: u32, value: float64) -> Vst3.tresult #c_call { return Vst3.kResultOk; };
    h.endEdit = (this: *Host_Component_Handler, id: u32) -> Vst3.tresult #c_call { return Vst3.kResultOk; };
    h.restartComponent = (this: *Host_Component_Handler, flags: s32) -> Vst3.tresult #c_call {
        s := this.state;
        new_context: #Context;
        push_context new_context {
            push_allocator(s.allocator);
            array_add(*s.restarts, flags);
        }
        return Vst3.kResultOk;
    };
    handler_vtable = vtable(h);

    a: Vst3_Methods(Vst3.IHostApplicationVtbl, Host_Application);
    unknown(*a, Vst3.IHostApplication_iid);
    a.getName = (this: *Host_Application, name: *Vst3.String128) -> Vst3.tresult #c_call {
        write_utf16(name.*, "audio-plugin test host");
        return Vst3.kResultOk;
    };
    a.createInstance = (this: *Host_Application, cid: *Tuid, iid: *Tuid, obj: **void) -> Vst3.tresult #c_call {
        if obj obj.* = null;
        return Vst3.kNoInterface;
    };
    application_vtable = vtable(a);

    q: Vst3_Methods(Vst3.IParamValueQueueVtbl, Host_Value_Queue);
    unknown(*q, Vst3.IParamValueQueue_iid);
    q.getParameterId = (this: *Host_Value_Queue) -> u32 #c_call { return this.id; };
    q.getPointCount = (this: *Host_Value_Queue) -> s32 #c_call { return cast(s32) this.points.count; };
    q.getPoint = (this: *Host_Value_Queue, index: s32, offset: *s32, value: *float64) -> Vst3.tresult #c_call {
        if index < 0 || index >= this.points.count || !offset || !value return Vst3.kInvalidArgument;
        offset.* = this.points[index].offset;
        value.* = this.points[index].value;
        return Vst3.kResultOk;
    };
    q.addPoint = (this: *Host_Value_Queue, offset: s32, value: float64, index: *s32) -> Vst3.tresult #c_call { return Vst3.kResultFalse; };
    queue_vtable = vtable(q);

    c: Vst3_Methods(Vst3.IParameterChangesVtbl, Host_Parameter_Changes);
    unknown(*c, Vst3.IParameterChanges_iid);
    c.getParameterCount = (this: *Host_Parameter_Changes) -> s32 #c_call { return cast(s32) this.queues.count; };
    c.getParameterData = (this: *Host_Parameter_Changes, index: s32) -> *Vst3.IParamValueQueue #c_call {
        if index < 0 || index >= this.queues.count return null;
        return *this.queues[index];
    };
    c.addParameterData = (this: *Host_Parameter_Changes, id: *u32, index: *s32) -> *Vst3.IParamValueQueue #c_call { return null; };
    changes_vtable = vtable(c);

    e: Vst3_Methods(Vst3.IEventListVtbl, Host_Event_List);
    unknown(*e, Vst3.IEventList_iid);
    e.getEventCount = (this: *Host_Event_List) -> s32 #c_call { return cast(s32) this.events.count; };
    e.getEvent = (this: *Host_Event_List, index: s32, event: *Vst3.Event) -> Vst3.tresult #c_call {
        if index < 0 || index >= this.events.count || !event return Vst3.kInvalidArgument;
        event.* = this.events[index];
        return Vst3.kResultOk;
    };
    e.addEvent = (this: *Host_Event_List, event: *Vst3.Event) -> Vst3.tresult #c_call {
        if !event return Vst3.kInvalidArgument;
        new_context: #Context;
        push_context new_context {
            push_allocator(this.events.allocator);
            array_add(*this.events, event.*);
        }
        return Vst3.kResultOk;
    };
    events_vtable = vtable(e);

    b: Vst3_Methods(Vst3.IBStreamVtbl, Host_Stream);
    unknown(*b, Vst3.IBStream_iid);
    b.read = (this: *Host_Stream, buffer: *void, count: s32, read: *s32) -> Vst3.tresult #c_call {
        n := this.bytes.count - this.at;
        if n > count n = count;
        if this.chunk > 0 && n > this.chunk n = this.chunk;
        if n < 0 n = 0;
        out := cast(*u8) buffer;
        for 0..n - 1 out[it] = this.bytes[this.at + it];
        this.at += n;
        if read read.* = cast(s32) n;
        return Vst3.kResultOk;
    };
    b.write = (this: *Host_Stream, buffer: *void, count: s32, written: *s32) -> Vst3.tresult #c_call {
        if this.read_only || count < 0 return Vst3.kResultFalse;
        n := cast(int) count;
        if this.chunk > 0 && n > this.chunk n = this.chunk;
        view: [] u8;
        view.data = buffer;
        view.count = n;
        new_context: #Context;
        push_context new_context {
            push_allocator(this.bytes.allocator);
            array_add(*this.bytes, ..view);
        }
        this.at = this.bytes.count;
        if written written.* = cast(s32) n;
        return Vst3.kResultOk;
    };
    b.seek = (this: *Host_Stream, pos: s64, mode: s32, result: *s64) -> Vst3.tresult #c_call {
        base: s64;
        if mode == cast(s32) Vst3.IBStream_IStreamSeekMode.kIBSeekCur base = this.at;
        else if mode == cast(s32) Vst3.IBStream_IStreamSeekMode.kIBSeekEnd base = this.bytes.count;
        target := base + pos;
        if target < 0 || target > this.bytes.count return Vst3.kResultFalse;
        this.at = target;
        if result result.* = target;
        return Vst3.kResultOk;
    };
    b.tell = (this: *Host_Stream, pos: *s64) -> Vst3.tresult #c_call {
        if !pos return Vst3.kInvalidArgument;
        pos.* = this.at;
        return Vst3.kResultOk;
    };
    stream_vtable = vtable(b);
}
