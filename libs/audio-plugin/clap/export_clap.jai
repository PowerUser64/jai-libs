// Loaded by the code export_plugin writes, into the plugin's own program: CLAP's entry procedures, and `clap_entry`.

__Audio_Plugin_Clap :: #import "audio-plugin/clap";

#program_export "audio_plugin_clap_init"
__audio_plugin_clap_init :: (path: *u8) -> bool #c_call { return __Audio_Plugin_Clap.entry_init(path, __audio_plugin_class_c); }

#program_export "audio_plugin_clap_deinit"
__audio_plugin_clap_deinit :: () #c_call { __Audio_Plugin_Clap.entry_deinit(); }

#program_export "audio_plugin_clap_get_factory"
__audio_plugin_clap_get_factory :: (id: *u8) -> *void #c_call { return __Audio_Plugin_Clap.entry_get_factory(id); }

// clap_entry is data, which #program_export can't export: see audio-plugin/exported_data.jai.
__AUDIO_PLUGIN_CLAP_ENTRY :: #run __Audio_Plugin_Clap.clap_entry_asm("audio_plugin_clap_init", "audio_plugin_clap_deinit", "audio_plugin_clap_get_factory"); @Module_Asm

#run __Audio_Plugin.note_exported_format("CLAP");
