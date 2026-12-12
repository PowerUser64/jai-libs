// The one place that knows where the prebuilt archive is. Paths are relative to this file. The archive holds libfaust
// and all of llvm-faust's archive, so a program needs nothing else from either binding.
//
// `,no_dll` is deliberate and unconditional, so a .so next to the archive isn't picked up. Other bindings call theirs from
// `#run` that way, but a shared libfaust aborts as soon as it loads (`CommandLine Error: Option 'o' registered more than
// once!`), and without `,no_dll` `#run` could load a system libfaust of another version. Compile-time calls fail instead,
// with the message in ../module.jai.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

#if OS == .LINUX && CPU == .X64 TARGET_ARCHIVE :: "linux-x64/libfaust.a";
else #if OS == .LINUX && CPU == .ARM64 TARGET_ARCHIVE :: "linux-arm64/libfaust.a";
else #if OS == .MACOS && CPU == .ARM64 TARGET_ARCHIVE :: "macos-arm64/libfaust.a";
else #if OS == .MACOS && CPU == .X64 TARGET_ARCHIVE :: "macos-x64/libfaust.a";
else #if OS == .WINDOWS && CPU == .X64 TARGET_ARCHIVE :: "windows-x64/faust.lib";
else TARGET_ARCHIVE :: "";

// The archive is too big to commit. Inside `#run`, OS and CPU are the machine compiling, so a cross-target check, which
// links nothing, isn't asked for an archive it doesn't need.
#run {
    host := "";
    if OS == .LINUX && CPU == .X64 host = "linux-x64/libfaust.a";
    if OS == .LINUX && CPU == .ARM64 host = "linux-arm64/libfaust.a";
    if OS == .MACOS && CPU == .ARM64 host = "macos-arm64/libfaust.a";
    if OS == .MACOS && CPU == .X64 host = "macos-x64/libfaust.a";
    if OS == .WINDOWS && CPU == .X64 host = "windows-x64/faust.lib";
    if host != TARGET_ARCHIVE return;

    if file_exists(tprint("%../lib/%", #filepath, TARGET_ARCHIVE)) return;
    compiler_report(tprint("faust: the archive for this platform isn't here (%../lib/%). A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../tools/fetch.jai\" -exe \"%../tools/fetch.bin\" && \"%../tools/fetch.bin\"", #filepath, TARGET_ARCHIVE, #filepath, #filepath, #filepath));
}
#scope_export

#if OS == .LINUX && CPU == .X64 faust_lib :: #library,no_dll "../lib/linux-x64/libfaust";
else #if OS == .LINUX && CPU == .ARM64 faust_lib :: #library,no_dll "../lib/linux-arm64/libfaust";
else #if OS == .MACOS && CPU == .ARM64 faust_lib :: #library,no_dll "../lib/macos-arm64/libfaust";
else #if OS == .MACOS && CPU == .X64 faust_lib :: #library,no_dll "../lib/macos-x64/libfaust";
else #if OS == .WINDOWS && CPU == .X64 faust_lib :: #library,no_dll "../lib/windows-x64/faust";
else #assert false "faust: no prebuilt library for this OS and CPU";

// From the LLVM in the archive, for ../target.jai. The text is LLVM's: "+sse2,+avx,-avx512f,...". Free it with LLVMDisposeMessage.
LLVMGetHostCPUFeatures :: () -> *u8 #c_call #foreign faust_lib;
LLVMDisposeMessage :: (message: *u8) -> void #c_call #foreign faust_lib;

// What LLVM's BUILDINFO.txt lists, plus Faust's own ws2_32 and pthread. No program refers to these by name, hence
// link_always. The names differ from llvm-faust's so both modules can be imported together.
#if OS == .LINUX {
    // Part of libc since glibc 2.34; these are for older systems.
    faust_dl :: #system_library,link_always "libdl";
    faust_pthread :: #system_library,link_always "libpthread";
    faust_rt :: #system_library,link_always "librt";
    // The archive calls the C math library. Jacket links it anyway, and the official compiler links only what is named.
    faust_m :: #system_library,link_always "libm";
} else #if OS == .MACOS {
    faust_cxx :: #system_library,link_always "libc++";
} else #if OS == .WINDOWS {
    faust_psapi :: #system_library,link_always "psapi";
    faust_shell32 :: #system_library,link_always "shell32";
    faust_ole32 :: #system_library,link_always "ole32";
    faust_uuid :: #system_library,link_always,no_dll "uuid";   // a static library only, so never loaded in `#run`
    faust_advapi32 :: #system_library,link_always "advapi32";
    faust_ws2_32 :: #system_library,link_always "ws2_32";
    faust_ntdll :: #system_library,link_always "ntdll";
}
