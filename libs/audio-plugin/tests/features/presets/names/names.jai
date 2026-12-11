// Presets with names a URI or Turtle must take care over, and values that only read back as the same float with 9
// significant digits (0.104274996, 15903.7705 and 0.000121967656 aren't the same floats to 8), for tests/presets.jai
// and lilv. "A B" and "A%20B" must be two presets with two URIs. The parameters' defaults and ranges are such values
// too. `third` starts at its max and `low_end` at its min; "Back\slash" sets `third` to its max
// and "a/b" `low_end` to its min, and "Hash#tag" each to the other end.
#import "Basic";
#import "audio-plugin";

Names_Mode :: enum s32 { A; B; C; }

Names :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.audio-plugin.names", name = "Names", vendor = "jai-libs", version = "0.1.0"};

    tiny: float = 0.5;              @Param(min=0,max=1)
    small: float = 0.00012345678;   @Param(min=0.00000012345678,max=0.5)
    cutoff: float = 1000;           @Param(min=20,max=20000,unit=Hz)
    mode: Names_Mode;               @Param
    big: s32 = 0;                   @Param(min=-100000,max=100000)
    third: float = 0.33333334;      @Param(min=0,max=0.33333334)     // a float holds 0.3333333433, above 0.33333334
    low_end: float = 0.7;           @Param(min=0.7,max=1)            // and 0.6999999881, below 0.7

    PRESETS :: Plugin_Preset(Names).[
        .{"A B", .{tiny = 0.1}},
        .{"A%20B", .{tiny = 0.2}},
        .{"Café ✓", .{tiny = 0.00012345678, small = cast(float) 0.000121967656}},
        .{"Quote \"x\"", .{tiny = 0.000003141, small = 0.00000012345678}},
        .{"Back\\slash", .{cutoff = 20, small = 0.33333334, third = 0.33333334}},   // at the end of its range
        .{"Hash#tag", .{cutoff = 20000, mode = .C, tiny = cast(float) 0.104274996, third = 0, low_end = 1}},
        .{"Tab\there", .{big = -99999, tiny = 0.00000098765432, cutoff = cast(float) 15903.7705}},
        .{"New\nline", .{mode = .B, cutoff = 123.456}},
        .{"a/b", .{cutoff = 19999.998, tiny = 0.99999994, low_end = 0.7}},   // at the start of its range
    ];

    process :: (p: *Names, block: *Process_Block) {
        for c: 0..block.outputs.count - 1 for i: 0..block.frames - 1 block.outputs[c][i] = block.inputs[c][i] * p.tiny;
    }
}

#insert #run export_plugin(Names, .{formats = .[.CLAP, .VST3, .LV2]});
