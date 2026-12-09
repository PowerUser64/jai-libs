// Standard MIDI Files: formats 0, 1 and 2, read and written, with variable-length quantities, meta events, SysEx
// packets and escapes, and tempo maps that turn ticks into seconds, for metrical and SMPTE divisions.
//
// Follows Standard MIDI Files 1.0 (MMA RP-001). The text read while writing this was the 0.06 draft of March 1988,
// which was submitted as 1.0: chunks, variable-length quantities and their example table, delta times, running
// status, the F0 and F7 SysEx forms, meta events, and the SMPTE form of the division are all from it.
//
// Memory: reading, writing, merging and tempo maps allocate from `context.allocator` and say so. Events read from a
// file borrow the copy of the file that the [Smf] keeps, so they last until [free_smf].

// How a file's tracks relate: one multi-channel track, simultaneous tracks (the first holds the tempo map), or
// independent single-track patterns, each with its own tempo.
Smf_Format :: enum u16 {
    FORMAT_0 :: 0;
    FORMAT_1 :: 1;
    FORMAT_2 :: 2;
}

// What delta times count: ticks per quarter note (metrical time) or, when `frames_per_second` isn't 0, ticks per
// SMPTE frame (real time). `frames_per_second` is 24, 25, 29 (30 drop-frame, 29.97 per second) or 30.
Smf_Division :: struct {
    ticks_per_quarter: u16 = 480;
    frames_per_second: u8;
    ticks_per_frame: u8;
}

// Whether a division counts SMPTE frames rather than quarter notes.
is_smpte :: (d: Smf_Division) -> bool {
    return d.frames_per_second != 0;
} @UseResult

// Meta event types from SMF 1.0 and the MMA's later recommended practices. Other values below 128 can appear and
// are kept as they are.
Smf_Meta :: enum u8 {
    SEQUENCE_NUMBER :: 0x00;
    TEXT :: 0x01;
    COPYRIGHT :: 0x02;
    TRACK_NAME :: 0x03; // the sequence name, in a format 0 track or the first track of format 1
    INSTRUMENT_NAME :: 0x04;
    LYRIC :: 0x05;
    MARKER :: 0x06;
    CUE_POINT :: 0x07;
    PROGRAM_NAME :: 0x08; // RP-019
    DEVICE_NAME :: 0x09; // RP-019
    CHANNEL_PREFIX :: 0x20;
    PORT :: 0x21; // MIDI port; widely used, though never in the 1.0 text
    END_OF_TRACK :: 0x2F;
    TEMPO :: 0x51;
    SMPTE_OFFSET :: 0x54;
    TIME_SIGNATURE :: 0x58;
    KEY_SIGNATURE :: 0x59;
    SEQUENCER_SPECIFIC :: 0x7F;
}

// What kind of event an [Smf_Event] is.
Smf_Event_Kind :: enum u8 {
    MIDI; // a channel message, in `message`
    SYSEX; // an F0 event: `data` is what followed F0 in the file, normally ending in F7; `message` holds the SysEx without it
    SYSEX_ESCAPE; // an F7 event: `data` is bytes to send as they are (a SysEx continuation packet, or anything else)
    META; // `meta` says which; `data` holds its bytes, and the typed fields below hold the common ones
}

// A time signature as an SMF stores it: 6/8 is numerator 6 and denominator_power 3.
Smf_Time_Signature :: struct {
    numerator: u8 = 4;
    denominator_power: u8 = 2; // the denominator is 2 to this power
    clocks_per_click: u8 = 24; // MIDI clocks (24 per quarter note) per metronome click
    thirty_seconds_per_quarter: u8 = 8; // notated 32nd notes in a MIDI quarter note
}

// The denominator of a time signature as notated: 4 for 3/4.
denominator :: (ts: Smf_Time_Signature) -> int {
    return 1 << ts.denominator_power;
} @UseResult

// A key signature: sharps is -7 (seven flats) to 7 (seven sharps).
Smf_Key_Signature :: struct {
    sharps: s8;
    minor: bool;
}

// The SMPTE time a track starts at. `hours` is the byte as stored, which in MIDI Time Code also holds the frame rate
// in bits 5 and 6. `fractional_frames` is in hundredths of a frame.
Smf_Smpte_Offset :: struct {
    hours: u8;
    minutes: u8;
    seconds: u8;
    frames: u8;
    fractional_frames: u8;
}

