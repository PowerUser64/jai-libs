// MPE, MIDI Polyphonic Expression: zones of member channels with a manager channel, the MPE Configuration Message,
// pitch-bend sensitivity, per-note pitch bend, pressure and timbre (Control Change 74), a receiver that tracks them,
// and a sender's channel allocator.
//
// Follows MIDI Polyphonic Expression, M1-100-UM v1.1 (2022-04-14): zones and the Configuration Message (2.2.1, with
// the overlap rules of Appendix B), pitch-bend sensitivity defaults (2.2.5), what pitch bend, pressure and CC 74 do
// before and after Note Off (2.2.6 to 2.2.8, A.4), channel allocation (A.3) and the pitch-bend equations (Appendix
// C). Channels here are 0 to 15, so the spec's "Channel 1" is 0. Nothing here allocates.

// Which zone a channel belongs to.
Mpe_Zone_Kind :: enum u8 {
    NONE; // not in a zone: an ordinary MIDI channel
    LOWER; // manager channel 0 (MIDI channel 1), members from 1 upwards
    UPPER; // manager channel 15 (MIDI channel 16), members from 14 downwards
}

// One zone's channels. `member_count` is 0 for an inactive zone.
Mpe_Zone :: struct {
    kind: Mpe_Zone_Kind;
    manager: u8;
    first_member: u8; // lowest member channel
    last_member: u8; // highest member channel
    member_count: u8;
}

// Which channels the zones use. The zero value has no zones, which is MPE off.
Mpe_Layout :: struct {
    lower_members: u8;
    upper_members: u8;
}

// The layout a device using MPE from power on should have: the lower zone with all 15 member channels (M1-100-UM 2.2.2).
MPE_DEFAULT_LAYOUT :: Mpe_Layout.{ lower_members = 15 };

// Applies an MPE Configuration Message: sets the lower (manager 0) or upper (manager 15) zone's member count, 0 to
// 15, where 0 turns the zone off. A zone configured later takes channels from the other, which is turned off if it
// is left with none (M1-100-UM 2.2.1, Appendix B). Returns false, changing nothing, for any other manager channel.
configure :: (layout: *Mpe_Layout, manager_channel: int, members: int) -> bool {
    m := cast(u8) clamp(members, 0, 15);
    if manager_channel == 0 {
        layout.lower_members = m;
        if layout.upper_members && m layout.upper_members = cast(u8) max(0, min(cast(int) layout.upper_members, 14 - cast(int) m));
    } else if manager_channel == 15 {
        layout.upper_members = m;
        if layout.lower_members && m layout.lower_members = cast(u8) max(0, min(cast(int) layout.lower_members, 14 - cast(int) m));
    } else {
        return false;
    }
    return true;
}

// The lower and upper zones of a layout.
mpe_zones :: (layout: Mpe_Layout) -> lower: Mpe_Zone, upper: Mpe_Zone {
    lower := Mpe_Zone.{ kind = .LOWER, manager = 0, member_count = layout.lower_members };
    if lower.member_count {
        lower.first_member = 1;
        lower.last_member = lower.member_count;
    }
    upper := Mpe_Zone.{ kind = .UPPER, manager = 15, member_count = layout.upper_members };
    if upper.member_count {
        upper.last_member = 14;
        upper.first_member = cast(u8) (15 - cast(int) upper.member_count);
    }
    return lower, upper;
} @UseResult

// The zone a channel is in, and whether it is that zone's manager channel. An inactive zone's manager channel can be
// a member of the other zone.
mpe_zone_of :: (layout: Mpe_Layout, channel: int) -> zone: Mpe_Zone_Kind, is_manager: bool {
    lower, upper := mpe_zones(layout);
    if lower.member_count {
        if channel == 0 return .LOWER, true;
        if channel >= lower.first_member && channel <= lower.last_member return .LOWER, false;
    }
    if upper.member_count {
        if channel == 15 return .UPPER, true;
        if channel >= upper.first_member && channel <= upper.last_member return .UPPER, false;
    }
    return .NONE, false;
}

