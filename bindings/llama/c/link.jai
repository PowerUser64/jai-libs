// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// llama.cpp runs on ggml, which is the ggml binding's, beside this one, shared with the whisper binding: one ggml per
// program. On macOS and Windows that archive is linked here, always; their linkers find symbols in any archive on the
// line. GNU ld doesn't (it resolves an archive's references only against what comes after it), so on Linux this archive
// carries a copy of the ggml archive's one object, which ld takes from here only if no other archive already gave it
// ggml (see ../ggml/tools/native.jai).
// `,no_dll` keeps compile-time code from silently loading a system libllama; `#run` can't call into llama.cpp.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";
#import "String";

#run {
    options := get_build_options();
    if options.os_target != OS || options.cpu_target != CPU return;
    #if OS == .LINUX && CPU == .X64 path := "lib/linux-x64/libllama.a";
    else #if OS == .LINUX && CPU == .ARM64 path := "lib/linux-arm64/libllama.a";
    else #if OS == .MACOS && CPU == .ARM64 path := "lib/macos-arm64/libllama.a";
    else #if OS == .MACOS && CPU == .X64 path := "lib/macos-x64/libllama.a";
    else #if OS == .WINDOWS && CPU == .X64 path := "lib/windows-x64/llama.lib";
    else return;
    if !file_exists(tprint("%../%", #filepath, path)) {
        compiler_report(tprint("llama: the archive % isn't here. A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../../../build.jai\" -interp -- libs llama", path, #filepath));
    }
    #if OS != .LINUX {
        ggml := tprint("%../../ggml/%", #filepath, replace(path, "llama", "ggml"));
        if !file_exists(ggml) compiler_report(tprint("llama: it needs the ggml binding's archive, %, which isn't here. A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../../../build.jai\" -interp -- libs ggml", ggml, #filepath));
    }
}
#scope_export

#if OS == .LINUX && CPU == .X64 {
    llama_lib :: #library,no_dll "../lib/linux-x64/libllama";
} else #if OS == .LINUX && CPU == .ARM64 {
    llama_lib :: #library,no_dll "../lib/linux-arm64/libllama";
} else #if OS == .MACOS && CPU == .ARM64 {
    llama_lib :: #library,no_dll "../lib/macos-arm64/libllama";
    ggml_lib :: #library,no_dll,link_always "../../ggml/lib/macos-arm64/libggml";
} else #if OS == .MACOS && CPU == .X64 {
    llama_lib :: #library,no_dll "../lib/macos-x64/libllama";
    ggml_lib :: #library,no_dll,link_always "../../ggml/lib/macos-x64/libggml";
} else #if OS == .WINDOWS && CPU == .X64 {
    llama_lib :: #library,no_dll "../lib/windows-x64/llama";
    ggml_lib :: #library,no_dll,link_always "../../ggml/lib/windows-x64/ggml";
}
else #assert false "llama: no prebuilt library for this OS and CPU";

// The archive calls the C math library. Jacket links it anyway, and the official compiler links only what is named.
#if OS == .LINUX llama_m :: #system_library,link_always "libm";

#if OS == .MACOS {
    cpp_runtime :: #library,system,link_always "libc++";
}