// One event in a track, at an absolute tick from the start of the track.
//
// For the metas TEMPO, TIME_SIGNATURE, KEY_SIGNATURE, SMPTE_OFFSET, SEQUENCE_NUMBER, CHANNEL_PREFIX and PORT, reading
// fills the typed field and `data`, and writing uses only the typed field. For other metas and SysEx, writing uses
// `data`, which is borrowed: from the file's copy when read, or from the caller when made with a constructor.
Smf_Event :: struct {
    tick: s64;
    kind: Smf_Event_Kind;
    message: Midi_Message; // MIDI; SYSEX: the SysEx, without F0 and F7
    meta: Smf_Meta; // META
    data: [] u8; // META, SYSEX, SYSEX_ESCAPE

    tempo: u32; // TEMPO: microseconds per quarter note
    time_signature: Smf_Time_Signature; // TIME_SIGNATURE
    key_signature: Smf_Key_Signature; // KEY_SIGNATURE
    smpte_offset: Smf_Smpte_Offset; // SMPTE_OFFSET
    number: u16; // SEQUENCE_NUMBER; CHANNEL_PREFIX and PORT: the channel or port
}

// A track's events, in tick order. Events at the same tick keep the order they were added in.
Smf_Track :: struct {
    events: [..] Smf_Event;
}

// A Standard MIDI File in memory. Make one with [make_smf] or [read_smf], and release it with [free_smf].
Smf :: struct {
    format: Smf_Format = .FORMAT_1;
    division: Smf_Division;
    tracks: [..] Smf_Track;

    storage: [] u8; // the copy of the file that events read from it borrow
    allocator: Allocator;
}

// What went wrong reading or writing a file.
Smf_Error_Kind :: enum u8 {
    NONE;
    FILE; // couldn't read or write the file
    NOT_SMF; // no MThd header chunk
    TRUNCATED; // the data ends inside a chunk, an event or a quantity
    BAD_HEADER; // the header has an unknown format, or format 0 with more than one track
    BAD_EVENT; // an event with a status byte SMF doesn't allow, or data with no running status
    BAD_QUANTITY; // a variable-length quantity longer than four bytes, or over 0x0FFFFFFF when writing
}

// An error from reading or writing an SMF, with the byte offset where reading stopped.
Smf_Error :: struct {
    kind: Smf_Error_Kind;
    offset: int;
    message: string; // temporary
}

// One line, in temporary storage: "no error", or "TRUNCATED at byte 22: track 1 ends inside an event".
error_text :: (error: Smf_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("% at byte %: %", error.kind, error.offset, error.message);
}

// Makes an empty file to fill with [add_track]. Allocates nothing yet; [free_smf] it when done.
make_smf :: (format := Smf_Format.FORMAT_1, ticks_per_quarter := 480) -> Smf {
    smf: Smf;
    smf.format = format;
    smf.division.ticks_per_quarter = cast(u16) ticks_per_quarter;
    smf.allocator = context.allocator;
    smf.tracks.allocator = context.allocator;
    return smf;
}

// Adds an empty track and returns it. The pointer lasts until the next track is added. Allocates.
add_track :: (smf: *Smf) -> *Smf_Track {
    if !smf.allocator.proc smf.allocator = context.allocator;
    push_allocator(smf.allocator);
    track := array_add(*smf.tracks);
    track.events.allocator = smf.allocator;
    return track;
}

// Adds an event to a track. Allocates.
add :: (track: *Smf_Track, event: Smf_Event) {
    array_add(*track.events, event);
}

// Adds a note: a Note On at `tick` and a Note Off `duration` ticks later. Allocates.
add_note :: (track: *Smf_Track, tick: s64, duration: s64, channel: int, key: int, velocity: int, off_velocity := 64) {
    array_add(*track.events, smf_midi_event(tick, midi_note_on(channel, key, velocity)));
    array_add(*track.events, smf_midi_event(tick + duration, midi_note_off(channel, key, off_velocity)));
}

