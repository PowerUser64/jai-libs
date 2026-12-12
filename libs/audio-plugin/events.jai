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
    midi_port: u16;             // MIDI
}

// Where events from the plugin go: an adapter fills it. `push` returns false if the host takes no more.
Event_Output :: struct {
    data: *void;
    push: (data: *void, event: *Plugin_Event) -> bool;
}
