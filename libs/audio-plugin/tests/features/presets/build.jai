// Builds presets.jai into Presets.clap, .vst3, .lv2 and, on macOS, .component beside this file. tests/presets.jai runs them.
#import "audio-plugin/build";
#run build_plugin(.{source = "presets.jai", name = "Presets"});
