// Builds probe.jai into Probe.clap, beside this file. tests/clap.jai runs it.
#import "audio-plugin/build";
#run build_plugin(.{source = "probe.jai", name = "Probe"});
