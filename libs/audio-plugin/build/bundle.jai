// Writing a plugin's files for build_plugin. A bundle is made by writing the files this code names over what was there. No
// folder is ever deleted or emptied, so a file that someone else put in a bundle stays.
//
// The rules, which [name_problem] and [problem_with] decide without changing anything:
// - the plugin's name is one step of a path, so nothing is written or deleted outside the output folder;
// - the bundle, and every folder inside it on the way to a file, is a real folder or isn't there yet. A link is refused, so
//   nothing outside the bundle is written or deleted through one;
// - the file's own place is free, or holds a file or a link, which is deleted itself, never what it points at. A folder
//   there is refused;
// - a path inside a bundle has no empty part, `.` or `..`.
//
// [put_files] checks all the files of all the formats before it writes the first, so a refusal leaves the last build whole.
// The same rules hold for the work folder, `.build/<name>`, and the files there that this library names. What the compiler keeps
// there itself, its object files, it writes in its own way.
//
// tests/bundle.jai loads this file.

#scope_module

#import "Basic";
#import "File";
#import "File_Utilities";
#import "System";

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
        // In this order, as another build may make it meanwhile: a folder that wasn't there a moment ago isn't a file.
        if !file_exists(path) return .MISSING;
        return ifx is_directory(path) then .FOLDER else .FILE;
    }
}

// Why a plugin can't have this name, or "" if it can. It names files beside each other, so it's one step of a path: anything
// but a separator, `.`, `..` and control characters, and on Windows what that system gives a meaning.
name_problem :: (name: string) -> string {
    if !name return "the plugin has no name";
    if name == "." || name == ".." return tprint("\"%\" isn't a name for a file", name);
    for cast([] u8) name {
        if it == #char "/" || it == #char "\\" return tprint("the name \"%\" has a path separator in it. Say where the files go with output_dir", name);
        if it < 32 || it == 127 return "the plugin's name has a control character in it";
        #if OS == .WINDOWS {
            for c: cast([] u8) "<>:\"|?*" if it == c return tprint("Windows allows none of < > : \" | ? * in a file's name, and the plugin's is \"%\"", name);
        }
    }
    return "";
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

// One file that goes into a folder: a copy of `source`, or `text` if there's none.
Put :: struct {
    folder: string;
    inside: string;
    source: string;
    text: string;
    any_folder: bool;   // see [problem_with]
    move: bool;         // move `source` there rather than copy it, which keeps its permissions
}

// Writes them all, having checked them all first: if one can't go where it should, none is written. The result says why, and is
// empty if it worked. What no check foresees, such as a full disk, a file in use, or on Windows a permission, can still stop it half way.
put_files :: (files: [] Put) -> problem: string {
    for files {
        problem := problem_with(it.folder, it.inside, path_kind, it.any_folder);
        if problem return problem;
        if it.source && path_kind(it.source) == .MISSING return tprint("there's no %", it.source);
        closed := closed_folder(tprint("%1/%2", it.folder, it.inside));
        if closed return tprint("% can't be written in: this user has no permission, or the disk is read-only", closed);
    }
    for files {
        problem := make_room(it.folder, it.inside, it.any_folder);
        if problem return problem;
        path := tprint("%1/%2", it.folder, it.inside);
        if !it.source   { if !write_entire_file(path, it.text) return tprint("couldn't write %: the disk may be full, or this user may not write there", path); }
        else if it.move { if !file_move(it.source, path)       return tprint("couldn't move % to %", it.source, path); }
        else            { if !copy_file(it.source, path)       return tprint("couldn't copy % to %", it.source, path); }
    }
    return "";
}

// Makes `inside` a folder in `folder`, through no link.
make_work_folder :: (folder: string, inside: string) -> problem: string {
    inside_it := tprint("%/lock", inside);
    problem := problem_with(folder, inside_it, path_kind, any_folder = true);
    if !problem make_folders(folder, inside_it);
    return problem;
}

