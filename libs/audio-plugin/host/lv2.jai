// The LV2 side of the test host: loads an `.lv2` bundle, reads its ports from the Turtle beside the library, and drives
// the plugin through its descriptor, as an LV2 host does, on the calling thread. It reads only the Turtle that
// audio-plugin writes (each port's `[ ... ]` block: classes, lv2:index, lv2:symbol and the range); real hosts read it
// with lilv, which tests/lv2_c_host checks.
//
// ```jai,ignore
// library, error := open_lv2("Gain.lv2");
// defer close(*library);
// plugin := create_lv2_plugin(*library, sample_rate = 48000, max_frames = 512);
// defer close(*plugin);
// set_control(plugin, "gain_db", -6.0206);
// process(plugin, inputs, outputs);
// ```

#import "lv2";

// One port, as the Turtle describes it.
Lv2_Host_Port :: struct {
    index: int;
    symbol: string;
    input: bool;            // else output
    audio: bool;
    control: bool;
    atom: bool;
    default_value: float64;
    min: float64;
    max: float64;
    properties: string;     // the block's text, for checks on what else it says
}

// A loaded bundle. Release it with [close].
Lv2_Library :: struct {
    path: string;
    binary: string;         // the library's file name, from manifest.ttl
    manifest: string;
    ttl: string;            // the plugin's .ttl
    shared: Shared_Library;
    descriptor: *Lv2.Descriptor;
    ui_descriptor: *Lv2.UI_Descriptor;
    uri: string;
    ports: [] Lv2_Host_Port;
    allocator: Allocator;
}

// Loads `bundle`, a `<name>.lv2` folder: its manifest, the plugin's .ttl, the library it names, and its descriptor.
open_lv2 :: (bundle: string) -> Lv2_Library, error: string {
    library: Lv2_Library;
    library.allocator = context.allocator;
    library.path = copy_string(bundle);
    manifest, ok := read_entire_file(tprint("%/manifest.ttl", bundle), log_errors = false);
    if !ok { close(*library); return .{}, tprint("% has no manifest.ttl", bundle); }
    library.manifest = manifest;
    library.binary = copy_string(iri_after(manifest, "lv2:binary <"));
    data := iri_after(manifest, "rdfs:seeAlso <");
    if !library.binary || !data { close(*library); return .{}, tprint("%'s manifest names no lv2:binary or rdfs:seeAlso", bundle); }
    ttl, ttl_ok := read_entire_file(tprint("%/%", bundle, data), log_errors = false);
    if !ttl_ok { close(*library); return .{}, tprint("% has no %", bundle, data); }
    library.ttl = ttl;
    library.ports = parse_ports(ttl);
    shared, error := open_shared_library(tprint("%/%", bundle, library.binary));
    if error { close(*library); return .{}, error; }
    library.shared = shared;
    get := cast(Lv2.Descriptor_Function) find_symbol(shared, "lv2_descriptor");
    if !get { close(*library); return .{}, tprint("% exports no lv2_descriptor", library.binary); }
    library.descriptor = get(0);
    if !library.descriptor { close(*library); return .{}, "lv2_descriptor(0) is null"; }
    if get(1) { close(*library); return .{}, "lv2_descriptor(1) isn't null: more than one plugin"; }
    library.uri = copy_string(to_string(library.descriptor.URI));
    get_ui := cast(Lv2.UI_DescriptorFunction) find_symbol(shared, "lv2ui_descriptor");
    if get_ui library.ui_descriptor = get_ui(0);
    return library, "";
} @Opens

close :: (library: *Lv2_Library) {
    if !library.allocator.proc return;
    push_allocator(library.allocator);
    close(*library.shared);
    free(library.path);
    free(library.binary);
    free(library.manifest);
    free(library.ttl);
    free(library.uri);
    for library.ports { free(it.symbol); free(it.properties); }
    array_free(library.ports);
    library.* = .{};
}

// The port with `symbol`, or null.
find_port :: (library: *Lv2_Library, symbol: string) -> *Lv2_Host_Port {
    for * library.ports if it.symbol == symbol return it;
    return null;
}

// A plugin instance, active. Release it with [close]. Its state is on the heap, since the plugin points into it.
Lv2_Host_Plugin :: struct {
    using state: *Lv2_Host_State;
}

