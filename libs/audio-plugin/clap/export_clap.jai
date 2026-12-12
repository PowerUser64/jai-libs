// Loaded by the code export_plugin writes, into the plugin's own program: CLAP's entry procedures, and `clap_entry`.

__Audio_Plugin_Clap :: #import "audio-plugin/clap";

// `clap_entry` is data: a version and three procedures, which a host finds by name with dlsym, CFBundleGetDataPointerForName
// or GetProcAddress. The compilers need two forms, and `BUILD_OS`, which only Jacket has, tells them apart:
// - Jacket accepts #program_export on a variable and exports nothing, so there it's module assembly that points to three
//   exported procedures: see audio-plugin/exported_data.jai;
// - the official compiler exports a variable. A constant (`::`) is exported with its procedures null.
#if #exists(BUILD_OS) {
    #program_export "audio_plugin_clap_init"
    __audio_plugin_clap_init :: (path: *u8) -> bool #c_call { return __Audio_Plugin_Clap.entry_init(path, __audio_plugin_class_c); }

    #program_export "audio_plugin_clap_deinit"
    __audio_plugin_clap_deinit :: () #c_call { __Audio_Plugin_Clap.entry_deinit(); }

    #program_export "audio_plugin_clap_get_factory"
    __audio_plugin_clap_get_factory :: (id: *u8) -> *void #c_call { return __Audio_Plugin_Clap.entry_get_factory(id); }

    __AUDIO_PLUGIN_CLAP_ENTRY :: #run __Audio_Plugin_Clap.clap_entry_asm("audio_plugin_clap_init", "audio_plugin_clap_deinit", "audio_plugin_clap_get_factory"); @Module_Asm
} else {
    __audio_plugin_clap_init :: (path: *u8) -> bool #c_call { return __Audio_Plugin_Clap.entry_init(path, __audio_plugin_class_c); }
    __audio_plugin_clap_deinit :: () #c_call { __Audio_Plugin_Clap.entry_deinit(); }
    __audio_plugin_clap_get_factory :: (id: *u8) -> *void #c_call { return __Audio_Plugin_Clap.entry_get_factory(id); }

    #program_export
    clap_entry := __Audio_Plugin_Clap.C.clap_plugin_entry.{
        clap_version = .{__Audio_Plugin_Clap.C.CLAP_VERSION_MAJOR, __Audio_Plugin_Clap.C.CLAP_VERSION_MINOR, __Audio_Plugin_Clap.C.CLAP_VERSION_REVISION},
        init = __audio_plugin_clap_init,
        deinit = __audio_plugin_clap_deinit,
        get_factory = __audio_plugin_clap_get_factory,
    };
}

#run __Audio_Plugin.note_exported_format("CLAP");
