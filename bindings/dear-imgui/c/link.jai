// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// There is no shared build for compile-time use: a user interface has nothing to do in `#run`. So `,no_dll` everywhere, which also keeps
// `#run` from silently loading a system library of some other version.
#if OS == .LINUX && CPU == .X64        imgui_lib :: #library,no_dll "../lib/linux-x64/libdear-imgui";
else #if OS == .LINUX && CPU == .ARM64 imgui_lib :: #library,no_dll "../lib/linux-arm64/libdear-imgui";
else #if OS == .MACOS && CPU == .ARM64 imgui_lib :: #library,no_dll "../lib/macos-arm64/libdear-imgui";
else #if OS == .MACOS && CPU == .X64   imgui_lib :: #library,no_dll "../lib/macos-x64/libdear-imgui";
else #if OS == .WINDOWS && CPU == .X64 imgui_lib :: #library,no_dll "../lib/windows-x64/dear-imgui";
else #assert false "dear-imgui: no prebuilt library for this OS and CPU";

// What the archive needs from the system beside the C library. It has no C++ runtime and needs none.
#if OS == .LINUX imgui_m :: #system_library,link_always "libm";

// The archive isn't in git: it comes from a release, or with a package. Inside `#run`, OS and CPU are the machine compiling,
// so a cross-target check, which links nothing, isn't asked for an archive it doesn't need.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

#if OS == .LINUX && CPU == .X64 TARGET_ARCHIVE :: "linux-x64/libdear-imgui.a";
else #if OS == .LINUX && CPU == .ARM64 TARGET_ARCHIVE :: "linux-arm64/libdear-imgui.a";
else #if OS == .MACOS && CPU == .ARM64 TARGET_ARCHIVE :: "macos-arm64/libdear-imgui.a";
else #if OS == .MACOS && CPU == .X64 TARGET_ARCHIVE :: "macos-x64/libdear-imgui.a";
else #if OS == .WINDOWS && CPU == .X64 TARGET_ARCHIVE :: "windows-x64/dear-imgui.lib";
else TARGET_ARCHIVE :: "";

#run {
    host := "";
    if OS == .LINUX && CPU == .X64 host = "linux-x64/libdear-imgui.a";
    if OS == .LINUX && CPU == .ARM64 host = "linux-arm64/libdear-imgui.a";
    if OS == .MACOS && CPU == .ARM64 host = "macos-arm64/libdear-imgui.a";
    if OS == .MACOS && CPU == .X64 host = "macos-x64/libdear-imgui.a";
    if OS == .WINDOWS && CPU == .X64 host = "windows-x64/dear-imgui.lib";
    if host != TARGET_ARCHIVE return;
    if file_exists(tprint("%../lib/%", #filepath, TARGET_ARCHIVE)) return;
    compiler_report(tprint("dear-imgui: the archive for this platform isn't here (%../lib/%). A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../../../build.jai\" -interp -- libs dear-imgui", #filepath, TARGET_ARCHIVE, #filepath));
}
