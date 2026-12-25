// A plugin host for tests. On macOS it also loads Audio Units: see au.jai. As a CLAP host, it loads any `.clap`, lists its plugins and their parameters, and runs an instance on known
// audio and events, all on the calling thread, which acts as both the main thread and the audio thread.
//
// ```jai,ignore
// #import "audio-plugin/host";
// library, error := open_clap("Gain.clap");
// defer close(*library);
// plugin := create_plugin(*library, library.plugins[0].id, sample_rate = 48000, max_frames = 512);
// defer close(*plugin);
// set_param(*plugin, plugin.params[0].id, -6.0206);
// process(*plugin, inputs, outputs);
// ```
//
// Memory: what it returns comes from `context.allocator`, and the library and plugin remember it, so [close] frees
// under the same one. Errors are temporary text, empty on success.

#import "Basic";
#import "Math";
#import "String";
#import "File";
#import "File_Utilities";
#import "clap";
C :: #import "clap/c";
#load "library.jai";
#load "clap_gui.jai";
#load "vst3.jai";
#load "lv2.jai";
#load "editor_scale.jai";
#if OS == .MACOS #load "au.jai";

// A loaded CLAP library. Release it with [close].
Clap_Library :: struct {
    path: string;
    shared: Shared_Library;
    entry: *C.clap_plugin_entry;
    factory: *C.clap_plugin_factory;
    plugins: [] Clap_Plugin_Description;
    initialized: bool;
    allocator: Allocator;
}

// What a plugin's descriptor says.
Clap_Plugin_Description :: struct {
    id: string;
    name: string;
    vendor: string;
    version: string;
    description: string;
    features: [] string;
}

// What a plugin says about one parameter.
Host_Param :: struct {
    id: u32;
    name: string;
    module: string;
    min: float64;
    max: float64;
    default_value: float64;
    flags: u32;          // CLAP_PARAM_* bits, or for an Audio Unit kAudioUnitParameterFlag_* bits
    unit: string;        // an Audio Unit's custom unit name
}

// Where the timeline is, for [set_transport], in both hosts' terms: quarter notes and seconds from the song's start.
Host_Transport :: struct {
    playing: bool;
    recording: bool;
    looping: bool;
    tempo: float64;
    beats: float64;
    seconds: float64;
    bar_start: float64;
    loop_start: float64;
    loop_end: float64;
    numerator: s32;
    denominator: s32;
    no_bar: bool;           // VST3's context: leave kBarPositionValid off, with bar_start still in its field
    context_rate: float64;  // VST3's context: says this is the sample rate, if not 0
    no_cycle: bool;         // VST3's context: leave kCycleValid off, with the loop still in its fields
}

// A plugin instance, active and processing. Release it with [close]. Its fields are on the heap, since the plugin
// keeps a pointer to the host struct inside, so a copy of this is the same instance.
Clap_Instance :: struct {
    using state: *Clap_Instance_State;
}

Clap_Instance_State :: struct {
    plugin: *C.clap_plugin;
    host: C.clap_host;
    params_extension: *C.clap_plugin_params;
    state_extension: *C.clap_plugin_state;
    audio_ports_extension: *C.clap_plugin_audio_ports;
    note_ports_extension: *C.clap_plugin_note_ports;
    params: [] Host_Param;
    input_channels: int;
    output_channels: int;
    sample_rate: float64;
    max_frames: int;
    steady_time: s64;
    active: bool;
    processing: bool;
    callback_requests: int;             // how often the plugin called host.request_callback
    voice_info_changes: int;            // and host_voice_info.changed
    restart_requests: int;              // how often the plugin called host.request_restart
    latency_changes: int;               // how often it called host_latency.changed while activating
    latency_changes_elsewhere: int;     // and at any other time, which CLAP doesn't allow
    activating: bool;
    transport: C.clap_event_transport;  // given to each process call, from [set_transport]
    has_transport: bool;

    queued: [..] Queued_Event;      // for the next process call, in time order
    received: [..] Received_Event;  // what the plugin sent in the last process call
    queued_bytes: [..] [] u8;       // the SysEx the queued events point to, the host's own
    received_bytes: [..] [] u8;     // copies of what the plugin sent, as CLAP asks a host to make
    rescans: int;                   // how often the plugin asked the host to rescan parameters
    rescan_flags: u32;              // every flag those asks gave, together
    flush_requests: int;            // how often it asked for params.flush
    timers: [8] struct { id: u32; period_ms: u32; };
    timer_count: int;
    resize_requests: int;
    resize_width: u32;              // the last size the editor asked for
    resize_height: u32;
    editor: Host_Editor_Window;     // the window the host gives the plugin's editor
    out_event_limit: int;           // if above 0, the host takes no more than this many events in one call, as a real one may refuse
    out_events_taken: int;
    presets_loaded: int;            // how often the plugin called host_preset_load.loaded
    preset_errors: int;             // and on_error
    last_preset_kind: u32;
    last_preset_had_location: bool;
    last_preset_key: [64] u8;       // the load key it gave, up to its first 63 bytes, null-terminated
    allocator: Allocator;
}

Queued_Event :: struct {
    time: u32;
    order: int;                     // keeps events at one time in the order they were queued
    using storage: union {
        header: C.clap_event_header;
        note: C.clap_event_note;
        param: C.clap_event_param_value;
        midi: C.clap_event_midi;
        transport: C.clap_event_transport;
        modulation: C.clap_event_param_mod;
        sysex: C.clap_event_midi_sysex;
    };
}

