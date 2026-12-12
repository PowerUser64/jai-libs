// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// `,no_dll` everywhere: there is no shared build, so compile-time code (`#run`) can't call soxr, and a system libsoxr of
// some other version can never be loaded in its place.
#if OS == .LINUX && CPU == .X64        soxr_lib :: #library,no_dll "../lib/linux-x64/libsoxr";
else #if OS == .LINUX && CPU == .ARM64 soxr_lib :: #library,no_dll "../lib/linux-arm64/libsoxr";
else #if OS == .MACOS && CPU == .ARM64 soxr_lib :: #library,no_dll "../lib/macos-arm64/libsoxr";
else #if OS == .MACOS && CPU == .X64   soxr_lib :: #library,no_dll "../lib/macos-x64/libsoxr";
else #if OS == .WINDOWS && CPU == .X64 soxr_lib :: #library,no_dll "../lib/windows-x64/soxr";
else #assert false "soxr: no prebuilt library for this OS and CPU";

// What the archive needs from the system: libm on Linux. macOS has it in libSystem, and on Windows the objects name the
// /MD CRT themselves.
#if OS == .LINUX soxr_m :: #system_library,link_always "libm";

// The archive isn't in git: it comes from a release, or with a package. Inside `#run`, OS and CPU are the machine compiling,
// so a cross-target check, which links nothing, isn't asked for an archive it doesn't need.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

#if OS == .LINUX && CPU == .X64 TARGET_ARCHIVE :: "linux-x64/libsoxr.a";
else #if OS == .LINUX && CPU == .ARM64 TARGET_ARCHIVE :: "linux-arm64/libsoxr.a";
else #if OS == .MACOS && CPU == .ARM64 TARGET_ARCHIVE :: "macos-arm64/libsoxr.a";
else #if OS == .MACOS && CPU == .X64 TARGET_ARCHIVE :: "macos-x64/libsoxr.a";
else #if OS == .WINDOWS && CPU == .X64 TARGET_ARCHIVE :: "windows-x64/soxr.lib";
else TARGET_ARCHIVE :: "";

#run {
    host := "";
    if OS == .LINUX && CPU == .X64 host = "linux-x64/libsoxr.a";
    if OS == .LINUX && CPU == .ARM64 host = "linux-arm64/libsoxr.a";
    if OS == .MACOS && CPU == .ARM64 host = "macos-arm64/libsoxr.a";
    if OS == .MACOS && CPU == .X64 host = "macos-x64/libsoxr.a";
    if OS == .WINDOWS && CPU == .X64 host = "windows-x64/soxr.lib";
    if host != TARGET_ARCHIVE return;
    if file_exists(tprint("%../lib/%", #filepath, TARGET_ARCHIVE)) return;
    compiler_report(tprint("soxr: the archive for this platform isn't here (%../lib/%). A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../../../build.jai\" -interp -- libs soxr", #filepath, TARGET_ARCHIVE, #filepath));
}
