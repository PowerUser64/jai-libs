// For tests that change files for real. `scratch(t)` is a new, empty folder that this test made, and `inside(path)` gives
// the path back if it's in there and otherwise ends the test program, before the call it's an argument of can happen:
//
//     dir := scratch(t);
//     file_delete(inside(tprint("%/x", dir)));
//
// None of it uses the library under test, which may be what's broken. See docs/MAKING_BINDINGS.md, "Tests that change files".
#import "File";
#import "File_Utilities";

// Call it first in the test: Jacket 0.45.0 lets the first tprint overwrite the name that temp_dir gives.
scratch :: (t: *Test) -> string {
    if scratch_test == t return scratch_root();
    base := temp_dir(t);
    if base.count < 4 || base.count + 16 > scratch_buffer.count || !is_directory(base) stop("no temporary folder for this test; run it with `jacket test`", base);
    memcpy(scratch_buffer.data, base.data, base.count);
    for 0..base.count-1 if scratch_buffer[it] == #char "\\" scratch_buffer[it] = #char "/";
    memcpy(scratch_buffer.data + base.count, "/work".data, 5);
    scratch_count = base.count + 5;
    root := scratch_root();
    // One that was there may hold something.
    _, there := is_directory(root);
    if there || file_exists(root) stop("the test's folder exists already", root);
    if !make_directory_if_it_does_not_exist(root) stop("can't make the test's folder", root);
    scratch_test = t;
    return root;
}

// `path`, if it's an entry somewhere in the test's folder, reached through no link.
inside :: (path: string) -> string {
    why := why_not_inside(path);
    if why stop(why, path);
    return path;
}

// Apart from `inside`, so that what it refuses can be tested with nothing at stake.
why_not_inside :: (path: string) -> string {
    root := scratch_root();
    if !root return "no scratch() in this test";
    if path.count <= root.count + 1 || slice(path, 0, root.count) != root || path[root.count] != #char "/" return "outside the test's folder";
    for cast([] u8) path if it == 0 || it == #char "\\" return "not a plain path";
    parts := split(slice(path, root.count + 1, path.count - root.count - 1), "/",, temp);
    so_far := root;
    for parts {
        if it == "" || it == "." || it == ".." return "not a plain path";
        so_far = tprint("%/%", so_far, it);
        if it_index < parts.count - 1 && is_a_link(so_far) return "goes through a link";
    }
    return "";
}

// ---- What the tests need of files and of this program's environment. Writing is always through `inside`. ----

write_text :: (path: string, text: string, loc := #caller_location) {
    expect(write_entire_file(inside(path), text), tprint("can't write %", path), loc = loc);
}

// In temporary storage.
read_text :: (path: string, loc := #caller_location) -> string {
    text, ok := read_entire_file(path, log_errors = false);
    expect(ok, tprint("can't read %", path), loc = loc);
    defer free(text);
    return copy_string(text,, temp);
}

make_folder :: (path: string, loc := #caller_location) {
    expect(make_directory_if_it_does_not_exist(inside(path), recursive = true), tprint("can't make %", path), loc = loc);
}

// 0 when there's no such file.
size_of_file :: (path: string) -> int {
    text, found := read_entire_file(path, log_errors = false);
    size := text.count;
    if !found return 0;
    free(text);
    return size;
}

// A process number a child wrote, to signal. 0, 1 and negative ones would reach whole groups or everything.
read_pid :: (path: string) -> string {
    text := trim(read_text(path));
    n, ok, rest := string_to_int(text);
    if !ok || rest || n <= 1 stop(tprint("\"%\" isn't the number of a process to signal", text), path);
    return text;
}

variable :: (name: string) -> string { return Environment.environment_variable(name); }
#if OS == .WINDOWS {
    set_variable :: (name: string, value: string) { SetEnvironmentVariableA(temp_c_string(name), temp_c_string(value)); }
    unset_variable :: (name: string) { SetEnvironmentVariableA(temp_c_string(name), null); }
    copy_program :: (from: string, to: string) -> bool { return copy_file(from, to); }
    write_program :: (path: string, bytes: string) -> bool { return write_entire_file(path, bytes); }
} else {
    set_variable :: (name: string, value: string) { setenv(temp_c_string(name), temp_c_string(value), 1); }
    unset_variable :: (name: string) { unsetenv(temp_c_string(name)); }
    // With its execute bit, which copy_file doesn't promise.
    copy_program :: (from: string, to: string) -> bool { return copy_file(from, to) && POSIX.chmod(temp_c_string(to), 0x1ed) == 0; }
    write_program :: (path: string, bytes: string) -> bool { return write_entire_file(path, bytes) && POSIX.chmod(temp_c_string(path), 0x1ed) == 0; }
}

#scope_file

Environment :: #import "Extensions/Environment";

scratch_buffer: [2048] u8;
scratch_count: int;
scratch_test: *Test;

scratch_root :: () -> string { return string.{scratch_count, scratch_buffer.data}; }

stop :: (why: string, path: string) {
    print("stopped before touching \"%\": %\n", path, why, to_standard_error = true);
    exit(70);
}

#if OS == .WINDOWS {
    kernel32 :: #system_library "kernel32";
    SetEnvironmentVariableA :: (name: *u8, value: *u8) -> s32 #foreign kernel32;
    GetFileAttributesA :: (path: *u8) -> u32 #foreign kernel32;
    is_a_link :: (path: string) -> bool {
        attributes := GetFileAttributesA(temp_c_string(path));
        return attributes != 0xffff_ffff && (attributes & 0x400) != 0;
    }
} else {
    POSIX :: #import "POSIX";
    libc :: #system_library "libc";
    setenv :: (name: *u8, value: *u8, overwrite: s32) -> s32 #foreign libc;
    unsetenv :: (name: *u8) -> s32 #foreign libc;
    readlink_for_tests :: (path: *u8, target: *u8, size: u64) -> s64 #foreign libc "readlink";
    is_a_link :: (path: string) -> bool {
        // Only a link has something to read that way.
        target: [8] u8;
        return readlink_for_tests(temp_c_string(path), target.data, cast(u64) target.count) >= 0;
    }
}