// An event the plugin sent back, from the last [process].
Received_Event :: struct {
    type: u16;              // CLAP_EVENT_*
    time: u32;
    key: s16;
    note_id: s32;
    velocity: float64;
    midi: [3] u8;
    param_id: u32;          // PARAM_VALUE, PARAM_GESTURE_BEGIN and _END
    value: float64;         // PARAM_VALUE
    sysex: [] u8;           // MIDI_SYSEX: the host's copy, until the next process call
    port: u16;              // MIDI, MIDI_SYSEX
}

// Loads the `.clap` at `path`, a file on Linux and Windows and a bundle folder on macOS, and calls its entry's init.
open_clap :: (path: string) -> Clap_Library, error: string {
    library: Clap_Library;
    library.allocator = context.allocator;
    library.path = copy_string(path);
    binary := path;
    #if OS == .MACOS {
        // The executable inside the bundle, named by Info.plist.
        plist, ok := read_entire_file(tprint("%/Contents/Info.plist", path), log_errors = false,, temp);
        if !ok { close(*library); return .{}, tprint("% has no Contents/Info.plist, so it isn't a bundle", path); }
        name := plist_value(plist, "CFBundleExecutable");
        if !name { close(*library); return .{}, tprint("%'s Info.plist has no CFBundleExecutable", path); }
        binary = tprint("%/Contents/MacOS/%", path, name);
    }
    shared, error := open_shared_library(binary);
    if error { close(*library); return .{}, error; }
    library.shared = shared;
    library.entry = cast(*C.clap_plugin_entry) find_symbol(shared, "clap_entry");
    if !library.entry { close(*library); return .{}, tprint("% exports no clap_entry", path); }
    v := library.entry.clap_version;
    if !clap_version_is_compatible(.{v.major, v.minor, v.revision}) { close(*library); return .{}, tprint("% is CLAP %.%.%, which isn't compatible", path, v.major, v.minor, v.revision); }
    if !library.entry.init || !library.entry.init(temp_c_string(path)) { close(*library); return .{}, tprint("%'s clap_entry.init failed", path); }
    library.initialized = true;
    library.factory = cast(*C.clap_plugin_factory) library.entry.get_factory(C.CLAP_PLUGIN_FACTORY_ID.data);
    if !library.factory { close(*library); return .{}, tprint("% has no plugin factory", path); }
    count := library.factory.get_plugin_count(library.factory);
    plugins := NewArray(count, Clap_Plugin_Description);
    for 0..count - 1 {
        d := library.factory.get_plugin_descriptor(library.factory, it);
        if !d { close(*library); return .{}, tprint("% gave no descriptor for plugin %", path, it); }
        p := *plugins[it];
        p.id = clap_string_copy(d.id);
        p.name = clap_string_copy(d.name);
        p.vendor = clap_string_copy(d.vendor);
        p.version = clap_string_copy(d.version);
        p.description = clap_string_copy(d.description);
        features: [..] string;
        if d.features {
            i := 0;
            while d.features[i] { array_add(*features, clap_string_copy(d.features[i])); i += 1; }
        }
        p.features = features;
    }
    library.plugins = plugins;
    return library, "";
} @Opens

// Calls the entry's deinit and unloads the library. Close its plugins first. Safe twice, and on a zero value.
close :: (library: *Clap_Library) {
    if !library.allocator.proc return;
    push_allocator(library.allocator);
    if library.initialized && library.entry && library.entry.deinit library.entry.deinit();
    close(*library.shared);
    for library.plugins {
        free(it.id); free(it.name); free(it.vendor); free(it.version); free(it.description);
        for f: it.features free(f);
        array_free(it.features);
    }
    array_free(library.plugins);
    free(library.path);
    library.* = .{};
}

// Creates plugin `id`, inits it, reads its parameters and ports, activates it and starts processing.
create_plugin :: (library: *Clap_Library, id: string, sample_rate: float64 = 48000, max_frames := 512) -> Clap_Instance, error: string {
    if !library.factory return .{}, "the library isn't open";
    result: Clap_Instance;
    result.state = New(Clap_Instance_State);
    result.allocator = context.allocator;
    result.host = .{
        clap_version = C.CLAP_VERSION,
        host_data = result.state,
        name = "audio-plugin test host".data,
        vendor = "jai-libs".data,
        url = "".data,
        version = "1.0".data,
        get_extension = host_get_extension,
        request_restart = (h: *C.clap_host) #c_call { (cast(*Clap_Instance_State) h.host_data).restart_requests += 1; },
        request_process = (h: *C.clap_host) #c_call {},
        request_callback = (h: *C.clap_host) #c_call { (cast(*Clap_Instance_State) h.host_data).callback_requests += 1; },
    };
    result.plugin = library.factory.create_plugin(library.factory, *result.host, temp_c_string(id));
    if !result.plugin { close(*result); return .{}, tprint("the factory made no plugin %", id); }
    if !result.plugin.init(result.plugin) {
        result.plugin.destroy(result.plugin);
        result.plugin = null;
        close(*result);
        return .{}, tprint("% failed to init", id);
    }

    ext :: (instance: Clap_Instance, id: string) -> *void {
        return instance.plugin.get_extension(instance.plugin, id.data);
    }
    result.params_extension = ext(result, C.CLAP_EXT_PARAMS);
    result.state_extension = ext(result, C.CLAP_EXT_STATE);
    result.audio_ports_extension = ext(result, C.CLAP_EXT_AUDIO_PORTS);
    result.note_ports_extension = ext(result, C.CLAP_EXT_NOTE_PORTS);

    if result.params_extension {
        pe := result.params_extension;
        count := cast(int) pe.count(result.plugin);
        params := NewArray(count, Host_Param);
        result.params = params;
        for 0..count - 1 {
            info: C.clap_param_info;
            if !pe.get_info(result.plugin, cast(u32) it, *info) { close(*result); return .{}, tprint("% gave no info for parameter %", id, it); }
            params[it] = .{info.id, copy_string(to_string(info.name.data)), copy_string(to_string(info.module.data)), info.min_value, info.max_value, info.default_value, info.flags, ""};
        }
    }
    if result.audio_ports_extension {
        port_channels :: (instance: Clap_Instance, is_input: bool) -> int {
            ap := instance.audio_ports_extension;
            if ap.count(instance.plugin, is_input) == 0 return 0;
            info: C.clap_audio_port_info;
            if !ap.get(instance.plugin, 0, is_input, *info) return 0;
            return info.channel_count;
        }
        result.input_channels = port_channels(result, true);
        result.output_channels = port_channels(result, false);
    }

    result.sample_rate = sample_rate;
    result.max_frames = max_frames;
    if !result.plugin.activate(result.plugin, sample_rate, 1, cast(u32) max_frames) { close(*result); return .{}, tprint("% failed to activate", id); }
    result.active = true;
    if !result.plugin.start_processing(result.plugin) { close(*result); return .{}, tprint("% failed to start processing", id); }
    result.processing = true;
    return result, "";
} @Opens

