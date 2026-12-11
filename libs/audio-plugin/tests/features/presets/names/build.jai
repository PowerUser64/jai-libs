// Builds names.jai into Names.clap, .vst3 and .lv2 beside this file. tests/presets.jai runs them, and CI reads the LV2
// presets with lilv (tools/lilv_presets.py).
#import "audio-plugin/build";
#run build_plugin(.{source = "names.jai", name = "Names"});
