// Loaded by the code export_plugin writes, into the plugin's own program, on macOS only: the AudioComponent factory
// that the .component's Info.plist names, and, at compile time, that Info.plist entry for build_plugin.

__Audio_Plugin_AU :: #import "audio-plugin/au";
__Audio_Plugin_Gui :: #import "audio-plugin/gui";

#program_export "AudioPluginAUFactory"
__audio_plugin_au_factory :: (description: *void) -> *void #c_call { return __Audio_Plugin_AU.factory(description, __audio_plugin_class_c); }

#run __Audio_Plugin_AU.write_component_entry(__AUDIO_PLUGIN_TYPE.INFO);
#run __Audio_Plugin.note_exported_format("AU");

// The AU editor's view factory class, as Objective-C metadata in this image: see audio-plugin/au/view.jai.
#program_export "jai_au_view_factory_version"
__audio_plugin_au_view_version :: (self: *void, _cmd: *void) -> u32 #c_call { return __Audio_Plugin_AU.factory_interface_version(self, _cmd); }

#program_export "jai_au_view_factory_view"
__audio_plugin_au_view :: (self: *void, _cmd: *void, unit: *void, size: __Audio_Plugin_Gui.NS_Size) -> *void #c_call { return __Audio_Plugin_AU.factory_view(self, _cmd, unit, size); }

// Jacket assembles the class's metadata with the module. The official compiler has no way to put data in a section of its choice,
// so there the same text goes through the system's assembler, and the linker gets the object. See view_factory_object.
#if #exists(BUILD_OS) {
    __AUDIO_PLUGIN_AU_VIEW_FACTORY :: #run __Audio_Plugin_AU.view_factory_asm(__AUDIO_PLUGIN_TYPE.INFO, "jai_au_view_factory_version", "jai_au_view_factory_view"); @Module_Asm
} else {
    #run {
        __Compiler :: #import "Compiler";
        object := __Audio_Plugin_AU.view_factory_object(__AUDIO_PLUGIN_TYPE.INFO, "jai_au_view_factory_version", "jai_au_view_factory_view");
        if object __Compiler.set_build_options_dc(.{append_linker_arguments = .[object]});
    }
}
