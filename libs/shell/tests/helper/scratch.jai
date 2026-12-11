// For tests that change files for real. `scratch(t)` is a new, empty folder that this test made, and `inside(path)` gives
// the path back if it's in there and otherwise ends the test program, before the call it's an argument of can happen:
//
//     dir := scratch(t);
//     rm(inside(tprint("%/x", dir)), recursive = true);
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
    // Beside the folder, so that a listing of it is empty. `entered` looks for it.
    if !write_entire_file(tprint("%/../%", root, MARKER), "") stop("can't write beside the test's folder", root);
    scratch_test = t;
    return root;
}

// Whether the working folder is this test's own, after `error := push_dir(dir);`. A test that uses relative paths returns
// if it isn't, or it would work on whatever folder it was started in.
entered :: (error: string, loc := #caller_location) -> bool {
    ok := !error && scratch_count > 0 && file_exists(tprint("../%", MARKER)) && file_exists(tprint("%/../%", scratch_root(), MARKER));
    expect(ok, tprint("couldn't enter the test's folder: %", error), loc = loc);
    return ok;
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

#scope_file

MARKER :: "jai-shell-test-folder";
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
    GetFileAttributesA :: (path: *u8) -> u32 #foreign kernel32;
    is_a_link :: (path: string) -> bool {
        attributes := GetFileAttributesA(temp_c_string(path));
        return attributes != 0xffff_ffff && (attributes & 0x400) != 0;
    }
} else {
    POSIX :: #import "POSIX";
    is_a_link :: (path: string) -> bool {
        info: POSIX.stat_t;
        return POSIX.lstat(temp_c_string(path), *info) == 0 && (info.st_mode & 0xf000) == 0xa000;
    }
}
