// Builds Resizing.clap and .vst3 beside this file. tests/features.jai runs them.
#import "audio-plugin/build";
#run build_plugin(.{source = "resizing.jai", name = "Resizing"});
