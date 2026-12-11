// Universal MIDI Packets: 32-, 64- and 128-bit packets; MIDI 1.0 channel voice and system messages in UMP; MIDI 2.0
// channel voice messages with 16-bit velocity, 32-bit controllers and per-note controllers; and 7-bit SysEx split
// into packets and put back together.
//
// Follows the UMP Format and MIDI 2.0 Protocol specification, M2-104-UM v1.1.1 (2023-07-19): the Message Type table
// (section 2.1.4, Table 4), the message formats (Appendix F, Tables 26 to 31), the Note On/Off attribute types (Table
// 8), the registered per-note controllers (Appendix A, Table 22) and the SysEx examples (Appendix E). Nothing here
// allocates.

// The Message Type in the top four bits of every packet, which fixes its size. Reserved types have sizes too, so
// packets of a type this library doesn't know can still be skipped.
Ump_Type :: enum u8 {
    UTILITY :: 0x0; // 32 bits: NOOP, jitter-reduction clock and timestamps, delta clockstamps
    SYSTEM :: 0x1; // 32 bits: system common and real time, except SysEx
    MIDI1_CHANNEL_VOICE :: 0x2; // 32 bits
    DATA_64 :: 0x3; // 64 bits: 7-bit SysEx
    MIDI2_CHANNEL_VOICE :: 0x4; // 64 bits
    DATA_128 :: 0x5; // 128 bits: 8-bit SysEx and Mixed Data Sets
    RESERVED_6 :: 0x6;
    RESERVED_7 :: 0x7;
    RESERVED_8 :: 0x8;
    RESERVED_9 :: 0x9;
    RESERVED_A :: 0xA;
    RESERVED_B :: 0xB;
    RESERVED_C :: 0xC;
    FLEX_DATA :: 0xD; // 128 bits
    RESERVED_E :: 0xE;
    STREAM :: 0xF; // 128 bits: UMP stream messages
}

// One Universal MIDI Packet: one to four 32-bit words, of which [word_count] are used.
Ump :: struct {
    words: [4] u32;
}

// The Message Type of a packet whose first word is `first_word`.
ump_type :: (first_word: u32) -> Ump_Type {
    return cast(Ump_Type) (first_word >> 28);
} @UseResult

// The Message Type of a packet.
ump_type :: (u: Ump) -> Ump_Type {
    return ump_type(u.words[0]);
} @UseResult

// How many 32-bit words a packet starting with `first_word` has: 1, 2, 3 or 4.
ump_word_count :: (first_word: u32) -> int {
    SIZES :: int.[1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4];
    return SIZES[first_word >> 28];
} @UseResult

// How many 32-bit words a packet has.
word_count :: (u: Ump) -> int {
    return ump_word_count(u.words[0]);
} @UseResult

// The group a packet is on, 0 to 15. Utility and stream packets have none and give 0.
ump_group :: (u: Ump) -> u8 {
    t := ump_type(u);
    if t == .UTILITY || t == .STREAM return 0;
    return cast(u8) ((u.words[0] >> 24) & 0xF);
} @UseResult

// The words of a packet that are used.
ump_words :: (u: *Ump) -> [] u32 {
    return .{ word_count(u.*), u.words.data };
}

// Iterates over the whole packets in a run of words, for `for packet: ump_packets(words)`. A packet cut off at the
// end is left out; `it_index` counts packets. Needs a plain import of this module, or `using`.
ump_packets :: (words: [] u32) -> Ump_Words {
    return .{ words };
}

// What [ump_packets] returns; use it with `for`.
Ump_Words :: struct {
    words: [] u32;
}

