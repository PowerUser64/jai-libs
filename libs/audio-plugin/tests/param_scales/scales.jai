// A plugin for tests of parameter scales: one parameter of each scale, and it writes two of them to its outputs (left
// is `amount`, the skew; right is `shape`, the exp), so a test can read what the audio thread received.
#import "Basic";
#import "audio-plugin";

Scales :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.scales",
        name = "Scales",
        vendor = "jai-libs",
        version = "0.1.0",
        features = .["utility", "stereo"],
        vst2_id = "JlSc",
    };

    cutoff: float = 1000;   @Param(min=20,max=20000,unit=Hz,scale=log)
    amount: float = 1;      @Param(min=0,max=10,centre=1)
    shape: float = 0.5;     @Param(min=0,max=1,scale=exp)
    mix: float = 0.5;       @Param(min=0,max=1)

    process :: (using s: *Scales, block: *Process_Block) {
        for i: 0..block.frames - 1 {
            block.outputs[0][i] = amount;
            block.outputs[1][i] = shape;
        }
    }
}

#insert #run export_plugin(Scales, .{formats = .[.CLAP, .VST3, .VST2, .LV2]});
