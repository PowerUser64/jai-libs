// The LV2 adapter: turns LV2's calls, as bindings/lv2 describes them from the LV2 1.18.10 headers, into calls on the
// audio-plugin core. Authors never import this; [export_plugin] does, for `.LV2`, and exports `lv2_descriptor` and
// `lv2ui_descriptor`. build_plugin writes the bundle: `<name>.lv2/` with the library, manifest.ttl and `<name>.ttl`.
//
// What a host sees (see [lv2_ports] for the order):
// - the plugin URI: `Plugin_Info.lv2_uri`, or `urn:jai-libs:audio-plugin:<id>` from `Plugin_Info.id` (see
//   [lv2_plugin_uri]); the editor's is the plugin's with `#ui`;
// - audio ports for the main input and output channels, `in_1`... and `out_1`...;
// - an atom input port of MIDI (atom:Sequence of midi:MidiEvent) when the plugin takes notes, and an output one when
//   it sends them;
// - a latency output port (lv2:reportsLatency) when the plugin has a `latency` procedure;
// - a control port for each parameter, input or (for `readonly` ones) output, whose symbol is the field's name. Ports
//   are read at the start of each `run`, so a host's change lands on the block's first sample: LV2 control ports have
//   no sample offsets;
// - the state extension, holding the core's state bytes (state.jai) as one atom:Chunk property;
// - options and buf-size: the host's maxBlockLength, if given, is the block size the core is activated with. Longer
//   runs are split, so a host that gives none still works.
//
// Threads, as LV2 classes them: instantiate, activate, deactivate, cleanup and the state calls are the main thread;
// `run` and `connect_port` the audio thread. The UI's calls are the host's UI thread, its main thread.

#import "Basic";
#import "String";
#import "audio-plugin";
#import "audio-plugin/gui";
#import "lv2";

#load "ttl.jai";
#load "ui.jai";