// Releases a file's tracks and its copy of the file data, with the allocator it was made with. Safe twice.
free_smf :: (smf: *Smf) {
    if !smf.allocator.proc {
        smf.* = .{};
        return;
    }
    push_allocator(smf.allocator);
    for *smf.tracks array_free(it.events);
    array_free(smf.tracks);
    if smf.storage.data free(smf.storage.data);
    smf.* = .{};
}

// An event holding a MIDI message. A SYSEX message becomes an F0 event, borrowing its data.
smf_midi_event :: (tick: s64, message: Midi_Message) -> Smf_Event {
    e := Smf_Event.{ tick = tick, kind = .MIDI, message = message };
    if message.kind == .SYSEX e.kind = .SYSEX;
    return e;
}

// A tempo event, in microseconds per quarter note: 500000 is 120 beats per minute.
smf_tempo_event :: (tick: s64, microseconds_per_quarter: int) -> Smf_Event {
    return .{ tick = tick, kind = .META, meta = .TEMPO, tempo = cast(u32) clamp(microseconds_per_quarter, 1, 0xFF_FFFF) };
}

// Microseconds per quarter note for a tempo in beats (quarter notes) per minute, rounded.
smf_tempo_from_bpm :: (bpm: float64) -> int {
    return cast(int) (60_000_000.0 / bpm + 0.5);
} @UseResult

// A time-signature event. Denominator is as notated (2, 4, 8, ...); other values are rounded down to a power of two.
smf_time_signature_event :: (tick: s64, numerator: int, denominator: int, clocks_per_click := 24, thirty_seconds_per_quarter := 8) -> Smf_Event {
    power: u8 = 0;
    while (2 << power) <= denominator power += 1;
    ts := Smf_Time_Signature.{ cast(u8) numerator, power, cast(u8) clocks_per_click, cast(u8) thirty_seconds_per_quarter };
    return .{ tick = tick, kind = .META, meta = .TIME_SIGNATURE, time_signature = ts };
}

// A key-signature event: sharps is -7 to 7, negative for flats.
smf_key_signature_event :: (tick: s64, sharps: int, minor := false) -> Smf_Event {
    return .{ tick = tick, kind = .META, meta = .KEY_SIGNATURE, key_signature = .{ cast(s8) clamp(sharps, -7, 7), minor } };
}

// A text meta event, such as TRACK_NAME, LYRIC or MARKER. It borrows `text`.
smf_text_event :: (tick: s64, meta: Smf_Meta, text: string) -> Smf_Event {
    return .{ tick = tick, kind = .META, meta = meta, data = cast([] u8) text };
}

// The text of a text meta event, borrowed from the event's data.
meta_text :: (e: Smf_Event) -> string {
    return cast(string) e.data;
} @UseResult

// Encodes a variable-length quantity into `out`, and returns how many bytes it wrote: 1 to 4, or 0 when the value is
// above 0x0FFFFFFF or `out` is too short.
//
// ```jai
// out: [4] u8;
// count := vlq_encode(0x2000, out);
// assert(count == 2 && out[0] == 0xC0 && out[1] == 0x00);
// ```
vlq_encode :: (value: u32, out: [] u8) -> int {
    if value > 0x0FFF_FFFF return 0;
    count := 1;
    v := value >> 7;
    while v {
        count += 1;
        v >>= 7;
    }
    if out.count < count return 0;
    for i: 0..count - 1 {
        byte := cast(u8) ((value >> (7 * (count - 1 - i))) & 0x7F);
        if i < count - 1 byte |= 0x80;
        out[i] = byte;
    }
    return count;
}

// Decodes a variable-length quantity from the start of `bytes`, and returns it with how many bytes it took. A count
// of 0 means it was cut off; -1 means it ran past four bytes.
vlq_decode :: (bytes: [] u8) -> value: u32, count: int {
    value: u32;
    for i: 0..3 {
        if i >= bytes.count return 0, 0;
        byte := bytes[i];
        value = (value << 7) | (byte & 0x7F);
        if !(byte & 0x80) return value, i + 1;
    }
    return 0, -1;
}

