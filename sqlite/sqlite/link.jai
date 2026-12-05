// The one place that knows where the prebuilt archive is. Paths are relative to this file.
#if OS == .LINUX && CPU == .X64        sqlite3_lib :: #library,no_dll "lib/linux-x64/libsqlite3";
else #if OS == .LINUX && CPU == .ARM64 sqlite3_lib :: #library,no_dll "lib/linux-arm64/libsqlite3";
else #if OS == .MACOS && CPU == .ARM64 sqlite3_lib :: #library,no_dll "lib/macos-arm64/libsqlite3";
else #if OS == .MACOS && CPU == .X64   sqlite3_lib :: #library,no_dll "lib/macos-x64/libsqlite3";
else #if OS == .WINDOWS && CPU == .X64 sqlite3_lib :: #library,no_dll "lib/windows-x64/sqlite3";
else #assert(false, "sqlite: no prebuilt library for this OS and CPU");

// sqlite3.c calls these Win32 functions directly. MSVC objects name only the CRT, so say so here.
#if OS == .WINDOWS kernel32 :: #system_library,link_always "kernel32";
