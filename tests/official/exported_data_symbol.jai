// Question: can a shared library export a variable with #program_export? A CLAP plugin must export the struct `clap_entry`;
// libs/audio-plugin writes it as assembly with @Module_Asm, a note only Jacket acts on.
// #run builds a small shared library in a workspace. The program loads it with dlopen and asks dlsym for an
// exported procedure (to show that looking up works at all) and for the exported variable.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";

ID :: "exported_data_symbol";

LIBRARY :: #string END
#program_export
probe_exported_procedure :: () -> s64 #c_call { return probe_exported_data; }  // so the variable is used

#program_export
probe_exported_data: s64 = 1234;
END

#if OS != .WINDOWS {
    #if OS == .LINUX  dl :: #system_library "libdl";
    else              dl :: #system_library "libc";
    dlopen :: (path: *u8, mode: s32) -> *void #foreign dl;
    dlsym :: (handle: *void, name: *u8) -> *void #foreign dl;
}

#run,stallable {
    dir := scratch_dir();
    for library_names(dir) if file_exists(it) file_delete(it);
    w := compiler_create_workspace("probe_library");
    options := get_build_options(w);
    options.output_type = .DYNAMIC_LIBRARY;
    options.output_path = dir;
    #if OS == .LINUX  options.output_executable_name = "probe_library.so";  // as libs/audio-plugin/build does
    else #if OS == .MACOS  options.output_executable_name = "probe_library.dylib";
    else options.output_executable_name = "probe_library";
    set_optimization(*options, .OPTIMIZED);  // Jacket's unoptimized build of this library doesn't link on Linux x64
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string(LIBRARY, w);
    while true {
        message := compiler_wait_for_message();
        if message.workspace == w && message.kind == .COMPLETE break;
    }
    compiler_end_intercept(w);
}

// What a compiler may call it.
library_names :: (dir: string) -> [..] string {
    names: [..] string;
    for string.["probe_library.so", "libprobe_library.so", "probe_library.so.so", "probe_library.dylib",
                       "libprobe_library.dylib", "probe_library.dylib.dylib", "probe_library"]
        array_add(*names, tprint("%/%", dir, it));
    return names;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    #if OS == .WINDOWS {
        print("INFO %: not this platform (uses dlopen), skipped on %\n", ID, OS);
    } else {
        path := "";
        for library_names(scratch_dir()) if file_exists(it) { path = it; break; }
        if !path.count { print("FAIL %: NO ANSWER: no shared library was built under a name this looks for\n", ID); return; }
        handle := dlopen(temp_c_string(path), 2);
        if !handle { print("FAIL %: NO ANSWER: the library was built, but dlopen couldn't load it\n", ID); return; }
        procedure := cast(() -> s64 #c_call) dlsym(handle, "probe_exported_procedure".data);
        if !procedure { print("FAIL %: NO ANSWER: dlsym doesn't find the exported procedure either\n", ID); return; }
        value := procedure();
        data := cast(*s64) dlsym(handle, "probe_exported_data".data);
        if !data print("FAIL %: the exported procedure is found (it returned %), the exported variable isn't\n", ID, value);
        else if data.* == 1234 print("PASS %: the exported variable is found and holds 1234\n", ID);
        else print("FAIL %: the exported variable is found but holds %\n", ID, data.*);
    }
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

scratch_dir :: () -> string {
    out := tprint("%.out", here());
    make_directory_if_it_does_not_exist(out);
    dir := tprint("%/%", out, ID);
    make_directory_if_it_does_not_exist(dir);
    return dir;
}
