// The CLAP adapter: turns CLAP's entry point, factory, plugin and extension calls into calls on the audio-plugin core.
// Authors never import this; [export_plugin] does, and exports the three entry procedures and `clap_entry`.
//
// Extensions given to hosts: audio-ports, note-ports (when the plugin takes or sends notes), params, state, gui and
// timer-support for the editor (see gui.jai), latency (when the plugin has a `latency` procedure), render, and with
// `PRESETS` the preset-discovery factory and preset-load (see presets.jai). The host's name, version, vendor and url
// are the instance's Plugin_Host.
//
// Threads, as CLAP says: entry, factory, init, destroy, activate, deactivate, get_extension and the params and state
// calls are on the main thread, apart from params.flush, which is on the audio thread while processing. process,
// start_processing, stop_processing and reset are on the audio thread, and run in the core's audio context.

#import "Basic";
#import "Math";
#import "String";
#import "audio-plugin";
#import "audio-plugin/gui";
#import "Atomics";
#import "clap";
C :: #import "clap/c";

// The assembly for `clap_entry`, pointing to the three exported entry procedures: see exported_data.jai.
clap_entry_asm :: (init: string, deinit: string, get_factory: string) -> string {
    return exported_data_asm("clap_entry", .[
        exported_u32(C.CLAP_VERSION_MAJOR), exported_u32(C.CLAP_VERSION_MINOR), exported_u32(C.CLAP_VERSION_REVISION),
        exported_u32(0),   // padding, as C puts before a pointer
        exported_pointer(init), exported_pointer(deinit), exported_pointer(get_factory),
    ]);
}

// clap_entry.init: the host has loaded the library at `path`.
entry_init :: (path: *u8, get_class: () -> *Plugin_Class #c_call) -> bool #c_call {
    if initialized {
        initialized += 1;
        return true;
    }
    class = get_class();
    ok := false;
    with_main_context(#code {
        ok = make_descriptor();
    });
    if ok initialized = 1;
    return ok;
}

// clap_entry.deinit: once for every init that succeeded.
entry_deinit :: () #c_call {
    if initialized <= 0 return;
    initialized -= 1;
}

// clap_entry.get_factory: the plugin factory, or null for any other id.
entry_get_factory :: (id: *u8) -> *void #c_call {
    if !initialized return null;
    if clap_id_is(id, C.CLAP_PLUGIN_FACTORY_ID) return *factory;
    if class.presets.count && (clap_id_is(id, C.CLAP_PRESET_DISCOVERY_FACTORY_ID) || clap_id_is(id, C.CLAP_PRESET_DISCOVERY_FACTORY_ID_COMPAT)) return *preset_discovery_factory;
    return null;
}

#scope_module

class: *Plugin_Class;
initialized: s32;
descriptor: C.clap_plugin_descriptor;
features: [..] *u8;
listed: [] s32;     // the class's index of each parameter CLAP's hosts see

factory := C.clap_plugin_factory.{
    get_plugin_count = (f: *C.clap_plugin_factory) -> u32 #c_call { return 1; },
    get_plugin_descriptor = (f: *C.clap_plugin_factory, index: u32) -> *C.clap_plugin_descriptor #c_call {
        if index != 0 return null;
        return *descriptor;
    },
    create_plugin = factory_create_plugin,
};

