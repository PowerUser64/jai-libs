// Loaded by the code export_plugin writes, into the plugin's own program, on macOS only: the AudioComponent factory
// that the .component's Info.plist names, and, at compile time, that Info.plist entry for build_plugin.

__Audio_Plugin_AU :: #import "audio-plugin/au";

#program_export "AudioPluginAUFactory"
__audio_plugin_au_factory :: (description: *void) -> *void #c_call { return __Audio_Plugin_AU.factory(description, __audio_plugin_class_c); }

#run __Audio_Plugin_AU.write_component_entry(__AUDIO_PLUGIN_TYPE.INFO);
#run __Audio_Plugin.note_exported_format("AU");
