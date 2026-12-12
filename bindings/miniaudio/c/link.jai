// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// Always `,no_dll`: there is no shared build, so compile-time code (`#run`) can't call miniaudio, and can never
// silently load a system copy of some other version. Audio devices call back on threads of their own, which `#run`
// code can't take anyway.
#if OS == .LINUX && CPU == .X64        miniaudio_lib :: #library,no_dll "../lib/linux-x64/libminiaudio";
else #if OS == .LINUX && CPU == .ARM64 miniaudio_lib :: #library,no_dll "../lib/linux-arm64/libminiaudio";
else #if OS == .MACOS && CPU == .ARM64 miniaudio_lib :: #library,no_dll "../lib/macos-arm64/libminiaudio";
else #if OS == .MACOS && CPU == .X64   miniaudio_lib :: #library,no_dll "../lib/macos-x64/libminiaudio";
else #if OS == .WINDOWS && CPU == .X64 miniaudio_lib :: #library,no_dll "../lib/windows-x64/miniaudio";
else #assert false "miniaudio: no prebuilt library for this OS and CPU";

// What the archive needs from the system, all part of the OS. On Linux, libm, pthread and dl from the C library; the
// sound servers and ALSA are loaded with dlopen when a context opens, so nothing of theirs is linked. On macOS, Core
// Audio's frameworks. On Windows, nothing: miniaudio loads WASAPI's COM libraries itself.
#if OS == .LINUX {
    miniaudio_m       :: #system_library,link_always "libm";
    miniaudio_pthread :: #system_library,link_always "libpthread";
    miniaudio_dl      :: #system_library,link_always "libdl";
}
#if OS == .MACOS {
    miniaudio_corefoundation :: #system_library,link_always "CoreFoundation";
    miniaudio_coreaudio      :: #system_library,link_always "CoreAudio";
    miniaudio_audiotoolbox   :: #system_library,link_always "AudioToolbox";
}

// The archive isn't in git: it comes from a release, or with a package. Inside `#run`, OS and CPU are the machine compiling,
// so a cross-target check, which links nothing, isn't asked for an archive it doesn't need.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

#if OS == .LINUX && CPU == .X64 TARGET_ARCHIVE :: "linux-x64/libminiaudio.a";
else #if OS == .LINUX && CPU == .ARM64 TARGET_ARCHIVE :: "linux-arm64/libminiaudio.a";
else #if OS == .MACOS && CPU == .ARM64 TARGET_ARCHIVE :: "macos-arm64/libminiaudio.a";
else #if OS == .MACOS && CPU == .X64 TARGET_ARCHIVE :: "macos-x64/libminiaudio.a";
else #if OS == .WINDOWS && CPU == .X64 TARGET_ARCHIVE :: "windows-x64/miniaudio.lib";
else TARGET_ARCHIVE :: "";

#run {
    host := "";
    if OS == .LINUX && CPU == .X64 host = "linux-x64/libminiaudio.a";
    if OS == .LINUX && CPU == .ARM64 host = "linux-arm64/libminiaudio.a";
    if OS == .MACOS && CPU == .ARM64 host = "macos-arm64/libminiaudio.a";
    if OS == .MACOS && CPU == .X64 host = "macos-x64/libminiaudio.a";
    if OS == .WINDOWS && CPU == .X64 host = "windows-x64/miniaudio.lib";
    if host != TARGET_ARCHIVE return;
    if file_exists(tprint("%../lib/%", #filepath, TARGET_ARCHIVE)) return;
    compiler_report(tprint("miniaudio: the archive for this platform isn't here (%../lib/%). A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../../../build.jai\" -interp -- libs miniaudio", #filepath, TARGET_ARCHIVE, #filepath));
}