// Parses a Standard MIDI File held in memory. The result keeps its own copy of `bytes`, so the caller may free them.
// Chunks other than MThd and MTrk are skipped, and so is anything after a track's End of Track. Running status
// carries across meta and SysEx events, as many writers rely on. Allocates; release with [free_smf], which is safe
// on the result even when there is an error.
read_smf :: (bytes: [] u8) -> Smf, Smf_Error {
    smf: Smf;
    smf.allocator = context.allocator;
    smf.tracks.allocator = context.allocator;
    smf.storage = array_copy(bytes);
    b := smf.storage;

    fail :: (kind: Smf_Error_Kind, offset: int, format: string, args: ..Any) -> Smf_Error {
        return .{ kind, offset, tprint(format, ..args) };
    }

    if b.count < 14 || !chunk_is(b, 0, "MThd") return smf, fail(.NOT_SMF, 0, "no MThd header chunk");
    header_length := read_u32_be(b, 4);
    if header_length < 6 || 8 + cast(int) header_length > b.count return smf, fail(.TRUNCATED, 4, "the header chunk is % bytes", header_length);
    format := read_u16_be(b, 8);
    track_count := cast(int) read_u16_be(b, 10);
    division := read_u16_be(b, 12);
    if format > 2 return smf, fail(.BAD_HEADER, 8, "format % is not 0, 1 or 2", format);
    if format == 0 && track_count != 1 return smf, fail(.BAD_HEADER, 10, "format 0 with % tracks", track_count);
    smf.format = cast(Smf_Format) format;
    if division & 0x8000 {
        fps := -cast(int) cast,no_check(s8) cast,trunc(u8) (division >> 8);
        smf.division = .{ ticks_per_quarter = 0, frames_per_second = cast(u8) fps, ticks_per_frame = cast(u8) (division & 0xFF) };
        if fps != 24 && fps != 25 && fps != 29 && fps != 30 return smf, fail(.BAD_HEADER, 12, "% SMPTE frames per second", fps);
    } else {
        smf.division = .{ ticks_per_quarter = division };
    }

    pos := 8 + cast(int) header_length;
    array_reserve(*smf.tracks, track_count);
    while pos + 8 <= b.count && smf.tracks.count < track_count {
        length := cast(int) read_u32_be(b, pos + 4);
        start := pos + 8;
        if start + length > b.count return smf, fail(.TRUNCATED, pos, "a chunk of % bytes with % left", length, b.count - start);
        if chunk_is(b, pos, "MTrk") {
            track := array_add(*smf.tracks);
            track.events.allocator = smf.allocator;
            error := read_track(track, b, start, start + length, smf.tracks.count - 1);
            if error.kind != .NONE return smf, error;
        }
        pos = start + length;
    }
    if smf.tracks.count < track_count return smf, fail(.TRUNCATED, pos, "the header promises % tracks and % were found", track_count, smf.tracks.count);
    return smf, .{};
}

// Reads and parses a Standard MIDI File. See [read_smf]. Allocates.
load_smf :: (path: string) -> Smf, Smf_Error {
    File :: #import "File";
    contents, ok := File.read_entire_file(path);
    if !ok {
        smf: Smf;
        return smf, .{ .FILE, 0, tprint("can't read %", path) };
    }
    smf, error := read_smf(cast([] u8) contents);
    free(contents);
    return smf, error;
}

// How [write_smf] writes.
Smf_Write_Options :: struct {
    running_status := true; // leave out repeated status bytes of channel messages
}

