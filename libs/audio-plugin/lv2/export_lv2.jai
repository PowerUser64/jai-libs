// Loaded by the code export_plugin writes, into the plugin's own program: LV2's entry procedures, `lv2_descriptor` and
// `lv2ui_descriptor`, and the bundle's Turtle, written at compile time beside the library for build_plugin to put in
// `<name>.lv2/`: manifest.ttl and `<name>.ttl`, from the same Plugin_Info and @Param list as the adapter serves.
//
// A plugin with `runtime_params` has parameters only its library knows, so its Turtle can't be written here: the
// library exports `audio_plugin_lv2_ttl`, which writes it, and build_plugin calls it after the build (LV2_RUNTIME.txt
// tells it to).

__Audio_Plugin_Lv2 :: #import "audio-plugin/lv2";

#program_export "lv2_descriptor"
__audio_plugin_lv2_descriptor :: (index: u32) -> *void #c_call { return __Audio_Plugin_Lv2.entry(index, __audio_plugin_class_c); }

#program_export "lv2ui_descriptor"
__audio_plugin_lv2ui_descriptor :: (index: u32) -> *void #c_call { return __Audio_Plugin_Lv2.ui_entry(index, __audio_plugin_class_c); }

// Only for a plugin with run-time parameters, so other plugins export nothing LV2 doesn't define (lv2lint checks):
// writes manifest.ttl and the plugin's .ttl into `folder` (a C string, ending in no separator), naming the library
// `binary`, from the class the library serves, run-time parameters and all. Returns false if a file can't be written.
#if #exists(__AUDIO_PLUGIN_TYPE.runtime_params) {
    #program_export "audio_plugin_lv2_ttl"
    __audio_plugin_lv2_ttl :: (folder: *u8, binary: *u8, name: *u8) -> bool #c_call {
        class := __audio_plugin_class_c();
        ok := false;
        __Audio_Plugin.with_main_context(#code {
            ok = __Audio_Plugin_Lv2.write_lv2_ttl(to_string(folder), class.info, class.params, class.latency != null, to_string(binary), to_string(name), class.presets);
        });
        return ok;
    }
}

#run {
    __Compiler :: #import "Compiler";
    __String :: #import "String";
    __Basic :: #import "Basic";
    __File :: #import "File";
    o := __Compiler.get_build_options();
    if o.output_type != .DYNAMIC_LIBRARY || !o.output_path return;
    // The library's file. The official compiler appends the ending itself, on every system, and Jacket on Windows only.
    binary := o.output_executable_name;
    #if OS == .WINDOWS binary = __Basic.tprint("%.dll", binary);
    #if !#exists(BUILD_OS) {
        #if OS == .MACOS binary = __Basic.tprint("%.dylib", binary);
        #if OS == .LINUX binary = __Basic.tprint("%.so", binary);
    }
    name := binary;
    dot := __String.find_index_from_right(name, ".");
    if dot > 0 name.count = dot;
    #if #exists(__AUDIO_PLUGIN_TYPE.runtime_params) {
        __File.write_entire_file(__Basic.tprint("%/LV2_RUNTIME.txt", o.output_path), binary);
    } else {
        params := __Audio_Plugin.collect_params(__AUDIO_PLUGIN_TYPE);
        presets: [] __Audio_Plugin.Preset_Info;
        #if #exists(__AUDIO_PLUGIN_TYPE.PRESETS) presets = __Audio_Plugin.collect_presets(__AUDIO_PLUGIN_TYPE);
        __Audio_Plugin_Lv2.write_lv2_ttl(o.output_path, __AUDIO_PLUGIN_TYPE.INFO, params, #exists(__AUDIO_PLUGIN_TYPE.latency), binary, name, presets);
    }
}

#run __Audio_Plugin.note_exported_format("LV2");