// Stops processing, deactivates and destroys the plugin. Safe twice, and on a zero value.
close :: (instance: *Clap_Instance) {
    if !instance.state return;
    push_allocator(instance.allocator);
    if instance.plugin {
        if instance.processing instance.plugin.stop_processing(instance.plugin);
        if instance.active instance.plugin.deactivate(instance.plugin);
        instance.plugin.destroy(instance.plugin);
    }
    for instance.params { free(it.name); free(it.module); }
    array_free(instance.params);
    free_event_bytes(instance);
    array_free(instance.queued);
    array_free(instance.received);
    array_free(instance.queued_bytes);
    array_free(instance.received_bytes);
    free(instance.state);
    instance.* = .{};
}

// The index of the parameter named `name` in `instance.params`, or -1.
find_param :: (instance: Clap_Instance, name: string) -> int {
    for instance.params if it.name == name return it_index;
    return -1;
} @UseResult

// The plugin's value of parameter `id`, as it reports it. False if it has no such parameter.
param_value :: (instance: Clap_Instance, id: u32) -> float64, ok: bool {
    if !instance.params_extension return 0, false;
    value: float64;
    ok := instance.params_extension.get_value(instance.plugin, id, *value);
    return value, ok;
}

// Queues a change of parameter `id` to `value` at sample `time` of the next [process] call.
set_param :: (instance: Clap_Instance, id: u32, value: float64, time := 0) {
    e: Queued_Event;
    e.param.header = .{size_of(C.clap_event_param_value), cast(u32) time, C.CLAP_CORE_EVENT_SPACE_ID, xx C.CLAP_EVENT.PARAM_VALUE, 0};
    e.param.param_id = id;
    e.param.note_id = -1;
    e.param.port_index = -1;
    e.param.channel = -1;
    e.param.key = -1;
    e.param.value = value;
    queue(instance, e);
}

// Queues an offset to parameter `id` at sample `time` of the next [process] call: CLAP's modulation. -1 stands for every note id, port,
// channel or key, so by default it's for all of them.
send_modulation :: (instance: Clap_Instance, id: u32, amount: float64, time := 0, note_id := -1, port := -1, channel := -1, key := -1) {
    e: Queued_Event;
    e.modulation.header = .{size_of(C.clap_event_param_mod), cast(u32) time, C.CLAP_CORE_EVENT_SPACE_ID, xx C.CLAP_EVENT.PARAM_MOD, 0};
    e.modulation.param_id = id;
    e.modulation.note_id = cast(s32) note_id;
    e.modulation.port_index = cast(s16) port;
    e.modulation.channel = cast(s16) channel;
    e.modulation.key = cast(s16) key;
    e.modulation.amount = amount;
    queue(instance, e);
}

// Gives the plugin the main thread, as a host does after host.request_callback.
run_callback :: (instance: Clap_Instance) { instance.plugin.on_main_thread(instance.plugin); }

// Asks the plugin to render offline or in real time, by its render extension. False if it has none, or refused.
set_render_mode :: (instance: Clap_Instance, offline: bool) -> bool {
    e := cast(*C.clap_plugin_render) instance.plugin.get_extension(instance.plugin, C.CLAP_EXT_RENDER.data);
    if !e || !e.set return false;
    return e.set(instance.plugin, cast(C.clap_plugin_render_mode) ifx offline then C.CLAP_RENDER.OFFLINE else .REALTIME);
}

// How many voices the plugin uses and could use, by its voice-info extension. False if it has none.
voice_info :: (instance: Clap_Instance) -> count: int, capacity: int, ok: bool {
    e := cast(*C.clap_plugin_voice_info) instance.plugin.get_extension(instance.plugin, C.CLAP_EXT_VOICE_INFO.data);
    info: C.clap_voice_info;
    if !e || !e.get(instance.plugin, *info) return 0, 0, false;
    return info.voice_count, info.voice_capacity, true;
}

