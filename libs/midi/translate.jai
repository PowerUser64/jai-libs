// Translation between MIDI 1.0 and MIDI 2.0 channel voice messages, and the bit scaling it uses.
//
// Follows the Default Translation of M2-104-UM v1.1.1, Appendix D (D.1 data values, D.2 MIDI 2.0 to 1.0, D.3 MIDI
// 1.0 to 2.0), and MIDI 2.0 Bit Scaling and Resolution, M2-115-U v1.0.2 (2023-12-18), which Appendix D names as
// authoritative: Min-Center-Max scaling (section 3) for most values, and Zero-Extension scaling with rounding
// (section 4) for registered controllers with an index of 0 to 31, such as Pitch Bend Sensitivity and the MPE
// Configuration Message. Nothing here allocates.

// Scales a value up to more bits with Min-Center-Max scaling (M2-115-U 3.3): minimum, centre and maximum map to
// minimum, centre and maximum, values up to the centre are shifted, and values above it repeat their low bits.
// A 1-bit value maps 1 to all ones. Bits are 1 to 32, with `to_bits` at least `from_bits`.
//
// ```jai
// assert(midi_scale_up(64, 7, 16) == 0x8000);
// assert(midi_scale_up(87, 7, 16) == 0xAEBA);
// assert(midi_scale_up(127, 7, 32) == 0xFFFF_FFFF);
// ```
midi_scale_up :: (value: u32, from_bits: int, to_bits: int) -> u32 {
    if to_bits <= from_bits return value;
    if from_bits == 1 return ifx value then cast,trunc(u32) ((cast(u64) 1 << to_bits) - 1) else 0;
    scale_bits := to_bits - from_bits;
    center := cast(u64) 1 << (from_bits - 1);
    shifted := (cast(u64) value) << scale_bits;
    if value <= center return cast,trunc(u32) shifted;
    repeat_bits := from_bits - 1;
    repeat_mask := (cast(u64) 1 << repeat_bits) - 1;
    repeat := value & repeat_mask;
    if scale_bits > repeat_bits repeat <<= scale_bits - repeat_bits;
    else repeat >>= repeat_bits - scale_bits;
    while repeat {
        shifted |= repeat;
        repeat >>= repeat_bits;
    }
    return cast,trunc(u32) shifted;
} @UseResult

// Scales a value down to fewer bits by dropping the low bits (M2-115-U 3.4), the inverse of [midi_scale_up].
midi_scale_down :: (value: u32, from_bits: int, to_bits: int) -> u32 {
    if to_bits >= from_bits return value;
    return value >> (from_bits - to_bits);
} @UseResult

// Scales a value up by appending zero bits (M2-115-U 4.3), for fixed-point values such as Pitch Bend Sensitivity.
midi_zero_extend :: (value: u32, from_bits: int, to_bits: int) -> u32 {
    if to_bits <= from_bits return value;
    return cast,trunc(u32) ((cast(u64) value) << (to_bits - from_bits));
} @UseResult

// Scales a value down with rounding, clamped to the largest value that fits (M2-115-U 4.4), the inverse of
// [midi_zero_extend].
midi_scale_down_rounded :: (value: u32, from_bits: int, to_bits: int) -> u32 {
    if to_bits >= from_bits return value;
    scale_bits := from_bits - to_bits;
    shifted := ((cast(u64) value) + ((cast(u64) 1) << (scale_bits - 1))) >> scale_bits;
    largest := ((cast(u64) 1) << to_bits) - 1;
    return cast,trunc(u32) min(shifted, largest);
} @UseResult

// Whether a registered controller's value is a fixed-point number scaled by zero extension rather than
// Min-Center-Max: registered (RPN) controllers with an index of 0 to 31 (M2-115-U 4.1).
uses_zero_extension :: (registered: bool, index: int) -> bool {
    return registered && index < 32;
} @UseResult

// Translates MIDI 1.0 channel messages into MIDI 2.0 ones, holding the state the translation needs per channel:
// RPN and NRPN numbers and Data Entry, and Bank Select. The zero value is ready; set `group` for the packets'
// group. System messages don't need translating: put them into packets with [to_ump].
Midi1_To_Midi2 :: struct {
    group: u8;
    channels: [16] Midi1_Channel_State;
}