// The three Control Changes of an MPE Configuration Message (RPN 0 6) for a zone: [CC 101 0] [CC 100 6] [CC 6 members].
mpe_configuration_messages :: (zone: Mpe_Zone_Kind, members: int) -> [3] Midi_Message {
    assert(zone != .NONE, "mpe_configuration_messages: the zone is LOWER or UPPER");
    channel := ifx zone == .LOWER then 0 else 15;
    return .[midi_control_change(channel, .RPN_MSB, 0), midi_control_change(channel, .RPN_LSB, 6), midi_control_change(channel, .DATA_ENTRY, clamp(members, 0, 15))];
}

// An MPE Configuration Message as one MIDI 2.0 registered controller (M2-104-UM 7.4.7.1, RPN 0x0006): the member count
// in the top seven bits.
mpe_configuration_midi2 :: (group: int, zone: Mpe_Zone_Kind, members: int) -> Midi2_Message {
    assert(zone != .NONE, "mpe_configuration_midi2: the zone is LOWER or UPPER");
    channel := ifx zone == .LOWER then 0 else 15;
    return midi2_controller(.REGISTERED_CONTROLLER, group, channel, 0, 6, (cast(u32) clamp(members, 0, 15)) << 25);
}

// The three Control Changes that set a channel's pitch-bend sensitivity, RPN 0 0, in whole semitones (MPE allows 0
// to 96): [CC 101 0] [CC 100 0] [CC 6 semitones].
mpe_pitch_bend_sensitivity_messages :: (channel: int, semitones: int) -> [3] Midi_Message {
    return .[midi_control_change(channel, .RPN_MSB, 0), midi_control_change(channel, .RPN_LSB, 0), midi_control_change(channel, .DATA_ENTRY, clamp(semitones, 0, 96))];
}

// The 14-bit pitch-bend value, 0 to 16383, that bends by `semitones` at a sensitivity of ± `sensitivity` semitones,
// as MPE's sender equation gives it (M1-100-UM C.3): min(round(semitones * 8192 / sensitivity) + 8192, 16383).
//
// ```jai
// assert(mpe_pitch_bend_value(7, 48) == 9387);
// assert(mpe_pitch_bend_value(2, 2) == 16383);
// ```
mpe_pitch_bend_value :: (semitones: float64, sensitivity: float64) -> int {
    if sensitivity <= 0 return 8192;
    v := cast(int) floor(semitones * 8192.0 / sensitivity + 0.5) + 8192;
    return clamp(v, 0, 16383);
} @UseResult

// The bend in semitones of a 14-bit pitch-bend value at a sensitivity, as MPE's receiver equation gives it
// (M1-100-UM C.5): sensitivity * (value - 8192) / 8191.
mpe_pitch_bend_semitones :: (value: int, sensitivity: float64) -> float64 {
    return sensitivity * cast(float64) (value - 8192) / 8191.0;
} @UseResult

// What a channel is doing, as [Mpe_Receiver] tracks it.
Mpe_Channel_State :: struct {
    bend: s16; // the last Pitch Bend, -8192 to 8191
    pressure: u8; // the last Channel Pressure
    timbre: u8 = 64; // the last Control Change 74
    sensitivity: float64 = 2; // pitch-bend sensitivity in semitones
    notes: u8; // notes sounding, as far as Note On and Off say
    rpn_msb: u8 = 0x7F;
    rpn_lsb: u8 = 0x7F;
}

// The expression of a note on a member channel, as [mpe_expression] gives it.
Mpe_Expression :: struct {
    pitch_bend: float64; // semitones: the member channel's bend plus the manager channel's (M1-100-UM C.1)
    pressure: float64; // 0 to 1, from the member channel's Channel Pressure
    timbre: float64; // 0 to 1, from the member channel's Control Change 74; 0.5 is the centre
    manager_pressure: float64; // 0 to 1: the zone's own, for the receiver to combine as it likes (Appendix D)
    manager_timbre: float64; // 0 to 1
}

