// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// With a shared build next to a Linux archive (see tools/make_shared.jai), compile-time code can call FFmpeg in `#run`,
// and the final program still links the archive. Without one, `,no_dll` keeps `#run` from silently loading a system
// libffmpeg of some other version.
#scope_file
#import "Basic";
#import "File_Utilities";
#scope_export

#if OS == .LINUX && CPU == .X64 {
    #if #run file_exists(tprint("%../lib/linux-x64/libffmpeg.so", #filepath)) ffmpeg_lib :: #library "../lib/linux-x64/libffmpeg";
    else ffmpeg_lib :: #library,no_dll "../lib/linux-x64/libffmpeg";
} else #if OS == .LINUX && CPU == .ARM64 {
    #if #run file_exists(tprint("%../lib/linux-arm64/libffmpeg.so", #filepath)) ffmpeg_lib :: #library "../lib/linux-arm64/libffmpeg";
    else ffmpeg_lib :: #library,no_dll "../lib/linux-arm64/libffmpeg";
} else #if OS == .MACOS && CPU == .ARM64 ffmpeg_lib :: #library,no_dll "../lib/macos-arm64/libffmpeg";

else #if OS == .MACOS && CPU == .X64 ffmpeg_lib :: #library,no_dll "../lib/macos-x64/libffmpeg";
else #if OS == .WINDOWS && CPU == .X64 ffmpeg_lib :: #library,no_dll "../lib/windows-x64/ffmpeg";
else #assert(false, "ffmpeg: no prebuilt library for this OS and CPU");

// What the archive needs from the system. Everything else (hardware acceleration, frameworks) is disabled in tools/build_libs.jai.
#if OS == .LINUX {
    // Part of libc since glibc 2.34; the archive's floor is 2.28.
    ffmpeg_pthread :: #system_library,link_always "pthread";
}

#if OS == .WINDOWS {
    // av_get_random_seed uses BCryptGenRandom. configure also lists the other two for its Windows builds; they are in
    // every Windows SDK and cost nothing if nothing refers to them.
    ffmpeg_bcrypt :: #system_library,link_always "bcrypt";
    ffmpeg_user32 :: #system_library,link_always "user32";
    ffmpeg_ole32 :: #system_library,link_always "ole32";
}
