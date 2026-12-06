// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// With a shared build next to the Linux archive (see tools/make_shared.jai), compile-time code can call SoLoud in `#run`,
// and the final program still links the archive. Without one, `,no_dll` keeps `#run` from silently loading a system
// libsoloud of some other version.
#scope_file
#import "Basic";
#import "File_Utilities";
#scope_export

#if OS == .LINUX && CPU == .X64 {
    #if #run file_exists(tprint("%../lib/linux-x64/libsoloud.so", #filepath)) soloud_lib :: #library "../lib/linux-x64/libsoloud";
    else soloud_lib :: #library,no_dll "../lib/linux-x64/libsoloud";
} else #if OS == .LINUX && CPU == .ARM64 {
    #if #run file_exists(tprint("%../lib/linux-arm64/libsoloud.so", #filepath)) soloud_lib :: #library "../lib/linux-arm64/libsoloud";
    else soloud_lib :: #library,no_dll "../lib/linux-arm64/libsoloud";
} else #if OS == .MACOS && CPU == .ARM64 soloud_lib :: #library,no_dll "../lib/macos-arm64/libsoloud";

else #if OS == .MACOS && CPU == .X64 soloud_lib :: #library,no_dll "../lib/macos-x64/libsoloud";
else #if OS == .WINDOWS && CPU == .X64 soloud_lib :: #library,no_dll "../lib/windows-x64/soloud";
else #assert(false, "soloud: no prebuilt library for this OS and CPU");

// What the archive needs from the system. No audio development package: on Linux, miniaudio dlopens ALSA, PulseAudio or
// JACK when a real device is asked for, and these names are all parts of the OS on the other two.
#if OS == .LINUX {
    // Part of libc since glibc 2.34; the archive's floor is 2.28.
    soloud_pthread :: #system_library,link_always "pthread";
    soloud_dl :: #system_library,link_always "dl";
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