// Deletes the files in that folder that are `names`, so that what's written there next is a new file, and not one that has
// another name elsewhere. Nothing is deleted if one of them can't be.
clear_work_files :: (folder: string, inside: string, names: [] string) -> problem: string {
    for names {
        problem := problem_with(folder, tprint("%1/%2", inside, it), path_kind, any_folder = true);
        if problem return problem;
    }
    for names {
        problem := make_room(folder, tprint("%1/%2", inside, it), any_folder = true);
        if problem return problem;
    }
    return "";
}

// Takes the file at `path` for this process alone, until [unlock] or the process's end, however it ends. `busy` if another has
// it. On a file system that can't lock, nobody has.
Build_Lock :: struct { handle: s64 = -1; }

lock :: (path: string) -> Build_Lock, busy: bool {
    kind := path_kind(path);
    #if OS == .WINDOWS {
        if kind != .MISSING && kind != .FILE return .{}, false;
        // For writing, shared with nobody, made if it isn't there.
        handle := CreateFileW(Utf8.utf8_to_wide(path,, temp), 0x4000_0000, 0, null, 4, 0x80, null);
        if handle == -1 return .{}, GetLastError() == 32;       // ERROR_SHARING_VIOLATION
        return .{handle}, false;
    } else {
        if kind == .MISSING write_entire_file(path, "");
        else if kind != .FILE return .{}, false;
        file := open(temp_c_string(path), 2);                   // O_RDWR
        if file < 0 return .{}, false;
        if flock(file, 2 | 4) == 0 return .{file}, false;       // LOCK_EX | LOCK_NB
        error := cast(s64) get_error_value();
        close(file);
        #if OS == .MACOS WOULD_BLOCK :: 35; else WOULD_BLOCK :: 11;
        return .{}, error == WOULD_BLOCK;
    }
}

unlock :: (l: Build_Lock) {
    if l.handle < 0 return;
    #if OS == .WINDOWS CloseHandle(l.handle);
    else               close(cast(s32) l.handle);
}

