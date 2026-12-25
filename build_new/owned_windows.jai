// What owned.jai does, on Windows. There are no documented calls that name something in an open folder, so this holds each folder on the way open instead, asking to list it and
// not sharing the right to delete. While it's held nobody can rename or delete it, or put a link in its place, so a path that goes through held folders leads where it did when they
// were opened. Only owned.jai uses these.
//
// One difference is left from Linux and macOS: the last step of a path isn't held. It's only ever removed, renamed or replaced, and each of those acts on a link itself.

Kind :: enum { UNKNOWN; NOTHING; LINK; FOLDER; FILE; }
Made :: enum { FAILED; THERE; MADE; }

Open_Folder :: struct { handle: *void; path: string; }

open_root :: (path: string) -> Open_Folder, ok: bool { f, kind := hold(path, follow = true); return f, kind == .FOLDER; }

open_in :: (folder: *Open_Folder, name: string) -> Open_Folder, Kind { f, kind := hold(tprint("%/%", folder.path, name), follow = false); return f, kind; }

kind_in :: (folder: *Open_Folder, name: string) -> Kind {
    w := wide(tprint("%/%", folder.path, name));
    if !w return .UNKNOWN;
    attributes := GetFileAttributesW(w);
    if attributes == NO_ATTRIBUTES return ifx is_not_there(GetLastError()) then .NOTHING else .UNKNOWN;
    if attributes & REPARSE_POINT return .LINK;
    return ifx attributes & A_FOLDER then .FOLDER else .FILE;
}

close_folder :: (folder: *Open_Folder) {
    if folder.handle CloseHandle(folder.handle);
    folder.handle = null;
}

make_in :: (folder: *Open_Folder, name: string) -> Made {
    w := wide(tprint("%/%", folder.path, name));
    if !w return .FAILED;
    if CreateDirectoryW(w, null) return .MADE;
    THERE_ALREADY :: 183;
    return ifx GetLastError() == THERE_ALREADY then .THERE else .FAILED;
}

names_in :: (folder: *Open_Folder) -> [..] string {
    names: [..] string;
    for entries_in(folder.path) array_add(*names, it.name);
    return names;
}

write_new_in :: (folder: *Open_Folder, text: string) -> name: string, ok: bool {
    GENERIC_WRITE :: 0x4000_0000;
    CREATE_NEW :: 1;
    NORMAL :: 0x80;
    name := "";
    file := INVALID;
    for 1..100 {
        new_files += 1;
        name = copy_string(tprint(".new-%-%", GetCurrentProcessId(), new_files));
        file = CreateFileW(wide(tprint("%/%", folder.path, name)), GENERIC_WRITE, 0, null, CREATE_NEW, NORMAL, null);
        if file != INVALID break;
        THERE_ALREADY :: 80;
        if GetLastError() != THERE_ALREADY return "", false;
    }
    if file == INVALID return "", false;
    rest := text;
    while rest.count {
        count: u32;
        size := ifx rest.count > 0x1000_0000 then 0x1000_0000 else rest.count;
        if !WriteFile(file, rest.data, cast(u32) size, *count, null) || !count { CloseHandle(file); return name, false; }
        rest = from(rest, count);
    }
    return name, CloseHandle(file) != 0;
}

copy_new_in :: (folder: *Open_Folder, source: string) -> name: string, ok: bool {
    from_path := wide(source);
    if !from_path return "", false;
    for 1..100 {
        new_files += 1;
        name := copy_string(tprint(".new-%-%", GetCurrentProcessId(), new_files));
        FAIL_IF_THERE :: 1;
        if CopyFileW(from_path, wide(tprint("%/%", folder.path, name)), FAIL_IF_THERE) return name, true;
        THERE_ALREADY :: 80;
        if GetLastError() != THERE_ALREADY return "", false;   // Windows deletes what it had copied
    }
    return "", false;
}

rename_in :: (a: *Open_Folder, a_name: string, b: *Open_Folder, b_name: string, replace: bool) -> bool {
    from_path := wide(tprint("%/%", a.path, a_name));
    to_path   := wide(tprint("%/%", b.path, b_name));
    REPLACE_EXISTING :: 1;
    flags: u32 = ifx replace then REPLACE_EXISTING else 0;
    if !from_path || !to_path return false;
    // Something that watches new files, such as a virus scanner, can have one open for a moment.
    for 1..20 {
        if MoveFileExW(from_path, to_path, flags) return true;
        ACCESS_DENIED :: 5;
        SHARING_VIOLATION :: 32;
        error := GetLastError();
        if error != ACCESS_DENIED && error != SHARING_VIOLATION return false;
        sleep_milliseconds(50);
    }
    return false;
}

