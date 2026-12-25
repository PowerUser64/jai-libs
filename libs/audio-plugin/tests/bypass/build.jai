// Builds bypass.jai into Bypass.clap, .vst3, .lv2 and on macOS Bypass.component, beside this file.
// tests/bypass.jai runs them.
#import "audio-plugin/build";
#run build_plugin(.{source = "bypass.jai", name = "Bypass"});
