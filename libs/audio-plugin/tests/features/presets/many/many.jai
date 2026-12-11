// A plugin with 450 parameters, and presets made by a procedure at compile time, as a literal that long wouldn't be
// written by hand. tests/presets.jai runs it.
#import "Basic";
#import "audio-plugin";

Many_Trio :: struct {
    a: float = 0.5; @Param(min=0,max=1)
    b: float = 0.5; @Param(min=0,max=1)
    c: float = 0.5; @Param(min=0,max=1)
}

Many :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.audio-plugin.many", name = "Many", vendor = "jai-libs", version = "0.1.0"};
    trios: [150] Many_Trio; @Param_Group(name=T)

    PRESETS :: #run make_presets();
    make_presets :: () -> [] Plugin_Preset(Many) {
        result := NewArray(3, Plugin_Preset(Many));
        result[0].name = "Quarter";
        result[1].name = "Three Quarters";
        result[2].name = "Ramp";
        for 0..149 {
            result[0].values.trios[it] = .{0.25, 0.25, 0.25};
            result[1].values.trios[it] = .{0.75, 0.75, 0.75};
            // Sample i of the ramp is i / 150 for a, and b and c go with it.
            r := cast(float) it / 150;
            result[2].values.trios[it] = .{r, r, r};
        }
        return result;
    }

    sum: float;
    event :: (using m: *Many, e: *Plugin_Event) {
        if e.kind == .PARAM sum += 1;
    }
    process :: (using m: *Many, block: *Process_Block) {
        for c: 0..block.outputs.count - 1 for i: 0..block.frames - 1 block.outputs[c][i] = block.inputs[c][i] * trios[0].a;
    }
}

#insert #run export_plugin(Many, .{formats = .[.CLAP, .VST3, .AU]});
