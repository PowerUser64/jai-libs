// Writing a bundle's files, one at a time, for build_plugin. A bundle is made by writing the files this code names over what
// was there. No folder is ever deleted or emptied, so a file that someone else put in a bundle stays.
//
// The rules, which [problem_with] decides without touching the disk:
// - the bundle, and every folder inside it on the way to a file, is a real folder or isn't there yet. A link is refused, so
//   nothing outside the bundle is written or deleted through one;
// - the file's own place is free, or holds a file or a link, which is deleted itself, never what it points at. A folder
//   there is refused;
// - a path inside a bundle has no empty part, `.` or `..`.
//
// tests/bundle.jai loads this file.

#scope_module

#import "Basic";
#import "File";
#import "File_Utilities";

Path_Kind :: enum u8 {
    MISSING;
    FILE;       // anything that's neither of the two below
    FOLDER;
    LINK;       // a symbolic link, whatever it points at, or on Windows a junction as well
}

// What's at `path` itself: a link isn't followed.
path_kind :: (path: string) -> Path_Kind {
    #if OS == .WINDOWS {
        attributes := GetFileAttributesW(Utf8.utf8_to_wide(path,, temp));
        if attributes == 0xFFFF_FFFF return .MISSING;
        if attributes & 0x400 return .LINK;         // FILE_ATTRIBUTE_REPARSE_POINT
        if attributes & 0x10 return .FOLDER;        // FILE_ATTRIBUTE_DIRECTORY
        return .FILE;
    } else {
        target: [4] u8;
        if readlink(temp_c_string(path), target.data, target.count) >= 0 return .LINK;
        folder, there := is_directory(path);
        if there && folder return .FOLDER;
        if there || file_exists(path) return .FILE;
        return .MISSING;
    }
}

// Why `inside`, a path such as "Contents/Resources/moduleinfo.json", can't be written in the folder `bundle`, or "" if it
// can. `kind_of` says what's at a path. With `any_folder`, `bundle` itself may be anything: it's the user's own output folder,
// not a bundle.
problem_with :: (bundle: string, inside: string, kind_of: (path: string) -> Path_Kind, any_folder := false) -> string {
    if !bundle return "no folder to write in";
    if !any_folder {
        problem := folder_problem(bundle, kind_of(bundle));
        if problem return problem;
    }
    start := 0;
    for i: 0..inside.count {
        last := i == inside.count;
        if !last && inside[i] != #char "/" && inside[i] != #char "\\" continue;
        part := inside;
        part.data += start;
        part.count = i - start;
        if !part || part == "." || part == ".." return tprint("\"%\" isn't a path inside a bundle", inside);
        path := tprint("%1/%2", bundle, first_bytes(inside, i));
        kind := kind_of(path);
        if last {
            if kind == .FOLDER return tprint("% is a folder, and a file goes there: move it away", path);
        } else {
            problem := folder_problem(path, kind);
            if problem return problem;
        }
        start = i + 1;
    }
    return "";
}

// Puts a copy of the file `source` at `inside` in `bundle`, making the folders it needs. Returns false, having printed why, if
// it can't.
put_file :: (bundle: string, inside: string, source: string, any_folder := false) -> bool {
    if !file_exists(source) { print("build_plugin: there's no %\n", source); return false; }
    path, ok := make_room(bundle, inside, any_folder);
    if !ok return false;
    if copy_file(source, path) return true;
    print("build_plugin: couldn't copy % to %\n", source, path);
    return false;
}

// The same with the file's text.
put_text :: (bundle: string, inside: string, text: string) -> bool {
    path, ok := make_room(bundle, inside, false);
    if !ok return false;
    if write_entire_file(path, text) return true;
    print("build_plugin: couldn't write %\n", path);
    return false;
}

#scope_file

first_bytes :: (text: string, count: int) -> string {
    result := text;
    result.count = count;
    return result;
}

folder_problem :: (path: string, kind: Path_Kind) -> string {
    if kind == {
        case .LINK; return tprint("% is a link, and a build doesn't write through one: move it away", path);
        case .FILE; return tprint("% is a file, and a folder goes there: move it away", path);
    }
    return "";
}

// Checks, makes the folders, and deletes the one file that was there. The path to write is free afterwards.
make_room :: (bundle: string, inside: string, any_folder: bool) -> path: string, ok: bool {
    problem := problem_with(bundle, inside, path_kind, any_folder);
    if problem { print("build_plugin: %\n", problem); return "", false; }
    make_directory_if_it_does_not_exist(bundle, recursive = true);
    for i: 0..inside.count - 1 {
        if inside[i] == #char "/" || inside[i] == #char "\\" make_directory_if_it_does_not_exist(tprint("%1/%2", bundle, first_bytes(inside, i)));
    }
    path := tprint("%1/%2", bundle, inside);
    kind := path_kind(path);
    if (kind == .FILE || kind == .LINK) && !file_delete(path) {
        print("build_plugin: couldn't replace %: is it in use?\n", path);
        return "", false;
    }
    return path, true;
}

#if OS == .WINDOWS {
    Utf8 :: #import "Windows_Utf8";
    bundle_kernel32 :: #system_library "kernel32";
    GetFileAttributesW :: (path: *u16) -> u32 #c_call #foreign bundle_kernel32;
} else {
    bundle_libc :: #system_library "libc";
    readlink :: (path: *u8, target: *u8, size: u64) -> s64 #c_call #foreign bundle_libc;
}
