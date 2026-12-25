// audio-plugin: audio plugins written in Jai, for any plugin format, from one struct and one `process` procedure.
//
// The core here knows no plugin format. It's modelled on CLAP: a plugin has a descriptor, parameters, audio ports,
// events with sample offsets, and a state it saves and loads. A format adapter, such as `audio-plugin/clap`, turns one
// format's calls into calls on this core. The adapter interface is [Plugin_Class] and the procedures that take a
// [Plugin_Instance]; GUIDE.md describes it.
//
// An author writes a struct whose fields marked `@Param` are its parameters, with a `process` procedure inside it:
//
// ```jai,ignore
// #import "audio-plugin";
//
// Gain :: struct {
//     gain_db: float = 0; @Param(name=Gain,min=-60,max=24,unit=dB)
//
//     process :: (using gain: *Gain, block: *Process_Block) {
//         amplitude := db_to_amplitude(gain_db);
//         for channel: 0..block.outputs.count - 1 {
//             for i: 0..block.frames - 1  block.outputs[channel][i] = block.inputs[channel][i] * amplitude;
//         }
//     }
// }
//
// #insert export_plugin(Gain, .{id = "org.example.gain", name = "Gain", vendor = "Example"}, .{formats = .[.CLAP]});
// ```
//
// and builds it with `audio-plugin/build` into a `.clap`. See examples/gain.
//
// Threads: `process` and the event hook run on the host's audio thread, with `context.allocator` set to an allocator
// that stops the plugin loudly if anything allocates (see [Audio_Allocation_Policy]). Everything else runs on the host's
// main thread. Parameter values cross between the two atomically, so neither ever sees half a value.
//
// Memory: instances, and the copies of the descriptor's text that adapters make, come from the default heap, not
// `context.allocator`, since they live across many host calls.

#import "Basic";
#import "String";
#import "Math";
#import "Atomics";

#load "params.jai";
#load "events.jai";
#load "state.jai";
#load "allocator.jai";
#load "instance.jai";
#load "modulation.jai";
#load "presets.jai";
#load "export.jai";
#load "exported_data.jai";

// The decibel helpers and the floating-point mode live in dsp (libs/dsp), and are re-exported here, so a plugin can
// use them without importing dsp. Importing dsp as well is fine: they're the same procedures.
#scope_module
Dsp :: #import "dsp";
#scope_export
using,only(db_to_amplitude, amplitude_to_db, float_mode, set_float_mode, FLUSH_TO_ZERO_FLAGS) Dsp;

// The bits of [float_mode] that flush denormals to zero, which each audio-thread block sets: dsp's
// FLUSH_TO_ZERO_FLAGS.
AUDIO_FLOAT_FLAGS :: FLUSH_TO_ZERO_FLAGS;

// What kind of plugin this is, which hosts use to sort plugins into menus.
Plugin_Kind :: enum u8 {
    EFFECT;         // audio in, audio out
    INSTRUMENT;     // notes in, audio out
    NOTE_EFFECT;    // notes in, notes out
    ANALYZER;       // audio in, nothing changed
}

// Who made the plugin and what it is: the descriptor every format shows its host. Only `id`, `name` and `vendor` are
// required. Fields added later get defaults, so an author's literal keeps compiling.
Plugin_Info :: struct {
    id: string;                 // unique and stable, in reverse-domain form: "org.example.gain"
    name: string;
    vendor: string;
    version := "1.0.0";
    description: string;
    url: string;
    manual_url: string;
    support_url: string;
    kind := Plugin_Kind.EFFECT;
    features: [] string;        // more of CLAP's feature words, after the one `kind` gives: "utility", "stereo", "delay"
    audio_inputs: s32 = 2;      // channels of the main audio input; 0 for none
    audio_outputs: s32 = 2;     // channels of the main audio output; 0 for none
    note_input := false;        // takes notes and MIDI; always true for an INSTRUMENT or NOTE_EFFECT
    note_output := false;       // sends notes and MIDI
    state_version: u32 = 1;     // raise when a saved state's meaning changes; older states still load (see migrate_state in STATE_AND_PRESETS.md)
    sidechain_inputs: s32 = 0;  // channels of a second, optional audio input: a compressor's key, say; see [Process_Block.sidechain]
    midi_controllers := false;  // wants MIDI controllers, pitch bend and channel pressure in VST3 too, as hidden parameters mapped to MIDI (see VST3 in FORMATS.md)
    vst3_class_id: string;      // VST3's class id, 32 hex digits; default: made from `id` (see audio-plugin/vst3)
    tail_seconds: float64;      // how long the output goes on after the input falls silent, as a reverb's does; -1 for ever
    lv2_uri: string;            // LV2's plugin URI; default: made from `id` (see audio-plugin/lv2)
}

// [Plugin_Info.tail_seconds] in samples, as the formats report it: 0 for none, 0xFFFF_FFFF for ever.
tail_samples :: (info: Plugin_Info, sample_rate: float64) -> u32 #no_context {
    if info.tail_seconds < 0 return 0xFFFF_FFFF;
    samples := info.tail_seconds * sample_rate + 0.5;
    if samples >= 0xFFFF_FFFF return 0xFFFF_FFFF;
    return cast(u32) samples;
}

// The most channels a port may have.
MAX_CHANNELS :: 32;

