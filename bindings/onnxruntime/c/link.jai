// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// `,no_dll` keeps compile-time code from silently loading some system libonnxruntime of another version; `#run` can't
// call into ONNX Runtime.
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
    #if OS == .LINUX && CPU == .X64 path := "lib/linux-x64/libonnxruntime.a";
    else #if OS == .LINUX && CPU == .ARM64 path := "lib/linux-arm64/libonnxruntime.a";
    else #if OS == .MACOS && CPU == .ARM64 path := "lib/macos-arm64/libonnxruntime.a";
    else #if OS == .MACOS && CPU == .X64 path := "lib/macos-x64/libonnxruntime.a";
    else #if OS == .WINDOWS && CPU == .X64 path := "lib/windows-x64/onnxruntime.lib";
    else return;
    if file_exists(tprint("%../%", #filepath, path)) return;
    compiler_report(tprint("onnxruntime: the archive % isn't here. A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    cd \"%..\" && jaic tools/fetch.jai -exe .build/fetch && .build/fetch", path, #filepath));
}
#scope_export

#if OS == .LINUX && CPU == .X64 onnxruntime_lib :: #library,no_dll "../lib/linux-x64/libonnxruntime";
else #if OS == .LINUX && CPU == .ARM64 onnxruntime_lib :: #library,no_dll "../lib/linux-arm64/libonnxruntime";
else #if OS == .MACOS && CPU == .ARM64 onnxruntime_lib :: #library,no_dll "../lib/macos-arm64/libonnxruntime";
else #if OS == .MACOS && CPU == .X64 onnxruntime_lib :: #library,no_dll "../lib/macos-x64/libonnxruntime";
else #if OS == .WINDOWS && CPU == .X64 onnxruntime_lib :: #library,no_dll "../lib/windows-x64/onnxruntime";
else #assert false "onnxruntime: no prebuilt library for this OS and CPU";

// The archive calls the C math library. Jacket links it anyway, and the official compiler links only what is named.
#if OS == .LINUX onnxruntime_m :: #system_library,link_always "libm";

// ONNX Runtime's `OrtGetApiBase`, which the archive exports under this name only (see tools/entry.c). Everything else
// in the C API is reached through the function table it returns.
OrtJaiGetApiBase :: () -> *OrtApiBase #foreign onnxruntime_lib;

// macOS: the C++ runtime is the system's, and ONNX Runtime uses Foundation. Linux needs nothing more: the C++ runtime is
// inside the archive. Windows needs nothing more either: the objects name their system libraries themselves.
#if OS == .MACOS {
    cpp_runtime :: #library,system,link_always "libc++";
    foundation :: #system_library,link_always "Foundation";
    core_foundation :: #system_library,link_always "CoreFoundation";
}
