// The Jai helpers that stand in for the headers' static inline C: sequences, features, MIDI.
#import "Basic";
#import "Extensions/Testing";
#import "lv2";

// A sequence of two events written by the helpers, against bytes laid out by hand from the atom specification
// (lv2plug.in/ns/ext/atom: an Atom is size then type, u32 each; a Sequence's body is unit and pad; an Event is an int64
// frame time then an Atom, its body padded to 8 bytes).
sequence_bytes_are_the_specifications :: (t: *Test) {
    buffer: [80] u8 #align 8;
    for * buffer it.* = 0xAA;   // so unwritten padding would show
    w := begin_sequence(buffer.data, buffer.count, unit = 5);
    set_sequence_type(*w, 9);
    expect(append_event(*w, 7, 42, u8.[0x90, 60, 100]));
    expect(append_event(*w, 300, 42, u8.[0x80, 60, 0, 0, 0, 0, 0, 0, 1]));
    want := u8.[
        // the sequence atom: size 8 (body) + 16 + 8 (event 1) + 16 + 16 (event 2) = 64, type 9; unit 5, pad 0
        64, 0, 0, 0,   9, 0, 0, 0,   5, 0, 0, 0,   0, 0, 0, 0,
        // event at frame 7: atom size 3, type 42, three bytes and five of padding
        7, 0, 0, 0, 0, 0, 0, 0,   3, 0, 0, 0,   42, 0, 0, 0,   0x90, 60, 100, 0, 0, 0, 0, 0,
        // event at frame 300 (0x12C): size 9, padded to 16
        0x2C, 1, 0, 0, 0, 0, 0, 0,   9, 0, 0, 0,   42, 0, 0, 0,   0x80, 60, 0, 0, 0, 0, 0, 0,   1, 0, 0, 0, 0, 0, 0, 0,
    ];
    for want expect_equal(buffer[it_index], it, tprint("byte %", it_index));
    // Nothing past the sequence was touched.
    for want.count..buffer.count - 1 expect_equal(buffer[it], 0xAA);
} @test

sequence_reads_back_in_order :: (t: *Test) {
    buffer: [136] u8 #align 8;   // 8 + 8 + 5 * 24: exactly five
    w := begin_sequence(buffer.data, buffer.count, 0);
    for 0..4 expect(append_event(*w, it * 10, cast(u32) (100 + it), u8.[cast(u8) it, 1, 2]));
    seen := 0;
    for event: sequence_events(w.sequence) {
        expect_equal(it_index, seen);
        expect_equal(event.time.frames, seen * 10);
        expect_equal(event.body.type, cast(u32) (100 + seen));
        expect_equal(event.body.size, 3);
        expect_equal(atom_body(*event.body)[0], cast(u8) seen);
        seen += 1;
    }
    expect_equal(seen, 5);
} @test

full_sequence_refuses_more :: (t: *Test) {
    // 8 header + 8 body + one 3-byte event (24 padded) = 40: room for exactly one.
    buffer: [40] u8 #align 8;
    w := begin_sequence(buffer.data, buffer.count, 0);
    expect(append_event(*w, 0, 1, u8.[1, 2, 3]));
    size := w.sequence.atom.size;
    expect(!append_event(*w, 1, 1, u8.[1]));
    expect_equal(w.sequence.atom.size, size);
    // Too small for a sequence at all, or no buffer: nothing to write to.
    small := begin_sequence(buffer.data, 8, 0);
    expect(!append_event(*small, 0, 1, u8.[1]));
    none := begin_sequence(null, 64, 0);
    expect(!append_event(*none, 0, 1, u8.[1]));
} @test

walk_stops_at_an_event_too_long :: (t: *Test) {
    buffer: [64] u8 #align 8;
    w := begin_sequence(buffer.data, buffer.count, 0);
    expect(append_event(*w, 0, 1, u8.[1, 2, 3]));
    expect(append_event(*w, 1, 1, u8.[4, 5, 6]));
    // The second event claims 200 bytes, more than the sequence holds: the walk gives only the first.
    second := cast(*Lv2.Atom_Event) (buffer.data + 16 + 24);
    second.body.size = 200;
    count := 0;
    for sequence_events(w.sequence) count += 1;
    expect_equal(count, 1);
    // A null sequence has no events.
    for sequence_events(null) count += 1;
    expect_equal(count, 1);
} @test

features_are_found_by_uri :: (t: *Test) {
    map_data: u32 = 7;
    a := Lv2.Feature.{URI = Lv2.URID__map.data, data = *map_data};
    b := Lv2.Feature.{URI = Lv2.CORE__isLive.data, data = null};
    list := (*Lv2.Feature).[*a, *b, null];
    data, found := find_feature(list.data, Lv2.URID__map);
    expect(found && data == *map_data);
    data, found = find_feature(list.data, Lv2.CORE__isLive);
    expect(found && data == null);
    data, found = find_feature(list.data, Lv2.OPTIONS__options);
    expect(!found);
    data, found = find_feature(null, Lv2.URID__map);
    expect(!found);
} @test

midi_types_are_the_status :: (t: *Test) {
    expect_equal(midi_message_type(0x93), Lv2.Midi_Message_Type.NOTE_ON);
    expect_equal(midi_message_type(0x80), Lv2.Midi_Message_Type.NOTE_OFF);
    expect_equal(midi_message_type(0xE5), Lv2.Midi_Message_Type.BENDER);
    expect_equal(midi_message_type(0xF8), Lv2.Midi_Message_Type.CLOCK);
    expect_equal(midi_message_type(0x40), Lv2.Midi_Message_Type.INVALID);
    expect_equal(midi_message_type(0xF5), Lv2.Midi_Message_Type.INVALID);
    // Every system status, from upstream's lv2/midi/midi.h: lv2_midi_is_system_message rejects 0xF4, 0xF5, 0xF7 (End
    // of Exclusive, which isn't a message of its own), 0xF9 and 0xFD, and lv2_midi_message_type gives the rest as the
    // byte, as MIDI 1.0 names them.
    SYSTEM :: struct { status: u8; type: Lv2.Midi_Message_Type; }
    for SYSTEM.[
        .{ 0xF0, .SYSTEM_EXCLUSIVE }, .{ 0xF1, .MTC_QUARTER }, .{ 0xF2, .SONG_POS }, .{ 0xF3, .SONG_SELECT },
        .{ 0xF4, .INVALID }, .{ 0xF5, .INVALID }, .{ 0xF6, .TUNE_REQUEST }, .{ 0xF7, .INVALID },
        .{ 0xF8, .CLOCK }, .{ 0xF9, .INVALID }, .{ 0xFA, .START }, .{ 0xFB, .CONTINUE },
        .{ 0xFC, .STOP }, .{ 0xFD, .INVALID }, .{ 0xFE, .ACTIVE_SENSE }, .{ 0xFF, .RESET },
    ] expect_equal(midi_message_type(it.status), it.type, tprint("status 0x%", formatInt(it.status, base = 16)));
    // The edges of the channel messages: the last data byte, the first and last voice statuses.
    expect_equal(midi_message_type(0x7F), Lv2.Midi_Message_Type.INVALID);
    expect_equal(midi_message_type(0x8F), Lv2.Midi_Message_Type.NOTE_OFF);
    expect_equal(midi_message_type(0xEF), Lv2.Midi_Message_Type.BENDER);
    expect_equal(atom_pad_size(0), 0);
    expect_equal(atom_pad_size(3), 8);
    expect_equal(atom_pad_size(8), 8);
    expect_equal(atom_pad_size(9), 16);
} @test
