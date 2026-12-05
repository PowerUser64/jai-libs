// The one place that knows where the prebuilt archive is. Paths are relative to this file. The archive holds libfaust
// and all of llvm-faust's archive, so a program needs nothing else from either binding.
#if OS == .LINUX && CPU == .X64 faust_lib :: #library,no_dll "lib/linux-x64/libfaust";
else #if OS == .LINUX && CPU == .ARM64 faust_lib :: #library,no_dll "lib/linux-arm64/libfaust";
else #if OS == .MACOS && CPU == .ARM64 faust_lib :: #library,no_dll "lib/macos-arm64/libfaust";
else #if OS == .MACOS && CPU == .X64 faust_lib :: #library,no_dll "lib/macos-x64/libfaust";
else #if OS == .WINDOWS && CPU == .X64 faust_lib :: #library,no_dll "lib/windows-x64/faust";
else #assert(false, "faust: no prebuilt library for this OS and CPU");

// What LLVM's BUILDINFO.txt lists, plus Faust's own ws2_32 and pthread. No program refers to these by name, hence
// link_always. The names differ from llvm-faust's so both modules can be imported together.
#if OS == .LINUX {
    // Part of libc since glibc 2.34; these are for older systems.
    faust_dl :: #system_library,link_always "dl";
    faust_pthread :: #system_library,link_always "pthread";
    faust_rt :: #system_library,link_always "rt";
} else #if OS == .MACOS {
    faust_cxx :: #system_library,link_always "c++";
} else #if OS == .WINDOWS {
    faust_psapi :: #system_library,link_always "psapi";
    faust_shell32 :: #system_library,link_always "shell32";
    faust_ole32 :: #system_library,link_always "ole32";
    faust_uuid :: #system_library,link_always "uuid";
    faust_advapi32 :: #system_library,link_always "advapi32";
    faust_ws2_32 :: #system_library,link_always "ws2_32";
    faust_ntdll :: #system_library,link_always "ntdll";
}