// The descriptor, with C copies of the class's text, which last until the library is unloaded.
make_descriptor :: () -> bool {
    info := *class.info;
    push_allocator(plugin_heap());
    descriptor.clap_version = C.CLAP_VERSION;
    descriptor.id = to_c_string(info.id);
    descriptor.name = to_c_string(info.name);
    descriptor.vendor = to_c_string(info.vendor);
    descriptor.url = to_c_string(info.url);
    descriptor.manual_url = to_c_string(info.manual_url);
    descriptor.support_url = to_c_string(info.support_url);
    descriptor.version = to_c_string(info.version);
    descriptor.description = to_c_string(info.description);
    main_feature := "";
    if info.kind == {
        case .EFFECT;      main_feature = C.CLAP_PLUGIN_FEATURE_AUDIO_EFFECT;
        case .INSTRUMENT;  main_feature = C.CLAP_PLUGIN_FEATURE_INSTRUMENT;
        case .NOTE_EFFECT; main_feature = C.CLAP_PLUGIN_FEATURE_NOTE_EFFECT;
        case .ANALYZER;    main_feature = C.CLAP_PLUGIN_FEATURE_ANALYZER;
    }
    array_reset(*features);
    array_add(*features, to_c_string(main_feature));
    for info.features {
        if it == main_feature continue;
        duplicate := false;
        for j: 0..it_index - 1 if info.features[j] == it duplicate = true;
        if !duplicate array_add(*features, to_c_string(it));
    }
    array_add(*features, null);
    descriptor.features = features.data;
    make_preset_descriptor();
    // The parameters CLAP's hosts see: all but the `readonly` ones. See params_extension.
    n := 0;
    for class.params if !(it.flags & .READ_ONLY) n += 1;
    listed = NewArray(n, s32);
    n = 0;
    for class.params if !(it.flags & .READ_ONLY) { listed[n] = cast(s32) it_index; n += 1; }
    return true;
}

// The plugin object a host holds. `clap` comes first, so the host's pointer is a pointer to this.
Clap_Plugin :: struct {
    clap: C.clap_plugin;
    host: *C.clap_host;
    host_params: *C.clap_host_params;
    instance: *Plugin_Instance;
    processing: bool;
    restart_requested: bool;    // asked the host to restart, for a new latency
    host_latency: *C.clap_host_latency;
    host_preset_load: *C.clap_host_preset_load;
    told_latency: int = -1;     // what the host last heard, after an activation
    host_voice_info: *C.clap_host_voice_info;
    seen_voices: int;           // how many voices the plugin used at the last block or activation, or 0 before the first
    voices_changed: u32;        // 1 from when that changed until the main thread has told the host
    gui: Clap_Gui;
}

takes_notes :: () -> bool #no_context {
    return class.info.note_input || class.info.kind == .INSTRUMENT || class.info.kind == .NOTE_EFFECT;
}

sends_notes :: () -> bool #no_context {
    return class.info.note_output || class.info.kind == .NOTE_EFFECT;
}

factory_create_plugin :: (f: *C.clap_plugin_factory, host: *C.clap_host, plugin_id: *u8) -> *C.clap_plugin #c_call {
    if !initialized || !host || !clap_id_is(plugin_id, class.info.id) return null;
    if !clap_version_is_compatible(.{host.clap_version.major, host.clap_version.minor, host.clap_version.revision}) return null;
    result: *C.clap_plugin;
    with_main_context(#code {
        p := New(Clap_Plugin,, plugin_heap());
        p.host = host;
        p.clap = .{
            desc = *descriptor,
            plugin_data = p,
            init = plugin_init,
            destroy = plugin_destroy,
            activate = plugin_activate,
            deactivate = plugin_deactivate,
            start_processing = plugin_start_processing,
            stop_processing = plugin_stop_processing,
            reset = plugin_reset,
            process = plugin_process,
            get_extension = plugin_get_extension,
            on_main_thread = plugin_on_main_thread,
        };
        result = *p.clap;
    });
    return result;
}

from :: (plugin: *C.clap_plugin) -> *Clap_Plugin #expand { return cast(*Clap_Plugin) plugin.plugin_data; }

plugin_init :: (plugin: *C.clap_plugin) -> bool #c_call {
    p := from(plugin);
    with_main_context(#code {
        p.instance = create_instance(class);
        set_host(p.instance, "CLAP", clap_string(p.host.name), clap_string(p.host.version), clap_string(p.host.vendor), clap_string(p.host.url));
        if p.host.get_extension p.host_params = cast(*C.clap_host_params) p.host.get_extension(p.host, C.CLAP_EXT_PARAMS.data);
        if p.host.get_extension p.host_latency = cast(*C.clap_host_latency) p.host.get_extension(p.host, C.CLAP_EXT_LATENCY.data);
        if p.host.get_extension p.host_voice_info = cast(*C.clap_host_voice_info) p.host.get_extension(p.host, C.CLAP_EXT_VOICE_INFO.data);
        if class.presets.count && p.host.get_extension {
            p.host_preset_load = cast(*C.clap_host_preset_load) p.host.get_extension(p.host, C.CLAP_EXT_PRESET_LOAD.data);
            if !p.host_preset_load p.host_preset_load = cast(*C.clap_host_preset_load) p.host.get_extension(p.host, C.CLAP_EXT_PRESET_LOAD_COMPAT.data);
        }
        p.gui.slots = NewArray(class.params.count, Gui_Slot,, plugin_heap());
    });
    return true;
}

