// Events: notes, MIDI and parameter changes, each at a sample of the block. Modelled on CLAP's events, so the CLAP
// adapter converts them one for one; other formats give a subset.

Plugin_Event_Kind :: enum u8 {
    NOTE_ON;
    NOTE_OFF;
    NOTE_CHOKE;         // stop the note at once, with no release
    NOTE_END;           // sent by an instrument when a voice has finished sounding
    NOTE_EXPRESSION;    // a per-note change: see [Note_Expression]
    PARAM;              // a parameter's new value, modulation included; applied to the struct before the author's hook sees it
    MIDI;               // a MIDI 1.0 message of up to three bytes
    PARAM_MOD;          // a host's offset to a `per_voice` parameter, for the notes that `note` names: see modulation.jai
    SYSEX;              // a MIDI 1.0 System Exclusive message, whole: see [Plugin_Event.sysex]
}

// Which per-note change a NOTE_EXPRESSION is, as in CLAP.
Note_Expression :: enum s32 {
    VOLUME;     // 0 to 4, as a gain: 0 is -inf dB, 1 is 0 dB
    PAN;        // 0 left, 0.5 centre, 1 right
    TUNING;     // semitones, -120 to 120
    VIBRATO;    // 0 to 1
    EXPRESSION; // 0 to 1
    BRIGHTNESS; // 0 to 1
    PRESSURE;   // 0 to 1
}

// Which note an event is about. -1 in a field is a wildcard: every note id, port, channel or key.
Plugin_Note :: struct {
    note_id: s32 = -1;
    port: s16;
    channel: s16;
    key: s16;               // 0 to 127, 60 is middle C
    velocity: float64;      // 0 to 1
}

Plugin_Event :: struct {
    kind: Plugin_Event_Kind;
    time: s32;              // the sample of the block it happens at

    note: Plugin_Note;          // NOTE_ON, NOTE_OFF, NOTE_CHOKE, NOTE_END, NOTE_EXPRESSION, PARAM_MOD
    expression: Note_Expression; // NOTE_EXPRESSION
    value: float64;             // NOTE_EXPRESSION, PARAM: its new value. PARAM_MOD: the offset
    param_index: s32 = -1;      // PARAM, PARAM_MOD: which of the plugin's parameters, by index
    midi: [3] u8;               // MIDI
    midi_port: u16;             // MIDI, SYSEX
    // SYSEX: the whole message, from its 0xF0 to its 0xF7, with only data bytes (below 0x80) between. From the host, the
    // bytes are the host's or the core's, valid until the host's block ends: copy what's kept longer. Sent with
    // [send_event], they're copied at once, so they may be the plugin's own, on the stack.
    sysex: [] u8;
}

// Whether `bytes` is one whole System Exclusive message: 0xF0, data bytes, 0xF7. The core takes no other as a SYSEX.
is_sysex :: (bytes: [] u8) -> bool #no_context {
    if bytes.count < 2 || bytes[0] != 0xF0 || bytes[bytes.count - 1] != 0xF7 return false;
    for 1..bytes.count - 2 if bytes[it] >= 0x80 return false;
    return true;
} @UseResult

// How many bytes of SysEx a plugin can send in one of the host's blocks, all messages together: the space the core keeps
// for their copies, in plugins that send notes. [send_event] returns false for one that doesn't fit.
MAX_SYSEX_BYTES_PER_BLOCK :: 65536;

// Where events from the plugin go: an adapter fills it. `push` returns false if the host takes no more.
Event_Output :: struct {
    data: *void;
    push: (data: *void, event: *Plugin_Event) -> bool;
}
