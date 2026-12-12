// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// `,no_dll` everywhere: there is no shared build, so compile-time code can't call Box2D, and `#run` can never silently
// load a system libbox2d of some other version.
#if OS == .LINUX && CPU == .X64 box2d_lib :: #library,no_dll "../lib/linux-x64/libbox2d";
else #if OS == .LINUX && CPU == .ARM64 box2d_lib :: #library,no_dll "../lib/linux-arm64/libbox2d";
else #if OS == .MACOS && CPU == .ARM64 box2d_lib :: #library,no_dll "../lib/macos-arm64/libbox2d";
else #if OS == .MACOS && CPU == .X64 box2d_lib :: #library,no_dll "../lib/macos-x64/libbox2d";
else #if OS == .WINDOWS && CPU == .X64 box2d_lib :: #library,no_dll "../lib/windows-x64/box2d";
else #assert false "box2d: no prebuilt library for this OS and CPU";

// What the archive needs from the system. On Linux, libm, and libpthread for the built-in task scheduler (part of libc
// from glibc 2.34, a separate library before). macOS and Windows supply both from their C runtime.
#if OS == .LINUX box2d_m :: #system_library,link_always "libm";
#if OS == .LINUX box2d_pthread :: #system_library,link_always "libpthread";

// The archive isn't in git: it comes from a release, or with a package. Inside `#run`, OS and CPU are the machine compiling,
// so a cross-target check, which links nothing, isn't asked for an archive it doesn't need.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

#if OS == .LINUX && CPU == .X64 TARGET_ARCHIVE :: "linux-x64/libbox2d.a";
else #if OS == .LINUX && CPU == .ARM64 TARGET_ARCHIVE :: "linux-arm64/libbox2d.a";
else #if OS == .MACOS && CPU == .ARM64 TARGET_ARCHIVE :: "macos-arm64/libbox2d.a";
else #if OS == .MACOS && CPU == .X64 TARGET_ARCHIVE :: "macos-x64/libbox2d.a";
else #if OS == .WINDOWS && CPU == .X64 TARGET_ARCHIVE :: "windows-x64/box2d.lib";
else TARGET_ARCHIVE :: "";

#run {
    host := "";
    if OS == .LINUX && CPU == .X64 host = "linux-x64/libbox2d.a";
    if OS == .LINUX && CPU == .ARM64 host = "linux-arm64/libbox2d.a";
    if OS == .MACOS && CPU == .ARM64 host = "macos-arm64/libbox2d.a";
    if OS == .MACOS && CPU == .X64 host = "macos-x64/libbox2d.a";
    if OS == .WINDOWS && CPU == .X64 host = "windows-x64/box2d.lib";
    if host != TARGET_ARCHIVE return;
    if file_exists(tprint("%../lib/%", #filepath, TARGET_ARCHIVE)) return;
    compiler_report(tprint("box2d: the archive for this platform isn't here (%../lib/%). A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../../../build.jai\" -interp -- libs box2d", #filepath, TARGET_ARCHIVE, #filepath));
}
