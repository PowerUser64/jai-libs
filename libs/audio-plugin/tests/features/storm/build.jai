// Builds Storm.clap and .vst3 beside this file. tests/features.jai runs them.
#import "audio-plugin/build";
#run build_plugin(.{source = "storm.jai", name = "Storm"});
