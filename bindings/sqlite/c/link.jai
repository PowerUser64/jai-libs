// The one place that knows where the prebuilt archive is. Paths are relative to this file.
//
// With a shared build next to the Linux archive (see tools/make_shared.jai), compile-time code can call SQLite in `#run`,
// and the final program still links the archive. Without one, `,no_dll` keeps `#run` from silently loading a system
// libsqlite3 of some other version.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";

LIBRARY_NAME :: "sqlite";
#if OS == .LINUX && !IS_CROSS_COMPILING Dl :: #import "POSIX";

// True if the shared build `name` (under ../lib/) is here and this system can load it. One that's here but won't load,
// such as one needing a newer glibc than this system has, gets a warning and is left alone, so compile-time calls fail
// as they would without it rather than with a confusing message.
shared_build_loads :: (name: string) -> bool {
    path := tprint("%../lib/%", #filepath, name);
    if !file_exists(path) return false;
    #if OS == .LINUX && !IS_CROSS_COMPILING {
        if Dl.dlopen(temp_c_string(path), Dl.RTLD_NOW) return true;
        // Under the compiler, dlerror() can come back empty.
        error := Dl.dlerror();
        reason := ifx error then tprint(" (%)", to_string(error)) else "";
        compiler_report(tprint("%: % is here but can't be loaded%, perhaps for needing a newer glibc, so compile-time calls are unavailable. Rebuild it with tools/make_shared.jai, or delete it.", LIBRARY_NAME, path, reason), mode = .WARNING);
    }
    return false;
}
#scope_export

#if OS == .LINUX && CPU == .X64 {
    #if #run shared_build_loads("linux-x64/libsqlite3.so") sqlite3_lib :: #library "../lib/linux-x64/libsqlite3";
    else                                                   sqlite3_lib :: #library,no_dll "../lib/linux-x64/libsqlite3";
} else #if OS == .LINUX && CPU == .ARM64 {
    #if #run shared_build_loads("linux-arm64/libsqlite3.so") sqlite3_lib :: #library "../lib/linux-arm64/libsqlite3";
    else                                                     sqlite3_lib :: #library,no_dll "../lib/linux-arm64/libsqlite3";
}
else #if OS == .MACOS && CPU == .ARM64 sqlite3_lib :: #library,no_dll "../lib/macos-arm64/libsqlite3";
else #if OS == .MACOS && CPU == .X64   sqlite3_lib :: #library,no_dll "../lib/macos-x64/libsqlite3";
else #if OS == .WINDOWS && CPU == .X64 sqlite3_lib :: #library,no_dll "../lib/windows-x64/sqlite3";
else #assert(false, "sqlite: no prebuilt library for this OS and CPU");

// sqlite3.c calls these Win32 functions directly. MSVC objects name only the CRT, so say so here.
#if OS == .WINDOWS kernel32 :: #system_library,link_always "kernel32";