remove_file_in :: (folder: *Open_Folder, name: string) -> bool {
    w := wide(tprint("%/%", folder.path, name));
    if !w return false;
    attributes := GetFileAttributesW(w);
    if attributes == NO_ATTRIBUTES return false;
    // A link to a folder, such as a junction: this removes the link.
    if attributes & A_FOLDER return (attributes & REPARSE_POINT) != 0 && RemoveDirectoryW(w) != 0;
    for 1..20 {
        if DeleteFileW(w) return true;
        // Git makes its objects read-only, and Windows won't delete those.
        READ_ONLY :: 1;
        NORMAL :: 0x80;
        if attributes & READ_ONLY && !(attributes & REPARSE_POINT) SetFileAttributesW(w, NORMAL);
        // A program that has just ended is still open for a moment.
        else sleep_milliseconds(50);
    }
    return false;
}

remove_folder_in :: (folder: *Open_Folder, name: string) -> bool {
    w := wide(tprint("%/%", folder.path, name));
    if !w return false;
    for 1..20 {
        if RemoveDirectoryW(w) return true;
        NOT_EMPTY :: 145;
        error := GetLastError();
        // Files that were deleted while something still had them open are there until it closes them.
        if is_not_there(error) return false;
        sleep_milliseconds(50);
    }
    return false;
}

Lock_Handle :: struct { handle: *void; }   // never closed while the run goes on

// Opens a file that nobody else may open meanwhile. Windows closes it when the process ends.
lock_in :: (folder: *Open_Folder, name: string) -> Lock_Handle, Got {
    h: Lock_Handle;
    READ_AND_WRITE :: 0xC000_0000;
    OPEN_OR_MAKE :: 4;
    THE_LINK_ITSELF :: 0x20_0000;
    handle := CreateFileW(wide(tprint("%/%", folder.path, name)), READ_AND_WRITE, 0, null, OPEN_OR_MAKE, THE_LINK_ITSELF, null);
    if handle == INVALID {
        SHARING_VIOLATION :: 32;
        return h, ifx GetLastError() == SHARING_VIOLATION then Got.TAKEN else .CAN_NOT;
    }
    h.handle = handle;
    return h, .HELD;
}

unlock :: (h: Lock_Handle) { if h.handle CloseHandle(h.handle); }

// Nothing here goes by permissions, but for read-only files: see remove_file_in.
allow_all :: (folder: *Open_Folder) {}
allow_all_in :: (folder: *Open_Folder, name: string) -> bool { return false; }

random_bytes :: (bytes: [] u8) -> bool { return RtlGenRandom(bytes.data, cast(u32) bytes.count) != 0; }

#scope_file

new_files := 0;

INVALID       :: #run cast(*void) -1;
NO_ATTRIBUTES :: 0xffff_ffff;
A_FOLDER      :: 0x10;
REPARSE_POINT :: 0x400;

is_not_there :: (error: u32) -> bool { return error == 2 || error == 3; }   // ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND

hold :: (path: string, follow: bool) -> Open_Folder, Kind {
    f: Open_Folder;
    w := wide(path);
    if !w return f, .UNKNOWN;
    LIST_FOLDER :: 1;
    READ_AND_WRITE :: 3;            // what others may do meanwhile: not delete or rename
    OPEN_EXISTING :: 3;
    BACKUP_SEMANTICS :: 0x200_0000; // needed for a folder
    THE_LINK_ITSELF :: 0x20_0000;
    flags: u32 = BACKUP_SEMANTICS;
    if !follow flags |= THE_LINK_ITSELF;
    handle := CreateFileW(w, LIST_FOLDER, READ_AND_WRITE, null, OPEN_EXISTING, flags, null);
    if handle == cast(*void) -1 return f, ifx is_not_there(GetLastError()) then .NOTHING else .UNKNOWN;
    information: [16] u32;          // BY_HANDLE_FILE_INFORMATION, 52 bytes: the attributes come first
    if !GetFileInformationByHandle(handle, information.data) { CloseHandle(handle); return f, .UNKNOWN; }
    attributes := information[0];
    if attributes & REPARSE_POINT { CloseHandle(handle); return f, .LINK; }
    if !(attributes & A_FOLDER)   { CloseHandle(handle); return f, .FILE; }
    f.handle = handle;
    f.path = copy_string(path);
    return f, .FOLDER;
}

kernel32_for_owned :: #system_library "kernel32";
CreateDirectoryW           :: (path: *u16, security: *void) -> s32 #foreign kernel32_for_owned;
CopyFileW                  :: (from: *u16, to: *u16, fail_if_there: s32) -> s32 #foreign kernel32_for_owned;
DeleteFileW                :: (path: *u16) -> s32 #foreign kernel32_for_owned;
RemoveDirectoryW           :: (path: *u16) -> s32 #foreign kernel32_for_owned;
SetFileAttributesW         :: (path: *u16, attributes: u32) -> s32 #foreign kernel32_for_owned;
MoveFileExW                :: (from: *u16, to: *u16, flags: u32) -> s32 #foreign kernel32_for_owned;
WriteFile                  :: (file: *void, data: *void, size: u32, written: *u32, overlapped: *void) -> s32 #foreign kernel32_for_owned;
GetFileInformationByHandle :: (file: *void, information: *u32) -> s32 #foreign kernel32_for_owned;
advapi32_for_owned :: #system_library "advapi32";
RtlGenRandom :: (bytes: *void, size: u32) -> u8 #foreign advapi32_for_owned "SystemFunction036";
