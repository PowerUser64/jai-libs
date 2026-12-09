// Builds scales.jai into Scales.clap, .vst3, .lv2 and the VST 2 file, beside this file. tests/examples.jai runs them.
#import "audio-plugin/build";
#run build_plugin(.{source = "scales.jai", name = "Scales"});
