// Loaded by the code export_plugin writes, into the plugin's own program: VST3's exported procedures, and
// moduleinfo.json, written at compile time beside the library for build_plugin to put in the bundle.

__Audio_Plugin_Vst3 :: #import "audio-plugin/vst3";

#program_export "GetPluginFactory"
__audio_plugin_vst3_get_factory :: () -> *void #c_call { return __Audio_Plugin_Vst3.get_plugin_factory(__audio_plugin_class_c); }

// Each platform's module entry and exit. Hosts call them around everything else; they take what the platform gives
// (the library handle on Linux, the CFBundleRef on macOS), which the plugin doesn't need.
#if OS == .WINDOWS {
    #program_export "InitDll"
    __audio_plugin_vst3_init_dll :: () -> bool #c_call { return __Audio_Plugin_Vst3.module_entry(); }
    #program_export "ExitDll"
    __audio_plugin_vst3_exit_dll :: () -> bool #c_call { return __Audio_Plugin_Vst3.module_exit(); }
} else #if OS == .MACOS {
    #program_export "bundleEntry"
    __audio_plugin_vst3_bundle_entry :: (bundle: *void) -> bool #c_call { return __Audio_Plugin_Vst3.module_entry(); }
    #program_export "bundleExit"
    __audio_plugin_vst3_bundle_exit :: () -> bool #c_call { return __Audio_Plugin_Vst3.module_exit(); }
} else {
    #program_export "ModuleEntry"
    __audio_plugin_vst3_module_entry :: (library: *void) -> bool #c_call { return __Audio_Plugin_Vst3.module_entry(); }
    #program_export "ModuleExit"
    __audio_plugin_vst3_module_exit :: () -> bool #c_call { return __Audio_Plugin_Vst3.module_exit(); }
}

#run {
    __Compiler :: #import "Compiler";
    __File :: #import "File";
    __String :: #import "String";
    __Basic :: #import "Basic";
    o := __Compiler.get_build_options();
    name := o.output_executable_name;
    dot := __String.find_index_from_right(name, ".");
    if dot > 0 name.count = dot;
    path := ifx o.output_path then __Basic.tprint("%/moduleinfo.json", o.output_path) else "moduleinfo.json";
    __File.write_entire_file(path, __Audio_Plugin_Vst3.vst3_moduleinfo(__AUDIO_PLUGIN_TYPE.INFO, name));
}

#run __Audio_Plugin.note_exported_format("VST3");