// What a message changed, as [receive] reports it.
Mpe_Change_Kind :: enum u8 {
    NONE;
    NOTE_ON;
    NOTE_OFF;
    PITCH_BEND;
    PRESSURE;
    TIMBRE;
    SENSITIVITY; // a channel's pitch-bend sensitivity changed (on members, all of the zone's members)
    ZONES; // an MPE Configuration Message changed the layout: stop the zone's notes and reset its controls
    OTHER; // any other message
}

// What a message changed, and where.
Mpe_Change :: struct {
    kind: Mpe_Change_Kind;
    zone: Mpe_Zone_Kind;
    channel: u8;
    is_manager: bool;
    key: u8; // NOTE_ON, NOTE_OFF
    velocity: u8; // NOTE_ON, NOTE_OFF
}

// An MPE receiver: follows Configuration Messages and pitch-bend sensitivity, and tracks each channel's pitch bend,
// pressure and timbre, so a synthesizer can ask for a note's expression at any time. The zero value has no zones;
// set `layout` (to [MPE_DEFAULT_LAYOUT], say) to start in MPE mode.
Mpe_Receiver :: struct {
    layout: Mpe_Layout;
    channels: [16] Mpe_Channel_State;
}

// Feeds a MIDI 1.0 message to a receiver, and says what it changed. RPNs are followed only when they come as CC 101,
// CC 100, then CC 6 (and optionally CC 38 for sensitivity cents), as MPE sends them.
receive :: (r: *Mpe_Receiver, m: Midi_Message) -> Mpe_Change {
    if !is_channel_message(m) return .{ kind = .OTHER };
    zone, is_manager := mpe_zone_of(r.layout, m.channel);
    change := Mpe_Change.{ kind = .OTHER, zone = zone, channel = m.channel, is_manager = is_manager };
    s := *r.channels[m.channel];
    if m.kind == {
        case .NOTE_ON;
            if m.velocity == 0 {
                change.kind = .NOTE_OFF;
                if s.notes s.notes -= 1;
            } else {
                change.kind = .NOTE_ON;
                if s.notes < 255 s.notes += 1;
            }
            change.key = m.key;
            change.velocity = m.velocity;
        case .NOTE_OFF;
            change.kind = .NOTE_OFF;
            change.key = m.key;
            change.velocity = m.velocity;
            if s.notes s.notes -= 1;
        case .PITCH_BEND;
            s.bend = m.bend;
            change.kind = .PITCH_BEND;
        case .CHANNEL_PRESSURE;
            s.pressure = m.pressure;
            change.kind = .PRESSURE;
        case .CONTROL_CHANGE;
            if m.controller == {
                case .BRIGHTNESS;
                    s.timbre = m.value;
                    change.kind = .TIMBRE;
                case .RPN_MSB; s.rpn_msb = m.value;
                case .RPN_LSB; s.rpn_lsb = m.value;
                case .NRPN_MSB; #through;
                case .NRPN_LSB;
                    s.rpn_msb = 0x7F;
                    s.rpn_lsb = 0x7F;
                case .DATA_ENTRY;
                    if s.rpn_msb == 0 && s.rpn_lsb == 6 && (m.channel == 0 || m.channel == 15) {
                        configure(*r.layout, m.channel, m.value);
                        reset_zone_channels(r);
                        change.kind = .ZONES;
                        change.zone = ifx m.channel == 0 then Mpe_Zone_Kind.LOWER else .UPPER;
                        change.is_manager = true;
                    } else if s.rpn_msb == 0 && s.rpn_lsb == 0 {
                        set_sensitivity(r, m.channel, cast(float64) m.value);
                        change.kind = .SENSITIVITY;
                    }
                case .DATA_ENTRY_LSB;
                    if s.rpn_msb == 0 && s.rpn_lsb == 0 {
                        set_sensitivity(r, m.channel, floor(s.sensitivity) + cast(float64) m.value / 100.0);
                        change.kind = .SENSITIVITY;
                    }
            }
    }
    return change;
}

