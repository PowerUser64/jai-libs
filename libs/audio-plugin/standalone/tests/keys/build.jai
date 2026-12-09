// jaic standalone/tests/keys/build.jai -import_dir ..     (from libs/audio-plugin): the Keys program
#import "audio-plugin/build";
#run build_plugin(.{source = "keys.jai", name = "Keys"});