plugin_destroy :: (plugin: *C.clap_plugin) #c_call {
    p := from(plugin);
    gui_destroy(plugin);
    with_main_context(#code {
        destroy_instance(p.instance);
        array_free(p.gui.slots,, plugin_heap());
        free(p,, plugin_heap());
    });
}

plugin_activate :: (plugin: *C.clap_plugin, sample_rate: float64, min_frames: u32, max_frames: u32) -> bool #c_call {
    p := from(plugin);
    if !is_sample_rate(sample_rate) || max_frames == 0 return false;
    with_main_context(#code { activate(p.instance, sample_rate, max_frames); });
    p.restart_requested = false;
    // CLAP's host_latency.changed is for here, while activating, and only if it did change.
    now := p.instance.latency;
    if class.latency && p.told_latency >= 0 && now != p.told_latency && p.host_latency && p.host_latency.changed p.host_latency.changed(p.host);
    p.told_latency = now;
    if class.voice_count {
        before := p.seen_voices;
        with_main_context(#code { p.seen_voices, _ = voices(p.instance); });
        // It may have changed while nothing was processed. This is the main thread, so the host hears of it at once.
        if before && before != p.seen_voices && p.host_voice_info && p.host_voice_info.changed p.host_voice_info.changed(p.host);
    }
    return true;
}

plugin_deactivate :: (plugin: *C.clap_plugin) #c_call {
    p := from(plugin);
    with_main_context(#code { deactivate(p.instance); });
}

plugin_start_processing :: (plugin: *C.clap_plugin) -> bool #c_call {
    from(plugin).processing = true;
    return true;
}

plugin_stop_processing :: (plugin: *C.clap_plugin) #c_call {
    from(plugin).processing = false;
}

plugin_reset :: (plugin: *C.clap_plugin) #c_call {
    p := from(plugin);
    with_audio_context(p.instance, #code { reset(p.instance); });
}

plugin_on_main_thread :: (plugin: *C.clap_plugin) #c_call {
    p := from(plugin);
    if atomic_exchange(*p.voices_changed, 0) && p.host_voice_info && p.host_voice_info.changed p.host_voice_info.changed(p.host);
}

plugin_get_extension :: (plugin: *C.clap_plugin, id: *u8) -> *void #c_call {
    if clap_id_is(id, C.CLAP_EXT_AUDIO_PORTS) return *audio_ports_extension;
    if clap_id_is(id, C.CLAP_EXT_PARAMS) return *params_extension;
    if clap_id_is(id, C.CLAP_EXT_STATE) return *state_extension;
    if clap_id_is(id, C.CLAP_EXT_GUI) && GUI_API != "" return *gui_extension;
    if clap_id_is(id, C.CLAP_EXT_TIMER_SUPPORT) return *timer_extension;
    if clap_id_is(id, C.CLAP_EXT_NOTE_PORTS) && (takes_notes() || sends_notes()) return *note_ports_extension;
    if clap_id_is(id, C.CLAP_EXT_LATENCY) && class.latency return *latency_extension;
    if clap_id_is(id, C.CLAP_EXT_VOICE_INFO) && class.voice_count return *voice_info_extension;
    if clap_id_is(id, C.CLAP_EXT_TAIL) && class.info.tail_seconds != 0 return *tail_extension;
    if clap_id_is(id, C.CLAP_EXT_RENDER) return *render_extension;
    if class.presets.count && (clap_id_is(id, C.CLAP_EXT_PRESET_LOAD) || clap_id_is(id, C.CLAP_EXT_PRESET_LOAD_COMPAT)) return *preset_load_extension;
    return null;
}

// --- latency: asked on the main thread while activating or active, so it's the value from activation.

latency_extension := C.clap_plugin_latency.{
    get = (plugin: *C.clap_plugin) -> u32 #c_call {
        p := from(plugin);
        latency := 0;
        with_main_context(#code { latency = plugin_latency(p.instance, p.instance.sample_rate); });
        return ifx latency > 0xFFFF_FFFF then 0xFFFF_FFFF else cast(u32) latency;
    },
};

