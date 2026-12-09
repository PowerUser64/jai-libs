// The gain example's plugin, exported as CLAP and as a standalone program, for tests/standalone.jai.
#import "audio-plugin";

Gain :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.standalone-gain",
        name = "Standalone Gain",
        vendor = "jai-libs",
        features = .["utility", "stereo"],
    };

    gain_db: float = 0; @Param(name=Gain,min=-60,max=24,unit=dB)

    process :: (using gain: *Gain, block: *Process_Block) {
        amplitude := db_to_amplitude(gain_db);
        for channel: 0..block.outputs.count - 1 {
            input := block.inputs[channel];
            output := block.outputs[channel];
            for i: 0..block.frames - 1  output[i] = input[i] * amplitude;
        }
    }
}

#insert #run export_plugin(Gain, .{formats = .[.CLAP, .STANDALONE]});
