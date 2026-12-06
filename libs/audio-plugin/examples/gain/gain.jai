// A gain plugin: one parameter, in decibels, applied to every channel.
#import "audio-plugin";

Gain :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.gain",
        name = "Jai Gain",
        vendor = "jai-libs",
        version = "1.0.0",
        description = "Changes the level of a stereo signal",
        url = "https://github.com/PowerUser64/jai-libs",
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

#insert #run export_plugin(Gain, .{formats = .[.CLAP, .VST3, .VST2, .AU, .LV2]});