// One stretch of audio to process, on the audio thread. `inputs` and `outputs` hold one slice per channel of the main
// ports, each `frames` long, valid until `process` returns. An input and output channel may be the same memory, so
// read a sample before writing its place. With events in a host's block, `process` is called once for each stretch
// between them, so an event always takes effect at its own sample.
Process_Block :: struct {
    frames: int;
    inputs: [] [] float;
    outputs: [] [] float;
    sample_rate: float64;
    offset: int;                // where this stretch starts in the host's block
    steady_time: s64 = -1;      // the host's sample count at the start of this stretch, or -1 if it gives none

    output: *Event_Output;      // where [send_event] goes; null if the host takes no events back

    // A second audio input, when Plugin_Info.sidechain_inputs says so: one slice per channel, `frames` long. Silence
    // while the host connects nothing to it, which `sidechain_connected` tells apart from a silent key.
    sidechain: [] [] float;
    sidechain_connected: bool;

    transport: Plugin_Transport;       // the host's tempo and song position, at this stretch's first sample
    instance: *Plugin_Instance; // for [report_latency]

    // The host renders without a listener waiting, such as an export: CLAP's render mode, VST3's kOffline, LV2's
    // freewheeling port. A plugin may then take more time, for a better sound. See Offline rendering in GUIDE.md.
    offline: bool;
    // The host or the user asks for the plugin to be bypassed: its `@Param(bypass)` is on, or an LV2 host turned it off.
    // The core passes the input through by itself (see Bypass in GUIDE.md); only a plugin with `HANDLES_BYPASS :: true;`
    // has `process` called while it's so.
    bypassed: bool;
    host: *Plugin_Host;         // who loaded the plugin, as far as the format says. Never null in a block the core gives
}

// The host, as its format names it: CLAP's `clap_host` and VST3's IHostApplication::getName. Empty where the format
// says nothing: LV2, Audio Units, and a VST3 host that gives no IHostApplication. For reading only; the text lasts as
// long as the instance. Known from the first block on: in `setup`, VST3 hasn't said yet.
Plugin_Host :: struct {
    format: string;     // "CLAP", "VST3", "LV2"; empty for Audio Units and the standalone program
    name: string;       // "Bitwig Studio"
    version: string;    // CLAP's; VST3 has none
    vendor: string;     // CLAP's
    url: string;        // CLAP's
}

// Where the host's timeline is. A host that says nothing leaves `known` false and everything else zero, as does LV2,
// whose adapter doesn't read it yet. `has_...` says which parts the host gave.
Plugin_Transport :: struct {
    known: bool;                // the host gave a transport at all, for this block
    playing: bool;
    recording: bool;
    looping: bool;
    has_tempo: bool;
    has_beats: bool;            // `beats`
    has_bar: bool;              // `bar_start`
    has_loop: bool;             // `loop_start` and `loop_end`
    has_seconds: bool;
    has_time_signature: bool;
    tempo: float64;             // beats per minute
    beats: float64;             // quarter notes from the song's start, at this stretch's first sample, moving with `process` when playing
    seconds: float64;           // seconds from the song's start, likewise
    bar_start: float64;         // the beat the current bar began on, in quarter notes
    loop_start: float64;        // in quarter notes
    loop_end: float64;
    numerator: s32;             // time signature, such as 6 and 8
    denominator: s32;
}

// The beat at sample `i` of this stretch, from [Plugin_Transport.beats] and its tempo: how an arpeggiator or a synced LFO
// finds a sample's place. Ignores a loop's wrap and tempo changes within the block.
beat_at :: (block: *Process_Block, i: int) -> float64 #no_context {
    t := *block.transport;
    if !t.playing return t.beats;
    return t.beats + i * t.tempo / (60 * block.sample_rate);
}

// Sends an event to the host from `process`, or from an `event` hook that takes the block, at sample `time` of this
// stretch (in the hook, that's the event's own sample). Returns false if the host can take no more, or takes no events
// at all. A SYSEX's bytes are copied first, so they needn't outlast the call; false if they aren't one whole message
// (see [is_sysex]) or don't fit in what's left of MAX_SYSEX_BYTES_PER_BLOCK.
send_event :: (block: *Process_Block, event: Plugin_Event, time := 0) -> bool {
    if !block.output || !block.output.push return false;
    sent := event;
    sent.time = cast(s32) (block.offset + time);
    if sent.kind == .SYSEX {
        instance := block.instance;
        if !instance || !is_sysex(sent.sysex) || sent.sysex.count > instance.sysex_out.count - instance.sysex_used return false;
        copy: [] u8 = .{sent.sysex.count, instance.sysex_out.data + instance.sysex_used};
        memcpy(copy.data, sent.sysex.data, copy.count);
        instance.sysex_used += copy.count;
        sent.sysex = copy;
        if block.output.push(block.output.data, *sent) return true;
        instance.sysex_used -= copy.count;     // not taken: its room is free again
        return false;
    }
    return block.output.push(block.output.data, *sent);
}

// Tells the host the plugin's latency is now `samples`, from `process` or an `event` hook: after a window size or a
// lookahead changed, say. `latency` must then give the same number, since it's asked again when the host restarts the
// plugin to compensate. Without a `latency` procedure it does nothing: such a plugin has told hosts it has none. See
// Latency in GUIDE.md for what each format does.
report_latency :: (block: *Process_Block, samples: int) {
    if block.instance && block.instance.class.latency atomic_store(*block.instance.pending_latency, cast(s64) samples);
}

// ln 10. Kept for code that used it; dsp does its own decibel arithmetic.
LN10 :: 2.302585092994045684;