Lv2_Host_State :: struct {
    library: *Lv2_Library;
    handle: Lv2.Handle;
    sample_rate: float64;
    max_frames: s32;
    controls: [] float32;               // by port index
    in_events: [8192] u8 #align 8;      // the sequence for the MIDI input port
    out_events: [8192] u8 #align 8;
    queued: [..] Lv2_Midi;              // for the next process call
    received: [..] Lv2_Midi;            // what the plugin sent in the last one
    // URID map: a URI's id is its place here, plus one.
    uris: [..] string;
    map: Lv2.URID_Map;
    unmap: Lv2.URID_Unmap;
    options: [2] Lv2.Options_Option;
    feature_map, feature_unmap, feature_options: Lv2.Feature;
    features: [4] *Lv2.Feature;
    allocator: Allocator;
}

Lv2_Midi :: struct {
    frame: s64;
    bytes: [3] u8;
    size: int;
    sysex: [] u8;       // a System Exclusive message instead, whole: the host's own, until the next process call
}

// Instantiates and activates the plugin, as a host does, with every control port at its lv2:default. `with_map` false
// gives it no features at all, as lv2apply does.
create_lv2_plugin :: (library: *Lv2_Library, sample_rate: float64 = 48000, max_frames := 512, with_map := true) -> Lv2_Host_Plugin, error: string {
    if !library.descriptor return .{}, "the library isn't open";
    p: Lv2_Host_Plugin;
    p.state = New(Lv2_Host_State);
    p.allocator = context.allocator;
    p.library = library;
    p.sample_rate = sample_rate;
    p.max_frames = cast(s32) max_frames;
    p.uris.allocator = p.allocator;
    p.map = .{p.state, host_map};
    p.unmap = .{p.state, host_unmap};
    p.options[0] = .{_context = .INSTANCE, key = host_map(p.state, Lv2.BUF_SIZE__maxBlockLength.data), size = 4, type = host_map(p.state, Lv2.ATOM__Int.data), value = *p.max_frames};
    p.feature_map = .{Lv2.URID__map.data, *p.map};
    p.feature_unmap = .{Lv2.URID__unmap.data, *p.unmap};
    p.feature_options = .{Lv2.OPTIONS__options.data, p.options.data};
    if with_map p.features = .[*p.feature_map, *p.feature_unmap, *p.feature_options, null];
    bundle := tprint("%/", library.path);
    p.handle = library.descriptor.instantiate(library.descriptor, sample_rate, temp_c_string(bundle), p.features.data);
    if !p.handle { close(*p); return .{}, "instantiate returned null"; }
    p.controls = NewArray(library.ports.count, float32);
    for port: library.ports {
        if port.control {
            p.controls[it_index] = cast(float32) port.default_value;
            library.descriptor.connect_port(p.handle, cast(u32) port.index, *p.controls[it_index]);
        }
        if port.atom library.descriptor.connect_port(p.handle, cast(u32) port.index, ifx port.input then p.in_events.data else p.out_events.data);
    }
    if library.descriptor.activate library.descriptor.activate(p.handle);
    return p, "";
} @Opens

close :: (p: *Lv2_Host_Plugin) {
    if !p.state return;
    push_allocator(p.allocator);
    if p.handle {
        d := p.library.descriptor;
        if d.deactivate d.deactivate(p.handle);
        d.cleanup(p.handle);
    }
    array_free(p.controls);
    free_sysex(p);
    for p.received array_free(it.sysex);
    array_free(p.queued);
    array_free(p.received);
    for p.uris free(it);
    array_free(p.uris);
    free(p.state);
    p.state = null;
}

// Sets the control port `symbol` for the next process call.
set_control :: (p: Lv2_Host_Plugin, symbol: string, value: float64) {
    port := find_port(p.library, symbol);
    assert(port != null, "no port %", symbol);
    p.controls[port.index] = cast(float32) value;
}

// What the control port `symbol` holds: an input as last set, an output as the plugin last wrote it.
control :: (p: Lv2_Host_Plugin, symbol: string) -> float32 {
    port := find_port(p.library, symbol);
    assert(port != null, "no port %", symbol);
    return p.controls[port.index];
}

// Queues a MIDI message for the next process call, at `frame`, in time order.
send_lv2_midi :: (p: Lv2_Host_Plugin, bytes: [3] u8, frame := 0, size := 3) {
    push_allocator(p.allocator);
    array_add(*p.state.queued, .{frame = frame, bytes = bytes, size = size});
}

