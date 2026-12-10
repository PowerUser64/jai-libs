// Builds Clash.vst3 beside this file. tests/features.jai checks it doesn't load.
#import "audio-plugin/build";
#run build_plugin(.{source = "clash.jai", name = "Clash"});