for_expansion :: (w: Ump_Words, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "ump_packets: goes forward, by value";
    it_index := -1;
    it: Ump;
    position := 0;
    while position < w.words.count {
        count := ump_word_count(w.words[position]);
        if position + count > w.words.count break;
        it = .{};
        for k: 0..count - 1 it.words[k] = w.words[position + k];
        position += count;
        it_index += 1;
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// Puts a MIDI 1.0 message into a packet: channel messages as MIDI 1.0 Channel Voice (type 2), system common and
// real-time messages as System (type 1). Returns false for SysEx, which needs [sysex7_to_umps], and for NONE.
to_ump :: (m: Midi_Message, group := 0) -> Ump, bool {
    u: Ump;
    bytes, count := encode(m);
    if count == 0 return u, false;
    type: u32 = cast(u32) (ifx is_channel_message(m) then 0x2 else 0x1);
    word := (type << 28) | ((cast(u32) group & 0xF) << 24) | ((cast(u32) bytes[0]) << 16);
    if count > 1 word |= (cast(u32) bytes[1]) << 8;
    if count > 2 word |= bytes[2];
    u.words[0] = word;
    return u, true;
}

// Takes a MIDI 1.0 message out of a type 1 or type 2 packet, with its group. Returns false for other packets and
// for status bytes those types don't define.
ump_to_midi1 :: (u: Ump) -> Midi_Message, group: u8, ok: bool {
    t := ump_type(u);
    m: Midi_Message;
    if t != .SYSTEM && t != .MIDI1_CHANNEL_VOICE return m, 0, false;
    w := u.words[0];
    status := cast,trunc(u8) (w >> 16);
    if (t == .MIDI1_CHANNEL_VOICE) != (status >= 0x80 && status < 0xF0) return m, 0, false;
    ok: bool;
    m, ok = midi_message_from_bytes(status, cast,trunc(u8) (w >> 8), cast,trunc(u8) w);
    return m, ump_group(u), ok;
}

// MIDI 2.0 channel voice messages, by their status nibble.
Midi2_Kind :: enum u8 {
    REGISTERED_PER_NOTE_CONTROLLER :: 0x0;
    ASSIGNABLE_PER_NOTE_CONTROLLER :: 0x1;
    REGISTERED_CONTROLLER :: 0x2; // RPN
    ASSIGNABLE_CONTROLLER :: 0x3; // NRPN
    RELATIVE_REGISTERED_CONTROLLER :: 0x4;
    RELATIVE_ASSIGNABLE_CONTROLLER :: 0x5;
    PER_NOTE_PITCH_BEND :: 0x6;
    NOTE_OFF :: 0x8;
    NOTE_ON :: 0x9;
    POLY_PRESSURE :: 0xA;
    CONTROL_CHANGE :: 0xB;
    PROGRAM_CHANGE :: 0xC;
    CHANNEL_PRESSURE :: 0xD;
    PITCH_BEND :: 0xE;
    PER_NOTE_MANAGEMENT :: 0xF;
}

// What a MIDI 2.0 Note On or Note Off's attribute holds (M2-104-UM, Table 8).
Midi2_Attribute :: enum u8 {
    NONE :: 0x00;
    MANUFACTURER :: 0x01;
    PROFILE :: 0x02;
    PITCH_7_9 :: 0x03; // the note's pitch in semitones, 7 integer and 9 fraction bits: see [pitch_7_9]
}

// Registered per-note controllers with a definition (M2-104-UM, Appendix A).
Midi2_Per_Note_Controller :: enum u8 {
    MODULATION :: 1;
    BREATH :: 2;
    PITCH_7_25 :: 3; // the note's pitch in semitones, 7 integer and 25 fraction bits: see [pitch_7_25]
    VOLUME :: 7;
    BALANCE :: 8;
    PAN :: 10;
    EXPRESSION :: 11;
    SOUND_1 :: 70; // sound variation
    SOUND_2 :: 71; // timbre / harmonic intensity
    SOUND_3 :: 72; // release time
    SOUND_4 :: 73; // attack time
    SOUND_5 :: 74; // brightness
    SOUND_6 :: 75; // decay time
    SOUND_7 :: 76; // vibrato rate
    SOUND_8 :: 77; // vibrato depth
    SOUND_9 :: 78; // vibrato delay
    SOUND_10 :: 79;
    EFFECTS_1 :: 91; // reverb send
    EFFECTS_2 :: 92;
    EFFECTS_3 :: 93; // chorus send
    EFFECTS_4 :: 94;
    EFFECTS_5 :: 95;
}

// One MIDI 2.0 channel voice message. Which fields mean something depends on `kind`; the others are zero.
Midi2_Message :: struct {
    kind: Midi2_Kind;
    group: u8; // 0 to 15
    channel: u8; // 0 to 15
    key: u8; // notes, POLY_PRESSURE and the per-note kinds: 0 to 127
    velocity: u16; // NOTE_ON, NOTE_OFF: 0 to 65535; unlike MIDI 1.0, 0 doesn't end the note
    attribute_type: Midi2_Attribute; // NOTE_ON, NOTE_OFF
    attribute: u16; // NOTE_ON, NOTE_OFF
    controller: u8; // CONTROL_CHANGE: 0 to 127; the per-note controller kinds: 0 to 255
    bank: u8; // the controller kinds (RPN, NRPN and relative): 0 to 127
    index: u8; // the controller kinds: 0 to 127
    value: u32; // POLY_PRESSURE, CONTROL_CHANGE, the controllers, CHANNEL_PRESSURE; the pitch bends,
    // where 0x80000000 is the centre; the relative kinds as two's complement (see [relative_value])
    program: u8; // PROGRAM_CHANGE
    bank_valid: bool; // PROGRAM_CHANGE: select bank_msb and bank_lsb first
    bank_msb: u8; // PROGRAM_CHANGE
    bank_lsb: u8; // PROGRAM_CHANGE
    detach: bool; // PER_NOTE_MANAGEMENT: detach per-note controllers from notes already playing
    reset: bool; // PER_NOTE_MANAGEMENT: reset per-note controllers to their defaults
}

// The signed value of a RELATIVE_REGISTERED_CONTROLLER or RELATIVE_ASSIGNABLE_CONTROLLER.
relative_value :: (m: Midi2_Message) -> s32 {
    return cast,no_check(s32) m.value;
} @UseResult

// The centre of a MIDI 2.0 pitch bend or per-note pitch bend.
MIDI2_BEND_CENTER :: 0x8000_0000;

// Makes a MIDI 2.0 Note On. Velocity is 0 to 65535.
midi2_note_on :: (group: int, channel: int, key: int, velocity: int, attribute_type := Midi2_Attribute.NONE, attribute := 0) -> Midi2_Message {
    return .{ kind = .NOTE_ON, group = cast(u8) (group & 0xF), channel = cast(u8) (channel & 0xF), key = cast(u8) (key & 0x7F),
             velocity = cast(u16) clamp(velocity, 0, 0xFFFF), attribute_type = attribute_type, attribute = cast,trunc(u16) attribute };
}

// Makes a MIDI 2.0 Note Off.
midi2_note_off :: (group: int, channel: int, key: int, velocity := 0, attribute_type := Midi2_Attribute.NONE, attribute := 0) -> Midi2_Message {
    m := midi2_note_on(group, channel, key, velocity, attribute_type, attribute);
    m.kind = .NOTE_OFF;
    return m;
}

// Makes a message with a key and a 32-bit value: POLY_PRESSURE or PER_NOTE_PITCH_BEND.
midi2_per_note :: (kind: Midi2_Kind, group: int, channel: int, key: int, value: u32) -> Midi2_Message {
    assert(kind == .POLY_PRESSURE || kind == .PER_NOTE_PITCH_BEND, "midi2_per_note: % isn't POLY_PRESSURE or PER_NOTE_PITCH_BEND", kind);
    return .{ kind = kind, group = cast(u8) (group & 0xF), channel = cast(u8) (channel & 0xF), key = cast(u8) (key & 0x7F), value = value };
}

// Makes a registered (or, with `assignable`, an assignable) per-note controller message.
midi2_per_note_controller :: (group: int, channel: int, key: int, controller: int, value: u32, assignable := false) -> Midi2_Message {
    kind := ifx assignable then Midi2_Kind.ASSIGNABLE_PER_NOTE_CONTROLLER else .REGISTERED_PER_NOTE_CONTROLLER;
    return .{ kind = kind, group = cast(u8) (group & 0xF), channel = cast(u8) (channel & 0xF), key = cast(u8) (key & 0x7F),
             controller = cast,trunc(u8) controller, value = value };
}

// Makes a Per-Note Management message.
midi2_per_note_management :: (group: int, channel: int, key: int, detach: bool, reset: bool) -> Midi2_Message {
    return .{ kind = .PER_NOTE_MANAGEMENT, group = cast(u8) (group & 0xF), channel = cast(u8) (channel & 0xF), key = cast(u8) (key & 0x7F),
             detach = detach, reset = reset };
}

// Makes a MIDI 2.0 Control Change with a 32-bit value.
midi2_control_change :: (group: int, channel: int, controller: int, value: u32) -> Midi2_Message {
    return .{ kind = .CONTROL_CHANGE, group = cast(u8) (group & 0xF), channel = cast(u8) (channel & 0xF), controller = cast(u8) (controller & 0x7F), value = value };
}

// Makes a registered (RPN) or assignable (NRPN) controller message, absolute or relative.
midi2_controller :: (kind: Midi2_Kind, group: int, channel: int, bank: int, index: int, value: u32) -> Midi2_Message {
    assert(kind >= .REGISTERED_CONTROLLER && kind <= .RELATIVE_ASSIGNABLE_CONTROLLER, "midi2_controller: % isn't a registered or assignable controller kind", kind);
    return .{ kind = kind, group = cast(u8) (group & 0xF), channel = cast(u8) (channel & 0xF), bank = cast(u8) (bank & 0x7F), index = cast(u8) (index & 0x7F), value = value };
}

// Makes a MIDI 2.0 Program Change. A bank from 0 to 16383 (MSB times 128 plus LSB) is selected first; -1 selects none.
midi2_program_change :: (group: int, channel: int, program: int, bank := -1) -> Midi2_Message {
    m := Midi2_Message.{ kind = .PROGRAM_CHANGE, group = cast(u8) (group & 0xF), channel = cast(u8) (channel & 0xF), program = cast(u8) (program & 0x7F) };
    if bank >= 0 {
        m.bank_valid = true;
        m.bank_msb = cast(u8) ((bank >> 7) & 0x7F);
        m.bank_lsb = cast(u8) (bank & 0x7F);
    }
    return m;
}

// Makes a MIDI 2.0 Channel Pressure.
midi2_channel_pressure :: (group: int, channel: int, value: u32) -> Midi2_Message {
    return .{ kind = .CHANNEL_PRESSURE, group = cast(u8) (group & 0xF), channel = cast(u8) (channel & 0xF), value = value };
}

// Makes a MIDI 2.0 Pitch Bend: 0x80000000 is the centre.
midi2_pitch_bend :: (group: int, channel: int, value: u32) -> Midi2_Message {
    return .{ kind = .PITCH_BEND, group = cast(u8) (group & 0xF), channel = cast(u8) (channel & 0xF), value = value };
}

// Puts a MIDI 2.0 channel voice message into a 64-bit packet (type 4). Reserved fields are written as zero.
to_ump :: (m: Midi2_Message) -> Ump {
    u: Ump;
    w0 := (cast(u32) 0x4 << 28) | ((cast(u32) m.group & 0xF) << 24) | ((cast(u32) m.kind & 0xF) << 20) | ((cast(u32) m.channel & 0xF) << 16);
    w1: u32;
    if m.kind == {
        case .NOTE_OFF; #through;
        case .NOTE_ON;
            w0 |= ((cast(u32) m.key & 0x7F) << 8) | cast(u32) m.attribute_type;
            w1 = ((cast(u32) m.velocity) << 16) | m.attribute;
        case .POLY_PRESSURE; #through;
        case .PER_NOTE_PITCH_BEND;
            w0 |= (cast(u32) m.key & 0x7F) << 8;
            w1 = m.value;
        case .REGISTERED_PER_NOTE_CONTROLLER; #through;
        case .ASSIGNABLE_PER_NOTE_CONTROLLER;
            w0 |= ((cast(u32) m.key & 0x7F) << 8) | m.controller;
            w1 = m.value;
        case .PER_NOTE_MANAGEMENT;
            w0 |= ((cast(u32) m.key & 0x7F) << 8) | cast(u32) (ifx m.detach then 2 else 0) | cast(u32) (ifx m.reset then 1 else 0);
        case .CONTROL_CHANGE;
            w0 |= (cast(u32) m.controller & 0x7F) << 8;
            w1 = m.value;
        case .REGISTERED_CONTROLLER; #through;
        case .ASSIGNABLE_CONTROLLER; #through;
        case .RELATIVE_REGISTERED_CONTROLLER; #through;
        case .RELATIVE_ASSIGNABLE_CONTROLLER;
            w0 |= ((cast(u32) m.bank & 0x7F) << 8) | (cast(u32) m.index & 0x7F);
            w1 = m.value;
        case .PROGRAM_CHANGE;
            w0 |= cast(u32) (ifx m.bank_valid then 1 else 0);
            w1 = ((cast(u32) m.program & 0x7F) << 24);
            if m.bank_valid w1 |= ((cast(u32) m.bank_msb & 0x7F) << 8) | (cast(u32) m.bank_lsb & 0x7F);
        case .CHANNEL_PRESSURE; #through;
        case .PITCH_BEND;
            w1 = m.value;
    }
    u.words[0] = w0;
    u.words[1] = w1;
    return u;
}

// Takes a MIDI 2.0 channel voice message out of a type 4 packet. Returns false for other packets and for the
// reserved status nibble 0x7.
ump_to_midi2 :: (u: Ump) -> Midi2_Message, bool {
    m: Midi2_Message;
    if ump_type(u) != .MIDI2_CHANNEL_VOICE return m, false;
    w0 := u.words[0];
    w1 := u.words[1];
    nibble := (w0 >> 20) & 0xF;
    if nibble == 0x7 return m, false;
    m.kind = cast(Midi2_Kind) nibble;
    m.group = cast,trunc(u8) ((w0 >> 24) & 0xF);
    m.channel = cast,trunc(u8) ((w0 >> 16) & 0xF);
    b3 := cast,trunc(u8) ((w0 >> 8) & 0x7F);
    b4 := cast,trunc(u8) w0;
    if m.kind == {
        case .NOTE_OFF; #through;
        case .NOTE_ON;
            m.key = b3;
            m.attribute_type = cast(Midi2_Attribute) b4;
            m.velocity = cast,trunc(u16) (w1 >> 16);
            m.attribute = cast,trunc(u16) w1;
        case .POLY_PRESSURE; #through;
        case .PER_NOTE_PITCH_BEND;
            m.key = b3;
            m.value = w1;
        case .REGISTERED_PER_NOTE_CONTROLLER; #through;
        case .ASSIGNABLE_PER_NOTE_CONTROLLER;
            m.key = b3;
            m.controller = b4;
            m.value = w1;
        case .PER_NOTE_MANAGEMENT;
            m.key = b3;
            m.detach = (b4 & 2) != 0;
            m.reset = (b4 & 1) != 0;
        case .CONTROL_CHANGE;
            m.controller = b3;
            m.value = w1;
        case .REGISTERED_CONTROLLER; #through;
        case .ASSIGNABLE_CONTROLLER; #through;
        case .RELATIVE_REGISTERED_CONTROLLER; #through;
        case .RELATIVE_ASSIGNABLE_CONTROLLER;
            m.bank = b3;
            m.index = b4 & 0x7F;
            m.value = w1;
        case .PROGRAM_CHANGE;
            m.bank_valid = (b4 & 1) != 0;
            m.program = cast,trunc(u8) ((w1 >> 24) & 0x7F);
            if m.bank_valid {
                m.bank_msb = cast,trunc(u8) ((w1 >> 8) & 0x7F);
                m.bank_lsb = cast,trunc(u8) (w1 & 0x7F);
            }
        case .CHANNEL_PRESSURE; #through;
        case .PITCH_BEND;
            m.value = w1;
    }
    return m, true;
}

// A pitch as a Pitch 7.9 attribute (M2-104-UM 7.4.15.3): a note number with a fraction, so 60.5 is a quarter tone
// above middle C. Clamped to 0 to 127.998.
pitch_7_9 :: (note: float64) -> u16 {
    return cast(u16) clamp(cast(int) (note * 512.0 + 0.5), 0, 0xFFFF);
} @UseResult

// The note number, with its fraction, of a Pitch 7.9 attribute.
pitch_7_9_to_note :: (value: u16) -> float64 {
    return cast(float64) value / 512.0;
} @UseResult

// A pitch as the value of registered per-note controller 3, Pitch 7.25: a note number with a fraction.
pitch_7_25 :: (note: float64) -> u32 {
    return cast(u32) clamp(cast(s64) (note * 33554432.0 + 0.5), 0, 0xFFFF_FFFF);
} @UseResult

// The note number, with its fraction, of a Pitch 7.25 value.
pitch_7_25_to_note :: (value: u32) -> float64 {
    return cast(float64) value / 33554432.0;
} @UseResult

// Splits a 7-bit SysEx (the bytes between F0 and F7) into type 3 packets: Complete, or Start, Continue... and End,
// with six bytes each. Writes them to `out` and returns how many, or 0 if `out` is too short. An empty SysEx is one
// Complete packet. Bytes are masked to 7 bits.
sysex7_to_umps :: (data: [] u8, out: [] Ump, group := 0) -> int {
    count := max((data.count + 5) / 6, 1);
    if out.count < count return 0;
    for p: 0..count - 1 {
        start := p * 6;
        n := min(data.count - start, 6);
        status: u32 = 0; // complete
        if count > 1 {
            if p == 0 status = 1;
            else if p == count - 1 status = 3;
            else status = 2;
        }
        bytes: [8] u8;
        bytes[0] = cast(u8) ((0x3 << 4) | (group & 0xF));
        bytes[1] = cast(u8) ((status << 4) | cast(u32) n);
        for 0..n - 1 bytes[2 + it] = data[start + it] & 0x7F;
        u: Ump;
        for w: 0..1 {
            for b: 0..3 u.words[w] |= (cast(u32) bytes[w * 4 + b]) << (24 - 8 * b);
        }
        out[p] = u;
    }
    return count;
}

// Puts 7-bit SysEx packets back together into a buffer the caller gives it. The zero value with a buffer is ready.
Sysex7_Assembler :: struct {
    buffer: [] u8;
    count: int;
    overflowed: bool; // the message being assembled lost bytes because `buffer` was full
    started: bool;
}

// Adds a packet. When it ends a SysEx, returns true with the data, which borrows the buffer until the next call. A
// Start while one is in progress begins again; a Continue or End with no Start is ignored. Other packet types are
// ignored and return false.
add :: (a: *Sysex7_Assembler, u: Ump) -> complete: bool, data: [] u8 {
    if ump_type(u) != .DATA_64 return false, .[];
    status := (u.words[0] >> 20) & 0xF;
    n := min(cast(int) ((u.words[0] >> 16) & 0xF), 6);
    if status == 0 || status == 1 {
        a.count = 0;
        a.overflowed = false;
        a.started = true;
    } else if !a.started || status > 3 {
        return false, .[];
    }
    for i: 0..n - 1 {
        word := u.words[(i + 2) / 4];
        byte := cast,trunc(u8) (word >> (24 - 8 * ((i + 2) % 4)));
        if a.count < a.buffer.count {
            a.buffer[a.count] = byte;
            a.count += 1;
        } else a.overflowed = true;
    }
    if status == 0 || status == 3 {
        a.started = false;
        return true, array_view(a.buffer, 0, a.count);
    }
    return false, .[];
}
