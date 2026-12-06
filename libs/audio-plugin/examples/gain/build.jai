// Builds gain.jai into Gain.clap, beside this file:
//   jaic examples/gain/build.jai -import_dir ..     (from libs/audio-plugin)
#import "audio-plugin/build";
#run build_plugin(.{source = "gain.jai", name = "Gain"});
