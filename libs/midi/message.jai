// MIDI 1.0 messages: typed values, a streaming parser with running status and SysEx, and an encoder.
//
// Status bytes and data layouts follow the Complete MIDI 1.0 Detailed Specification, as tabulated again in the UMP
// specification (M2-104-UM v1.1.1, Appendix F, Tables 27 and 28). Nothing here allocates.

// What a [Midi_Message] is. Channel mode messages, which are Control Changes 120 to 127, get kinds of their own.
Midi_Kind :: enum u8 {
    NONE;

    // Channel voice
    NOTE_OFF;
    NOTE_ON; // velocity 0 means Note Off by convention; see [is_note_off]
    POLY_PRESSURE;
    CONTROL_CHANGE;
    PROGRAM_CHANGE;
    CHANNEL_PRESSURE;
    PITCH_BEND;

    // Channel mode: Control Change 120 to 127. `controller` and `value` hold the raw numbers.
    ALL_SOUND_OFF;
    RESET_ALL_CONTROLLERS;
    LOCAL_CONTROL; // value 0 off, 127 on
    ALL_NOTES_OFF;
    OMNI_OFF;
    OMNI_ON;
    MONO_ON; // value: how many channels, 0 for as many as there are voices
    POLY_ON;

    // System common
    SYSEX;
    MTC_QUARTER_FRAME; // value: 0nnndddd, the piece number and its four bits
    SONG_POSITION; // song_position: in MIDI beats (sixteenth notes)
    SONG_SELECT; // value: the song
    TUNE_REQUEST;

    // System real time
    CLOCK;
    START;
    CONTINUE;
    STOP;
    ACTIVE_SENSING;
    RESET;
}

// Control Change numbers with names in the MIDI 1.0 specification. Any number from 0 to 127 is a valid value: write
// `cast(Midi_Controller) 20` for one without a name.
Midi_Controller :: enum u8 {
    BANK_SELECT :: 0;
    MODULATION :: 1;
    BREATH :: 2;
    FOOT :: 4;
    PORTAMENTO_TIME :: 5;
    DATA_ENTRY :: 6;
    VOLUME :: 7;
    BALANCE :: 8;
    PAN :: 10;
    EXPRESSION :: 11;
    BANK_SELECT_LSB :: 32;
    DATA_ENTRY_LSB :: 38;
    SUSTAIN :: 64;
    PORTAMENTO :: 65;
    SOSTENUTO :: 66;
    SOFT_PEDAL :: 67;
    LEGATO :: 68;
    HOLD_2 :: 69;
    SOUND_VARIATION :: 70;
    TIMBRE :: 71;
    RELEASE_TIME :: 72;
    ATTACK_TIME :: 73;
    BRIGHTNESS :: 74; // MPE's third dimension of per-note control
    PORTAMENTO_CONTROL :: 84;
    HIGH_RES_VELOCITY :: 88;
    REVERB :: 91;
    TREMOLO :: 92;
    CHORUS :: 93;
    DETUNE :: 94;
    PHASER :: 95;
    DATA_INCREMENT :: 96;
    DATA_DECREMENT :: 97;
    NRPN_LSB :: 98;
    NRPN_MSB :: 99;
    RPN_LSB :: 100;
    RPN_MSB :: 101;
    ALL_SOUND_OFF :: 120;
    RESET_ALL_CONTROLLERS :: 121;
    LOCAL_CONTROL :: 122;
    ALL_NOTES_OFF :: 123;
    OMNI_OFF :: 124;
    OMNI_ON :: 125;
    MONO_ON :: 126;
    POLY_ON :: 127;
}

// One MIDI 1.0 message. Which fields mean something depends on `kind`; the others are zero.
Midi_Message :: struct {
    kind: Midi_Kind;
    channel: u8; // channel messages: 0 to 15, so MIDI channel 1 is 0
    key: u8; // NOTE_OFF, NOTE_ON, POLY_PRESSURE: 0 to 127, 60 is middle C
    velocity: u8; // NOTE_OFF, NOTE_ON
    controller: Midi_Controller; // CONTROL_CHANGE and the channel mode kinds
    value: u8; // CONTROL_CHANGE and mode kinds: the value; SONG_SELECT: the song; MTC_QUARTER_FRAME: the data byte
    program: u8; // PROGRAM_CHANGE
    pressure: u8; // POLY_PRESSURE, CHANNEL_PRESSURE
    bend: s16; // PITCH_BEND: -8192 to 8191, 0 is the centre
    song_position: u16; // SONG_POSITION: 0 to 16383 MIDI beats
    sysex: [] u8; // SYSEX: the bytes between F0 and F7, borrowed (see [Midi_Parser] for how long)
}