// Encodes a file as bytes, in context.allocator. Each track's events are written in tick order (stable, so events at
// one tick keep their order) and end with exactly one End of Track, at the last event's tick or at a later End of
// Track's. Status bytes are always written after SysEx and meta events. Allocates the result.
write_smf :: (smf: Smf, options := Smf_Write_Options.{}) -> [] u8, Smf_Error {
    out: [..] u8;
    append_bytes(*out, "MThd");
    append_u32_be(*out, 6);
    append_u16_be(*out, cast(u16) smf.format);
    append_u16_be(*out, cast(u16) smf.tracks.count);
    if is_smpte(smf.division) {
        d := smf.division;
        append_u16_be(*out, ((cast(u16) cast,no_check(u8) (-cast(s8) d.frames_per_second)) << 8) | d.ticks_per_frame);
    } else {
        append_u16_be(*out, smf.division.ticks_per_quarter & 0x7FFF);
    }

    order: [..] int;
    order.allocator = temp;
    for track: smf.tracks {
        array_resize(*order, track.events.count, false);
        for 0..order.count - 1 order[it] = it;
        stable_sort_by_tick(order, track.events);

        start := out.count;
        append_bytes(*out, "MTrk");
        append_u32_be(*out, 0); // filled in below
        running: u8;
        last_tick: s64 = 0;
        end_tick: s64 = 0;
        for index: order {
            e := *track.events[index];
            if e.kind == .META && e.meta == .END_OF_TRACK {
                end_tick = max(end_tick, e.tick);
                continue;
            }
            if e.tick < 0 return .[], .{ .BAD_EVENT, start, tprint("an event at tick % in track %", e.tick, it_index) };
            if !append_vlq(*out, cast(u32) (e.tick - last_tick)) return .[], .{ .BAD_QUANTITY, start, tprint("a delta of % ticks", e.tick - last_tick) };
            last_tick = e.tick;
            if e.kind == {
                case .MIDI;
                    if !is_channel_message(e.message) return .[], .{ .BAD_EVENT, start, tprint("SMF can't hold a % message", e.message.kind) };
                    bytes: [3] u8;
                    count := encode(e.message, bytes, ifx options.running_status then *running else null);
                    for 0..count - 1 array_add(*out, bytes[it]);
                case .SYSEX;
                    array_add(*out, 0xF0);
                    if e.data.count {
                        append_vlq(*out, cast(u32) e.data.count);
                        array_add(*out, ..e.data);
                    } else {
                        append_vlq(*out, cast(u32) e.message.sysex.count + 1);
                        array_add(*out, ..e.message.sysex);
                        array_add(*out, 0xF7);
                    }
                    running = 0;
                case .SYSEX_ESCAPE;
                    array_add(*out, 0xF7);
                    append_vlq(*out, cast(u32) e.data.count);
                    array_add(*out, ..e.data);
                    running = 0;
                case .META;
                    array_add(*out, 0xFF);
                    array_add(*out, cast(u8) e.meta & 0x7F);
                    payload: [5] u8;
                    count := typed_meta_payload(e, payload);
                    if count >= 0 {
                        append_vlq(*out, cast(u32) count);
                        for 0..count - 1 array_add(*out, payload[it]);
                    } else {
                        append_vlq(*out, cast(u32) e.data.count);
                        array_add(*out, ..e.data);
                    }
                    running = 0;
            }
        }
        append_vlq(*out, cast(u32) max(end_tick - last_tick, 0));
        array_add(*out, 0xFF, 0x2F, 0x00);
        length := out.count - start - 8;
        for 0..3 out[start + 4 + it] = cast,trunc(u8) (length >> (8 * (3 - it)));
    }
    return out, .{};
}

// Encodes a file and writes it to `path`. See [write_smf].
save_smf :: (smf: Smf, path: string, options := Smf_Write_Options.{}) -> Smf_Error {
    File :: #import "File";
    bytes, error := write_smf(smf, options);
    defer array_free(bytes);
    if error.kind != .NONE return error;
    if !File.write_entire_file(path, bytes.data, bytes.count) return .{ .FILE, 0, tprint("can't write %", path) };
    return .{};
}

// An event and the track it came from, as [merge_tracks] gives them.
Smf_Merged_Event :: struct {
    track: int;
    using event: Smf_Event;
}

// All tracks' events in one list in tick order; events at the same tick keep their track order. End of Track events
// are left out. Allocates the list; the events borrow from `smf` as before.
merge_tracks :: (smf: Smf) -> [..] Smf_Merged_Event {
    merged: [..] Smf_Merged_Event;
    total := 0;
    for smf.tracks total += it.events.count;
    array_reserve(*merged, total);
    for track, t: smf.tracks {
        order: [..] int;
        order.allocator = temp;
        array_resize(*order, track.events.count, false);
        for 0..order.count - 1 order[it] = it;
        stable_sort_by_tick(order, track.events);
        for order {
            e := track.events[it];
            if e.kind == .META && e.meta == .END_OF_TRACK continue;
            array_add(*merged, .{ track = t, event = e });
        }
    }
    // A stable bottom-up merge sort by tick, so equal ticks stay in track order.
    scratch: [..] Smf_Merged_Event;
    scratch.allocator = temp;
    array_resize(*scratch, merged.count, false);
    merge_sort_by_tick(merged, scratch);
    return merged;
}