// The plugin URI hosts know the plugin by: `info.lv2_uri` if set, else `urn:jai-libs:audio-plugin:` and `info.id`, with
// characters a URN can't hold percent-encoded. "org.jai-libs.audio-plugin.gain" gives
// "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain". Changing `id` changes it, which hosts see as another
// plugin; set `lv2_uri` to keep an old one. Temporary text.
lv2_plugin_uri :: (info: Plugin_Info) -> string {
    if info.lv2_uri return info.lv2_uri;
    b: String_Builder;
    b.allocator = temp;
    append(*b, "urn:jai-libs:audio-plugin:");
    for c: cast([] u8) info.id {
        ok := (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "." || c == #char "-" || c == #char "_";
        if ok append(*b, c);
        else { append(*b, "%"); print_to_builder(*b, "%", formatInt(c, base = 16, minimum_digits = 2)); }
    }
    return builder_to_string(*b,, temp);
}

// The editor's URI: the plugin's and `#ui`, or `-ui` if the plugin's already has a fragment. Temporary text.
lv2_ui_uri :: (info: Plugin_Info) -> string {
    uri := lv2_plugin_uri(info);
    return tprint(ifx contains(uri, "#") then "%-ui" else "%#ui", uri);
}

// lv2:minorVersion and lv2:microVersion: the minor and patch parts of `info.version` ("1.2.3" gives 2 and 3). LV2 has
// no major version: a plugin incompatible with its earlier self takes a new URI.
lv2_version :: (info: Plugin_Info) -> minor: int, micro: int {
    parts := split(info.version, ".",, temp);
    numbers: [3] int;
    for parts {
        if it_index >= 3 break;
        n, ok := string_to_int(it);
        if ok && n >= 0 numbers[it_index] = n;
    }
    return numbers[1], numbers[2];
}

// The UI class for this platform's editor windows.
#if OS == .LINUX        LV2_UI_CLASS :: "X11UI";
else #if OS == .WINDOWS LV2_UI_CLASS :: "WindowsUI";
else #if OS == .MACOS   LV2_UI_CLASS :: "CocoaUI";
else                    LV2_UI_CLASS :: "";

Lv2_Port_Kind :: enum u8 {
    AUDIO_IN;
    AUDIO_OUT;
    SIDECHAIN_IN;   // the second audio input, lv2:isSideChain and optional to connect
    EVENTS_IN;      // atom:Sequence of MIDI, in
    EVENTS_OUT;     // and out
    LATENCY;        // a control output, lv2:reportsLatency
    PARAM_IN;       // a parameter, as a control input
    PARAM_OUT;      // a read-only parameter, as a control output
    FREEWHEEL;      // a control input, lv2:designation lv2:freeWheeling: the host renders offline while it's 1
    ENABLED;        // a control input, lv2:designation lv2:enabled: the host bypasses the plugin while it's 0
}

// One port, at its index in the list [lv2_ports] gives.
Lv2_Port :: struct {
    kind: Lv2_Port_Kind;
    channel: int;           // AUDIO_IN, AUDIO_OUT
    param := -1;            // PARAM_IN, PARAM_OUT: the index in the class's params
    symbol: string;
    name: string;
}

// The plugin's ports, in index order: audio inputs, audio outputs, MIDI in, MIDI out, latency, one per parameter
// in the class's order, then freewheeling and, for a plugin with a `bypass` parameter, enabled. Those two come last, so
// the ports before them kept their indices when they came. The TTL and the adapter both use this, so they agree. A
// parameter's symbol is its field's name (lower-case letters, digits and underscores kept, anything else an
// underscore), or `param_<id>` if it has no field or the name is taken. Allocated from `context.allocator`.
lv2_ports :: (info: Plugin_Info, params: [] Param_Info, has_latency: bool) -> [] Lv2_Port {
    ports: [..] Lv2_Port;
    for 0..info.audio_inputs - 1 array_add(*ports, .{kind = .AUDIO_IN, channel = it, symbol = tprint("in_%", it + 1), name = tprint("In %", it + 1)});
    for 0..info.audio_outputs - 1 array_add(*ports, .{kind = .AUDIO_OUT, channel = it, symbol = tprint("out_%", it + 1), name = tprint("Out %", it + 1)});
    for 0..info.sidechain_inputs - 1 array_add(*ports, .{kind = .SIDECHAIN_IN, channel = it, symbol = tprint("sidechain_%", it + 1), name = tprint("Sidechain %", it + 1)});
    if takes_notes_info(info) array_add(*ports, .{kind = .EVENTS_IN, symbol = "events_in", name = "Events In"});
    if sends_notes_info(info) array_add(*ports, .{kind = .EVENTS_OUT, symbol = "events_out", name = "Events Out"});
    if has_latency array_add(*ports, .{kind = .LATENCY, symbol = "latency", name = "Latency"});
    for p, index: params {
        symbol := port_symbol(p.field);
        if !symbol symbol = tprint("param_%", p.id);
        for ports if it.symbol == symbol { symbol = tprint("param_%", p.id); break; }
        kind := ifx p.flags & .READ_ONLY then Lv2_Port_Kind.PARAM_OUT else .PARAM_IN;
        array_add(*ports, .{kind = kind, param = index, symbol = symbol, name = p.name});
    }
    // A parameter may have taken the name: then an underscore goes before it, until it's free.
    free_symbol :: (ports: [] Lv2_Port, symbol: string) -> string {
        result := symbol;
        while true {
            taken := false;
            for ports if it.symbol == result taken = true;
            if !taken return result;
            result = tprint("_%", result);
        }
        return result;
    }
    array_add(*ports, .{kind = .FREEWHEEL, symbol = free_symbol(ports, "freewheel"), name = "Freewheel"});
    for params if it.flags & .BYPASS && it.kind == .BOOL {
        array_add(*ports, .{kind = .ENABLED, symbol = free_symbol(ports, "enabled"), name = "Enabled"});
        break;
    }
    return ports;
}

// What lv2_descriptor returns: the one plugin, for index 0, or null.
entry :: (index: u32, get_class: () -> *Plugin_Class #c_call) -> *Lv2.Descriptor #c_call {
    if index != 0 return null;
    if !class {
        class = get_class();
        with_main_context(#code {
            push_allocator(plugin_heap());
            uri := copy_string(lv2_plugin_uri(class.info));
            descriptor.URI = to_c_string(uri);
            ports = lv2_ports(class.info, class.params, class.latency != null);
            for * ports {
                it.symbol = copy_string(it.symbol);
                it.name = copy_string(it.name);
            }
            ui_descriptor.URI = to_c_string(lv2_ui_uri(class.info));
        });
    }
    return *descriptor;
}

