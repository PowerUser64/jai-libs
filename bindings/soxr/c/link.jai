// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// `,no_dll` everywhere: there is no shared build, so compile-time code (`#run`) can't call soxr, and a system libsoxr of
// some other version can never be loaded in its place.
#if OS == .LINUX && CPU == .X64        soxr_lib :: #library,no_dll "../lib/linux-x64/libsoxr";
else #if OS == .LINUX && CPU == .ARM64 soxr_lib :: #library,no_dll "../lib/linux-arm64/libsoxr";
else #if OS == .MACOS && CPU == .ARM64 soxr_lib :: #library,no_dll "../lib/macos-arm64/libsoxr";
else #if OS == .MACOS && CPU == .X64   soxr_lib :: #library,no_dll "../lib/macos-x64/libsoxr";
else #if OS == .WINDOWS && CPU == .X64 soxr_lib :: #library,no_dll "../lib/windows-x64/soxr";
else #assert(false, "soxr: no prebuilt library for this OS and CPU");

// What the archive needs from the system: libm on Linux. macOS has it in libSystem, and on Windows the objects name the
// /MD CRT themselves.
#if OS == .LINUX soxr_m :: #system_library,link_always "m";
