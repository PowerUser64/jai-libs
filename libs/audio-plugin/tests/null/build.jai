// Builds null.jai into Null.clap, beside this file, for the CI step that measures clap-validator's denormals test.
#import "audio-plugin/build";
#run build_plugin(.{source = "null.jai", name = "Null"});