#scope_module

class: *Plugin_Class;
ports: [] Lv2_Port;

MAX_EVENTS :: 1024;
DEFAULT_MAX_FRAMES :: 4096;

takes_notes_info :: (info: Plugin_Info) -> bool #no_context {
    return info.note_input || info.kind == .INSTRUMENT || info.kind == .NOTE_EFFECT;
}

sends_notes_info :: (info: Plugin_Info) -> bool #no_context {
    return info.note_output || info.kind == .NOTE_EFFECT;
}

port_symbol :: (field: string) -> string {
    if !field return "";
    s := copy_string(field,, temp);
    for 0..s.count - 1 {
        c := s[it];
        if c >= #char "A" && c <= #char "Z" { s[it] = c + (#char "a" - #char "A"); continue; }
        if !((c >= #char "a" && c <= #char "z") || (c >= #char "0" && c <= #char "9") || c == #char "_") s[it] = #char "_";
    }
    if s[0] >= #char "0" && s[0] <= #char "9" s = tprint("_%", s);
    return s;
}

// One instance a host holds.
Lv2_Plugin :: struct {
    instance: *Plugin_Instance;
    sample_rate: float64;
    max_frames: int;
    connections: [] *void;          // what connect_port gave, by port index
    seen: [] float32;               // each parameter's control port value when last read, by parameter index

    map: *Lv2.URID_Map;
    midi_event: u32;                // mapped URIDs
    atom_sequence: u32;
    atom_chunk: u32;
    atom_int: u32;
    state_key: u32;

    pending: [MAX_EVENTS] Plugin_Event; // this run's events, in time order
    pending_count: int;
    writer: Lv2_Sequence_Writer;    // the MIDI output, while running
    chunk_start: int;               // where the stretch being processed starts in the host's run
}

descriptor := Lv2.Descriptor.{
    instantiate = instantiate,
    connect_port = connect_port,
    activate = (handle: Lv2.Handle) #c_call {
        p := cast(*Lv2_Plugin) handle;
        with_main_context(#code { activate(p.instance, p.sample_rate, p.max_frames); });
    },
    run = run,
    deactivate = (handle: Lv2.Handle) #c_call {
        p := cast(*Lv2_Plugin) handle;
        with_main_context(#code { deactivate(p.instance); });
    },
    cleanup = (handle: Lv2.Handle) #c_call {
        p := cast(*Lv2_Plugin) handle;
        with_main_context(#code {
            destroy_instance(p.instance);
            push_allocator(plugin_heap());
            array_free(p.connections);
            array_free(p.seen);
            free(p);
        });
    },
    extension_data = (uri: *u8) -> *void #c_call {
        if c_string_is(uri, Lv2.STATE__interface) return *state_interface;
        return null;
    },
};

state_interface := Lv2.State_Interface.{save = state_save, restore = state_restore};

c_string_is :: (c: *u8, s: string) -> bool #no_context {
    if !c return false;
    for 0..s.count - 1 if c[it] != s[it] return false;
    return c[s.count] == 0;
}

map_uri :: (map: *Lv2.URID_Map, uri: string) -> u32 {
    return map.map(map.handle, temp_c_string(uri));
}