// Whether a message is a channel message (voice or mode). Static.
is_channel_message :: (m: Midi_Message) -> bool {
    return m.kind >= .NOTE_OFF && m.kind <= .POLY_ON;
} @UseResult

// Whether a message is a system real-time message, which may arrive between the bytes of any other.
is_realtime :: (m: Midi_Message) -> bool {
    return m.kind >= .CLOCK && m.kind <= .RESET;
} @UseResult

// Whether a message ends a note: a Note Off, or a Note On with velocity 0.
is_note_off :: (m: Midi_Message) -> bool {
    return m.kind == .NOTE_OFF || (m.kind == .NOTE_ON && m.velocity == 0);
} @UseResult

// Whether a message starts a note: a Note On with a velocity above 0.
is_note_on :: (m: Midi_Message) -> bool {
    return m.kind == .NOTE_ON && m.velocity > 0;
} @UseResult

// Makes a Note On. Channel is 0 to 15; key and velocity are 0 to 127, and anything above is masked to 7 bits.
midi_note_on :: (channel: int, key: int, velocity: int) -> Midi_Message {
    return .{ kind = .NOTE_ON, channel = cast(u8) (channel & 0xF), key = cast(u8) (key & 0x7F), velocity = cast(u8) (velocity & 0x7F) };
}

// Makes a Note Off. 64 is the velocity the MIDI 1.0 specification recommends when there is none.
midi_note_off :: (channel: int, key: int, velocity := 64) -> Midi_Message {
    return .{ kind = .NOTE_OFF, channel = cast(u8) (channel & 0xF), key = cast(u8) (key & 0x7F), velocity = cast(u8) (velocity & 0x7F) };
}

// Makes a Polyphonic Key Pressure message.
midi_poly_pressure :: (channel: int, key: int, pressure: int) -> Midi_Message {
    return .{ kind = .POLY_PRESSURE, channel = cast(u8) (channel & 0xF), key = cast(u8) (key & 0x7F), pressure = cast(u8) (pressure & 0x7F) };
}

// Makes a Control Change, or a channel mode message for controllers 120 to 127.
midi_control_change :: (channel: int, controller: Midi_Controller, value: int) -> Midi_Message {
    c := cast(u8) controller & 0x7F;
    m := Midi_Message.{ kind = .CONTROL_CHANGE, channel = cast(u8) (channel & 0xF), controller = cast(Midi_Controller) c, value = cast(u8) (value & 0x7F) };
    if c >= 120 m.kind = cast(Midi_Kind) (cast(u8) Midi_Kind.ALL_SOUND_OFF + c - 120);
    return m;
}

// Makes a Program Change. Program is 0 to 127, so General MIDI's program 1 is 0.
midi_program_change :: (channel: int, program: int) -> Midi_Message {
    return .{ kind = .PROGRAM_CHANGE, channel = cast(u8) (channel & 0xF), program = cast(u8) (program & 0x7F) };
}

// Makes a Channel Pressure (aftertouch) message.
midi_channel_pressure :: (channel: int, pressure: int) -> Midi_Message {
    return .{ kind = .CHANNEL_PRESSURE, channel = cast(u8) (channel & 0xF), pressure = cast(u8) (pressure & 0x7F) };
}

// Makes a Pitch Bend. Bend is -8192 to 8191 with 0 the centre; values outside are clamped.
midi_pitch_bend :: (channel: int, bend: int) -> Midi_Message {
    return .{ kind = .PITCH_BEND, channel = cast(u8) (channel & 0xF), bend = cast(s16) clamp(bend, -8192, 8191) };
}

// Makes a message with no data: TUNE_REQUEST or a real-time kind (CLOCK, START, CONTINUE, STOP, ACTIVE_SENSING, RESET).
midi_system :: (kind: Midi_Kind) -> Midi_Message {
    assert(kind == .TUNE_REQUEST || (kind >= .CLOCK && kind <= .RESET), "midi_system: % has data; use its own constructor", kind);
    return .{ kind = kind };
}

// Makes a Song Position Pointer, in MIDI beats (sixteenth notes) from the start, 0 to 16383.
midi_song_position :: (beats: int) -> Midi_Message {
    return .{ kind = .SONG_POSITION, song_position = cast(u16) clamp(beats, 0, 16383) };
}

