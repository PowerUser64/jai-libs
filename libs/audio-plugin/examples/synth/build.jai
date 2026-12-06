// Builds synth.jai into Synth.clap (and the VST 2 and, on macOS, AU builds), beside this file:
//   jaic examples/synth/build.jai -import_dir ..     (from libs/audio-plugin)
#import "audio-plugin/build";
#run build_plugin(.{source = "synth.jai", name = "Synth"});