// Queues a note on, or off with `on = false`, at sample `time` of the next [process] call.
send_note :: (instance: Clap_Instance, key: int, velocity: float64, time := 0, on := true, channel := 0, note_id := -1) {
    e: Queued_Event;
    type := ifx on then C.CLAP_EVENT.NOTE_ON else C.CLAP_EVENT.NOTE_OFF;
    e.note.header = .{size_of(C.clap_event_note), cast(u32) time, C.CLAP_CORE_EVENT_SPACE_ID, xx type, 0};
    e.note.note_id = cast(s32) note_id;
    e.note.port_index = 0;
    e.note.channel = cast(s16) channel;
    e.note.key = cast(s16) key;
    e.note.velocity = velocity;
    queue(instance, e);
}

// Queues a MIDI 1.0 message at sample `time` of the next [process] call.
send_midi :: (instance: Clap_Instance, bytes: [3] u8, time := 0) {
    e: Queued_Event;
    e.midi.header = .{size_of(C.clap_event_midi), cast(u32) time, C.CLAP_CORE_EVENT_SPACE_ID, xx C.CLAP_EVENT.MIDI, 0};
    e.midi.port_index = 0;
    e.midi.data = bytes;
    queue(instance, e);
}

// Queues a System Exclusive message, F0 to F7 as given (the host doesn't check it), at sample `time` of the next
// [process] call, as a CLAP_EVENT_MIDI_SYSEX. The bytes are copied.
send_sysex :: (instance: Clap_Instance, bytes: [] u8, time := 0, port := 0) {
    push_allocator(instance.allocator);
    copy := array_copy(bytes);
    array_add(*instance.queued_bytes, copy);
    e: Queued_Event;
    e.sysex.header = .{size_of(C.clap_event_midi_sysex), cast(u32) time, C.CLAP_CORE_EVENT_SPACE_ID, xx C.CLAP_EVENT.MIDI_SYSEX, 0};
    e.sysex.port_index = cast(u16) port;
    e.sysex.buffer = copy.data;
    e.sysex.size = cast(u32) copy.count;
    queue(instance, e);
}

// Runs one process call over `frames` samples, with the queued events, then clears the queue. `inputs` and `outputs`
// hold one slice per channel, at least `frames` long; give the same slices for both to process in place. What the
// plugin sends back is in `instance.received` until the next call. False if the plugin reported an error.
process :: (instance: Clap_Instance, inputs: [] [] float, outputs: [] [] float, frames := -1, sidechain: [] [] float = .[]) -> ok: bool {
    n := frames;
    if n < 0 n = ifx outputs.count then outputs[0].count else ifx inputs.count then inputs[0].count else 0;
    assert(n <= instance.max_frames, "host.process: % frames, but the plugin was activated for at most %", n, instance.max_frames);
    in_pointers := NewArray(inputs.count, *float,, temp);
    out_pointers := NewArray(outputs.count, *float,, temp);
    for inputs in_pointers[it_index] = it.data;
    for outputs out_pointers[it_index] = it.data;
    side_pointers := NewArray(sidechain.count, *float,, temp);
    for sidechain side_pointers[it_index] = it.data;
    in_buffers: [2] C.clap_audio_buffer;
    in_buffers[0] = .{data32 = in_pointers.data, channel_count = cast(u32) inputs.count};
    in_buffers[1] = .{data32 = side_pointers.data, channel_count = cast(u32) sidechain.count};
    out_buffer := C.clap_audio_buffer.{data32 = out_pointers.data, channel_count = cast(u32) outputs.count};

    in_events := C.clap_input_events.{
        ctx = instance.state,
        size = (list: *C.clap_input_events) -> u32 #c_call { return cast(u32) (cast(*Clap_Instance_State) list.ctx).queued.count; },
        get = (list: *C.clap_input_events, index: u32) -> *C.clap_event_header #c_call {
            s := cast(*Clap_Instance_State) list.ctx;
            if index >= cast(u32) s.queued.count return null;
            return *s.queued[index].header;
        },
    };
    out_events := C.clap_output_events.{
        ctx = instance.state,
        try_push = collect_out_event,
    };

    // Sorted by time, as CLAP requires; queued order breaks ties.
    state := instance.state;
    sort_events(state.queued);
    state.received.count = 0;
    for state.received_bytes array_free(it,, instance.allocator);
    state.received_bytes.count = 0;
    state.out_events_taken = 0;

    p: C.clap_process;
    p.steady_time = instance.steady_time;
    p.frames_count = cast(u32) n;
    p.audio_inputs = ifx inputs.count then in_buffers.data else null;
    p.audio_inputs_count = cast(u32) (ifx sidechain.count then 2 else ifx inputs.count then 1 else 0);
    if state.has_transport p.transport = *state.transport;
    p.audio_outputs = ifx outputs.count then *out_buffer else null;
    p.audio_outputs_count = cast(u32) (ifx outputs.count then 1 else 0);
    p.in_events = *in_events;
    p.out_events = *out_events;
    status := instance.plugin.process(instance.plugin, *p);
    state.queued.count = 0;
    for state.queued_bytes array_free(it,, instance.allocator);
    state.queued_bytes.count = 0;
    state.steady_time += n;
    return status != xx C.CLAP_PROCESS.ERROR;
}

// Does what a host does when asked to restart: stops, deactivates, activates and starts again.
restart :: (instance: Clap_Instance) {
    p := instance.plugin;
    p.stop_processing(p);
    p.deactivate(p);
    instance.state.activating = true;
    p.activate(p, instance.sample_rate, 1, cast(u32) instance.max_frames);
    instance.state.activating = false;
    p.start_processing(p);
}

// Gives the next process calls this transport, in CLAP's fixed-point times, with every part marked as known.
set_transport :: (instance: Clap_Instance, t: Host_Transport) {
    s := instance.state;
    s.has_transport = true;
    s.transport = clap_transport(t);
}

