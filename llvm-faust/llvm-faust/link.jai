// The one place that knows where the prebuilt archive is. Paths are relative to this file.
#if OS == .LINUX && CPU == .X64 llvm_faust_lib :: #library,no_dll "lib/linux-x64/libllvm-faust";
else #if OS == .LINUX && CPU == .ARM64 llvm_faust_lib :: #library,no_dll "lib/linux-arm64/libllvm-faust";
else #if OS == .MACOS && CPU == .ARM64 llvm_faust_lib :: #library,no_dll "lib/macos-arm64/libllvm-faust";
else #if OS == .MACOS && CPU == .X64 llvm_faust_lib :: #library,no_dll "lib/macos-x64/libllvm-faust";
else #if OS == .WINDOWS && CPU == .X64 llvm_faust_lib :: #library,no_dll "lib/windows-x64/llvm-faust";
else #assert(false, "llvm-faust: no prebuilt library for this OS and CPU");

// What upstream's BUILDINFO.txt lists as LLVM's system libraries. No program refers to these by name, hence link_always.
#if OS == .LINUX {
    // Part of libc since glibc 2.34; these are for older systems.
    llvm_faust_dl :: #system_library,link_always "dl";
    llvm_faust_pthread :: #system_library,link_always "pthread";
    llvm_faust_rt :: #system_library,link_always "rt";
} else #if OS == .MACOS {
    llvm_faust_cxx :: #system_library,link_always "c++";
} else #if OS == .WINDOWS {
    llvm_faust_psapi :: #system_library,link_always "psapi";
    llvm_faust_shell32 :: #system_library,link_always "shell32";
    llvm_faust_ole32 :: #system_library,link_always "ole32";
    llvm_faust_uuid :: #system_library,link_always "uuid";
    llvm_faust_advapi32 :: #system_library,link_always "advapi32";
    llvm_faust_ws2_32 :: #system_library,link_always "ws2_32";
    llvm_faust_ntdll :: #system_library,link_always "ntdll";
}