// A tempo in force from `tick` on, and the time in seconds at which it starts.
Smf_Tempo_Change :: struct {
    tick: s64;
    microseconds_per_quarter: u32 = 500_000;
    seconds: float64;
}

// A tempo map: turns ticks into seconds and back for one file, following its tempo changes. For an SMPTE division,
// tempo doesn't matter and ticks are frames' subdivisions. Make one with [make_tempo_map]; [free_tempo_map] it.
Smf_Tempo_Map :: struct {
    division: Smf_Division;
    changes: [..] Smf_Tempo_Change; // in tick order; the first is at tick 0
}

// Builds the tempo map of a file. For formats 0 and 1, every track's tempo events are used (SMF puts them in the
// first track of format 1, but files from the wild don't always). For format 2, give the track whose map you want:
// each pattern has its own tempo. With no tempo event at tick 0, the tempo starts at 120 beats per minute, as SMF
// specifies. Allocates.
make_tempo_map :: (smf: Smf, track := -1) -> Smf_Tempo_Map {
    map: Smf_Tempo_Map;
    map.division = smf.division;
    array_add(*map.changes, .{});
    for events, t: smf.tracks {
        if track >= 0 && t != track continue;
        for events.events if it.kind == .META && it.meta == .TEMPO && it.tempo > 0 {
            array_add(*map.changes, .{ tick = max(it.tick, 0), microseconds_per_quarter = it.tempo });
        }
    }
    // Stable insertion sort by tick, then keep the last change at each tick.
    for i: 1..map.changes.count - 1 {
        j := i;
        while j > 1 && map.changes[j - 1].tick > map.changes[j].tick {
            map.changes[j], map.changes[j - 1] = map.changes[j - 1], map.changes[j];
            j -= 1;
        }
    }
    kept := 0;
    for map.changes {
        if kept > 0 && map.changes[kept - 1].tick == it.tick {
            map.changes[kept - 1] = it;
            continue;
        }
        map.changes[kept] = it;
        kept += 1;
    }
    map.changes.count = kept;
    for *map.changes {
        if it_index == 0 {
            it.seconds = 0;
            continue;
        }
        previous := map.changes[it_index - 1];
        it.seconds = previous.seconds + seconds_per_tick(map.division, previous.microseconds_per_quarter) * cast(float64) (it.tick - previous.tick);
    }
    return map;
}

// Releases a tempo map. Safe twice.
free_tempo_map :: (map: *Smf_Tempo_Map) {
    array_free(map.changes);
    map.* = .{};
}

// The time in seconds of a tick. A zero map counts 480 ticks per quarter note at 120 beats per minute.
ticks_to_seconds :: (map: Smf_Tempo_Map, tick: float64) -> float64 {
    change := Smf_Tempo_Change.{};
    for map.changes {
        if cast(float64) it.tick > tick break;
        change = it;
    }
    return change.seconds + seconds_per_tick(map.division, change.microseconds_per_quarter) * (tick - cast(float64) change.tick);
} @UseResult

// The tick, with its fraction, at a time in seconds: the inverse of [ticks_to_seconds].
seconds_to_ticks :: (map: Smf_Tempo_Map, seconds: float64) -> float64 {
    change := Smf_Tempo_Change.{};
    for map.changes {
        if it.seconds > seconds break;
        change = it;
    }
    return cast(float64) change.tick + (seconds - change.seconds) / seconds_per_tick(map.division, change.microseconds_per_quarter);
} @UseResult

// The tempo in force at a tick, in microseconds per quarter note.
tempo_at :: (map: Smf_Tempo_Map, tick: s64) -> u32 {
    tempo: u32 = 500_000;
    for map.changes {
        if it.tick > tick break;
        tempo = it.microseconds_per_quarter;
    }
    return tempo;
} @UseResult

