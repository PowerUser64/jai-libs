// Builds reverb.jai into Reverb.clap (and the VST 2 and, on macOS, AU builds), beside this file:
//   jaic examples/faust_reverb/build.jai -import_dir ..     (from libs/audio-plugin)
// Needs only Jacket and a linker: the Faust DSP is already compiled, in faust/lib/.
#import "audio-plugin/build";
#run build_plugin(.{source = "reverb.jai", name = "Reverb"});
