// Builds many.jai into Many.clap and .vst3 and, on macOS, .component beside this file. tests/presets.jai runs them.
#import "audio-plugin/build";
#run build_plugin(.{source = "many.jai", name = "Many"});
