// Builds scales.jai into Scales.clap, .vst3 and .lv2, beside this file. tests/examples.jai runs them.
#import "audio-plugin/build";
#run build_plugin(.{source = "scales.jai", name = "Scales"});
