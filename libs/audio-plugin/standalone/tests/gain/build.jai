// jaic standalone/tests/gain/build.jai -import_dir ..     (from libs/audio-plugin): Gain.clap and the Gain program
#import "audio-plugin/build";
#run build_plugin(.{source = "gain.jai", name = "Gain"});