// `--version-script=<path>`, say, as one word of a command that a POSIX shell reads.
for_the_shell :: (argument: string) -> string {
    plain := argument.count > 0;
    quote := false;
    for cast([] u8) argument {
        if it == #char "'" quote = true;
        letter := (it >= #char "a" && it <= #char "z") || (it >= #char "A" && it <= #char "Z") || (it >= #char "0" && it <= #char "9");
        if !letter && it != #char "/" && it != #char "." && it != #char "-" && it != #char "_" && it != #char "=" plain = false;
    }
    if plain return argument;
    if !quote return tprint("'%'", argument);
    b: String_Builder;
    b.allocator = temp;
    append(*b, #char "\"");
    for cast([] u8) argument {
        if it == #char "\"" || it == #char "\\" || it == #char "$" || it == #char "`" append(*b, #char "\\");
        append(*b, it);
    }
    append(*b, #char "\"");
    return builder_to_string(*b,, temp);
}

// Why codesign wouldn't sign the macOS bundle `bundle` once it's built, or "" if nothing is known against it. Right in Contents, and in
// Contents/MacOS, codesign takes every file for a program, and refuses the whole bundle if one of them has no signature of its own.
// `binary` is the bundle's own program, which gets its signature with the bundle. `is_signed` says whether a file has one.
signing_problem :: (bundle: string, binary: string, is_signed: (path: string) -> bool) -> problem: string {
    // What codesign's own rules leave out, or take as a plain file, right in Contents.
    PLAIN :: string.["Info.plist", "PkgInfo", "version.plist", "embedded.provisionprofile", "CodeResources"];
    if path_kind(bundle) != .FOLDER return "";
    for folder: string.["Contents", "Contents/MacOS"] {
        path := tprint("%1/%2", bundle, folder);
        if path_kind(path) != .FOLDER continue;
        names: [..] string;
        names.allocator = temp;
        visit_files(path, false, *names, (info: *File_Visit_Info, names: *[..] string) {
            array_add(names, copy_string(info.short_name,, temp));
        }, visit_files = true, visit_directories = false, follow_directory_symlinks = false);
        for name: names {
            if name == ".DS_Store" continue;
            if folder == "Contents" { for PLAIN if it == name continue name; }
            else if name == binary continue;
            file := tprint("%1/%2", path, name);
            if path_kind(file) != .FILE || is_signed(file) continue;
            return tprint("% would keep codesign from signing the bundle: it takes every file there for a program, and this one isn't signed. Move it to Contents/Resources, or out of the bundle", file);
        }
    }
    return "";
}

// Replaces the one NUL-terminated `from` in `bytes` with `to`, of the same length. What's before it may be anything: the linker puts
// the sections of a library right after each other, so the byte before a section's first string is the end of something else.
rename_string :: (bytes: string, from: string, to: string) -> problem: string {
    assert(from.count > 0 && from.count == to.count);
    found := -1;
    for i: 0..bytes.count - from.count - 1 {
        if bytes[i] != from[0] || bytes[i + from.count] != 0 continue;
        part := bytes;
        part.data += i;
        part.count = from.count;
        if part != from continue;
        if found >= 0 return tprint("% is there twice", from);
        found = i;
    }
    if found < 0 return tprint("there's no %", from);
    memcpy(bytes.data + found, to.data, to.count);
    return "";
}

#scope_file

first_bytes :: (text: string, count: int) -> string {
    result := text;
    result.count = count;
    return result;
}

// The folder that `path` would be made in, or that its missing folders would, if this user can't write there. Otherwise "". Not
// known on Windows, where only trying tells: always "".
closed_folder :: (path: string) -> string {
    #if OS != .WINDOWS {
        folder := path;
        while true {
            while folder.count > 0 && folder[folder.count - 1] != #char "/" folder.count -= 1;
            while folder.count > 1 && folder[folder.count - 1] == #char "/" folder.count -= 1;
            if !folder folder = ".";
            if path_kind(folder) == .MISSING && folder != "." continue;
            // Writing in a folder takes the permission to write it and to go through it.
            return ifx access(temp_c_string(folder), 2 | 1) == 0 then "" else folder;       // W_OK | X_OK
        }
    }
    return "";
}

folder_problem :: (path: string, kind: Path_Kind) -> string {
    if kind == {
        case .LINK; return tprint("% is a link, and a build doesn't write through one: move it away", path);
        case .FILE; return tprint("% is a file, and a folder goes there: move it away", path);
    }
    return "";
}

make_folders :: (folder: string, inside: string) {
    make_directory_if_it_does_not_exist(folder, recursive = true);
    for i: 0..inside.count - 1 {
        if inside[i] == #char "/" || inside[i] == #char "\\" make_directory_if_it_does_not_exist(tprint("%1/%2", folder, first_bytes(inside, i)));
    }
}

// Checks, makes the folders, and deletes the one file that was there. The path to write is free afterwards.
make_room :: (folder: string, inside: string, any_folder: bool) -> problem: string {
    problem := problem_with(folder, inside, path_kind, any_folder);
    if problem return problem;
    make_folders(folder, inside);
    path := tprint("%1/%2", folder, inside);
    if path_kind(path) != .MISSING && !file_delete(path) return tprint("couldn't replace %: it may be in use, or this user may not write in its folder", path);
    return "";
}

#if OS == .WINDOWS {
    Utf8 :: #import "Windows_Utf8";
    bundle_kernel32 :: #system_library "kernel32";
    GetFileAttributesW :: (path: *u16) -> u32 #c_call #foreign bundle_kernel32;
    CreateFileW :: (path: *u16, access: u32, share: u32, security: *void, creation: u32, flags: u32, template: *void) -> s64 #c_call #foreign bundle_kernel32;
    CloseHandle :: (handle: s64) -> s32 #c_call #foreign bundle_kernel32;
    GetLastError :: () -> u32 #c_call #foreign bundle_kernel32;
} else {
    bundle_libc :: #system_library "libc";
    readlink :: (path: *u8, target: *u8, size: u64) -> s64 #c_call #foreign bundle_libc;
    access :: (path: *u8, mode: s32) -> s32 #c_call #foreign bundle_libc;
    open  :: (path: *u8, flags: s32) -> s32 #c_call #foreign bundle_libc;      // only without a third argument
    flock :: (file: s32, operation: s32) -> s32 #c_call #foreign bundle_libc;
    close :: (file: s32) -> s32 #c_call #foreign bundle_libc;
}
