// How libs/audio-plugin's events map to this library's types: an instrument's note and MIDI events as MIDI 1.0
// messages, and MIDI 1.0 or MPE input as audio-plugin events. Nothing is added to audio-plugin; the adapter is the
// two procedures below, which a plugin can copy.
// From this folder, whose jacket.toml finds the libraries:  jacket run
#import "Basic";
#import "midi";
Plugin :: #import "audio-plugin";

// An audio-plugin event as a MIDI 1.0 message, when it has one. NOTE_ON and NOTE_OFF map to Note On and Off with the
// velocity scaled from 0..1 to 0..127 (a Note On never gets 0, which would mean Note Off); MIDI events are parsed from
// their three bytes. NOTE_CHOKE, NOTE_END, NOTE_EXPRESSION and PARAM have no MIDI 1.0 form.
event_to_midi :: (e: Plugin.Plugin_Event) -> Midi_Message, bool {
    if e.kind == {
        case .NOTE_ON;
            velocity := clamp(cast(int) (e.note.velocity * 127.0 + 0.5), 1, 127);
            return midi_note_on(e.note.channel, e.note.key, velocity), true;
        case .NOTE_OFF;
            return midi_note_off(e.note.channel, e.note.key, clamp(cast(int) (e.note.velocity * 127.0 + 0.5), 0, 127)), true;
        case .MIDI;
            m, ok := midi_message_from_bytes(e.midi[0], e.midi[1], e.midi[2]);
            return m, ok;
    }
    return .{}, false;
}

// A MIDI 1.0 message as an audio-plugin event at sample `time`. Note On and Off become note events (a Note On with
// velocity 0 is a NOTE_OFF); other messages of up to three bytes become MIDI events; SysEx has no event.
midi_to_event :: (m: Midi_Message, time: s32) -> Plugin.Plugin_Event, bool {
    e: Plugin.Plugin_Event;
    e.time = time;
    if is_note_on(m) || is_note_off(m) {
        e.kind = ifx is_note_on(m) then .NOTE_ON else .NOTE_OFF;
        e.note = .{ channel = m.channel, key = m.key, velocity = cast(float64) m.velocity / 127.0 };
        return e, true;
    }
    bytes, count := encode(m);
    if count == 0 return e, false;
    e.kind = .MIDI;
    e.midi = bytes;
    return e, true;
}

// What an MPE receiver's view of a member channel gives audio-plugin: one note expression per dimension. TUNING is in
// semitones, as in audio-plugin; PRESSURE and BRIGHTNESS are 0 to 1.
mpe_to_expressions :: (r: Mpe_Receiver, channel: int, key: int, time: s32) -> [3] Plugin.Plugin_Event {
    x := mpe_expression(r, channel);
    note := Plugin.Plugin_Note.{ channel = cast(s16) channel, key = cast(s16) key };
    return .[
        .{ kind = .NOTE_EXPRESSION, time = time, note = note, expression = .TUNING, value = x.pitch_bend },
        .{ kind = .NOTE_EXPRESSION, time = time, note = note, expression = .PRESSURE, value = x.pressure },
        .{ kind = .NOTE_EXPRESSION, time = time, note = note, expression = .BRIGHTNESS, value = x.timbre },
    ];
}

main :: () {
    // Host events to MIDI bytes, as a plugin forwarding to hardware would.
    host := Plugin.Plugin_Event.[
        .{ kind = .NOTE_ON, time = 0, note = .{ channel = 0, key = 60, velocity = 0.8 } },
        .{ kind = .MIDI, time = 16, midi = .[0xB0, 64, 127] },
        .{ kind = .NOTE_OFF, time = 32, note = .{ channel = 0, key = 60, velocity = 0.5 } },
        .{ kind = .PARAM, time = 40, param_index = 0, value = 0.5 },
    ];
    running: u8;
    out: [16] u8;
    n := 0;
    for host {
        m, ok := event_to_midi(it);
        if !ok {
            print("sample %: % has no MIDI form\n", it.time, it.kind);
            continue;
        }
        n += encode(m, array_view(out, n), *running);
        print("sample %: %\n", it.time, m.kind);
    }
    print("bytes:");
    for 0..n - 1 print(" %", formatInt(out[it], base = 16, minimum_digits = 2));
    print("\n");
    assert(n == 9 && out[0] == 0x90 && out[2] == 102 && out[6] == 0x80);

    // An MPE controller's bytes to audio-plugin events.
    parser: Midi_Parser;
    r: Mpe_Receiver;
    bytes: [..] u8;
    for mpe_configuration_messages(.LOWER, 15) {
        b, c := encode(it);
        for 0..c - 1 array_add(*bytes, b[it]);
    }
    array_add(*bytes, 0xE2, 0x00, 0x48, 0xD2, 100, 0x92, 62, 90); // bend, pressure, then a note on channel 3
    for midi_messages(*parser, bytes) {
        change := receive(*r, it);
        if change.kind == .NOTE_ON {
            e, _ := midi_to_event(it, 0);
            print("% key % velocity % on channel %\n", e.kind, e.note.key, formatFloat(e.note.velocity, trailing_width = 3), e.note.channel + 1);
            for mpe_to_expressions(r, change.channel, change.key, 0) print("  % %\n", it.expression, formatFloat(it.value, trailing_width = 3));
        }
    }
}