// Queues a change of transport at sample `time` of the next [process] call, as a CLAP_EVENT_TRANSPORT.
send_transport :: (instance: Clap_Instance, t: Host_Transport, time := 0) {
    e: Queued_Event;
    e.transport = clap_transport(t);
    e.transport.header = .{size_of(C.clap_event_transport), cast(u32) time, C.CLAP_CORE_EVENT_SPACE_ID, xx C.CLAP_EVENT.TRANSPORT, 0};
    e.time = cast(u32) time;
    queue(instance, e);
}

clap_transport :: (t: Host_Transport) -> C.clap_event_transport {
    fixed :: (x: float64) -> s64 { return cast(s64) floor(x * C.CLAP_BEATTIME_FACTOR + 0.5); }
    c: C.clap_event_transport;
    // One at a time: `cast(u32) A | cast(u32) B` with enum members doesn't compile on the official compiler (round 10).
    flags: u32;
    flags |= cast(u32) C.clap_transport_flags.CLAP_TRANSPORT_HAS_TEMPO;
    flags |= cast(u32) C.clap_transport_flags.CLAP_TRANSPORT_HAS_BEATS_TIMELINE;
    flags |= cast(u32) C.clap_transport_flags.CLAP_TRANSPORT_HAS_SECONDS_TIMELINE;
    flags |= cast(u32) C.clap_transport_flags.CLAP_TRANSPORT_HAS_TIME_SIGNATURE;
    if t.playing flags |= cast(u32) C.clap_transport_flags.CLAP_TRANSPORT_IS_PLAYING;
    if t.recording flags |= cast(u32) C.clap_transport_flags.CLAP_TRANSPORT_IS_RECORDING;
    if t.looping flags |= cast(u32) C.clap_transport_flags.CLAP_TRANSPORT_IS_LOOP_ACTIVE;
    c.flags = flags;
    c.tempo = t.tempo;
    c.song_pos_beats = fixed(t.beats);
    c.song_pos_seconds = fixed(t.seconds);
    c.bar_start = fixed(t.bar_start);
    c.loop_start_beats = fixed(t.loop_start);
    c.loop_end_beats = fixed(t.loop_end);
    c.tsig_num = cast(u16) t.numerator;
    c.tsig_denom = cast(u16) t.denominator;
    return c;
}

// The latency the plugin reports through CLAP's latency extension, in samples. False if it has no such extension.
latency :: (instance: Clap_Instance) -> int, ok: bool {
    extension := cast(*C.clap_plugin_latency) instance.plugin.get_extension(instance.plugin, C.CLAP_EXT_LATENCY.data);
    if !extension || !extension.get return 0, false;
    return extension.get(instance.plugin), true;
}

// The plugin's text for `value` of parameter `id`, in temporary storage. False if it gives none.
value_to_text :: (instance: Clap_Instance, id: u32, value: float64) -> string, ok: bool {
    if !instance.params_extension return "", false;
    buffer := talloc(256);
    if !instance.params_extension.value_to_text(instance.plugin, id, value, buffer, 256) return "", false;
    return to_string(buffer), true;
}

// The value the plugin reads from `text` for parameter `id`. False if it can't.
text_to_value :: (instance: Clap_Instance, id: u32, text: string) -> float64, ok: bool {
    if !instance.params_extension return 0, false;
    value: float64;
    ok := instance.params_extension.text_to_value(instance.plugin, id, temp_c_string(text), *value);
    return value, ok;
}

// What a library's preset-discovery factory lists, as a host's indexer sees it: from `context.allocator` until
// [free_clap_presets]. `error` says what broke CLAP's rules or what the plugin refused, as temporary text.
Clap_Preset_Listing :: struct {
    factory_count: int;             // preset providers
    location_count: int;
    location_kind: u32;
    location_flags: u32;
    location_is_null: bool;
    location_name: string;
    filetypes: int;
    presets: [..] Clap_Listed_Preset;
}

Clap_Listed_Preset :: struct {
    name: string;
    load_key: string;
    plugin_ids: [..] string;        // "abi:id"
    creators: [..] string;
}