// --- render: whether the host renders offline, which a block tells the plugin (Process_Block.offline)

render_extension := C.clap_plugin_render.{
    has_hard_realtime_requirement = (plugin: *C.clap_plugin) -> bool #c_call { return false; },
    set = (plugin: *C.clap_plugin, mode: C.clap_plugin_render_mode) -> bool #c_call {
        if mode != xx C.CLAP_RENDER.REALTIME && mode != xx C.CLAP_RENDER.OFFLINE return false;
        set_offline(from(plugin).instance, mode == xx C.CLAP_RENDER.OFFLINE);
        return true;
    },
};

// --- voice-info

// How many voices the plugin uses, and could: at least 1, and no more than it could.
voices :: (instance: *Plugin_Instance) -> count: int, capacity: int {
    count, capacity := class.voice_count(instance.user);
    capacity = max(capacity, 1);
    return clamp(count, 1, capacity), capacity;
}

voice_info_extension := C.clap_plugin_voice_info.{
    get = (plugin: *C.clap_plugin, info: *C.clap_voice_info) -> bool #c_call {
        if !info return false;
        p := from(plugin);
        with_main_context(#code {
            count, capacity := voices(p.instance);
            info.* = .{voice_count = cast(u32) count, voice_capacity = cast(u32) capacity};
        });
        // Notes of one key at once are told apart by their ids, which a plugin has to heed for `per_voice` as well.
        for class.params if it.flags & .PER_VOICE info.flags = 1;        // CLAP_VOICE_INFO_SUPPORTS_OVERLAPPING_NOTES, which is in an enum with no name
        return true;
    },
};

// --- process

plugin_process :: (plugin: *C.clap_plugin, process: *C.clap_process) -> C.clap_process_status #c_call {
    p := from(plugin);
    instance := p.instance;
    if !instance.active || !process return xx C.CLAP_PROCESS.ERROR;
    with_audio_context(instance, #code {
        inputs: [MAX_CHANNELS] *float;
        outputs: [MAX_CHANNELS] *float;
        sidechain: [MAX_CHANNELS] *float;
        input_count := port_channels(process.audio_inputs, process.audio_inputs_count, *inputs);
        output_count := port_channels(process.audio_outputs, process.audio_outputs_count, *outputs);
        sidechain_count := port_channels(process.audio_inputs, process.audio_inputs_count, *sidechain, 1);
        for 0..cast(int) process.audio_outputs_count - 1 process.audio_outputs[it].constant_mask = 0;

        send_gui_edits(p, process.out_events);   // the editor's, first: they're at time 0
        output: Event_Output;
        output.data = process.out_events;
        if process.out_events output.push = push_event;

        runner := begin_block(instance, process.frames_count, array_view(inputs, 0, input_count), array_view(outputs, 0, output_count), *output, process.steady_time, array_view(sidechain, 0, sidechain_count), transport_from_clap(process.transport));
        if process.in_events {
            count := cast(int) process.in_events.size(process.in_events);
            for 0..count - 1 {
                header := process.in_events.get(process.in_events, cast(u32) it);
                if header && header.space_id == C.CLAP_CORE_EVENT_SPACE_ID && header.type == xx C.CLAP_EVENT.TRANSPORT {
                    // A change within the block: from here on, measured from its own sample.
                    advance(*runner, header.time);
                    runner.transport = transport_from_clap(cast(*C.clap_event_transport) header);
                    done := cast(float64) runner.done;
                    if runner.transport.playing {
                        runner.transport.beats -= done * runner.transport.tempo / (60 * runner.block.sample_rate);
                        runner.transport.seconds -= done / runner.block.sample_rate;
                    }
                    continue;
                }
                event, ok := from_clap(header);
                if !ok continue;
                advance(*runner, header.time);
                deliver(*runner, *event);
            }
        }
        finish_block(*runner);
        if class.voice_count {
            count, _ := voices(instance);
            if count != p.seen_voices {
                p.seen_voices = count;
                atomic_store(*p.voices_changed, 1);
                p.host.request_callback(p.host);
            }
        }
    });
    // CLAP's latency may change only while activating, so a new one asks for a restart. Callable from any thread.
    if !p.restart_requested && latency_changed(instance) {
        p.restart_requested = true;
        p.host.request_restart(p.host);
    }
    return xx C.CLAP_PROCESS.CONTINUE;
}

