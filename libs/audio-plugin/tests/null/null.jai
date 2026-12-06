// A plugin for one measurement: it writes silence and never reads its input, so whatever time clap-validator's
// process-audio-denormals test measures with it is the validator's own. See the README's section on that test.
#import "audio-plugin";

Null :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.audio-plugin.null", name = "Null", vendor = "jai-libs", features = .["utility"]};

    process :: (n: *Null, block: *Process_Block) {
        for c: 0..block.outputs.count - 1 for i: 0..block.frames - 1 block.outputs[c][i] = 0;
    }
}

#insert #run export_plugin(Null, .{formats = .[.CLAP]});
