// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// There is no shared build for compile-time use: libgit2 works on repositories on disk and over the network at run
// time. So `,no_dll` everywhere, which also keeps `#run` from silently loading a system libgit2 of some other version.
#if OS == .LINUX && CPU == .X64        git2_lib :: #library,no_dll "../lib/linux-x64/libgit2";
else #if OS == .LINUX && CPU == .ARM64 git2_lib :: #library,no_dll "../lib/linux-arm64/libgit2";
else #if OS == .MACOS && CPU == .ARM64 git2_lib :: #library,no_dll "../lib/macos-arm64/libgit2";
else #if OS == .MACOS && CPU == .X64   git2_lib :: #library,no_dll "../lib/macos-x64/libgit2";
else #if OS == .WINDOWS && CPU == .X64 git2_lib :: #library,no_dll "../lib/windows-x64/git2";
else #assert false "git2: no prebuilt library for this OS and CPU";

// What the archive needs from the system.
// Linux: pthreads, which glibc before 2.34 keeps in libpthread. mbedTLS is inside the archive.
// macOS: Security and CoreFoundation, for SecureTransport, and iconv, for file names in decomposed Unicode.
// Windows: WinHTTP for HTTP and HTTPS, Winsock, SSPI (secur32) for NTLM and Negotiate, crypt32 for certificates,
// rpcrt4 and ole32 for GUIDs and COM strings, advapi32 for random numbers. All have DLLs.
#if OS == .LINUX {
    git2_pthread :: #system_library,link_always "libpthread";
} else #if OS == .MACOS {
    git2_security        :: #system_library,link_always "Security";
    git2_core_foundation :: #system_library,link_always "CoreFoundation";
    git2_iconv           :: #system_library,link_always "libiconv";
} else #if OS == .WINDOWS {
    git2_winhttp  :: #system_library,link_always "winhttp";
    git2_ws2_32   :: #system_library,link_always "ws2_32";
    git2_secur32  :: #system_library,link_always "secur32";
    git2_crypt32  :: #system_library,link_always "crypt32";
    git2_rpcrt4   :: #system_library,link_always "rpcrt4";
    git2_ole32    :: #system_library,link_always "ole32";
    git2_advapi32 :: #system_library,link_always "advapi32";
}

// The archive isn't in git: it comes from a release, or with a package. Inside `#run`, OS and CPU are the machine compiling,
// so a cross-target check, which links nothing, isn't asked for an archive it doesn't need.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

#if OS == .LINUX && CPU == .X64 TARGET_ARCHIVE :: "linux-x64/libgit2.a";
else #if OS == .LINUX && CPU == .ARM64 TARGET_ARCHIVE :: "linux-arm64/libgit2.a";
else #if OS == .MACOS && CPU == .ARM64 TARGET_ARCHIVE :: "macos-arm64/libgit2.a";
else #if OS == .MACOS && CPU == .X64 TARGET_ARCHIVE :: "macos-x64/libgit2.a";
else #if OS == .WINDOWS && CPU == .X64 TARGET_ARCHIVE :: "windows-x64/git2.lib";
else TARGET_ARCHIVE :: "";

#run {
    host := "";
    if OS == .LINUX && CPU == .X64 host = "linux-x64/libgit2.a";
    if OS == .LINUX && CPU == .ARM64 host = "linux-arm64/libgit2.a";
    if OS == .MACOS && CPU == .ARM64 host = "macos-arm64/libgit2.a";
    if OS == .MACOS && CPU == .X64 host = "macos-x64/libgit2.a";
    if OS == .WINDOWS && CPU == .X64 host = "windows-x64/git2.lib";
    if host != TARGET_ARCHIVE return;
    if file_exists(tprint("%../lib/%", #filepath, TARGET_ARCHIVE)) return;
    compiler_report(tprint("git2: the archive for this platform isn't here (%../lib/%). A package holds one platform's archive, and the others are at https://github.com/PowerUser64/jai-libs/releases. In a clone or submodule of jai-libs, get it with:\n    jaic \"%../../../build.jai\" -interp -- libs git2", #filepath, TARGET_ARCHIVE, #filepath));
}