// The pointers to the channels of port `port`, as many as there are and fit.
port_channels :: (buffers: *C.clap_audio_buffer, count: u32, out: *[MAX_CHANNELS] *float, port := 0) -> int {
    if !buffers || count <= cast(u32) port || !buffers[port].data32 return 0;
    n := min(cast(int) buffers[port].channel_count, MAX_CHANNELS);
    for 0..n - 1 out.*[it] = buffers[port].data32[it];
    return n;
}

// CLAP's transport as the core's: `known` false for none. Fixed-point times are 1 << 31 to the beat and the second.
transport_from_clap :: (t: *C.clap_event_transport) -> Plugin_Transport {
    result: Plugin_Transport;
    if !t return result;
    has :: (flags: u32, flag: C.clap_transport_flags) -> bool #no_context { return (flags & cast(u32) flag) != 0; }
    beats :: (fixed: C.clap_beattime) -> float64 #no_context { return cast(float64) fixed / cast(float64) C.CLAP_BEATTIME_FACTOR; }
    result.known = true;
    result.playing = has(t.flags, .CLAP_TRANSPORT_IS_PLAYING);
    result.recording = has(t.flags, .CLAP_TRANSPORT_IS_RECORDING);
    result.looping = has(t.flags, .CLAP_TRANSPORT_IS_LOOP_ACTIVE);
    result.has_tempo = has(t.flags, .CLAP_TRANSPORT_HAS_TEMPO) && is_tempo(t.tempo);     // the other times are whole numbers
    result.has_beats = has(t.flags, .CLAP_TRANSPORT_HAS_BEATS_TIMELINE);
    result.has_seconds = has(t.flags, .CLAP_TRANSPORT_HAS_SECONDS_TIMELINE);
    result.has_time_signature = has(t.flags, .CLAP_TRANSPORT_HAS_TIME_SIGNATURE);
    if result.has_tempo result.tempo = t.tempo;
    if result.has_beats {
        result.has_bar = true;
        result.has_loop = result.looping;
        result.beats = beats(t.song_pos_beats);
        result.bar_start = beats(t.bar_start);
        result.loop_start = beats(t.loop_start_beats);
        result.loop_end = beats(t.loop_end_beats);
    }
    if result.has_seconds result.seconds = cast(float64) t.song_pos_seconds / cast(float64) C.CLAP_SECTIME_FACTOR;
    if result.has_time_signature {
        result.numerator = t.tsig_num;
        result.denominator = t.tsig_denom;
    }
    return result;
}

// A CLAP event as a core event. False for events the core doesn't take: other event spaces, unknown parameters,
// SysEx that isn't one whole message, and MIDI 2. A SYSEX's bytes are the host's, valid for this process call.
from_clap :: (header: *C.clap_event_header) -> Plugin_Event, bool {
    e: Plugin_Event;
    if !header || header.space_id != C.CLAP_CORE_EVENT_SPACE_ID return e, false;
    e.time = cast(s32) header.time;
    if cast(C.CLAP_EVENT) header.type == {
        case .NOTE_ON;     #through;
        case .NOTE_OFF;    #through;
        case .NOTE_CHOKE;  #through;
        case .NOTE_END;
            n := cast(*C.clap_event_note) header;
            if header.type == xx C.CLAP_EVENT.NOTE_ON      e.kind = .NOTE_ON;
            else if header.type == xx C.CLAP_EVENT.NOTE_OFF e.kind = .NOTE_OFF;
            else if header.type == xx C.CLAP_EVENT.NOTE_CHOKE e.kind = .NOTE_CHOKE;
            else e.kind = .NOTE_END;
            e.note = .{n.note_id, n.port_index, n.channel, n.key, n.velocity};
        case .NOTE_EXPRESSION;
            n := cast(*C.clap_event_note_expression) header;
            if n.expression_id < 0 || n.expression_id > xx Note_Expression.PRESSURE return e, false;
            e.kind = .NOTE_EXPRESSION;
            e.expression = cast(Note_Expression) n.expression_id;
            e.note = .{n.note_id, n.port_index, n.channel, n.key, 0};
            e.value = n.value;
        case .PARAM_VALUE;
            v := cast(*C.clap_event_param_value) header;
            index := listed_param(v.param_id);
            if index < 0 return e, false;
            e.kind = .PARAM;
            e.param_index = cast(s32) index;
            e.value = v.value;
        case .PARAM_MOD;
            v := cast(*C.clap_event_param_mod) header;
            index := listed_param(v.param_id);
            if index < 0 return e, false;
            e.kind = .PARAM_MOD;
            e.param_index = cast(s32) index;
            e.note = .{v.note_id, v.port_index, v.channel, v.key, 0};
            e.value = v.amount;
        case .MIDI;
            m := cast(*C.clap_event_midi) header;
            e.kind = .MIDI;
            e.midi = m.data;
            e.midi_port = m.port_index;
        case .MIDI_SYSEX;
            m := cast(*C.clap_event_midi_sysex) header;
            bytes: [] u8 = .{cast(s64) m.size, m.buffer};
            if !m.buffer || !is_sysex(bytes) return e, false;
            e.kind = .SYSEX;
            e.sysex = bytes;
            e.midi_port = m.port_index;
        case;
            return e, false;
    }
    return e, true;
}

