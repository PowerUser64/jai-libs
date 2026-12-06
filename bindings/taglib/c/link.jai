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
else #assert(false, "taglib: no prebuilt library for this OS and CPU");

// What the archive needs from the system. On Linux, libm and pthreads, for the C++ runtime made private inside the
// archive. On macOS, the system libc++. On Windows, the objects name the /MD CRT and its C++ library themselves.
#if OS == .LINUX taglib_m       :: #system_library,link_always "m";
#if OS == .LINUX taglib_pthread :: #system_library,link_always "pthread";
#if OS == .MACOS taglib_libcpp  :: #system_library,link_always "c++";
