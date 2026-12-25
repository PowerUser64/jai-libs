// Builds sysex.jai into Sysex.clap, .vst3, .lv2 and on macOS Sysex.component, beside this file.
// tests/sysex.jai runs them.
#import "audio-plugin/build";
#run build_plugin(.{source = "sysex.jai", name = "Sysex"});