// Seconds per tick for a division at a tempo. SMPTE division 29 is 30 drop-frame, which runs at 30000/1001 frames per
// second.
seconds_per_tick :: (division: Smf_Division, microseconds_per_quarter: u32) -> float64 {
    if is_smpte(division) {
        fps := cast(float64) division.frames_per_second;
        if division.frames_per_second == 29 fps = 30000.0 / 1001.0;
        return 1.0 / (fps * cast(float64) max(division.ticks_per_frame, 1));
    }
    tpq := ifx division.ticks_per_quarter then division.ticks_per_quarter else 480;
    return cast(float64) microseconds_per_quarter / 1_000_000.0 / cast(float64) tpq;
} @UseResult

#scope_file

chunk_is :: (b: [] u8, at: int, name: string) -> bool {
    if at + 4 > b.count return false;
    for 0..3 if b[at + it] != name[it] return false;
    return true;
}

read_u16_be :: (b: [] u8, at: int) -> u16 {
    return ((cast(u16) b[at]) << 8) | b[at + 1];
}

read_u32_be :: (b: [] u8, at: int) -> u32 {
    return ((cast(u32) b[at]) << 24) | ((cast(u32) b[at + 1]) << 16) | ((cast(u32) b[at + 2]) << 8) | b[at + 3];
}

append_bytes :: (out: *[..] u8, s: string) {
    for 0..s.count - 1 array_add(out, s[it]);
}

append_u16_be :: (out: *[..] u8, v: u16) {
    array_add(out, cast,trunc(u8) (v >> 8), cast,trunc(u8) v);
}

append_u32_be :: (out: *[..] u8, v: u32) {
    array_add(out, cast,trunc(u8) (v >> 24), cast,trunc(u8) (v >> 16), cast,trunc(u8) (v >> 8), cast,trunc(u8) v);
}

append_vlq :: (out: *[..] u8, v: u32) -> bool {
    bytes: [4] u8;
    count := vlq_encode(v, bytes);
    for 0..count - 1 array_add(out, bytes[it]);
    return count > 0;
}

read_track :: (track: *Smf_Track, b: [] u8, start: int, end: int, index: int) -> Smf_Error {
    pos := start;
    tick: s64 = 0;
    running: u8;
    body := array_view(b, 0, end);

    vlq :: () -> u32 #expand {
        value, count := vlq_decode(array_view(body, pos));
        if count <= 0 {
            return,invoker .{ ifx count == 0 then Smf_Error_Kind.TRUNCATED else .BAD_QUANTITY, pos, tprint("track % has a bad variable-length quantity", index) };
        }
        pos += count;
        return value;
    }
    payload :: (length: u32) -> [] u8 #expand {
        if pos + cast(int) length > end return,invoker .{ .TRUNCATED, pos, tprint("track % ends inside an event of % bytes", index, length) };
        result := array_view(body, pos, cast(int) length);
        pos += cast(int) length;
        return result;
    }

    while pos < end {
        delta := vlq();
        tick += delta;
        if pos >= end return .{ .TRUNCATED, pos, tprint("track % ends after a delta time", index) };
        e: Smf_Event;
        e.tick = tick;
        byte := body[pos];
        if byte == 0xFF {
            pos += 1;
            if pos >= end return .{ .TRUNCATED, pos, tprint("track % ends inside a meta event", index) };
            e.kind = .META;
            e.meta = cast(Smf_Meta) body[pos];
            pos += 1;
            length := vlq();
            e.data = payload(length);
            fill_typed_meta(*e);
            array_add(*track.events, e);
            if e.meta == .END_OF_TRACK break;
        } else if byte == 0xF0 || byte == 0xF7 {
            pos += 1;
            length := vlq();
            e.data = payload(length);
            if byte == 0xF0 {
                e.kind = .SYSEX;
                sysex := e.data;
                if sysex.count && sysex[sysex.count - 1] == 0xF7 sysex.count -= 1;
                e.message = midi_sysex(sysex);
            } else {
                e.kind = .SYSEX_ESCAPE;
            }
            array_add(*track.events, e);
        } else {
            if byte & 0x80 {
                if byte >= 0xF0 return .{ .BAD_EVENT, pos, tprint("track % has status byte % in it, which SMF doesn't allow", index, formatInt(byte, base = 16)) };
                running = byte;
                pos += 1;
            } else if !running {
                return .{ .BAD_EVENT, pos, tprint("track % has a data byte with no status before it", index) };
            }
            count := data_byte_count(running);
            if pos + count > end return .{ .TRUNCATED, pos, tprint("track % ends inside a MIDI message", index) };
            d1 := body[pos];
            d2: u8 = ifx count == 2 then body[pos + 1] else 0;
            pos += count;
            e.kind = .MIDI;
            e.message, _ = midi_message_from_bytes(running, d1, d2);
            array_add(*track.events, e);
        }
    }
    return .{};
}

