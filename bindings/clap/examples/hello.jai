// Prints the CLAP version and a few of its ids and layouts. A plugin built in Jai is in libs/audio-plugin.
#import "Basic";
#import "clap";
C :: #import "clap/c";

main :: () {
    print("CLAP %\n", CLAP_VERSION_TEXT);
    print("plugin factory id: %\n", C.CLAP_PLUGIN_FACTORY_ID);
    print("extensions: %, %, %\n", C.CLAP_EXT_PARAMS, C.CLAP_EXT_AUDIO_PORTS, C.CLAP_EXT_STATE);
    print("clap_plugin is % bytes, clap_event_param_value %\n", size_of(C.clap_plugin), size_of(C.clap_event_param_value));
    assert(clap_version_is_compatible(clap_header_version()));
}