// Sends a core event to the host as a CLAP event.
push_event :: (data: *void, event: *Plugin_Event) -> bool {
    out := cast(*C.clap_output_events) data;
    if event.kind == {
        case .NOTE_ON; #through;
        case .NOTE_OFF; #through;
        case .NOTE_CHOKE; #through;
        case .NOTE_END;
            n: C.clap_event_note;
            n.header = .{size_of(C.clap_event_note), cast(u32) event.time, C.CLAP_CORE_EVENT_SPACE_ID, 0, 0};
            if event.kind == {
                case .NOTE_ON;    n.header.type = xx C.CLAP_EVENT.NOTE_ON;
                case .NOTE_OFF;   n.header.type = xx C.CLAP_EVENT.NOTE_OFF;
                case .NOTE_CHOKE; n.header.type = xx C.CLAP_EVENT.NOTE_CHOKE;
                case;             n.header.type = xx C.CLAP_EVENT.NOTE_END;
            }
            n.note_id = event.note.note_id;
            n.port_index = event.note.port;
            n.channel = event.note.channel;
            n.key = event.note.key;
            n.velocity = event.note.velocity;
            return out.try_push(out, *n.header);
        case .MIDI;
            m: C.clap_event_midi;
            m.header = .{size_of(C.clap_event_midi), cast(u32) event.time, C.CLAP_CORE_EVENT_SPACE_ID, xx C.CLAP_EVENT.MIDI, 0};
            m.port_index = event.midi_port;
            m.data = event.midi;
            return out.try_push(out, *m.header);
        case .SYSEX;
            // The host copies the bytes in try_push, as CLAP says; they're the core's copy anyway, kept to the block's end.
            m: C.clap_event_midi_sysex;
            m.header = .{size_of(C.clap_event_midi_sysex), cast(u32) event.time, C.CLAP_CORE_EVENT_SPACE_ID, xx C.CLAP_EVENT.MIDI_SYSEX, 0};
            m.port_index = event.midi_port;
            m.buffer = event.sysex.data;
            m.size = cast(u32) event.sysex.count;
            return out.try_push(out, *m.header);
    }
    return false;
}

// --- tail, for a plugin whose output outlasts its input

tail_extension := C.clap_plugin_tail.{
    get = (plugin: *C.clap_plugin) -> u32 #c_call {
        samples := tail_samples(class.info, from(plugin).instance.sample_rate);
        return ifx samples > 0x7FFF_FFFF then 0x7FFF_FFFF else samples;     // INT32_MAX and above: for ever
    },
};

// --- audio-ports

