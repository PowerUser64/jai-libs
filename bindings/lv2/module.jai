// LV2: the plugin standard of Linux audio, as Jai declarations from its C headers (LV2 1.18.10). LV2 has a tiny C API,
// a descriptor of six procedures, and puts everything else in RDF data (Turtle files beside the plugin) and in
// extensions found by URI. This module gives every struct, function type, enum and URI of the headers under [Lv2], and,
// in Jai, the helpers the headers have as `static inline` C: walking and writing atom sequences, finding a host's
// feature, padding atom sizes.
//
// ```jai
// assert(Lv2.ATOM__Sequence == "http://lv2plug.in/ns/ext/atom#Sequence");
// assert(size_of(Lv2.Atom_Event) == 16);
//
// // A sequence of one 3-byte MIDI event at frame 7, written and read back.
// buffer: [64] u8 #align 8;
// writer := begin_sequence(buffer.data, buffer.count, unit = 0);
// assert(append_event(*writer, 7, type = 42, u8.[0x90, 60, 100]));
// for event: sequence_events(cast(*Lv2.Atom_Sequence) buffer.data) {
//     assert(event.time.frames == 7 && event.body.type == 42 && event.body.size == 3);
//     assert(atom_body(*event.body)[1] == 60);
// }
// ```
//
// There is nothing to link: the headers hold only types and constants, so this module has no archive and allocates
// nothing of its own.
//
// The raw declarations are all in [Lv2], the same module as `#import "lv2/c"`. Names lose `LV2_`, and `LV2UI_` becomes
// `UI_`: `LV2_Atom_Sequence` is `Lv2.Atom_Sequence`, `LV2_ATOM__Sequence` is `Lv2.ATOM__Sequence`, `LV2UI_Descriptor` is
// `Lv2.UI_Descriptor`. Enum members lose their shared prefix: `Lv2.Midi_Message_Type.NOTE_ON`. A field named `context`
// in C is `_context`.

#import "Basic";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// Every declaration of the LV2 headers: the core's [Lv2.Descriptor] and [Lv2.Feature], atoms, URID, MIDI, state,
// options, buf-size, UI, worker, log, time, patch, units and the rest, with every URI as a string constant.
Lv2 :: C;

// ---- Atoms ----------------------------------------------------------------------------------------------------------

// `size` rounded up to a multiple of 8, as atoms in a sequence are padded (C's `lv2_atom_pad_size`).
atom_pad_size :: (size: u32) -> u32 #no_context {
    return (size + 7) & ~cast(u32) 7;
} @UseResult

// The bytes after an atom's header, `atom.size` of them (C's `LV2_ATOM_BODY`).
atom_body :: (atom: *Lv2.Atom) -> *u8 #no_context {
    return (cast(*u8) atom) + size_of(Lv2.Atom);
} @UseResult

// The events of a sequence, for `for`. See [for_expansion].
Lv2_Sequence_Events :: struct {
    sequence: *Lv2.Atom_Sequence;
}

// The events of `sequence`, which the host or plugin wrote: `for event: sequence_events(seq)` gives each
// `*Lv2.Atom_Event`, in the order written. A null sequence has none.
sequence_events :: (sequence: *Lv2.Atom_Sequence) -> Lv2_Sequence_Events #no_context {
    return .{sequence};
} @UseResult

// Walks a sequence forward (C's `LV2_ATOM_SEQUENCE_FOREACH`): `it` is a `*Lv2.Atom_Event` into the sequence's own
// memory, valid as long as it is; `it_index` counts from 0. An event that claims more bytes than the sequence holds ends
// the walk.
for_expansion :: (events: Lv2_Sequence_Events, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert(flags == 0, "lv2.sequence_events: the walk goes forward, by pointer, and can't be reversed");
    if events.sequence {
        it_index := 0;
        __start := (cast(*u8) *events.sequence.body);
        __size := events.sequence.atom.size;
        __at := size_of(Lv2.Atom_Sequence_Body);
        while __at + size_of(Lv2.Atom_Event) <= __size {
            it := cast(*Lv2.Atom_Event) (__start + __at);
            if __at + size_of(Lv2.Atom_Event) + it.body.size > __size break;
            __at += size_of(Lv2.Atom_Event) + atom_pad_size(it.body.size);
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
            it_index += 1;
        }
    }
}

