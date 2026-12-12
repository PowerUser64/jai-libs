// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// Always `,no_dll`, even with a shared build beside the archive: LLVM's aborts as it loads, with `CommandLine Error:
// Option 'o' registered more than once!`, so compile-time code must get a clear error from the compiler instead.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";
#scope_export

#if OS == .LINUX && CPU == .X64 llvm_faust_lib :: #library,no_dll "../lib/linux-x64/libllvm-faust";
else #if OS == .LINUX && CPU == .ARM64 llvm_faust_lib :: #library,no_dll "../lib/linux-arm64/libllvm-faust";
else #if OS == .MACOS && CPU == .ARM64 llvm_faust_lib :: #library,no_dll "../lib/macos-arm64/libllvm-faust";
else #if OS == .MACOS && CPU == .X64 llvm_faust_lib :: #library,no_dll "../lib/macos-x64/libllvm-faust";
else #if OS == .WINDOWS && CPU == .X64 llvm_faust_lib :: #library,no_dll "../lib/windows-x64/llvm-faust";
else #assert false "llvm-faust: no prebuilt library for this OS and CPU";

// The archive is too big to commit, so say how to get it. `OS` and `CPU` here are the machine compiling, so this looks
// for the host's archive even under a cross `-check`.
#run {
    #if OS == .LINUX && CPU == .X64 file := "linux-x64/libllvm-faust.a";
    else #if OS == .LINUX && CPU == .ARM64 file := "linux-arm64/libllvm-faust.a";
    else #if OS == .MACOS && CPU == .ARM64 file := "macos-arm64/libllvm-faust.a";
    else #if OS == .MACOS && CPU == .X64 file := "macos-x64/libllvm-faust.a";
    else #if OS == .WINDOWS && CPU == .X64 file := "windows-x64/llvm-faust.lib";
    else return;
    if file_exists(tprint("%../lib/%", #filepath, file)) return;
    compiler_report(tprint("llvm-faust: the archive isn't here (lib/%). It's too big to commit. A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    cd \"%..\" && jaic tools/fetch.jai -exe tools/fetch.bin && tools/fetch.bin", file, #filepath));
}

// What upstream's BUILDINFO.txt lists as LLVM's system libraries. No program refers to these by name, hence link_always.
#if OS == .LINUX {
    // Part of libc since glibc 2.34; these are for older systems.
    llvm_faust_dl :: #system_library,link_always "libdl";
    llvm_faust_pthread :: #system_library,link_always "libpthread";
    llvm_faust_rt :: #system_library,link_always "librt";
    // The archive calls the C math library. Jacket links it anyway, and the official compiler links only what is named.
    llvm_faust_m :: #system_library,link_always "libm";
} else #if OS == .MACOS {
    llvm_faust_cxx :: #system_library,link_always "libc++";
} else #if OS == .WINDOWS {
    llvm_faust_psapi :: #system_library,link_always "psapi";
    llvm_faust_shell32 :: #system_library,link_always "shell32";
    llvm_faust_ole32 :: #system_library,link_always "ole32";
    llvm_faust_uuid :: #system_library,link_always,no_dll "uuid";   // a static library only, so never loaded in `#run`
    llvm_faust_advapi32 :: #system_library,link_always "advapi32";
    llvm_faust_ws2_32 :: #system_library,link_always "ws2_32";
    llvm_faust_ntdll :: #system_library,link_always "ntdll";
}

#load "runtime_helpers.jai";