audio_ports_extension := C.clap_plugin_audio_ports.{
    count = (plugin: *C.clap_plugin, is_input: bool) -> u32 #c_call {
        channels := ifx is_input then class.info.audio_inputs else class.info.audio_outputs;
        n: u32 = ifx channels > 0 then cast(u32) 1 else 0;
        if is_input && class.info.sidechain_inputs > 0 n += 1;
        return n;
    },
    get = (plugin: *C.clap_plugin, index: u32, is_input: bool, info: *C.clap_audio_port_info) -> bool #c_call {
        channels := ifx is_input then class.info.audio_inputs else class.info.audio_outputs;
        if !info return false;
        if index == 1 && is_input && class.info.sidechain_inputs > 0 {
            // The sidechain: not main, so a host leaves it unconnected until a user routes something to it.
            info.* = .{};
            info.id = 1;
            clap_write_string(info.name, "Sidechain");
            info.channel_count = cast(u32) class.info.sidechain_inputs;
            if class.info.sidechain_inputs == 1 info.port_type = C.CLAP_PORT_MONO.data;
            else if class.info.sidechain_inputs == 2 info.port_type = C.CLAP_PORT_STEREO.data;
            info.in_place_pair = C.CLAP_INVALID_ID;
            return true;
        }
        if index != 0 || channels <= 0 return false;
        info.* = .{};
        info.id = 0;
        clap_write_string(info.name, ifx is_input then "Input" else "Output");
        info.flags = xx C.CLAP_AUDIO_PORT.IS_MAIN;
        info.channel_count = cast(u32) channels;
        if channels == 1 info.port_type = C.CLAP_PORT_MONO.data;
        else if channels == 2 info.port_type = C.CLAP_PORT_STEREO.data;
        // The host may give one buffer for both, when they match.
        same := class.info.audio_inputs == class.info.audio_outputs;
        info.in_place_pair = ifx same then 0 else C.CLAP_INVALID_ID;
        return true;
    },
};

// --- note-ports

note_ports_extension := C.clap_plugin_note_ports.{
    count = (plugin: *C.clap_plugin, is_input: bool) -> u32 #c_call {
        if is_input return cast(u32) (ifx takes_notes() then 1 else 0);
        return cast(u32) (ifx sends_notes() then 1 else 0);
    },
    get = (plugin: *C.clap_plugin, index: u32, is_input: bool, info: *C.clap_note_port_info) -> bool #c_call {
        has := ifx is_input then takes_notes() else sends_notes();
        if index != 0 || !has || !info return false;
        info.* = .{};
        info.id = 0;
        info.supported_dialects = (cast(u32) C.clap_note_dialect.CLAP) | (cast(u32) C.clap_note_dialect.MIDI);
        info.preferred_dialect = xx C.clap_note_dialect.CLAP;
        clap_write_string(info.name, ifx is_input then "Notes in" else "Notes out");
        return true;
    },
};

// --- params

// `readonly` parameters aren't listed. CLAP says get_value gives the current value at any time, and clap-validator's
// param-set-events, -no-cookies and -wrong-namespace fail any listed value that moves with nobody asking, which a meter
// does. So rather than a false value, hosts see no such parameter; the plugin's own editor still shows it.
params_extension := C.clap_plugin_params.{
    count = (plugin: *C.clap_plugin) -> u32 #c_call { return cast(u32) listed.count; },
    get_info = params_get_info,
    get_value = (plugin: *C.clap_plugin, id: C.clap_id, out: *float64) -> bool #c_call {
        index := listed_param(id);
        if index < 0 || !out return false;
        out.* = param_value(from(plugin).instance, index);
        return true;
    },
    value_to_text = params_value_to_text,
    text_to_value = params_text_to_value,
    flush = params_flush,
};

// The class's index of the listed parameter with this id, or -1.
listed_param :: (id: u32) -> int #no_context {
    index := find_param(class.params, id);
    if index < 0 || class.params[index].flags & .READ_ONLY return -1;
    return index;
}

