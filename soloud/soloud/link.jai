// The one place that knows where the prebuilt archive is. Paths are relative to this file.
#if OS == .LINUX && CPU == .X64        soloud_lib :: #library,no_dll "lib/linux-x64/libsoloud";
else #if OS == .LINUX && CPU == .ARM64 soloud_lib :: #library,no_dll "lib/linux-arm64/libsoloud";
else #if OS == .MACOS && CPU == .ARM64 soloud_lib :: #library,no_dll "lib/macos-arm64/libsoloud";
else #if OS == .MACOS && CPU == .X64   soloud_lib :: #library,no_dll "lib/macos-x64/libsoloud";
else #if OS == .WINDOWS && CPU == .X64 soloud_lib :: #library,no_dll "lib/windows-x64/soloud";
else #assert(false, "soloud: no prebuilt library for this OS and CPU");

// What the archive needs from the system. No audio development package: on Linux, miniaudio dlopens ALSA, PulseAudio or
// JACK when a real device is asked for, and these names are all parts of the OS on the other two.
#if OS == .LINUX {
    // Part of libc since glibc 2.34; the archive's floor is 2.28.
    soloud_pthread :: #system_library,link_always "pthread";
    soloud_dl      :: #system_library,link_always "dl";
}
#if OS == .MACOS {
    soloud_audiotoolbox    :: #system_library,link_always "AudioToolbox";
    soloud_corefoundation  :: #system_library,link_always "CoreFoundation";
}
#if OS == .WINDOWS {
    soloud_kernel32 :: #system_library,link_always "kernel32";
    soloud_ole32    :: #system_library,link_always "ole32";
    soloud_winmm    :: #system_library,link_always "winmm";
}