fill_typed_meta :: (e: *Smf_Event) {
    d := e.data;
    if e.meta == {
        case .TEMPO;
            if d.count >= 3 e.tempo = ((cast(u32) d[0]) << 16) | ((cast(u32) d[1]) << 8) | d[2];
        case .TIME_SIGNATURE;
            if d.count >= 4 e.time_signature = .{ d[0], d[1], d[2], d[3] };
        case .KEY_SIGNATURE;
            if d.count >= 2 e.key_signature = .{ cast,no_check(s8) d[0], d[1] != 0 };
        case .SMPTE_OFFSET;
            if d.count >= 5 e.smpte_offset = .{ d[0], d[1], d[2], d[3], d[4] };
        case .SEQUENCE_NUMBER;
            if d.count >= 2 e.number = ((cast(u16) d[0]) << 8) | d[1];
        case .CHANNEL_PREFIX; #through;
        case .PORT;
            if d.count >= 1 e.number = d[0];
    }
}

// The payload of a typed meta event, or -1 when the event's `data` should be written instead.
typed_meta_payload :: (e: *Smf_Event, out: [] u8) -> int {
    if e.meta == {
        case .TEMPO;
            out[0] = cast,trunc(u8) (e.tempo >> 16);
            out[1] = cast,trunc(u8) (e.tempo >> 8);
            out[2] = cast,trunc(u8) e.tempo;
            return 3;
        case .TIME_SIGNATURE;
            ts := e.time_signature;
            out[0] = ts.numerator;
            out[1] = ts.denominator_power;
            out[2] = ts.clocks_per_click;
            out[3] = ts.thirty_seconds_per_quarter;
            return 4;
        case .KEY_SIGNATURE;
            out[0] = cast,no_check(u8) e.key_signature.sharps;
            out[1] = cast(u8) e.key_signature.minor;
            return 2;
        case .SMPTE_OFFSET;
            s := e.smpte_offset;
            out[0] = s.hours;
            out[1] = s.minutes;
            out[2] = s.seconds;
            out[3] = s.frames;
            out[4] = s.fractional_frames;
            return 5;
        case .SEQUENCE_NUMBER;
            out[0] = cast,trunc(u8) (e.number >> 8);
            out[1] = cast,trunc(u8) e.number;
            return 2;
        case .CHANNEL_PREFIX; #through;
        case .PORT;
            out[0] = cast,trunc(u8) e.number;
            return 1;
        case .END_OF_TRACK;
            return 0;
    }
    return -1;
}

// Sorts indices into `events` by tick, keeping equal ticks in index order: insertion sort, which is linear on the
// already-sorted tracks that are the usual case.
stable_sort_by_tick :: (order: [] int, events: [] Smf_Event) {
    for i: 1..order.count - 1 {
        value := order[i];
        tick := events[value].tick;
        j := i;
        while j > 0 && events[order[j - 1]].tick > tick {
            order[j] = order[j - 1];
            j -= 1;
        }
        order[j] = value;
    }
}

merge_sort_by_tick :: (items: [] Smf_Merged_Event, scratch: [] Smf_Merged_Event) {
    width := 1;
    from := items;
    to := scratch;
    while width < items.count {
        i := 0;
        while i < items.count {
            middle := min(i + width, items.count);
            end := min(i + 2 * width, items.count);
            a := i;
            b := middle;
            k := i;
            while k < end {
                if a < middle && (b >= end || from[a].tick <= from[b].tick) {
                    to[k] = from[a];
                    a += 1;
                } else {
                    to[k] = from[b];
                    b += 1;
                }
                k += 1;
            }
            i += 2 * width;
        }
        from, to = to, from;
        width *= 2;
    }
    if from.data != items.data for 0..items.count - 1 items[it] = from[it];
}
