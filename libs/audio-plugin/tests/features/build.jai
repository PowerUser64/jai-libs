// Builds features.jai into Features.clap, .vst3 and .lv2, and on macOS .component, beside this file. tests/features.jai runs them.
#import "audio-plugin/build";
#run build_plugin(.{source = "features.jai", name = "Features"});