// Queues a System Exclusive message, F0 to F7 as given, for the next process call, at `frame`, in time order, as one
// midi:MidiEvent. The bytes are copied.
send_lv2_sysex :: (p: Lv2_Host_Plugin, bytes: [] u8, frame := 0) {
    push_allocator(p.allocator);
    array_add(*p.state.queued, .{frame = frame, sysex = array_copy(bytes)});
}

// One run: `inputs` and `outputs` are the audio channels, in port order, `frames` long (default: the first's count).
// What the plugin sends comes back in `p.received`. Ports without a buffer are connected to null.
process :: (p: Lv2_Host_Plugin, inputs: [] [] float, outputs: [] [] float, frames := -1, sidechain: [] [] float = .[]) {
    d := p.library.descriptor;
    n := ifx frames >= 0 then frames else ifx inputs.count then inputs[0].count else outputs[0].count;
    in_i, out_i, side_i := 0;
    for port: p.library.ports {
        if !port.audio continue;
        pointer: *float;
        if begins_with(port.symbol, "sidechain_") { if side_i < sidechain.count pointer = sidechain[side_i].data; side_i += 1; }
        else if port.input { if in_i < inputs.count pointer = inputs[in_i].data; in_i += 1; }
        else { if out_i < outputs.count pointer = outputs[out_i].data; out_i += 1; }
        d.connect_port(p.handle, cast(u32) port.index, pointer);
    }
    midi := host_map(p.state, Lv2.MIDI__MidiEvent.data);
    w := begin_sequence(p.in_events.data, p.in_events.count, 0);
    set_sequence_type(*w, host_map(p.state, Lv2.ATOM__Sequence.data));
    for p.queued append_event(*w, it.frame, midi, ifx it.sysex.count then it.sysex else array_view(it.bytes, 0, it.size));
    free_sysex(p);
    out := cast(*Lv2.Atom_Sequence) p.out_events.data;
    out.atom.type = 0;
    out.atom.size = cast(u32) (p.out_events.count - size_of(Lv2.Atom));
    d.run(p.handle, cast(u32) n);
    push_allocator(p.allocator);
    for p.received array_free(it.sysex);
    p.state.received.count = 0;
    for event: sequence_events(out) {
        if event.body.type != midi continue;
        m: Lv2_Midi;
        m.frame = event.time.frames;
        body: [] u8 = .{cast(s64) event.body.size, cast(*u8) atom_body(*event.body)};
        if body.count && body[0] == 0xF0 {
            m.sysex = array_copy(body);
        } else {
            if body.count > 3 continue;
            m.size = body.count;
            memcpy(m.bytes.data, body.data, m.size);
        }
        array_add(*p.state.received, m);
    }
}

// The state the plugin saves through its state:interface: the value it stores, its key's URI and its type's URI, and
// the status. Temporary.
save_lv2_state :: (p: Lv2_Host_Plugin) -> bytes: [] u8, key: string, type: string, status: Lv2.State_Status {
    iface := cast(*Lv2.State_Interface) p.library.descriptor.extension_data(Lv2.STATE__interface.data);
    if !iface return .[], "", "", .ERR_UNKNOWN;
    saved: Saved_Property;
    saved.host = p.state;
    status := iface.save(p.handle, store_property, *saved, cast(u32) (Lv2.State_Flags.POD | .PORTABLE), p.features.data);
    return saved.bytes, saved.key, saved.type, status;
}

// Restores `bytes` as the plugin's one property, under `key` with type `type` (URIs), as a host does from a saved state.
restore_lv2_state :: (p: Lv2_Host_Plugin, bytes: [] u8, key: string, type: string) -> Lv2.State_Status {
    iface := cast(*Lv2.State_Interface) p.library.descriptor.extension_data(Lv2.STATE__interface.data);
    if !iface return .ERR_UNKNOWN;
    saved: Saved_Property;
    saved.host = p.state;
    saved.bytes = bytes;
    saved.key = key;
    saved.type = type;
    return iface.restore(p.handle, retrieve_property, *saved, 0, p.features.data);
}

#scope_file

free_sysex :: (p: Lv2_Host_Plugin) {
    push_allocator(p.allocator);
    for p.queued array_free(it.sysex);
    p.state.queued.count = 0;
}

