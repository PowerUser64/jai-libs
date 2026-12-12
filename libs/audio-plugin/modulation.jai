// Modulation: an offset that a host adds to a parameter while it plays, such as an LFO's or an envelope's. CLAP has it (its PARAM_MOD event),
// and the other formats don't: their hosts send changed values.
//
// What a plugin does about it: for modulation of the whole plugin, nothing. The parameter's field holds what should be heard, the value plus
// the offset, within the parameter's range, and an `event` hook gets a PARAM with that. It changes at its own sample, as a value does. A
// parameter that shouldn't move that way says `@Param(no_modulation)`; only floats can be modulated at all.
//
// The value itself doesn't change. It's what a state saves, what the host reads back and what an editor sets, and [param_value] gives it, on
// any thread: `param_value(block.instance, index)`. So code outside of `process` and `event` shouldn't read a parameter's field.
//
// The offset is in the parameter's own unit, whatever its scale: CLAP's hosts add it to the plain value. For a cutoff in Hz an LFO of 1000
// is a lot at 200 Hz and little at 10,000. A cutoff in semitones, as in examples/synth, moves by as much everywhere.
//
// It ends when processing is reset or stopped, and isn't saved.
//
// **For one voice.** With `@Param(per_voice)`, a plugin that takes notes also gets offsets for single notes, as PARAM_MOD events in its
// `event` hook. Keep a [Voice_Modulation] in each voice, and read the parameter through it:
//
//     case .PARAM_MOD; for * v: voices if v.active && matches(v, e.note) set_voice_offset(*v.modulation, e);
//     ...
//     cutoff := voice_value(block, *v.modulation, "cutoff");
//
// A voice's own offset takes the place of the one for all voices, which a host has already added to it, as CLAP's events.h says. It goes with
// the voice: start each note with a new Voice_Modulation, or a note that takes another's voice begins with the other's offset.
//
// A host that modulates notes one by one keeps a voice of its own for each. So send NOTE_END when a voice has ended, and say how many voices
// there are: `voice_count :: (p: *T) -> count: int, capacity: int` in the plugin's struct, for how many it uses now and how many it could.
// CLAP's hosts are told when the first changes.

// The most `per_voice` parameters a plugin may have.
MAX_VOICE_OFFSETS :: 16;

// The offsets that a host gave one voice, by parameter. Empty, it means that the voice has none of its own.
Voice_Modulation :: struct {
    count: s32;
    param_index: [MAX_VOICE_OFFSETS] s32;
    offset: [MAX_VOICE_OFFSETS] float64;
}

// Takes the offset of a PARAM_MOD event, for a voice that the event's note names. An offset of 0 is one too: the voice then has the
// parameter's value, without what's added for all voices.
set_voice_offset :: (m: *Voice_Modulation, e: *Plugin_Event) #no_context {
    for 0..m.count - 1 if m.param_index[it] == e.param_index { m.offset[it] = e.value; return; }
    if m.count >= MAX_VOICE_OFFSETS return;
    m.param_index[m.count] = e.param_index;
    m.offset[m.count] = e.value;
    m.count += 1;
}

// What parameter `index` is for this voice, within the parameter's range: its value plus the voice's own offset, or the one for all voices
// if it has none. On the audio thread.
voice_value :: (block: *Process_Block, m: *Voice_Modulation, index: int) -> float64 {
    slot := *block.instance.values[index];
    param := *block.instance.class.params[index];
    for 0..m.count - 1 if m.param_index[it] == index return add_offset(param, slot.base, m.offset[it]);
    return add_offset(param, slot.base, from_bits(atomic_load(*slot.offset)));
} @UseResult

// The same by the name of its field. 0 for a name that no parameter has.
voice_value :: (block: *Process_Block, m: *Voice_Modulation, field: string) -> float64 {
    for block.instance.class.params if it.field == field return voice_value(block, m, it_index);
    return 0;
} @UseResult

// What the host's modulation adds to parameter `index` for all voices, or 0, for an editor that shows it. On any thread.
param_offset :: (instance: *Plugin_Instance, index: int) -> float64 #no_context {
    return from_bits(atomic_load(*instance.values[index].offset));
} @UseResult

#scope_module

// `value` plus `offset`, within the parameter's range. Neither is a NaN.
add_offset :: (param: *Param_Info, value: float64, offset: float64) -> float64 #no_context {
    if offset == 0 return value;
    v := value + offset;
    if v < param.min return param.min;
    if v > param.max return param.max;
    return v;
}

// Whether an event for these notes is for every note there is.
names_every_note :: (n: Plugin_Note) -> bool #no_context {
    return n.note_id < 0 && n.port < 0 && n.channel < 0 && n.key < 0;
}

// Writes what should be heard of parameter `index` to its field, and gives it. On the audio thread, or the main one while inactive.
apply_value :: (instance: *Plugin_Instance, index: int) -> float64 {
    param := instance.class.params[index];
    slot := *instance.values[index];
    heard := add_offset(*param, slot.base, from_bits(atomic_load(*slot.offset)));
    write_param(instance.user, param, heard);
    return heard;
}

// Takes every offset away, so the fields hold the values again. The author's hook hears of those that had one, as of any change.
clear_modulation :: (instance: *Plugin_Instance) {
    for * slot: instance.values {
        if !atomic_exchange(*slot.offset, 0) continue;
        heard := apply_value(instance, it_index);
        if instance.class.handle_event {
            e := Plugin_Event.{kind = .PARAM, param_index = cast(s32) it_index, value = heard};
            none: Process_Block;
            none.sample_rate = instance.sample_rate;
            none.instance = instance;
            instance.class.handle_event(instance.user, *e, *none);
        }
    }
}
