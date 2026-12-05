// The one place that knows where the prebuilt archive is. Paths are relative to this file.
#if OS == .LINUX && CPU == .X64        blake3_lib :: #library,no_dll "lib/linux-x64/libblake3";
else #if OS == .LINUX && CPU == .ARM64 blake3_lib :: #library,no_dll "lib/linux-arm64/libblake3";
else #if OS == .MACOS && CPU == .ARM64 blake3_lib :: #library,no_dll "lib/macos-arm64/libblake3";
else #if OS == .MACOS && CPU == .X64   blake3_lib :: #library,no_dll "lib/macos-x64/libblake3";
else #if OS == .WINDOWS && CPU == .X64 blake3_lib :: #library,no_dll "lib/windows-x64/blake3";
else #assert(false, "blake3: no prebuilt library for this OS and CPU");