// The expression of a note on `channel`: its member channel's pitch bend, pressure and timbre, and its manager's.
// For a channel outside any zone, the channel's own values, with no manager.
mpe_expression :: (r: Mpe_Receiver, channel: int) -> Mpe_Expression {
    s := r.channels[channel & 0xF];
    e: Mpe_Expression;
    e.pitch_bend = mpe_pitch_bend_semitones(s.bend + 8192, s.sensitivity);
    e.pressure = cast(float64) s.pressure / 127.0;
    e.timbre = cast(float64) s.timbre / 127.0;
    zone, is_manager := mpe_zone_of(r.layout, channel);
    if zone != .NONE && !is_manager {
        manager := r.channels[ifx zone == .LOWER then 0 else 15];
        e.pitch_bend += mpe_pitch_bend_semitones(manager.bend + 8192, manager.sensitivity);
        e.manager_pressure = cast(float64) manager.pressure / 127.0;
        e.manager_timbre = cast(float64) manager.timbre / 127.0;
    }
    return e;
} @UseResult

// A sender's choice of member channel for each new note (M1-100-UM A.3): a channel that last played the same key and
// is now free; else the channel with the fewest sounding notes, and of those the one released longest ago. The zero
// value uses the lower zone of an empty layout: set `layout` and `zone` first.
Mpe_Channel_Allocator :: struct {
    layout: Mpe_Layout;
    zone: Mpe_Zone_Kind = .LOWER;
    sounding: [16] u8;
    released_at: [16] u64;
    last_key: [16] u8; // the key last played on each channel, plus one; 0 for none
    clock: u64;
}

// Picks a member channel for a new note and counts the note on it. Returns -1 when the zone has no members.
allocate_channel :: (a: *Mpe_Channel_Allocator, key: int) -> int {
    lower, upper := mpe_zones(a.layout);
    zone := ifx a.zone == .UPPER then upper else lower;
    if !zone.member_count return -1;
    best := -1;
    for c: zone.first_member..zone.last_member {
        if a.sounding[c] == 0 && a.last_key[c] == key + 1 {
            best = c;
            break;
        }
    }
    if best < 0 {
        for c: zone.first_member..zone.last_member {
            if best < 0 || a.sounding[c] < a.sounding[best] || (a.sounding[c] == a.sounding[best] && a.released_at[c] < a.released_at[best]) best = c;
        }
    }
    a.sounding[best] += 1;
    a.last_key[best] = cast(u8) (key & 0x7F) + 1;
    return best;
}

// Counts a note off on a channel, so it can be chosen again.
release_channel :: (a: *Mpe_Channel_Allocator, channel: int) {
    c := channel & 0xF;
    if a.sounding[c] a.sounding[c] -= 1;
    a.clock += 1;
    a.released_at[c] = a.clock;
}

#scope_file

set_sensitivity :: (r: *Mpe_Receiver, channel: u8, semitones: float64) {
    zone, is_manager := mpe_zone_of(r.layout, channel);
    if zone == .NONE || is_manager {
        r.channels[channel].sensitivity = semitones;
        return;
    }
    lower, upper := mpe_zones(r.layout);
    z := ifx zone == .LOWER then lower else upper;
    for c: z.first_member..z.last_member r.channels[c].sensitivity = semitones;
}

// After a Configuration Message, every channel goes back to its defaults: 2 semitones on managers and outside zones,
// 48 on members (M1-100-UM 2.2.3 and 2.2.5).
reset_zone_channels :: (r: *Mpe_Receiver) {
    for c: 0..15 {
        zone, is_manager := mpe_zone_of(r.layout, c);
        r.channels[c] = .{ sensitivity = ifx zone != .NONE && !is_manager then 48.0 else 2.0 };
    }
}