// Makes a Song Select.
midi_song_select :: (song: int) -> Midi_Message {
    return .{ kind = .SONG_SELECT, value = cast(u8) (song & 0x7F) };
}

// Makes an MTC Quarter Frame: piece is 0 to 7, and bits its four bits of time code.
midi_mtc_quarter_frame :: (piece: int, bits: int) -> Midi_Message {
    return .{ kind = .MTC_QUARTER_FRAME, value = cast(u8) (((piece & 7) << 4) | (bits & 0xF)) };
}

// Makes a System Exclusive message from the bytes between F0 and F7, which it borrows.
midi_sysex :: (data: [] u8) -> Midi_Message {
    return .{ kind = .SYSEX, sysex = data };
}

// The status byte of a message, with its channel; 0 for NONE.
status_byte :: (m: Midi_Message) -> u8 {
    if #complete m.kind == {
        case .NONE; return 0;
        case .NOTE_OFF; return 0x80 | m.channel;
        case .NOTE_ON; return 0x90 | m.channel;
        case .POLY_PRESSURE; return 0xA0 | m.channel;
        case .CONTROL_CHANGE; #through;
        case .ALL_SOUND_OFF; #through;
        case .RESET_ALL_CONTROLLERS; #through;
        case .LOCAL_CONTROL; #through;
        case .ALL_NOTES_OFF; #through;
        case .OMNI_OFF; #through;
        case .OMNI_ON; #through;
        case .MONO_ON; #through;
        case .POLY_ON; return 0xB0 | m.channel;
        case .PROGRAM_CHANGE; return 0xC0 | m.channel;
        case .CHANNEL_PRESSURE; return 0xD0 | m.channel;
        case .PITCH_BEND; return 0xE0 | m.channel;
        case .SYSEX; return 0xF0;
        case .MTC_QUARTER_FRAME; return 0xF1;
        case .SONG_POSITION; return 0xF2;
        case .SONG_SELECT; return 0xF3;
        case .TUNE_REQUEST; return 0xF6;
        case .CLOCK; return 0xF8;
        case .START; return 0xFA;
        case .CONTINUE; return 0xFB;
        case .STOP; return 0xFC;
        case .ACTIVE_SENSING; return 0xFE;
        case .RESET; return 0xFF;
    }
    return 0;
} @UseResult

// How many data bytes follow a status byte: 0, 1 or 2. SysEx (F0) and undefined status bytes give 0.
data_byte_count :: (status: u8) -> int {
    if status < 0x80 return 0;
    if status < 0xF0 {
        high := status & 0xF0;
        if high == 0xC0 || high == 0xD0 return 1;
        return 2;
    }
    if status == 0xF1 || status == 0xF3 return 1;
    if status == 0xF2 return 2;
    return 0;
} @UseResult

// Builds a message from a status byte and its data bytes. Returns false for SysEx and undefined status bytes
// (F4, F5, F9, FD), and for a data byte where a status byte should be.
midi_message_from_bytes :: (status: u8, data1: u8 = 0, data2: u8 = 0) -> Midi_Message, bool {
    d1 := data1 & 0x7F;
    d2 := data2 & 0x7F;
    m: Midi_Message;
    if status < 0x80 return m, false;
    if status < 0xF0 {
        channel := status & 0xF;
        if status & 0xF0 == {
            case 0x80; m = midi_note_off(channel, d1, d2);
            case 0x90; m = midi_note_on(channel, d1, d2);
            case 0xA0; m = midi_poly_pressure(channel, d1, d2);
            case 0xB0; m = midi_control_change(channel, cast(Midi_Controller) d1, d2);
            case 0xC0; m = midi_program_change(channel, d1);
            case 0xD0; m = midi_channel_pressure(channel, d1);
            case 0xE0; m = midi_pitch_bend(channel, ((cast(int) d2) << 7 | d1) - 8192);
        }
        return m, true;
    }
    if status == {
        case 0xF1;
            m.kind = .MTC_QUARTER_FRAME;
            m.value = d1;
        case 0xF2;
            m.kind = .SONG_POSITION;
            m.song_position = ((cast(u16) d2) << 7) | d1;
        case 0xF3;
            m.kind = .SONG_SELECT;
            m.value = d1;
        case 0xF6; m.kind = .TUNE_REQUEST;
        case 0xF8; m.kind = .CLOCK;
        case 0xFA; m.kind = .START;
        case 0xFB; m.kind = .CONTINUE;
        case 0xFC; m.kind = .STOP;
        case 0xFE; m.kind = .ACTIVE_SENSING;
        case 0xFF; m.kind = .RESET;
        case; return m, false;
    }
    return m, true;
}

