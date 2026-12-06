// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// With a shared build next to a Linux archive (see tools/make_shared.jai), compile-time code can call sherpa-onnx in
// `#run`, and the final program still links the archive. Without one, `,no_dll` keeps `#run` from silently loading a
// system libsherpa-onnx of some other version. The shared build is 37 MB, so it isn't committed: it's opt-in.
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
    #if OS == .LINUX && CPU == .X64        path := "lib/linux-x64/libsherpa-onnx.a";
    else #if OS == .LINUX && CPU == .ARM64 path := "lib/linux-arm64/libsherpa-onnx.a";
    else #if OS == .MACOS && CPU == .ARM64 path := "lib/macos-arm64/libsherpa-onnx.a";
    else #if OS == .MACOS && CPU == .X64   path := "lib/macos-x64/libsherpa-onnx.a";
    else #if OS == .WINDOWS && CPU == .X64 path := "lib/windows-x64/sherpa-onnx.lib";
    else return;
    if file_exists(tprint("%../%", #filepath, path)) return;
    compiler_report(tprint("sherpa-onnx: the archive % isn't here. Get it, from the folder holding sherpa-onnx/, with:\n    jaic tools/fetch.jai -exe .build/fetch && .build/fetch", path));
}
#scope_export

#if OS == .LINUX && CPU == .X64 {
    #if #run file_exists(tprint("%../lib/linux-x64/libsherpa-onnx.so", #filepath)) sherpa_lib :: #library "../lib/linux-x64/libsherpa-onnx";
    else                                                                           sherpa_lib :: #library,no_dll "../lib/linux-x64/libsherpa-onnx";
} else #if OS == .LINUX && CPU == .ARM64 {
    #if #run file_exists(tprint("%../lib/linux-arm64/libsherpa-onnx.so", #filepath)) sherpa_lib :: #library "../lib/linux-arm64/libsherpa-onnx";
    else                                                                             sherpa_lib :: #library,no_dll "../lib/linux-arm64/libsherpa-onnx";
}
else #if OS == .MACOS && CPU == .ARM64 sherpa_lib :: #library,no_dll "../lib/macos-arm64/libsherpa-onnx";
else #if OS == .MACOS && CPU == .X64   sherpa_lib :: #library,no_dll "../lib/macos-x64/libsherpa-onnx";
else #if OS == .WINDOWS && CPU == .X64 sherpa_lib :: #library,no_dll "../lib/windows-x64/sherpa-onnx";
else #assert(false, "sherpa-onnx: no prebuilt library for this OS and CPU");

// macOS: the C++ runtime is the system's, and onnxruntime uses Foundation. Linux needs nothing more: the C++ runtime is
// inside the archive. Windows needs nothing more either: the objects name their system libraries themselves.
#if OS == .MACOS {
    cpp_runtime :: #library,system,link_always "c++";
    foundation :: #system_library,link_always "Foundation";
    core_foundation :: #system_library,link_always "CoreFoundation";
}
