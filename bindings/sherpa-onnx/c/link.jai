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
    if !file_exists(tprint("%../%", #filepath, path)) {
        compiler_report(tprint("sherpa-onnx: the archive % isn't here. A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    cd \"%..\" && jaic tools/fetch.jai -exe .build/fetch && .build/fetch", path, #filepath));
    }
    // On Windows, ONNX Runtime comes from the onnxruntime binding beside this one. The fetch above gets it too.
    #if OS == .WINDOWS {
        if !file_exists(tprint("%../%", #filepath, ONNXRUNTIME_ARCHIVE)) {
            compiler_report(tprint("sherpa-onnx: on Windows it needs the onnxruntime binding's archive, %, which isn't here. A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    cd \"%../../onnxruntime\" && jaic tools/fetch.jai -exe .build/fetch && .build/fetch", ONNXRUNTIME_ARCHIVE, #filepath));
        }
    }
}

// Relative to the folder above this file. The onnxruntime binding must sit beside this one, as it does in this repository.
ONNXRUNTIME_ARCHIVE :: "../onnxruntime/lib/windows-x64/onnxruntime.lib";

LIBRARY_NAME :: "sherpa-onnx";
#if OS == .LINUX && !IS_CROSS_COMPILING Dl :: #import "POSIX";

// True if the shared build `name` (under ../lib/) is here and this system can load it. One that's here but won't load,
// such as one needing a newer glibc than this system has, gets a warning and is left alone, so compile-time calls fail
// as they would without it rather than with a confusing message.
shared_build_loads :: (name: string) -> bool {
    path := tprint("%../lib/%", #filepath, name);
    if !file_exists(path) return false;
    #if OS == .LINUX && !IS_CROSS_COMPILING {
        if Dl.dlopen(temp_c_string(path), Dl.RTLD_NOW) return true;
        // Under the compiler, dlerror() can come back empty.
        error := Dl.dlerror();
        reason := ifx error then tprint(" (%)", to_string(error)) else "";
        compiler_report(tprint("%: % is here but can't be loaded%, perhaps for needing a newer glibc, so compile-time calls are unavailable. Rebuild it with tools/make_shared.jai, or delete it.", LIBRARY_NAME, path, reason), mode = .WARNING);
    }
    return false;
}
#scope_export

#if OS == .LINUX && CPU == .X64 {
    #if #run shared_build_loads("linux-x64/libsherpa-onnx.so") sherpa_lib :: #library "../lib/linux-x64/libsherpa-onnx";
    else                                                       sherpa_lib :: #library,no_dll "../lib/linux-x64/libsherpa-onnx";
} else #if OS == .LINUX && CPU == .ARM64 {
    #if #run shared_build_loads("linux-arm64/libsherpa-onnx.so") sherpa_lib :: #library "../lib/linux-arm64/libsherpa-onnx";
    else                                                         sherpa_lib :: #library,no_dll "../lib/linux-arm64/libsherpa-onnx";
}
else #if OS == .MACOS && CPU == .ARM64 sherpa_lib :: #library,no_dll "../lib/macos-arm64/libsherpa-onnx";
else #if OS == .MACOS && CPU == .X64   sherpa_lib :: #library,no_dll "../lib/macos-x64/libsherpa-onnx";
else #if OS == .WINDOWS && CPU == .X64 {
    sherpa_lib :: #library,no_dll "../lib/windows-x64/sherpa-onnx";
    // sherpa-onnx's Windows archive leaves ONNX Runtime out, and finds `OrtGetApiBase` here: one ONNX Runtime per program,
    // the onnxruntime binding's, shared with that binding if the program imports it too. COFF archives can't hide
    // symbols, so a private copy as on Linux and macOS isn't possible. Any ONNX Runtime 1.x from 1.28 on works: sherpa-onnx
    // 2.0.3 asks for version 28 of the C API, and reaches ONNX Runtime through nothing else. See the README.
    onnxruntime_lib :: #library,no_dll,link_always "../../onnxruntime/lib/windows-x64/onnxruntime";
}
else #assert false "sherpa-onnx: no prebuilt library for this OS and CPU";

// The archive calls the C math library. Jacket links it anyway, and the official compiler may not.
#if OS == .LINUX sherpa_m :: #system_library,link_always "libm";

// macOS: the C++ runtime is the system's, and onnxruntime uses Foundation. Linux needs nothing more: the C++ runtime is
// inside the archive. Windows needs nothing more either: the objects name their system libraries themselves, and
// ONNX Runtime is linked above.
#if OS == .MACOS {
    cpp_runtime :: #library,system,link_always "libc++";
    foundation :: #system_library,link_always "Foundation";
    core_foundation :: #system_library,link_always "CoreFoundation";
}