// Writes a sequence into memory the host gave for an output port.
Lv2_Sequence_Writer :: struct {
    sequence: *Lv2.Atom_Sequence;
    capacity: u32;          // the most bytes the sequence's body may take, its header included
}

// Starts an empty sequence of time unit `unit` (a mapped URID such as `Lv2.ATOM__frameTime`'s, or 0 for frames) at
// `buffer`, which holds `bytes`. For an output port, `bytes` is what the host gave: the sequence atom's size, as the host
// set it before `run`, plus 8 for its header. `buffer` must be 8-byte aligned.
begin_sequence :: (buffer: *void, bytes: int, unit: u32) -> Lv2_Sequence_Writer #no_context {
    w: Lv2_Sequence_Writer;
    if !buffer || bytes < size_of(Lv2.Atom_Sequence) return w;
    w.sequence = cast(*Lv2.Atom_Sequence) buffer;
    body_bytes := bytes - size_of(Lv2.Atom);
    w.capacity = cast(u32) ifx body_bytes > 0xFFFF_FFF0 then 0xFFFF_FFF0 else body_bytes;
    w.sequence.atom.type = 0;
    w.sequence.atom.size = size_of(Lv2.Atom_Sequence_Body);
    w.sequence.body.unit = unit;
    w.sequence.body.pad = 0;
    return w;
}

// Sets the sequence's atom type, a mapped `Lv2.ATOM__Sequence`; [begin_sequence] leaves it 0 so a writer needs no map.
set_sequence_type :: (w: *Lv2_Sequence_Writer, sequence_type: u32) #no_context {
    if w.sequence w.sequence.atom.type = sequence_type;
}

// Appends an event of atom type `type` with body `data` at `frames` (C's `lv2_atom_sequence_append_event`). Events must
// be appended in time order. Returns false, writing nothing, if it doesn't fit or there's no sequence.
append_event :: (w: *Lv2_Sequence_Writer, frames: s64, type: u32, data: [] u8) -> bool #no_context {
    if !w.sequence || data.count > 0xFFFF return false;
    total := cast(u32) (size_of(Lv2.Atom_Event) + data.count);
    if w.capacity - w.sequence.atom.size < total || w.sequence.atom.size > w.capacity return false;
    event := cast(*Lv2.Atom_Event) ((cast(*u8) *w.sequence.body) + w.sequence.atom.size);
    event.time.frames = frames;
    event.body.size = cast(u32) data.count;
    event.body.type = type;
    if data.count memcpy(atom_body(*event.body), data.data, data.count);
    // Zero the padding, so a sequence's bytes are the same every time.
    padded := atom_pad_size(total);
    bytes := cast(*u8) event;
    for total..padded - 1 bytes[it] = 0;
    w.sequence.atom.size += padded;
    return true;
}

// ---- Features -------------------------------------------------------------------------------------------------------

// The data of the feature with URI `uri` in a host's null-terminated feature list, and whether it's there (C's
// `lv2_features_data`). `features` may be null.
find_feature :: (features: **Lv2.Feature, uri: string) -> data: *void, found: bool #no_context {
    if !features return null, false;
    i := 0;
    while features[i] {
        f := features[i];
        if f.URI && to_string(f.URI) == uri return f.data, true;
        i += 1;
    }
    return null, false;
}

// ---- MIDI -----------------------------------------------------------------------------------------------------------

// The kind of a MIDI message from its first byte, the status (C's `lv2_midi_message_type`): channel messages give
// their status with the channel cleared, system messages the whole byte, and data bytes and the undefined system
// statuses (0xF4, 0xF5, 0xF7, 0xF9, 0xFD) `.INVALID`.
midi_message_type :: (status: u8) -> Lv2.Midi_Message_Type #no_context {
    if status < 0x80 return .INVALID;
    if status < 0xF0 return cast(Lv2.Midi_Message_Type) (status & 0xF0);
    if status == 0xF4 || status == 0xF5 || status == 0xF7 || status == 0xF9 || status == 0xFD return .INVALID;
    return cast(Lv2.Midi_Message_Type) status;
} @UseResult
