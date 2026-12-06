// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// With a shared build next to the Linux archive (see tools/make_shared.jai), compile-time code can call BLAKE3 in `#run`,
// and the final program still links the archive. Without one, `,no_dll` keeps `#run` from silently loading a system
// libblake3 of some other version.
#scope_file
#import "Basic";
#import "File_Utilities";
#scope_export

#if OS == .LINUX && CPU == .X64 {
    #if #run file_exists(tprint("%../lib/linux-x64/libblake3.so", #filepath)) blake3_lib :: #library "../lib/linux-x64/libblake3";
    else                                                                      blake3_lib :: #library,no_dll "../lib/linux-x64/libblake3";
} else #if OS == .LINUX && CPU == .ARM64 {
    #if #run file_exists(tprint("%../lib/linux-arm64/libblake3.so", #filepath)) blake3_lib :: #library "../lib/linux-arm64/libblake3";
    else                                                                        blake3_lib :: #library,no_dll "../lib/linux-arm64/libblake3";
}
else #if OS == .MACOS && CPU == .ARM64 blake3_lib :: #library,no_dll "../lib/macos-arm64/libblake3";
else #if OS == .MACOS && CPU == .X64   blake3_lib :: #library,no_dll "../lib/macos-x64/libblake3";
else #if OS == .WINDOWS && CPU == .X64 blake3_lib :: #library,no_dll "../lib/windows-x64/blake3";
else #assert(false, "blake3: no prebuilt library for this OS and CPU");
