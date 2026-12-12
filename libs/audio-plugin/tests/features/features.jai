// A plugin for tests of what a host gives beyond audio and parameters, which it shows on its outputs and in `readonly`
// parameters, so each format's adapter can be checked from outside it:
// - output 0 is the main input times `gain`, worked out only in the `event` hook, so a change that doesn't reach the
//   hook leaves the old gain;
// - output 1 is the sidechain input's first channel, or -1 while no sidechain is connected; with `showing` at 1, its first
//   samples are instead the transport's beats, tempo, numerator, playing, the beat of sample 4800, its bar's start,
//   the end of its loop, if it's looping, and its seconds, or -1 without them;
// - `beats`, `tempo`, `numerator` and `playing` are readonly parameters showing the transport at the block's first
//   sample, and `peak` the highest input of the last stretch;
// - a note on is answered at once from the hook, a fifth higher, and MIDI comes back unchanged the same way;
// - `path` isn't a parameter: `save_state` writes it, and `load_state` reads it back.
#import "Basic";
#import "audio-plugin";

Band :: struct {
    level: float = 0.25; @Param(min=0,max=1)
    on := true;          @Param
}

Features :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.features",
        name = "Features",
        vendor = "jai-libs",
        version = "0.1.0",
        note_input = true,
        note_output = true,
        audio_inputs = 2,
        audio_outputs = 2,
        sidechain_inputs = 1,
        midi_controllers = true,
        state_version = 2,
    };

    gain: float = 1;        @Param(min=0,max=4)
    showing: s32 = 0;       @Param(name=Show,min=0,max=2)
    lookahead: s32 = 16;    @Param(min=0,max=4096,unit=samples)
    fine: float = 0;        @Param(min=-1,max=1,group=Trim,digits=3)
    bands: [2] Band;        @Param_Group(name=Band)
    peak: float = 0;        @Param(readonly,min=0,max=4,digits=3)
    beats: float64 = 0;     @Param(readonly,min=0,max=100000,digits=3)
    tempo: float64 = 0;     @Param(readonly,min=0,max=1000,digits=3)
    numerator: s32 = 0;     @Param(readonly,min=0,max=64)
    playing := false;       @Param(readonly)

    cached_gain: float = 1;
    path: [64] u8;
    path_count: int;

    event :: (using f: *Features, e: *Plugin_Event, block: *Process_Block) {
        if e.kind == {
            case .PARAM;
                cached_gain = gain;
                report_latency(block, lookahead);
            case .NOTE_ON;
                fifth := e.*;
                fifth.note.key += 7;
                send_event(block, fifth);
            case .MIDI;    send_event(block, e.*);
        }
    }

    process :: (using f: *Features, block: *Process_Block) {
        if block.offset == 0 {
            beats = block.transport.beats;
            tempo = block.transport.tempo;
            numerator = block.transport.numerator;
            playing = block.transport.playing;
        }
        top: float = 0;
        for i: 0..block.frames - 1 {
            x := block.inputs[0][i];
            if x > top top = x;
            block.outputs[0][i] = x * cached_gain;
            block.outputs[1][i] = ifx block.sidechain_connected then block.sidechain[0][i] else -1;
        }
        // 2: each stretch's samples show its beats.
        if showing == 2 for i: 0..block.frames - 1 block.outputs[1][i] = cast(float) block.transport.beats;
        if showing == 1 && block.offset == 0 && block.frames >= 8 {
            block.outputs[1][0] = cast(float) block.transport.beats;
            block.outputs[1][1] = cast(float) block.transport.tempo;
            block.outputs[1][2] = cast(float) block.transport.numerator;
            block.outputs[1][3] = ifx block.transport.playing then 1.0 else 0.0;
            block.outputs[1][4] = cast(float) beat_at(block, 4800);
            block.outputs[1][5] = cast(float) block.transport.bar_start;
            block.outputs[1][6] = ifx block.transport.looping then cast(float) block.transport.loop_end else 0.0;
            block.outputs[1][7] = ifx block.transport.has_seconds then cast(float) block.transport.seconds else -1;
        }
        peak = top;
    }

    latency :: (using f: *Features, sample_rate: float64) -> int { return lookahead; }

    save_state :: (using f: *Features, out: *[..] u8) {
        array_add(out, ..array_view(path, 0, path_count));
    }

    load_state :: (using f: *Features, bytes: [] u8, version: u32) -> error: string {
        if bytes.count > path.count return "the path is too long";
        if bytes.count && bytes[0] == #char "!" return "this one is refused";
        memcpy(path.data, bytes.data, bytes.count);
        path_count = bytes.count;
        return "";
    }

    // Version 1 had `drive`, from 0 to 100; this one has `gain`, from 0 to 4.
    migrate_state :: (version: u32, saved: *Plugin_Saved_State) {
        drive, found := saved_value(saved, "drive");
        if found set_saved_value(saved, "gain", drive / 25);
    }
}

#insert #run export_plugin(Features, .{formats = .[.CLAP, .VST3, .LV2, .AU]});
