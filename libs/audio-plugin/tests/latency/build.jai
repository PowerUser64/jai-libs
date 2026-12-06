// Builds delay.jai into Delay.clap, .vst3, the VST 2 file and on macOS Delay.component, beside this file.
// tests/latency.jai runs them.
#import "audio-plugin/build";
#run build_plugin(.{source = "delay.jai", name = "Delay"});