// What [Midi1_To_Midi2] remembers about one channel.
Midi1_Channel_State :: struct {
    parameter_msb: u8 = 0x7F; // the RPN or NRPN selected; 0x7F 0x7F is the null function
    parameter_lsb: u8 = 0x7F;
    nrpn: bool;
    data_msb: u8;
    data_pending: bool; // a Data Entry MSB is waiting for its LSB
    has_data_msb: bool; // a Data Entry MSB has arrived for the current parameter
    bank_msb: u8;
    bank_lsb: u8;
    bank_valid: bool; // a Bank Select MSB has arrived
}

// Translates one MIDI 1.0 message (M2-104-UM D.3). Returns false when there is nothing to send yet or ever: the
// controllers that make up RPNs and NRPNs (6, 38, 98 to 101) and Bank Select (0, 32) are held until they form a
// whole message, and non-channel messages aren't translated.
//
// - Note On with velocity 0 becomes Note Off with velocity 0; other velocities scale from 7 to 16 bits.
// - Poly Pressure, Control Change and Channel Pressure scale from 7 to 32 bits, Pitch Bend from 14.
// - An RPN or NRPN is sent when Data Entry LSB (38) arrives, or when its Data Entry MSB (6) is followed by another
//   Data Entry MSB or a new parameter number; the null function 7F 7F is never sent.
// - Program Change carries the last Bank Select, if any.
translate :: (t: *Midi1_To_Midi2, m: Midi_Message) -> Midi2_Message, bool {
    out: Midi2_Message;
    if !is_channel_message(m) return out, false;
    s := *t.channels[m.channel & 0xF];
    group := t.group;
    if m.kind == {
        case .NOTE_ON;
            if m.velocity == 0 return midi2_note_off(group, m.channel, m.key, 0), true;
            return midi2_note_on(group, m.channel, m.key, midi_scale_up(m.velocity, 7, 16)), true;
        case .NOTE_OFF;
            return midi2_note_off(group, m.channel, m.key, midi_scale_up(m.velocity, 7, 16)), true;
        case .POLY_PRESSURE;
            return midi2_per_note(.POLY_PRESSURE, group, m.channel, m.key, midi_scale_up(m.pressure, 7, 32)), true;
        case .CHANNEL_PRESSURE;
            return midi2_channel_pressure(group, m.channel, midi_scale_up(m.pressure, 7, 32)), true;
        case .PITCH_BEND;
            return midi2_pitch_bend(group, m.channel, midi_scale_up(cast(u32) (m.bend + 8192), 14, 32)), true;
        case .PROGRAM_CHANGE;
            bank := ifx s.bank_valid then (cast(int) s.bank_msb) * 128 + s.bank_lsb else -1;
            return midi2_program_change(group, m.channel, m.program, bank), true;
    }

    // Control Change and the channel mode messages.
    controller := cast(u8) m.controller;
    if controller == {
        case 0;
            s.bank_msb = m.value;
            s.bank_valid = true;
            return out, false;
        case 32;
            s.bank_lsb = m.value;
            return out, false;
        case 6;
            sent, ok := flush_data_entry(t, m.channel, 0);
            s.data_msb = m.value;
            s.data_pending = true;
            s.has_data_msb = true;
            return sent, ok;
        case 38;
            if !s.has_data_msb return out, false;
            s.data_pending = true;
            result, the_ok := flush_data_entry(t, m.channel, m.value);
            return result, the_ok;
        case 98; #through;
        case 99; #through;
        case 100; #through;
        case 101;
            sent, ok := flush_data_entry(t, m.channel, 0);
            nrpn := controller < 100;
            if nrpn != s.nrpn {
                s.nrpn = nrpn;
                s.parameter_msb = 0x7F;
                s.parameter_lsb = 0x7F;
            }
            s.has_data_msb = false;
            if controller == 99 || controller == 101 s.parameter_msb = m.value;
            else s.parameter_lsb = m.value;
            return sent, ok;
    }
    return midi2_control_change(group, m.channel, controller, midi_scale_up(m.value, 7, 32)), true;
}