Saved_Property :: struct {
    host: *Lv2_Host_State;
    bytes: [] u8;
    key: string;
    type: string;
}

store_property :: (handle: Lv2.State_Handle, key: u32, value: *void, size: u64, type: u32, flags: u32) -> Lv2.State_Status #c_call {
    s := cast(*Saved_Property) handle;
    push_context,defer_pop;
    bytes := NewArray(cast(s64) size, u8,, temp);
    memcpy(bytes.data, value, cast(s64) size);
    s.bytes = bytes;
    s.key = copy_string(to_string(host_unmap(s.host, key)),, temp);
    s.type = copy_string(to_string(host_unmap(s.host, type)),, temp);
    return .SUCCESS;
}

retrieve_property :: (handle: Lv2.State_Handle, key: u32, size: *u64, type: *u32, flags: *u32) -> *void #c_call {
    s := cast(*Saved_Property) handle;
    push_context,defer_pop;
    if to_string(host_unmap(s.host, key)) != s.key return null;
    size.* = cast(u64) s.bytes.count;
    type.* = host_map(s.host, temp_c_string(s.type));
    flags.* = cast(u32) (Lv2.State_Flags.POD | .PORTABLE);
    return s.bytes.data;
}

host_map :: (handle: *void, uri: *u8) -> u32 #c_call {
    s := cast(*Lv2_Host_State) handle;
    text := to_string(uri);
    for s.uris if it == text return cast(u32) (it_index + 1);
    push_context,defer_pop;
    push_allocator(s.allocator);
    // Kept with a zero after it, since unmap gives it to C.
    copy := alloc_string(text.count + 1);
    memcpy(copy.data, text.data, text.count);
    copy[text.count] = 0;
    copy.count = text.count;
    array_add(*s.uris, copy);
    return cast(u32) s.uris.count;
}

host_unmap :: (handle: *void, urid: u32) -> *u8 #c_call {
    s := cast(*Lv2_Host_State) handle;
    if urid == 0 || urid > cast(u32) s.uris.count return null;
    return s.uris[urid - 1].data;
}

// The IRI after the first `marker` in `text`, up to its `>`. Temporary view.
iri_after :: (text: string, marker: string) -> string {
    at := find_index_from_left(text, marker);
    if at < 0 return "";
    rest := slice(text, at + marker.count, text.count - at - marker.count);
    end := find_index_from_left(rest, ">");
    if end < 0 return "";
    return slice(rest, 0, end);
}

// Each `lv2:port [ ... ]` block's classes, index, symbol and range.
parse_ports :: (ttl: string) -> [] Lv2_Host_Port {
    result: [..] Lv2_Host_Port;
    at := find_index_from_left(ttl, "lv2:port [");
    if at < 0 return result;
    i := at + "lv2:port ".count;
    while i < ttl.count {
        while i < ttl.count && (ttl[i] == #char " " || ttl[i] == #char "\n" || ttl[i] == #char ",") i += 1;
        if i >= ttl.count || ttl[i] != #char "[" break;
        depth := 0;
        start := i;
        while i < ttl.count {
            if ttl[i] == #char "[" depth += 1;
            if ttl[i] == #char "]" { depth -= 1; if depth == 0 break; }
            i += 1;
        }
        block := slice(ttl, start + 1, i - start - 1);
        i += 1;
        port: Lv2_Host_Port;
        port.properties = copy_string(block);
        port.input = contains(block, "lv2:InputPort");
        port.audio = contains(block, "lv2:AudioPort");
        port.control = contains(block, "lv2:ControlPort");
        port.atom = contains(block, "atom:AtomPort");
        port.index = cast(int) number_after(block, "lv2:index ");
        symbol := slice(block, find_index_from_left(block, "lv2:symbol \"") + 12, block.count);
        port.symbol = copy_string(slice(symbol, 0, find_index_from_left(symbol, "\"")));
        port.default_value = number_after(block, "lv2:default ");
        port.min = number_after(block, "lv2:minimum ");
        port.max = number_after(block, "lv2:maximum ");
        array_add(*result, port);
    }
    return result;
}

number_after :: (text: string, marker: string) -> float64 {
    at := find_index_from_left(text, marker);
    if at < 0 return 0;
    value, ok := string_to_float64(slice(text, at + marker.count, text.count - at - marker.count));
    return value;
}
