// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// `,no_dll` everywhere: there is no shared build, so compile-time code can't call Box2D, and `#run` can never silently
// load a system libbox2d of some other version.
#if OS == .LINUX && CPU == .X64 box2d_lib :: #library,no_dll "../lib/linux-x64/libbox2d";
else #if OS == .LINUX && CPU == .ARM64 box2d_lib :: #library,no_dll "../lib/linux-arm64/libbox2d";
else #if OS == .MACOS && CPU == .ARM64 box2d_lib :: #library,no_dll "../lib/macos-arm64/libbox2d";
else #if OS == .MACOS && CPU == .X64 box2d_lib :: #library,no_dll "../lib/macos-x64/libbox2d";
else #if OS == .WINDOWS && CPU == .X64 box2d_lib :: #library,no_dll "../lib/windows-x64/box2d";
else #assert(false, "box2d: no prebuilt library for this OS and CPU");

// What the archive needs from the system. On Linux, libm, and libpthread for the built-in task scheduler (part of libc
// from glibc 2.34, a separate library before). macOS and Windows supply both from their C runtime.
#if OS == .LINUX box2d_m :: #system_library,link_always "m";
#if OS == .LINUX box2d_pthread :: #system_library,link_always "pthread";