// Lists a library's presets as a host's indexer does: the factory, a provider, its init, and its metadata for each
// location it declared. Empty, with `found` false, if the library has no such factory, which is what a plugin with no
// presets has.
list_clap_presets :: (library: *Clap_Library, factory_id := C.CLAP_PRESET_DISCOVERY_FACTORY_ID) -> Clap_Preset_Listing, found: bool, error: string {
    listing: Clap_Preset_Listing;
    factory := cast(*C.clap_preset_discovery_factory) library.entry.get_factory(factory_id.data);
    if !factory return listing, false, "";
    listing.factory_count = factory.count(factory);
    if listing.factory_count != 1 return listing, true, tprint("% providers", listing.factory_count);
    d := factory.get_descriptor(factory, 0);
    if !d return listing, true, "no descriptor";
    Indexing :: struct { indexer: C.clap_preset_discovery_indexer; listing: *Clap_Preset_Listing; allocator: Allocator; }
    indexing: Indexing;
    indexing.listing = *listing;
    indexing.allocator = context.allocator;
    indexing.indexer = .{
        clap_version = C.CLAP_VERSION,
        name = "audio-plugin test host".data,
        indexer_data = *indexing,
        declare_filetype = (i: *C.clap_preset_discovery_indexer, f: *C.clap_preset_discovery_filetype) -> bool #c_call {
            (cast(*Indexing) i.indexer_data).listing.filetypes += 1;
            return true;
        },
        declare_location = (i: *C.clap_preset_discovery_indexer, l: *C.clap_preset_discovery_location) -> bool #c_call {
            x := cast(*Indexing) i.indexer_data;
            x.listing.location_count += 1;
            x.listing.location_kind = l.kind;
            x.listing.location_flags = l.flags;
            x.listing.location_is_null = l.location == null;
            new_context: #Context;
            push_context new_context { push_allocator(x.allocator); x.listing.location_name = clap_string_copy(l.name); }
            return true;
        },
        declare_soundpack = (i: *C.clap_preset_discovery_indexer, s: *C.clap_preset_discovery_soundpack) -> bool #c_call { return true; },
        get_extension = (i: *C.clap_preset_discovery_indexer, id: *u8) -> *void #c_call { return null; },
    };
    provider := factory.create(factory, *indexing.indexer, d.id);
    if !provider return listing, true, "the factory made no provider";
    defer provider.destroy(provider);
    if !provider.init(provider) return listing, true, "the provider's init failed";
    if listing.location_count != 1 return listing, true, tprint("% locations", listing.location_count);

    receiver := C.clap_preset_discovery_metadata_receiver.{
        receiver_data = *indexing,
        on_error = (r: *C.clap_preset_discovery_metadata_receiver, os_error: s32, message: *u8) #c_call {},
        begin_preset = (r: *C.clap_preset_discovery_metadata_receiver, name: *u8, key: *u8) -> bool #c_call {
            x := cast(*Indexing) r.receiver_data;
            new_context: #Context;
            push_context new_context {
                push_allocator(x.allocator);
                array_add(*x.listing.presets, .{name = clap_string_copy(name), load_key = clap_string_copy(key)});
            }
            return true;
        },
        add_plugin_id = (r: *C.clap_preset_discovery_metadata_receiver, id: *C.clap_universal_plugin_id_t) #c_call {
            x := cast(*Indexing) r.receiver_data;
            new_context: #Context;
            push_context new_context {
                push_allocator(x.allocator);
                last := *x.listing.presets[x.listing.presets.count - 1];
                array_add(*last.plugin_ids, sprint("%:%", to_string(id.abi), to_string(id.id)));
            }
        },
        set_soundpack_id = (r: *C.clap_preset_discovery_metadata_receiver, id: *u8) #c_call {},
        set_flags = (r: *C.clap_preset_discovery_metadata_receiver, flags: u32) #c_call {},
        add_creator = (r: *C.clap_preset_discovery_metadata_receiver, creator: *u8) #c_call {
            x := cast(*Indexing) r.receiver_data;
            new_context: #Context;
            push_context new_context {
                push_allocator(x.allocator);
                last := *x.listing.presets[x.listing.presets.count - 1];
                array_add(*last.creators, clap_string_copy(creator));
            }
        },
        set_description = (r: *C.clap_preset_discovery_metadata_receiver, description: *u8) #c_call {},
        set_timestamps = (r: *C.clap_preset_discovery_metadata_receiver, created: C.clap_timestamp, modified: C.clap_timestamp) #c_call {},
        add_feature = (r: *C.clap_preset_discovery_metadata_receiver, feature: *u8) #c_call {},
        add_extra_info = (r: *C.clap_preset_discovery_metadata_receiver, key: *u8, value: *u8) #c_call {},
    };
    if !provider.get_metadata(provider, listing.location_kind, null, *receiver) return listing, true, "get_metadata failed";
    return listing, true, "";
}

// Whether the provider of `library` refuses to give metadata for a location it didn't declare.
clap_presets_refuse_location :: (library: *Clap_Library, kind: u32, location: *u8) -> bool {
    factory := cast(*C.clap_preset_discovery_factory) library.entry.get_factory(C.CLAP_PRESET_DISCOVERY_FACTORY_ID.data);
    if !factory return false;
    indexer: C.clap_preset_discovery_indexer;
    indexer.clap_version = C.CLAP_VERSION;
    indexer.declare_location = (i: *C.clap_preset_discovery_indexer, l: *C.clap_preset_discovery_location) -> bool #c_call { return true; };
    provider := factory.create(factory, *indexer, factory.get_descriptor(factory, 0).id);
    defer provider.destroy(provider);
    provider.init(provider);
    receiver: C.clap_preset_discovery_metadata_receiver;     // no callback may be called: a null would crash
    return !provider.get_metadata(provider, kind, location, *receiver);
}

// Whether the library's preset-discovery factory makes a provider for the provider id `id`, as it must only for its own.
clap_preset_provider_made :: (library: *Clap_Library, id: string) -> bool {
    factory := cast(*C.clap_preset_discovery_factory) library.entry.get_factory(C.CLAP_PRESET_DISCOVERY_FACTORY_ID.data);
    if !factory return false;
    indexer: C.clap_preset_discovery_indexer;
    indexer.clap_version = C.CLAP_VERSION;
    indexer.declare_location = (i: *C.clap_preset_discovery_indexer, l: *C.clap_preset_discovery_location) -> bool #c_call { return true; };
    provider := factory.create(factory, *indexer, temp_c_string(id));
    if !provider return false;
    provider.destroy(provider);
    return true;
}

