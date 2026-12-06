// Loaded by the code export_plugin writes, into the plugin's own program, after `__AUDIO_PLUGIN_TYPE :: <the type>;`.
// Builds the plugin's Plugin_Class, the format-neutral description every adapter uses.

#assert(#exists(__AUDIO_PLUGIN_TYPE.INFO), "audio-plugin.export_plugin: the plugin needs INFO :: Plugin_Info.{id = ..., name = ..., vendor = ...}; inside its struct");
#assert(#exists(__AUDIO_PLUGIN_TYPE.process), "audio-plugin.export_plugin: the plugin needs process :: (plugin: *T, block: *Process_Block) inside its struct");

__Audio_Plugin :: #import "audio-plugin";

__audio_plugin_class_storage: __Audio_Plugin.Plugin_Class;

__audio_plugin_class :: () -> *__Audio_Plugin.Plugin_Class {
    c := *__audio_plugin_class_storage;
    if !c.create c.* = __Audio_Plugin.make_plugin_class(__AUDIO_PLUGIN_TYPE);
    return c;
}

__audio_plugin_class_c :: () -> *__Audio_Plugin.Plugin_Class #c_call {
    __context: #Context;
    push_context __context { return __audio_plugin_class(); }
}
