// Question: the same with a variable that a procedure fills in, for when a procedure can't stand in an initial value?
// It's what a CLAP plugin must export: `clap_entry`, a struct of a version and C procedures, found by name with dlsym. Round 6 showed that
// a plain number exported as a variable is found.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";

ID :: "exported_struct_filled_at_start";

LIBRARY :: #string END
Probe_Entry :: struct {
    major, minor, revision: u32;
    start: (path: *u8) -> bool #c_call;
    stop: () #c_call;
    number: () -> s64 #c_call;
}
probe_start :: (path: *u8) -> bool #c_call { return path != null; }
probe_stop :: () #c_call {}
probe_number :: () -> s64 #c_call { return 1234; }

#program_export
probe_exported_procedure :: () -> s64 #c_call { return 99; }

#program_export
probe_entry: Probe_Entry;

#program_export
probe_fill :: () -> s64 #c_call {
    probe_entry.major = 1; probe_entry.minor = 2; probe_entry.revision = 3;
    probe_entry.start = probe_start; probe_entry.stop = probe_stop; probe_entry.number = probe_number;
    return 1;
}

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

Probe_Entry :: struct {
    major, minor, revision: u32;
    start: (path: *u8) -> bool #c_call;
    stop: () #c_call;
    number: () -> s64 #c_call;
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
        fill := cast(() -> s64 #c_call) dlsym(handle, "probe_fill".data);
        if fill fill();
        entry := cast(*Probe_Entry) dlsym(handle, "probe_entry".data);
        if !entry { print("FAIL %: the exported procedure is found (it returned %), the exported struct isn't\n", ID, value); return; }
        version_right := entry.major == 1 && entry.minor == 2 && entry.revision == 3;
        if !entry.number || !entry.start { print("FAIL %: the struct is found (version right: %), but its procedures are null\n", ID, version_right); return; }
        started := entry.start("x".data);
        number := entry.number();
        if version_right && started && number == 1234 print("PASS %: the exported struct is found, and its C procedures work\n", ID);
        else print("FAIL %: the struct is found; version right: %, start gave %, number gave %\n", ID, version_right, started, number);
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
