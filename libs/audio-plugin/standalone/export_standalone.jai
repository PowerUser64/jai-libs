// Loaded by the code export_plugin writes, into the plugin's own program, when it's compiled as an executable with
// .STANDALONE among its formats: the program's `main`, which runs the plugin on the audio devices. See
// audio-plugin/standalone.

__Audio_Plugin_Standalone :: #import "audio-plugin/standalone";

main :: () {
    __Audio_Plugin_Standalone.standalone_main(__audio_plugin_class());
}