// What the library's provider does when asked for the metadata of (`kind`, `location`) by a receiver that answers
// false to begin_preset from preset number `stop_after` on (counting from 1; 0 never does): whether get_metadata
// returned true, how often it called begin_preset, and how often add_plugin_id and add_creator.
clap_preset_metadata :: (library: *Clap_Library, kind: u32, location: *u8, stop_after := 0) -> ok: bool, begun: int, plugin_ids: int, creators: int {
    factory := cast(*C.clap_preset_discovery_factory) library.entry.get_factory(C.CLAP_PRESET_DISCOVERY_FACTORY_ID.data);
    if !factory return false, 0, 0, 0;
    indexer: C.clap_preset_discovery_indexer;
    indexer.clap_version = C.CLAP_VERSION;
    indexer.declare_location = (i: *C.clap_preset_discovery_indexer, l: *C.clap_preset_discovery_location) -> bool #c_call { return true; };
    provider := factory.create(factory, *indexer, factory.get_descriptor(factory, 0).id);
    if !provider return false, 0, 0, 0;
    defer provider.destroy(provider);
    if !provider.init(provider) return false, 0, 0, 0;
    Counts :: struct { begun, plugin_ids, creators, stop_after: int; }
    counts := Counts.{stop_after = stop_after};
    receiver := C.clap_preset_discovery_metadata_receiver.{
        receiver_data = *counts,
        on_error = (r: *C.clap_preset_discovery_metadata_receiver, os_error: s32, message: *u8) #c_call {},
        begin_preset = (r: *C.clap_preset_discovery_metadata_receiver, name: *u8, key: *u8) -> bool #c_call {
            c := cast(*Counts) r.receiver_data;
            c.begun += 1;
            return c.stop_after == 0 || c.begun < c.stop_after;
        },
        add_plugin_id = (r: *C.clap_preset_discovery_metadata_receiver, id: *C.clap_universal_plugin_id_t) #c_call { (cast(*Counts) r.receiver_data).plugin_ids += 1; },
        set_soundpack_id = (r: *C.clap_preset_discovery_metadata_receiver, id: *u8) #c_call {},
        set_flags = (r: *C.clap_preset_discovery_metadata_receiver, flags: u32) #c_call {},
        add_creator = (r: *C.clap_preset_discovery_metadata_receiver, creator: *u8) #c_call { (cast(*Counts) r.receiver_data).creators += 1; },
        set_description = (r: *C.clap_preset_discovery_metadata_receiver, description: *u8) #c_call {},
        set_timestamps = (r: *C.clap_preset_discovery_metadata_receiver, created: C.clap_timestamp, modified: C.clap_timestamp) #c_call {},
        add_feature = (r: *C.clap_preset_discovery_metadata_receiver, feature: *u8) #c_call {},
        add_extra_info = (r: *C.clap_preset_discovery_metadata_receiver, key: *u8, value: *u8) #c_call {},
    };
    ok := provider.get_metadata(provider, kind, location, *receiver);
    return ok, counts.begun, counts.plugin_ids, counts.creators;
}

// Asks the plugin to load a preset through its preset-load extension. False if it has none, or refuses.
load_clap_preset :: (instance: Clap_Instance, kind: u32, location: *u8, key: string) -> ok: bool {
    extension := cast(*C.clap_plugin_preset_load) instance.plugin.get_extension(instance.plugin, C.CLAP_EXT_PRESET_LOAD.data);
    if !extension return false;
    return extension.from_location(instance.plugin, kind, location, temp_c_string(key));
}

// The plugin's saved state, from `context.allocator`. `chunk` limits how much the stream takes per write, to test
// a plugin's handling of partial writes; 0 takes everything offered. Empty on failure.
save_state :: (instance: Clap_Instance, chunk := 0) -> [] u8, ok: bool {
    if !instance.state_extension return .[], false;
    Out :: struct { stream: C.clap_ostream; bytes: [..] u8; chunk: int; allocator: Allocator; }
    out: Out;
    out.chunk = chunk;
    out.allocator = context.allocator;
    out.stream = .{
        ctx = *out,
        write = (stream: *C.clap_ostream, buffer: *void, size: u64) -> s64 #c_call {
            o := cast(*Out) stream.ctx;
            n := cast(s64) size;
            if o.chunk > 0 && n > o.chunk n = o.chunk;
            new_context: #Context;
            push_context new_context {
                push_allocator(o.allocator);
                view: [] u8;
                view.count = n;
                view.data = buffer;
                array_add(*o.bytes, ..view);
            }
            return n;
        },
    };
    if !instance.state_extension.save(instance.plugin, *out.stream) { array_free(out.bytes); return .[], false; }
    return out.bytes, true;
}

// Loads `bytes` as the plugin's state. `chunk` limits how much each read gives, as for [save_state].
load_state :: (instance: Clap_Instance, bytes: [] u8, chunk := 0) -> ok: bool {
    if !instance.state_extension return false;
    In :: struct { stream: C.clap_istream; bytes: [] u8; at: int; chunk: int; }
    in: In;
    in.bytes = bytes;
    in.chunk = chunk;
    in.stream = .{
        ctx = *in,
        read = (stream: *C.clap_istream, buffer: *void, size: u64) -> s64 #c_call {
            i := cast(*In) stream.ctx;
            n := i.bytes.count - i.at;
            if n > cast(s64) size n = cast(s64) size;
            if i.chunk > 0 && n > i.chunk n = i.chunk;
            out := cast(*u8) buffer;
            for 0..n - 1 out[it] = i.bytes[i.at + it];
            i.at += n;
            return n;
        },
    };
    return instance.state_extension.load(instance.plugin, *in.stream);
}

#scope_module

queue :: (instance: Clap_Instance, e: Queued_Event) {
    push_allocator(instance.allocator);
    copy := e;
    copy.time = copy.header.time;
    state := instance.state;
    copy.order = state.queued.count;
    array_add(*state.queued, copy);
}

