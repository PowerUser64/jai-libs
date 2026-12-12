// The raw C API, as C: see "The raw module" in docs/MAKING_BINDINGS.md. This file is the same in every binding but for the name.
//
// A program that writes `#import "chromaprint/c"` must get the same module as this library, or handles don't pass between them. On Jacket (which has
// BUILD_OS) a folder is one module however it's imported, so this imports it by file. The official compiler takes a module imported by name and
// by file for two. So there this goes by name if the name leads to this library's own folder, and by file otherwise, and whenever that isn't sure.
#scope_module
#if #exists(BUILD_OS) C :: #import,file "c/module.jai";
else #if #run raw_module_by_name_is_this_one("chromaprint/c") C :: #import "chromaprint/c";
else C :: #import,file "c/module.jai";

#scope_file
Raw_Basic    :: #import "Basic";
Raw_Compiler :: #import "Compiler";
Raw_Files    :: #import "File_Utilities";

// The compiler takes the first folder of the import path that has the name, as a file or as a folder.
raw_module_by_name_is_this_one :: (name: string) -> bool {
    #if IS_CROSS_COMPILING return false;  // what's below calls the target's C library
    ours := raw_real_path(Raw_Basic.tprint("%c", #filepath));
    if !ours.count return false;
    for Raw_Compiler.get_build_options().import_path {
        theirs := Raw_Basic.tprint("%/%", it, name);
        if Raw_Files.file_exists(Raw_Basic.tprint("%.jai", theirs)) return false;
        real := raw_real_path(theirs);
        if real.count return real == ours;
    }
    return false;
}

// The folder's absolute path with links resolved, or "" if it isn't there. On Windows links stay, so a folder reached through one counts as another.
#if OS == .WINDOWS {
    raw_kernel32 :: #system_library "kernel32";
    raw_full_path :: (path: *u8, size: u32, full: *u8, name: **u8) -> u32 #c_call #foreign raw_kernel32 "GetFullPathNameA";
    raw_real_path :: (path: string) -> string {
        if !Raw_Files.file_exists(Raw_Basic.tprint("%/module.jai", path)) return "";
        space: [4096] u8;
        count := raw_full_path(Raw_Basic.temp_c_string(path), xx space.count, space.data, null);
        if count >= space.count return "";
        for * space if it.* >= #char "A" && it.* <= #char "Z" it.* += 32;
        return raw_text(space.data, count);
    }
} else {
    raw_libc :: #system_library "libc";
    raw_realpath :: (path: *u8, resolved: *u8) -> *u8 #c_call #foreign raw_libc "realpath";
    raw_real_path :: (path: string) -> string {
        space: [4096] u8;
        if raw_realpath(Raw_Basic.temp_c_string(path), space.data) == null return "";
        count := 0;
        while space[count] != 0 count += 1;
        return raw_text(space.data, count);
    }
}

raw_text :: (data: *u8, count: int) -> string {
    text: string;
    text.data = data;
    text.count = count;
    return Raw_Basic.copy_string(text);
}