// Translates one MIDI 2.0 channel voice message into up to four MIDI 1.0 messages (M2-104-UM D.2), returned with how
// many there are. Values scale down by dropping low bits, except registered controllers with an index below 32, which
// round. A Note On whose velocity scales to 0 is sent with velocity 1. An RPN or NRPN becomes four Control Changes
// (101/100 or 99/98, then 6 and 38), and a Program Change with a bank becomes Bank Select MSB, LSB, then Program
// Change. Per-note controllers, per-note pitch bend, per-note management and relative controllers have no MIDI 1.0
// form and give a count of 0.
midi2_to_midi1 :: (m: Midi2_Message) -> messages: [4] Midi_Message, count: int {
    out: [4] Midi_Message;
    c := m.channel;
    if m.kind == {
        case .NOTE_ON;
            v := midi_scale_down(m.velocity, 16, 7);
            out[0] = midi_note_on(c, m.key, max(v, 1));
            return out, 1;
        case .NOTE_OFF;
            out[0] = midi_note_off(c, m.key, midi_scale_down(m.velocity, 16, 7));
            return out, 1;
        case .POLY_PRESSURE;
            out[0] = midi_poly_pressure(c, m.key, midi_scale_down(m.value, 32, 7));
            return out, 1;
        case .CONTROL_CHANGE;
            out[0] = midi_control_change(c, cast(Midi_Controller) (m.controller & 0x7F), midi_scale_down(m.value, 32, 7));
            return out, 1;
        case .CHANNEL_PRESSURE;
            out[0] = midi_channel_pressure(c, midi_scale_down(m.value, 32, 7));
            return out, 1;
        case .PITCH_BEND;
            out[0] = midi_pitch_bend(c, cast(int) midi_scale_down(m.value, 32, 14) - 8192);
            return out, 1;
        case .PROGRAM_CHANGE;
            n := 0;
            if m.bank_valid {
                out[0] = midi_control_change(c, .BANK_SELECT, m.bank_msb);
                out[1] = midi_control_change(c, .BANK_SELECT_LSB, m.bank_lsb);
                n = 2;
            }
            out[n] = midi_program_change(c, m.program);
            return out, n + 1;
        case .REGISTERED_CONTROLLER; #through;
        case .ASSIGNABLE_CONTROLLER;
            registered := m.kind == .REGISTERED_CONTROLLER;
            v := ifx uses_zero_extension(registered, m.index) then midi_scale_down_rounded(m.value, 32, 14) else midi_scale_down(m.value, 32, 14);
            out[0] = midi_control_change(c, ifx registered then Midi_Controller.RPN_MSB else .NRPN_MSB, m.bank);
            out[1] = midi_control_change(c, ifx registered then Midi_Controller.RPN_LSB else .NRPN_LSB, m.index);
            out[2] = midi_control_change(c, .DATA_ENTRY, cast(int) (v >> 7));
            out[3] = midi_control_change(c, .DATA_ENTRY_LSB, cast(int) (v & 0x7F));
            return out, 4;
    }
    return out, 0;
}

#scope_file

// Sends the RPN or NRPN waiting on a channel, if any, with the given Data Entry LSB.
flush_data_entry :: (t: *Midi1_To_Midi2, channel: u8, lsb: u8) -> Midi2_Message, bool {
    s := *t.channels[channel & 0xF];
    out: Midi2_Message;
    if !s.data_pending return out, false;
    s.data_pending = false;
    if s.parameter_msb == 0x7F && s.parameter_lsb == 0x7F return out, false;
    value14 := ((cast(u32) s.data_msb) << 7) | (lsb & 0x7F);
    registered := !s.nrpn;
    value := ifx uses_zero_extension(registered, s.parameter_lsb) then midi_zero_extend(value14, 14, 32) else midi_scale_up(value14, 14, 32);
    kind := ifx registered then Midi2_Kind.REGISTERED_CONTROLLER else .ASSIGNABLE_CONTROLLER;
    return midi2_controller(kind, t.group, channel, s.parameter_msb, s.parameter_lsb, value), true;
}
