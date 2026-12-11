// A plugin with factory presets, for tests/presets.jai and each format's validator. Its output is its input times an
// amplitude it works out only in its `event` hook and at activation, as a filter caches coefficients, so a preset that
// skipped the hook would be heard. Its parameters have each kind a preset can set, a group, and two it can't.
#import "Basic";
#import "Math";
#import "audio-plugin";

Presets_Mode :: enum s32 { SOFT; HARD; FOLDED; }

Presets_Band :: struct {
    level: float = 0.5; @Param(min=0,max=1)
}

Presets :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.audio-plugin.presets", name = "Presets", vendor = "jai-libs", version = "0.1.0"};

    gain_db: float = 0;     @Param(name=Gain,min=-60,max=24,unit=dB)
    mode: Presets_Mode;     @Param
    steps: s32 = 4;         @Param(min=0,max=16)
    bright := false;        @Param
    bands: [2] Presets_Band; @Param_Group(name=Band)
    meter: float;           @Param(readonly,min=0,max=4)
    bypass := false;        @Param(bypass)

    PRESETS :: Plugin_Preset(Presets).[
        .{"Init", .{}},
        .{"Half", .{gain_db = -6.0206, mode = .HARD}},
        .{"Bright Band", .{steps = 9, bright = true, bands = .[.{level = 0.25}, .{level = 1}]}},
        .{"Quiet", .{gain_db = -20, mode = .FOLDED, steps = 16}},
    ];

    amplitude: float = 1;
    heard: s64;

    activate :: (using p: *Presets, sample_rate: float64, max_frames: int) {
        amplitude = db_to_amplitude(gain_db);
    }
    event :: (using p: *Presets, e: *Plugin_Event) {
        if e.kind != .PARAM return;
        heard += 1;
        amplitude = db_to_amplitude(gain_db);
    }
    process :: (using p: *Presets, block: *Process_Block) {
        for c: 0..block.outputs.count - 1 {
            for i: 0..block.frames - 1 block.outputs[c][i] = block.inputs[c][i] * ifx bypass then 1.0 else amplitude;
        }
        if block.frames && block.outputs.count meter = abs(block.outputs[0][block.frames - 1]);
    }
}

#insert #run export_plugin(Presets, .{formats = .[.CLAP, .VST3, .LV2, .AU]});
