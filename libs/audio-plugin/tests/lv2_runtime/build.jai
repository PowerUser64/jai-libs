// Builds runtime.jai into Runtime.lv2, beside this file. tests/lv2.jai runs it.
#import "audio-plugin/build";
#run build_plugin(.{source = "runtime.jai", name = "Runtime"});
