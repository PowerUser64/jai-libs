// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// With a shared build next to the Linux archive (see tools/make_shared.jai), compile-time code can call libsodium in
// `#run`, and the final program still links the archive. Without one, `,no_dll` keeps `#run` from silently loading a
// system libsodium of some other version.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

LIBRARY_NAME :: "sodium";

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
    #if #run shared_build_loads("linux-x64/libsodium.so") sodium_lib :: #library "../lib/linux-x64/libsodium";
    else                                                  sodium_lib :: #library,no_dll "../lib/linux-x64/libsodium";
} else #if OS == .LINUX && CPU == .ARM64 {
    #if #run shared_build_loads("linux-arm64/libsodium.so") sodium_lib :: #library "../lib/linux-arm64/libsodium";
    else                                                    sodium_lib :: #library,no_dll "../lib/linux-arm64/libsodium";
}
else #if OS == .MACOS && CPU == .ARM64 sodium_lib :: #library,no_dll "../lib/macos-arm64/libsodium";
else #if OS == .MACOS && CPU == .X64   sodium_lib :: #library,no_dll "../lib/macos-x64/libsodium";
else #if OS == .WINDOWS && CPU == .X64 sodium_lib :: #library,no_dll "../lib/windows-x64/sodium";
else #assert(false, "sodium: no prebuilt library for this OS and CPU");

// What the archive needs from the system. Linux: pthread mutexes, which glibc before 2.34 keeps in libpthread.
// Windows: RtlGenRandom (SystemFunction036) from advapi32, for random bytes. macOS has everything in libSystem.
#if OS == .LINUX   sodium_pthread  :: #system_library,link_always "pthread";
#if OS == .WINDOWS sodium_advapi32 :: #system_library,link_always "advapi32";
