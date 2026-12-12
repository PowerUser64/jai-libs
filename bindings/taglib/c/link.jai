// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// There is no shared build for compile-time use: TagLib works on files and memory at run time, and `#run` code that
// needs a tag can read the bytes itself. So `,no_dll` everywhere, which also keeps `#run` from silently loading a
// system libtag of some other version.
#if OS == .LINUX && CPU == .X64        taglib_lib :: #library,no_dll "../lib/linux-x64/libtaglib";
else #if OS == .LINUX && CPU == .ARM64 taglib_lib :: #library,no_dll "../lib/linux-arm64/libtaglib";
else #if OS == .MACOS && CPU == .ARM64 taglib_lib :: #library,no_dll "../lib/macos-arm64/libtaglib";
else #if OS == .MACOS && CPU == .X64   taglib_lib :: #library,no_dll "../lib/macos-x64/libtaglib";
else #if OS == .WINDOWS && CPU == .X64 taglib_lib :: #library,no_dll "../lib/windows-x64/taglib";
else #assert false "taglib: no prebuilt library for this OS and CPU";

// What the archive needs from the system. On Linux, libm and pthreads, for the C++ runtime made private inside the
// archive. On macOS, the system libc++. On Windows, the objects name the /MD CRT and its C++ library themselves.
#if OS == .LINUX taglib_m       :: #system_library,link_always "libm";
#if OS == .LINUX taglib_pthread :: #system_library,link_always "libpthread";
#if OS == .MACOS taglib_libcpp  :: #system_library,link_always "libc++";

// The archive isn't in git: it comes from a release, or with a package. Inside `#run`, OS and CPU are the machine compiling,
// so a cross-target check, which links nothing, isn't asked for an archive it doesn't need.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

#if OS == .LINUX && CPU == .X64 TARGET_ARCHIVE :: "linux-x64/libtaglib.a";
else #if OS == .LINUX && CPU == .ARM64 TARGET_ARCHIVE :: "linux-arm64/libtaglib.a";
else #if OS == .MACOS && CPU == .ARM64 TARGET_ARCHIVE :: "macos-arm64/libtaglib.a";
else #if OS == .MACOS && CPU == .X64 TARGET_ARCHIVE :: "macos-x64/libtaglib.a";
else #if OS == .WINDOWS && CPU == .X64 TARGET_ARCHIVE :: "windows-x64/taglib.lib";
else TARGET_ARCHIVE :: "";

#run {
    host := "";
    if OS == .LINUX && CPU == .X64 host = "linux-x64/libtaglib.a";
    if OS == .LINUX && CPU == .ARM64 host = "linux-arm64/libtaglib.a";
    if OS == .MACOS && CPU == .ARM64 host = "macos-arm64/libtaglib.a";
    if OS == .MACOS && CPU == .X64 host = "macos-x64/libtaglib.a";
    if OS == .WINDOWS && CPU == .X64 host = "windows-x64/taglib.lib";
    if host != TARGET_ARCHIVE return;
    if file_exists(tprint("%../lib/%", #filepath, TARGET_ARCHIVE)) return;
    compiler_report(tprint("taglib: the archive for this platform isn't here (%../lib/%). A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../../../build.jai\" -interp -- libs taglib", #filepath, TARGET_ARCHIVE, #filepath));
}