instantiate :: (d: *Lv2.Descriptor, sample_rate: float64, bundle_path: *u8, features: **Lv2.Feature) -> Lv2.Handle #c_call {
    // urid:map is required only by plugins with MIDI ports, which can't work without it. Without one, the state
    // extension says so, and the rest works: lv2apply, for one, gives no features at all.
    map_data, has_map := find_feature(features, Lv2.URID__map);
    if (!has_map || !map_data) && (takes_notes_info(class.info) || sends_notes_info(class.info)) {
        with_main_context(#code { print("audio-plugin: % needs the host's urid:map, which it didn't give\n", class.info.name, to_standard_error = true); });
        return null;
    }
    if !is_sample_rate(sample_rate) {
        with_main_context(#code { print("audio-plugin: % can't run at a sample rate of %\n", class.info.name, sample_rate, to_standard_error = true); });
        return null;
    }
    result: *Lv2_Plugin;
    with_main_context(#code {
        map := cast(*Lv2.URID_Map) map_data;
        p := New(Lv2_Plugin,, plugin_heap());
        p.map = map;
        p.sample_rate = sample_rate;
        p.max_frames = DEFAULT_MAX_FRAMES;
        if map {
            p.midi_event = map_uri(map, Lv2.MIDI__MidiEvent);
            p.atom_sequence = map_uri(map, Lv2.ATOM__Sequence);
            p.atom_chunk = map_uri(map, Lv2.ATOM__Chunk);
            p.atom_int = map_uri(map, Lv2.ATOM__Int);
            p.state_key = map_uri(map, tprint("%#state", lv2_plugin_uri(class.info)));
        }

        // The block size, from the host's options: the most it will give, else what it usually gives.
        options_data, has_options := find_feature(features, Lv2.OPTIONS__options);
        if map && has_options && options_data {
            max_key := map_uri(map, Lv2.BUF_SIZE__maxBlockLength);
            nominal_key := map_uri(map, Lv2.BUF_SIZE__nominalBlockLength);
            max_block, nominal_block := 0;
            o := cast(*Lv2.Options_Option) options_data;
            while o.key || o.value {
                if o.value && o.type == p.atom_int && o.size == 4 {
                    v := (cast(*s32) o.value).*;
                    if o.key == max_key max_block = v;
                    if o.key == nominal_key nominal_block = v;
                }
                o += 1;
            }
            if max_block > 0 p.max_frames = max_block;
            else if nominal_block > 0 p.max_frames = max(nominal_block, DEFAULT_MAX_FRAMES);
        }

        p.instance = create_instance(class);
        set_host(p.instance, "LV2");     // LV2 doesn't name its hosts
        p.connections = NewArray(ports.count, *void,, plugin_heap());
        p.seen = NewArray(class.params.count, float32,, plugin_heap());
        // A port the host never moved from its lv2:default changes nothing, so a state restored before the first run
        // isn't overwritten by the defaults.
        for class.params p.seen[it_index] = cast(float32) it.default_value;
        result = p;
    });
    return result;
}

connect_port :: (handle: Lv2.Handle, port: u32, data: *void) #c_call {
    p := cast(*Lv2_Plugin) handle;
    if port < cast(u32) p.connections.count p.connections[port] = data;
}