sort_events :: (events: [] Queued_Event) {
    // Insertion sort: a test queues a handful.
    for i: 1..events.count - 1 {
        j := i;
        while j > 0 && (events[j - 1].time > events[j].time || (events[j - 1].time == events[j].time && events[j - 1].order > events[j].order)) {
            events[j - 1], events[j] = events[j], events[j - 1];
            j -= 1;
        }
    }
}

host_params := C.clap_host_params.{
    rescan = (host: *C.clap_host, flags: C.clap_param_rescan_flags) #c_call {
        s := cast(*Clap_Instance_State) host.host_data;
        s.rescans += 1;
        s.rescan_flags |= cast(u32) flags;
    },
    clear = (host: *C.clap_host, id: C.clap_id, flags: C.clap_param_clear_flags) #c_call {},
    request_flush = (host: *C.clap_host) #c_call { (cast(*Clap_Instance_State) host.host_data).flush_requests += 1; },
};

host_latency := C.clap_host_latency.{
    changed = (h: *C.clap_host) #c_call {
        s := cast(*Clap_Instance_State) h.host_data;
        if s.activating s.latency_changes += 1;
        else s.latency_changes_elsewhere += 1;
    },
};

host_voice_info := C.clap_host_voice_info.{changed = (h: *C.clap_host) #c_call { (cast(*Clap_Instance_State) h.host_data).voice_info_changes += 1; }};

host_preset_load := C.clap_host_preset_load.{
    on_error = (host: *C.clap_host, kind: u32, location: *u8, key: *u8, os_error: s32, message: *u8) #c_call {
        (cast(*Clap_Instance_State) host.host_data).preset_errors += 1;
    },
    loaded = (host: *C.clap_host, kind: u32, location: *u8, key: *u8) #c_call {
        s := cast(*Clap_Instance_State) host.host_data;
        s.presets_loaded += 1;
        s.last_preset_kind = kind;
        s.last_preset_had_location = location != null;
        n := 0;
        if key while n < s.last_preset_key.count - 1 && key[n] { s.last_preset_key[n] = key[n]; n += 1; }
        s.last_preset_key[n] = 0;
    },
};

host_get_extension :: (host: *C.clap_host, id: *u8) -> *void #c_call {
    if clap_id_is(id, C.CLAP_EXT_PARAMS) return *host_params;
    if clap_id_is(id, C.CLAP_EXT_GUI) return *host_gui;
    if clap_id_is(id, C.CLAP_EXT_TIMER_SUPPORT) return *host_timer_support;
    if clap_id_is(id, C.CLAP_EXT_LATENCY) return *host_latency;
    if clap_id_is(id, C.CLAP_EXT_PRESET_LOAD) return *host_preset_load;
    if clap_id_is(id, C.CLAP_EXT_VOICE_INFO) return *host_voice_info;
    return null;
}

// What the plugin sends back, from process or flush, kept in `received`.
collect_out_event :: (list: *C.clap_output_events, event: *C.clap_event_header) -> bool #c_call {
    s := cast(*Clap_Instance_State) list.ctx;
    if s.out_event_limit > 0 && s.out_events_taken >= s.out_event_limit return false;
    s.out_events_taken += 1;
    r: Received_Event;
    r.type = event.type;
    r.time = event.time;
    if event.space_id == C.CLAP_CORE_EVENT_SPACE_ID {
        if event.type == xx C.CLAP_EVENT.NOTE_ON || event.type == xx C.CLAP_EVENT.NOTE_OFF || event.type == xx C.CLAP_EVENT.NOTE_END || event.type == xx C.CLAP_EVENT.NOTE_CHOKE {
            n := cast(*C.clap_event_note) event;
            r.key = n.key; r.note_id = n.note_id; r.velocity = n.velocity;
        } else if event.type == xx C.CLAP_EVENT.MIDI {
            r.midi = (cast(*C.clap_event_midi) event).data;
            r.port = (cast(*C.clap_event_midi) event).port_index;
        } else if event.type == xx C.CLAP_EVENT.PARAM_VALUE {
            v := cast(*C.clap_event_param_value) event;
            r.param_id = v.param_id; r.value = v.value;
        } else if event.type == xx C.CLAP_EVENT.PARAM_GESTURE_BEGIN || event.type == xx C.CLAP_EVENT.PARAM_GESTURE_END {
            r.param_id = (cast(*C.clap_event_param_gesture) event).param_id;
        }
    }
    new_context: #Context;
    push_context new_context {
        push_allocator(s.allocator);
        if event.space_id == C.CLAP_CORE_EVENT_SPACE_ID && event.type == xx C.CLAP_EVENT.MIDI_SYSEX {
            // The bytes last only as long as this call, so they're copied, as CLAP asks.
            x := cast(*C.clap_event_midi_sysex) event;
            bytes: [] u8 = .{cast(s64) x.size, x.buffer};
            r.sysex = array_copy(bytes);
            r.port = x.port_index;
            array_add(*s.received_bytes, r.sysex);
        }
        array_add(*s.received, r);
    }
    return true;
}

free_event_bytes :: (instance: *Clap_Instance) {
    for instance.queued_bytes array_free(it);
    for instance.received_bytes array_free(it);
}

#scope_module

// The <string> after <key>name</key> in a property list, as temporary text; "" if there's none.
plist_value :: (plist: string, name: string) -> string {
    key := tprint("<key>%</key>", name);
    at := find_index_from_left(plist, key);
    if at < 0 return "";
    rest := slice(plist, at + key.count, plist.count - at - key.count);
    start := find_index_from_left(rest, "<string>");
    end := find_index_from_left(rest, "</string>");
    if start < 0 || end < start return "";
    return slice(rest, start + 8, end - start - 8);
}