params_get_info :: (plugin: *C.clap_plugin, index: u32, info: *C.clap_param_info) -> bool #c_call {
    if index >= cast(u32) listed.count || !info return false;
    param := *class.params[listed[index]];
    info.* = .{};
    info.id = param.id;
    flags: u32;
    if param.flags & .AUTOMATABLE flags |= xx C.CLAP_PARAM.IS_AUTOMATABLE;
    if param.flags & .STEPPED     flags |= xx C.CLAP_PARAM.IS_STEPPED;
    if param.flags & .HIDDEN      flags |= xx C.CLAP_PARAM.IS_HIDDEN;
    if param.flags & .READ_ONLY   flags |= xx C.CLAP_PARAM.IS_READONLY;
    if param.flags & .BYPASS      flags |= xx C.CLAP_PARAM.IS_BYPASS;
    if param.flags & .ENUM        flags |= xx C.CLAP_PARAM.IS_ENUM;
    if param.flags & .MODULATABLE flags |= xx C.CLAP_PARAM.IS_MODULATABLE;
    if param.flags & .PER_VOICE   flags |= (cast(u32) C.CLAP_PARAM.IS_MODULATABLE_PER_NOTE_ID) | (cast(u32) C.CLAP_PARAM.IS_MODULATABLE_PER_KEY) | (cast(u32) C.CLAP_PARAM.IS_MODULATABLE_PER_CHANNEL) | (cast(u32) C.CLAP_PARAM.IS_MODULATABLE_PER_PORT);
    info.flags = flags;
    info.cookie = null;
    clap_write_string(info.name, param.name);
    clap_write_string(info.module, param.group);
    info.min_value = param.min;
    info.max_value = param.max;
    info.default_value = param.default_value;
    return true;
}

params_value_to_text :: (plugin: *C.clap_plugin, id: C.clap_id, value: float64, buffer: *u8, capacity: u32) -> bool #c_call {
    index := listed_param(id);
    if index < 0 || !buffer || capacity == 0 return false;
    ok := false;
    with_main_context(#code {
        ok = clap_write_string(.{cast(s64) capacity, buffer}, param_to_text(class.params[index], value));
    });
    return ok;
}

params_text_to_value :: (plugin: *C.clap_plugin, id: C.clap_id, text: *u8, out: *float64) -> bool #c_call {
    index := listed_param(id);
    if index < 0 || !text || !out return false;
    ok := false;
    with_main_context(#code {
        value: float64;
        value, ok = text_to_param(class.params[index], clap_string(text));
        if ok out.* = value;
    });
    return ok;
}

// Parameter changes outside of process: on the audio thread while active, else on the main thread.
params_flush :: (plugin: *C.clap_plugin, in: *C.clap_input_events, out: *C.clap_output_events) #c_call {
    p := from(plugin);
    send_gui_edits(p, out);
    if !in return;
    with_audio_context(p.instance, #code {
        count := cast(int) in.size(in);
        for 0..count - 1 {
            header := in.get(in, cast(u32) it);
            event, ok := from_clap(header);
            if !ok || (event.kind != .PARAM && event.kind != .PARAM_MOD) continue;
            if p.instance.active deliver_event(p.instance, *event);
            else if event.kind == .PARAM request_param(p.instance, event.param_index, event.value);     // modulation starts with processing
        }
    });
}

// --- state

state_extension := C.clap_plugin_state.{
    save = state_save,
    load = state_load,
};

state_save :: (plugin: *C.clap_plugin, stream: *C.clap_ostream) -> bool #c_call {
    p := from(plugin);
    if !stream return false;
    ok := true;
    with_main_context(#code {
        bytes: [..] u8;
        bytes.allocator = temp;
        save_state(p.instance, *bytes);
        // A stream may take fewer bytes than offered: keep writing until all are taken.
        written := 0;
        while written < bytes.count {
            n := stream.write(stream, bytes.data + written, cast(u64) (bytes.count - written));
            if n <= 0 { ok = false; break; }
            written += n;
        }
    });
    return ok;
}

MAX_STATE_BYTES :: 1 << 24;

state_load :: (plugin: *C.clap_plugin, stream: *C.clap_istream) -> bool #c_call {
    p := from(plugin);
    if !stream return false;
    ok := false;
    with_main_context(#code {
        bytes: [..] u8;
        bytes.allocator = temp;
        chunk: [4096] u8;
        failed := false;
        while true {
            n := stream.read(stream, chunk.data, chunk.count);
            if n < 0 || bytes.count + n > MAX_STATE_BYTES { failed = true; break; }
            if n == 0 break;
            array_add(*bytes, ..array_view(chunk, 0, n));
        }
        if !failed ok = load_state(p.instance, bytes) == "";
    });
    if ok && p.host_params && p.host_params.rescan p.host_params.rescan(p.host, xx C.CLAP_PARAM_RESCAN.VALUES);
    return ok;
}

#load "gui.jai";
#load "presets.jai";