run :: (handle: Lv2.Handle, frames: u32) #c_call {
    p := cast(*Lv2_Plugin) handle;
    instance := p.instance;
    if !instance.active {
        // Only after activate, LV2 says; a host that runs before gets silence and no events.
        for port, index: ports {
            if port.kind != .AUDIO_OUT continue;
            out := cast(*float) p.connections[index];
            if out for 0..frames - 1 out[it] = 0;
        }
        return;
    }
    with_audio_context(instance, #code {
        in_pointers: [MAX_CHANNELS] *float;
        out_pointers: [MAX_CHANNELS] *float;
        side_pointers: [MAX_CHANNELS] *float;
        p.pending_count = 0;
        p.writer = .{};
        // Control ports that changed since the last run, as parameter events at its first sample.
        for port, index: ports {
            if port.kind != .PARAM_IN continue;
            value := cast(*float32) p.connections[index];
            if !value continue;
            v := value.*;
            if v == p.seen[port.param] || !(v == v) || p.pending_count >= MAX_EVENTS continue;
            p.seen[port.param] = v;
            p.pending[p.pending_count] = .{kind = .PARAM, param_index = cast(s32) port.param, value = v};
            p.pending_count += 1;
        }
        // The host's offline rendering and bypass, for the whole run. A port that isn't connected is real time and enabled.
        for port, index: ports {
            value := cast(*float32) p.connections[index];
            if port.kind == .FREEWHEEL set_offline(instance, value && value.* > 0.5);
            if port.kind == .ENABLED instance.host_disabled = value && value.* < 0.5;     // a NaN leaves it enabled
        }
        for port, index: ports {
            data := p.connections[index];
            if port.kind == {
                case .EVENTS_IN;  if data receive_midi(p, cast(*Lv2.Atom_Sequence) data, frames);
                case .EVENTS_OUT;
                    // The host set the atom's size to the space it gave.
                    if data {
                        sequence := cast(*Lv2.Atom_Sequence) data;
                        p.writer = begin_sequence(data, size_of(Lv2.Atom) + sequence.atom.size, 0);
                        set_sequence_type(*p.writer, p.atom_sequence);
                    }
            }
        }
        output: Event_Output;
        output.data = p;
        if p.writer.sequence output.push = push_event;

        // The run, in stretches of at most max_frames, with each event in the stretch it falls in.
        start := 0;
        next := 0;
        while true {
            n := min(cast(int) frames - start, instance.max_frames);
            p.chunk_start = start;
            for port, index: ports {
                pointer := cast(*float) p.connections[index];
                if pointer pointer += start;
                if port.kind == .AUDIO_IN in_pointers[port.channel] = pointer;
                if port.kind == .AUDIO_OUT out_pointers[port.channel] = pointer;
                if port.kind == .SIDECHAIN_IN side_pointers[port.channel] = pointer;
            }
            ins: [] *float = .{class.info.audio_inputs, in_pointers.data};
            outs: [] *float = .{class.info.audio_outputs, out_pointers.data};
            sides: [] *float = .{class.info.sidechain_inputs, side_pointers.data};
            runner := begin_block(instance, n, ins, outs, *output, sidechain = sides);
            while next < p.pending_count && (p.pending[next].time < start + n || start + n >= cast(int) frames) {
                e := *p.pending[next];
                advance(*runner, e.time - start);
                deliver(*runner, e);
                next += 1;
            }
            finish_block(*runner);
            start += n;
            if start >= cast(int) frames break;
        }

        for port, index: ports {
            value := cast(*float32) p.connections[index];
            if !value continue;
            if port.kind == .PARAM_OUT value.* = cast(float32) param_value(instance, port.param);
            if port.kind == .LATENCY value.* = cast(float32) current_latency(instance);
        }
    });
}

// The MIDI events of the host's sequence, as the core's events: note on and off as NOTE_ON and NOTE_OFF, one whole
// SysEx message as a SYSEX (its bytes are the host's sequence, valid for this run), the rest up to three bytes as MIDI.
// Anything else is dropped.
receive_midi :: (p: *Lv2_Plugin, sequence: *Lv2.Atom_Sequence, frames: u32) {
    for event: sequence_events(sequence) {
        if event.body.type != p.midi_event || event.body.size == 0 continue;
        if p.pending_count >= MAX_EVENTS break;
        e: Plugin_Event;
        time := event.time.frames;
        e.time = cast(s32) ifx time < 0 then 0 else ifx time >= frames then frames - 1 else time;
        body: [] u8 = .{cast(s64) event.body.size, cast(*u8) atom_body(*event.body)};
        bytes: [3] u8;
        if body[0] == 0xF0 {
            if !is_sysex(body) continue;
            e.kind = .SYSEX;
            e.sysex = body;
        } else {
            if body.count > 3 continue;
            memcpy(bytes.data, body.data, body.count);
        }
        status := bytes[0] & 0xF0;
        channel := cast(s16) (bytes[0] & 0x0F);
        if e.kind == .SYSEX {
            // as it is
        } else if status == 0x90 && bytes[2] > 0 {
            e.kind = .NOTE_ON;
            e.note = .{-1, 0, channel, cast(s16) (bytes[1] & 0x7F), (bytes[2] & 0x7F) / 127.0};
        } else if status == 0x80 || status == 0x90 {
            e.kind = .NOTE_OFF;
            velocity := ifx status == 0x80 then bytes[2] & 0x7F else 0;
            e.note = .{-1, 0, channel, cast(s16) (bytes[1] & 0x7F), velocity / 127.0};
        } else if bytes[0] >= 0x80 && bytes[0] < 0xF0 {
            e.kind = .MIDI;
            e.midi = bytes;
        } else {
            continue;
        }
        // Sequences are in time order; parameter events, at 0, stay first.
        at := p.pending_count;
        while at > 0 && p.pending[at - 1].time > e.time {
            p.pending[at] = p.pending[at - 1];
            at -= 1;
        }
        p.pending[at] = e;
        p.pending_count += 1;
    }
}

