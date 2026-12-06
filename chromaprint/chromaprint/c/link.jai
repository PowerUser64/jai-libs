// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// With a shared build next to the Linux archive (see tools/make_shared.jai), compile-time code can call Chromaprint in
// `#run`, and the final program still links the archive. Without one, `,no_dll` keeps `#run` from silently loading a
// system libchromaprint of some other version.
#scope_file
#import "Basic";
#import "File_Utilities";
#scope_export

#if OS == .LINUX && CPU == .X64 {
    #if #run file_exists(tprint("%../lib/linux-x64/libchromaprint.so", #filepath)) chromaprint_lib :: #library "../lib/linux-x64/libchromaprint";
    else                                                                           chromaprint_lib :: #library,no_dll "../lib/linux-x64/libchromaprint";
} else #if OS == .LINUX && CPU == .ARM64 {
    #if #run file_exists(tprint("%../lib/linux-arm64/libchromaprint.so", #filepath)) chromaprint_lib :: #library "../lib/linux-arm64/libchromaprint";
    else                                                                             chromaprint_lib :: #library,no_dll "../lib/linux-arm64/libchromaprint";
}
else #if OS == .MACOS && CPU == .ARM64 chromaprint_lib :: #library,no_dll "../lib/macos-arm64/libchromaprint";
else #if OS == .MACOS && CPU == .X64   chromaprint_lib :: #library,no_dll "../lib/macos-x64/libchromaprint";
else #if OS == .WINDOWS && CPU == .X64 chromaprint_lib :: #library,no_dll "../lib/windows-x64/chromaprint";
else #assert(false, "chromaprint: no prebuilt library for this OS and CPU");

// What the archive needs from the system. On Linux, the libm functions; the archive contains its own small C++ runtime,
// made private to it. macOS has no such step, so it uses its own libc++. On Windows, the objects name the /MD CRT.
#if OS == .LINUX chromaprint_m     :: #system_library,link_always "m";
#if OS == .MACOS chromaprint_libcpp :: #system_library,link_always "c++";