// The bytes of a message other than SysEx: a status byte and up to two data bytes, with how many there are. A SYSEX
// or NONE gives a count of 0; encode a SysEx with the other [encode].
encode :: (m: Midi_Message) -> bytes: [3] u8, count: int {
    bytes: [3] u8;
    if m.kind == .NONE || m.kind == .SYSEX return bytes, 0;
    status := status_byte(m);
    bytes[0] = status;
    count := 1 + data_byte_count(status);
    if m.kind == {
        case .NOTE_OFF; #through;
        case .NOTE_ON;
            bytes[1] = m.key & 0x7F;
            bytes[2] = m.velocity & 0x7F;
        case .POLY_PRESSURE;
            bytes[1] = m.key & 0x7F;
            bytes[2] = m.pressure & 0x7F;
        case .PROGRAM_CHANGE; bytes[1] = m.program & 0x7F;
        case .CHANNEL_PRESSURE; bytes[1] = m.pressure & 0x7F;
        case .PITCH_BEND;
            v := clamp(cast(int) m.bend, -8192, 8191) + 8192;
            bytes[1] = cast(u8) (v & 0x7F);
            bytes[2] = cast(u8) (v >> 7);
        case .MTC_QUARTER_FRAME; #through;
        case .SONG_SELECT; bytes[1] = m.value & 0x7F;
        case .SONG_POSITION;
            bytes[1] = cast(u8) (m.song_position & 0x7F);
            bytes[2] = cast(u8) ((m.song_position >> 7) & 0x7F);
        case;
            if is_channel_message(m) { // Control Change and the mode kinds
                bytes[1] = (cast(u8) m.controller) & 0x7F;
                if m.kind != .CONTROL_CHANGE bytes[1] = cast(u8) (120 + cast(u8) m.kind - cast(u8) Midi_Kind.ALL_SOUND_OFF);
                bytes[2] = m.value & 0x7F;
            }
    }
    return bytes, count;
}

// Writes a message's bytes into `out` and returns how many it wrote, or 0 if `out` is too short (nothing is written
// then). A SysEx is written as F0, its data, F7.
//
// With `running_status`, a channel message whose status byte equals `running_status.*` is written without it, and
// `running_status.*` is updated: system common messages clear it and real-time messages leave it alone, as MIDI 1.0
// requires. Start it at 0.
encode :: (m: Midi_Message, out: [] u8, running_status: *u8 = null) -> int {
    if m.kind == .SYSEX {
        needed := m.sysex.count + 2;
        if out.count < needed return 0;
        out[0] = 0xF0;
        for m.sysex out[it_index + 1] = it & 0x7F;
        out[needed - 1] = 0xF7;
        if running_status running_status.* = 0;
        return needed;
    }
    bytes, count := encode(m);
    if count == 0 return 0;
    skip := 0;
    if running_status {
        if is_channel_message(m) {
            if running_status.* == bytes[0] skip = 1;
            running_status.* = bytes[0];
        } else if !is_realtime(m) {
            running_status.* = 0;
        }
    }
    if out.count < count - skip return 0;
    for skip..count - 1 out[it - skip] = bytes[it];
    return count - skip;
}

// A streaming MIDI 1.0 byte parser. It handles running status, real-time messages between the bytes of other
// messages (and inside SysEx), and SysEx ended by F7 or by any other status byte. Stray data bytes with no status
// byte before them, and undefined status bytes, are skipped.
//
// SysEx data is collected into `sysex_buffer`, which the caller provides; leave it empty to skip SysEx data. Bytes
// beyond its size are dropped and `sysex_overflowed` is set for that message. A SYSEX message's `sysex` borrows
// the buffer until the next call that parses bytes with this parser. The zero value is ready to use.
Midi_Parser :: struct {
    sysex_buffer: [] u8;
    sysex_overflowed: bool; // the last SYSEX lost bytes because `sysex_buffer` was full: read it after that message

    status: u8; // the running status, or the system common message being collected; 0 for none
    data: [2] u8;
    have: u8;
    in_sysex: bool;
    sysex_count: int;
    sysex_lost: bool; // the SysEx being collected lost bytes: `sysex_overflowed` once it ends
    pending: Midi_Message; // a Tune Request that also ended a SysEx: given out next
}