// A core event from the plugin, as MIDI in the output sequence, SysEx whole, copied into it. NOTE_END and NOTE_CHOKE
// have no MIDI form.
push_event :: (data: *void, event: *Plugin_Event) -> bool {
    p := cast(*Lv2_Plugin) data;
    channel := cast(u8) (event.note.channel & 0x0F);
    key := cast(u8) (event.note.key & 0x7F);
    velocity := cast(u8) (clamp(event.note.velocity, 0, 1) * 127 + 0.5);
    bytes: [3] u8;
    if event.kind == {
        case .NOTE_ON;  bytes = .[0x90 | channel, key, ifx velocity == 0 then 1 else velocity];
        case .NOTE_OFF; bytes = .[0x80 | channel, key, velocity];
        case .MIDI;     bytes = event.midi;
        case .SYSEX;    return append_event(*p.writer, p.chunk_start + event.time, p.midi_event, event.sysex);
        case;           return false;
    }
    size := midi_size(bytes[0]);
    if !size return false;
    return append_event(*p.writer, p.chunk_start + event.time, p.midi_event, array_view(bytes, 0, size));
}

midi_size :: (status: u8) -> int #no_context {
    if status < 0x80 return 0;
    s := status & 0xF0;
    if s == 0xC0 || s == 0xD0 return 2;
    if s < 0xF0 return 3;
    if status == 0xF1 || status == 0xF3 return 2;
    if status == 0xF2 return 3;
    if status >= 0xF6 return 1;
    return 0;   // sysex
}

// The core's state bytes as one property, an atom:Chunk.
state_save :: (handle: Lv2.Handle, store: Lv2.State_Store_Function, store_handle: Lv2.State_Handle, flags: u32, features: **Lv2.Feature) -> Lv2.State_Status #c_call {
    p := cast(*Lv2_Plugin) handle;
    if !p.map return .ERR_NO_FEATURE;
    status := Lv2.State_Status.ERR_UNKNOWN;
    with_main_context(#code {
        bytes: [..] u8;
        bytes.allocator = temp;
        save_state(p.instance, *bytes);
        status = store(store_handle, p.state_key, bytes.data, cast(u64) bytes.count, p.atom_chunk, cast(u32) (Lv2.State_Flags.POD | .PORTABLE));
    });
    return status;
}

state_restore :: (handle: Lv2.Handle, retrieve: Lv2.State_Retrieve_Function, retrieve_handle: Lv2.State_Handle, flags: u32, features: **Lv2.Feature) -> Lv2.State_Status #c_call {
    p := cast(*Lv2_Plugin) handle;
    if !p.map return .ERR_NO_FEATURE;
    size: u64;
    type, value_flags: u32;
    data := retrieve(retrieve_handle, p.state_key, *size, *type, *value_flags);
    if !data return .ERR_NO_PROPERTY;
    if type != p.atom_chunk return .ERR_BAD_TYPE;
    status := Lv2.State_Status.SUCCESS;
    with_main_context(#code {
        bytes: [] u8 = .{cast(s64) size, data};
        error := load_state(p.instance, bytes);
        if error {
            print("audio-plugin: % didn't restore a state: %\n", class.info.name, error, to_standard_error = true);
            status = .ERR_UNKNOWN;
        }
    });
    return status;
}
