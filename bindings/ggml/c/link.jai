// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// `,no_dll` keeps compile-time code from silently loading some system libggml of another version; `#run` can't call
// into ggml. The whisper and llama bindings load this file too, through `#import "ggml"`: one ggml per program.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

// The archives are too big to commit, so say how to get one. Compile-time code runs on the host, so `OS` and `CPU` here are
// the host's, and this speaks only for a build for the host. A cross build gets the linker's word for it, and a cross
// `-check` needs no archive.
#run {
    options := get_build_options();
    if options.os_target != OS || options.cpu_target != CPU return;
    #if OS == .LINUX && CPU == .X64 path := "lib/linux-x64/libggml.a";
    else #if OS == .LINUX && CPU == .ARM64 path := "lib/linux-arm64/libggml.a";
    else #if OS == .MACOS && CPU == .ARM64 path := "lib/macos-arm64/libggml.a";
    else #if OS == .MACOS && CPU == .X64 path := "lib/macos-x64/libggml.a";
    else #if OS == .WINDOWS && CPU == .X64 path := "lib/windows-x64/ggml.lib";
    else return;
    if file_exists(tprint("%../%", #filepath, path)) return;
    compiler_report(tprint("ggml: the archive % isn't here. A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../../../build.jai\" -interp -- libs ggml", path, #filepath));
}
#scope_export

#if OS == .LINUX && CPU == .X64 ggml_lib :: #library,no_dll "../lib/linux-x64/libggml";
else #if OS == .LINUX && CPU == .ARM64 ggml_lib :: #library,no_dll "../lib/linux-arm64/libggml";
else #if OS == .MACOS && CPU == .ARM64 ggml_lib :: #library,no_dll "../lib/macos-arm64/libggml";
else #if OS == .MACOS && CPU == .X64 ggml_lib :: #library,no_dll "../lib/macos-x64/libggml";
else #if OS == .WINDOWS && CPU == .X64 ggml_lib :: #library,no_dll "../lib/windows-x64/ggml";
else #assert false "ggml: no prebuilt library for this OS and CPU";

// The archive calls the C math library. Jacket links it anyway, and the official compiler links only what is named.
#if OS == .LINUX ggml_m :: #system_library,link_always "libm";

// macOS: the C++ runtime is the system's. Linux needs nothing more: the C++ runtime is inside the archive, and dlopen and
// threads are in glibc. Windows: advapi32, since the CPU backend reads the processor's name from the registry; the objects
// name their other system libraries themselves.
#if OS == .MACOS {
    cpp_runtime :: #library,system,link_always "libc++";
}
#if OS == .WINDOWS {
    ggml_advapi32 :: #system_library,link_always "advapi32";
}