// Clears a parser's state, keeping its SysEx buffer.
reset :: (p: *Midi_Parser) {
    buffer := p.sysex_buffer;
    p.* = .{};
    p.sysex_buffer = buffer;
}

// Parses `bytes` into `out`, and returns how many messages it wrote and how many bytes it used. It stops early when
// `out` is full, and after each SYSEX so that the message's data stays valid: call it again with the rest,
// `bytes[consumed..]`. A message split across calls is completed by a later call.
parse :: (p: *Midi_Parser, bytes: [] u8, out: [] Midi_Message) -> count: int, consumed: int {
    count := 0;
    if p.pending.kind != .NONE {
        if !out.count return 0, 0;
        out[0] = p.pending;
        p.pending = .{};
        count = 1;
    }
    i := 0;
    while i < bytes.count && count < out.count {
        message, done := parse_byte(p, bytes[i]);
        i += 1;
        if !done continue;
        out[count] = message;
        count += 1;
        if message.kind == .SYSEX {
            if p.pending.kind != .NONE && count < out.count {
                out[count] = p.pending;
                p.pending = .{};
                count += 1;
            }
            break;
        }
    }
    return count, i;
}

// Iterates over the messages in `bytes`, for `for message: midi_messages(*parser, bytes)`. Each `it` lasts one
// iteration; a SYSEX's data borrows the parser's buffer until the next. A message left incomplete at the end is
// completed by the next call with the same parser. Needs a plain import of this module, or `using`.
midi_messages :: (p: *Midi_Parser, bytes: [] u8) -> Midi_Byte_Stream {
    return .{ parser = p, bytes = bytes };
}

// What [midi_messages] returns; use it with `for`.
Midi_Byte_Stream :: struct {
    parser: *Midi_Parser;
    bytes: [] u8;
}

for_expansion :: (s: Midi_Byte_Stream, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "midi_messages: goes forward, by value";
    it: Midi_Message;
    it_index := -1;
    next := 0;
    while true {
        if s.parser.pending.kind != .NONE {
            it = s.parser.pending;
            s.parser.pending = .{};
        } else {
            found := false;
            while next < s.bytes.count {
                message, done := parse_byte(s.parser, s.bytes[next]);
                next += 1;
                if done {
                    it = message;
                    found = true;
                    break;
                }
            }
            if !found break;
        }
        it_index += 1;
        #scope_bind(iterators)(it, it_index);
        #insert,scope(body_scope) body;
    }
}

#scope_file

parse_byte :: (p: *Midi_Parser, byte: u8) -> Midi_Message, bool {
    none: Midi_Message;
    if byte >= 0xF8 {
        m, ok := midi_message_from_bytes(byte);
        return m, ok;
    }
    if byte < 0x80 {
        if p.in_sysex {
            if p.sysex_count < p.sysex_buffer.count {
                p.sysex_buffer[p.sysex_count] = byte;
                p.sysex_count += 1;
            } else {
                p.sysex_lost = true;
            }
            return none, false;
        }
        if p.status == 0 return none, false;
        p.data[p.have] = byte;
        p.have += 1;
        if p.have < data_byte_count(p.status) return none, false;
        m, ok := midi_message_from_bytes(p.status, p.data[0], p.data[1]);
        p.have = 0;
        if p.status >= 0xF0 p.status = 0; // system common messages have no running status
        return m, ok;
    }

    // A status byte other than real time: it ends any SysEx in progress.
    ended: Midi_Message;
    if p.in_sysex {
        ended = .{ kind = .SYSEX, sysex = .{ p.sysex_count, p.sysex_buffer.data } };
        p.sysex_overflowed = p.sysex_lost;
        p.in_sysex = false;
    }
    p.have = 0;
    p.status = 0;
    if byte == 0xF0 {
        p.in_sysex = true;
        p.sysex_count = 0;
        p.sysex_lost = false;     // sysex_overflowed still tells of the SysEx this F0 may have ended
    } else if byte == 0xF6 {
        tune := Midi_Message.{ kind = .TUNE_REQUEST };
        if ended.kind == .NONE return tune, true;
        p.pending = tune;
    } else if byte != 0xF7 && byte != 0xF4 && byte != 0xF5 {
        p.status = byte;
    }
    return ended, ended.kind != .NONE;
}
