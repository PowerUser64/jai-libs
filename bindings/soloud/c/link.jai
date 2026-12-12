// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// With a shared build next to the Linux archive (see tools/make_shared.jai), compile-time code can call SoLoud in `#run`,
// and the final program still links the archive. Without one, `,no_dll` keeps `#run` from silently loading a system
// libsoloud of some other version.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

LIBRARY_NAME :: "soloud";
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
    #if #run shared_build_loads("linux-x64/libsoloud.so") soloud_lib :: #library "../lib/linux-x64/libsoloud";
    else                                                  soloud_lib :: #library,no_dll "../lib/linux-x64/libsoloud";
} else #if OS == .LINUX && CPU == .ARM64 {
    #if #run shared_build_loads("linux-arm64/libsoloud.so") soloud_lib :: #library "../lib/linux-arm64/libsoloud";
    else                                                    soloud_lib :: #library,no_dll "../lib/linux-arm64/libsoloud";
} else #if OS == .MACOS && CPU == .ARM64 soloud_lib :: #library,no_dll "../lib/macos-arm64/libsoloud";

else #if OS == .MACOS && CPU == .X64 soloud_lib :: #library,no_dll "../lib/macos-x64/libsoloud";
else #if OS == .WINDOWS && CPU == .X64 soloud_lib :: #library,no_dll "../lib/windows-x64/soloud";
else #assert false "soloud: no prebuilt library for this OS and CPU";

// The archive calls the C math library. Jacket links it anyway, and the official compiler links only what is named.
#if OS == .LINUX soloud_m :: #system_library,link_always "libm";

// What the archive needs from the system. No audio development package: on Linux, miniaudio dlopens ALSA, PulseAudio or
// JACK when a real device is asked for, and these names are all parts of the OS on the other two.
#if OS == .LINUX {
    // Part of libc since glibc 2.34; the archive's floor is 2.28.
    soloud_pthread :: #system_library,link_always "libpthread";
    soloud_dl :: #system_library,link_always "libdl";
}

#if OS == .MACOS {
    soloud_audiotoolbox :: #system_library,link_always "AudioToolbox";
    soloud_corefoundation :: #system_library,link_always "CoreFoundation";
}

#if OS == .WINDOWS {
    soloud_kernel32 :: #system_library,link_always "kernel32";
    soloud_ole32 :: #system_library,link_always "ole32";
    soloud_winmm :: #system_library,link_always "winmm";
}

// The archive isn't in git: it comes from a release, or with a package. Inside `#run`, OS and CPU are the machine compiling,
// so a cross-target check, which links nothing, isn't asked for an archive it doesn't need.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

#if OS == .LINUX && CPU == .X64 TARGET_ARCHIVE :: "linux-x64/libsoloud.a";
else #if OS == .LINUX && CPU == .ARM64 TARGET_ARCHIVE :: "linux-arm64/libsoloud.a";
else #if OS == .MACOS && CPU == .ARM64 TARGET_ARCHIVE :: "macos-arm64/libsoloud.a";
else #if OS == .MACOS && CPU == .X64 TARGET_ARCHIVE :: "macos-x64/libsoloud.a";
else #if OS == .WINDOWS && CPU == .X64 TARGET_ARCHIVE :: "windows-x64/soloud.lib";
else TARGET_ARCHIVE :: "";

#run {
    host := "";
    if OS == .LINUX && CPU == .X64 host = "linux-x64/libsoloud.a";
    if OS == .LINUX && CPU == .ARM64 host = "linux-arm64/libsoloud.a";
    if OS == .MACOS && CPU == .ARM64 host = "macos-arm64/libsoloud.a";
    if OS == .MACOS && CPU == .X64 host = "macos-x64/libsoloud.a";
    if OS == .WINDOWS && CPU == .X64 host = "windows-x64/soloud.lib";
    if host != TARGET_ARCHIVE return;
    if file_exists(tprint("%../lib/%", #filepath, TARGET_ARCHIVE)) return;
    compiler_report(tprint("soloud: the archive for this platform isn't here (%../lib/%). A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../../../build.jai\" -interp -- libs soloud", #filepath, TARGET_ARCHIVE, #filepath));
}
