// What the build asks of the operating system beyond the standard modules. Each call is declared here with plain types, so it
// doesn't depend on how a compiler's own modules declare it. Nothing here changes the disk: that's owned.jai's alone.

// Whether something is a link. UNKNOWN is an answer of its own: callers that could do harm take it as a reason to stop.
Link_Answer :: enum { UNKNOWN; NOTHING_THERE; LINK; NOT_A_LINK; }

Entry :: struct { name: string; is_folder: bool; }  // a link to a folder may be either: ask link_at first

#if OS == .WINDOWS {
    kernel32_for_disk :: #system_library "kernel32";
    GetFileAttributesW        :: (path: *u16) -> u32 #foreign kernel32_for_disk;
    GetLastError              :: () -> u32 #foreign kernel32_for_disk;
    CreateFileW               :: (path: *u16, access: u32, share: u32, security: *void, how: u32, flags: u32, template: *void) -> *void #foreign kernel32_for_disk;
    GetFinalPathNameByHandleW :: (file: *void, path: *u16, size: u32, flags: u32) -> u32 #foreign kernel32_for_disk;
    CloseHandle               :: (handle: *void) -> s32 #foreign kernel32_for_disk;
    GetEnvironmentVariableW   :: (name: *u16, value: *u16, size: u32) -> u32 #foreign kernel32_for_disk;
    SetEnvironmentVariableW   :: (name: *u16, value: *u16) -> s32 #foreign kernel32_for_disk;
    GetCurrentProcessId       :: () -> u32 #foreign kernel32_for_disk;
    CreateJobObjectW          :: (security: *void, name: *u16) -> *void #foreign kernel32_for_disk;
    SetInformationJobObject   :: (job: *void, kind: s32, information: *void, size: u32) -> s32 #foreign kernel32_for_disk;
    AssignProcessToJobObject  :: (job: *void, process: *void) -> s32 #foreign kernel32_for_disk;
    GetCurrentProcess         :: () -> *void #foreign kernel32_for_disk;

    Wide_Text :: #import "Windows_Utf8";

    // In temporary storage. Null for text that isn't UTF-8, which no call here accepts.
    wide :: (text: string) -> *u16 {
        result, ok := Wide_Text.utf8_to_wide(text,, temp);
        return ifx ok then result else null;
    }
} else {
    libc_for_disk :: #system_library "libc";
    c_readlink :: (path: *u8, target: *u8, size: u64) -> s64 #foreign libc_for_disk "readlink";
    c_realpath :: (path: *u8, resolved: *u8) -> *u8 #foreign libc_for_disk "realpath";
    c_getenv   :: (name: *u8) -> *u8 #foreign libc_for_disk "getenv";
    c_setenv   :: (name: *u8, value: *u8, overwrite: s32) -> s32 #foreign libc_for_disk "setenv";
    c_fopen    :: (path: *u8, mode: *u8) -> *void #foreign libc_for_disk "fopen";
    c_fread    :: (data: *void, size: u64, count: u64, file: *void) -> u64 #foreign libc_for_disk "fread";
    c_fclose   :: (file: *void) -> s32 #foreign libc_for_disk "fclose";
    Posix :: #import "POSIX";  // getpid and errno, whose use in #run is known to work on both compilers
}

PATH_SPACE :: 32 * 1024;

// Whether `path` itself is a link (on Windows any reparse point: a junction, a mount point, a cloud placeholder). Never follows it.
link_at :: (path: string) -> Link_Answer {
    #if OS == .WINDOWS {
        w := wide(path);
        if !w return .UNKNOWN;
        attributes := GetFileAttributesW(w);
        if attributes == 0xffff_ffff {
            error := GetLastError();
            NOT_FOUND :: 2;
            NO_FOLDER :: 3;
            return ifx error == NOT_FOUND || error == NO_FOLDER then .NOTHING_THERE else .UNKNOWN;
        }
        REPARSE_POINT :: 0x400;
        return ifx attributes & REPARSE_POINT then .LINK else .NOT_A_LINK;
    } else {
        target: [16] u8;
        if c_readlink(temp_c_string(path), target.data, target.count) >= 0 return .LINK;
        NO_ENTRY :: 2;        // ENOENT
        NOT_A_FOLDER :: 20;   // ENOTDIR
        INVALID :: 22;        // EINVAL: it's there, and not a link
        error := Posix.errno();
        if error == INVALID return .NOT_A_LINK;
        if error == NO_ENTRY || error == NOT_A_FOLDER return .NOTHING_THERE;
        return .UNKNOWN;
    }
}

// The real path of something that exists: absolute, with every link followed, and forward slashes.
resolved_path :: (path: string) -> string, ok: bool {
    #if OS == .WINDOWS {
        w := wide(path);
        if !w return "", false;
        SHARE_ALL :: 7;
        OPEN_EXISTING :: 3;
        BACKUP_SEMANTICS :: 0x0200_0000;  // needed to open a folder
        file := CreateFileW(w, 0, SHARE_ALL, null, OPEN_EXISTING, BACKUP_SEMANTICS, null);
        if file == cast(*void) -1 return "", false;
        defer CloseHandle(file);
        space := NewArray(PATH_SPACE, u16);
        defer array_free(space);
        length := GetFinalPathNameByHandleW(file, space.data, PATH_SPACE, 0);
        if length == 0 || length >= PATH_SPACE return "", false;
        text, ok := Wide_Text.wide_to_utf8(space.data);
        if !ok return "", false;
        plain := with_plain_slashes(text);
        if begins(plain, "/?/") plain = from(plain, 3);
        return copy_string(plain), plain.count > 0;
    } else {
        space := NewArray(PATH_SPACE, u8);
        defer array_free(space);
        if !c_realpath(temp_c_string(path), space.data) return "", false;
        text := copy_string(to_string(space.data));
        return text, text.count > 0;
    }
}

// What is in a folder, not in the folders inside it, in name order. Nothing for a folder that can't be read.
entries_in :: (folder: string) -> [..] Entry {
    found: [..] Entry;
    if !file_exists(folder) return found;
    visit_files(folder, false, *found, (info: *File_Visit_Info, found: *[..] Entry) {
        e: Entry;
        e.name = copy_string(info.short_name);
        e.is_folder = info.is_directory;
        array_add(found, e);
    }, visit_directories = true, follow_directory_symlinks = false);
    for i: 1..found.count-1 {
        j := i;
        while j > 0 && comes_before(found[j].name, found[j-1].name) { t := found[j]; found[j] = found[j-1]; found[j-1] = t; j -= 1; }
    }
    return found;
}

files_in :: (folder: string, ending: string) -> [..] string {
    names: [..] string;
    for entries_in(folder) if !it.is_folder && ends(it.name, ending) array_add(*names, it.name);
    return names;
}

folders_in :: (folder: string) -> [..] string {
    names: [..] string;
    for entries_in(folder) if it.is_folder array_add(*names, it.name);
    return names;
}

// Folders left out of a recursive walk, at the top only. The build rebuilds or ignores these, so a copy of a library needn't carry them.
NOT_FOR_THE_BUILD :: string.["lib", ".build", "target", "tests", "examples", "benches"];

// The files below `folder`, as paths in it, skipping what's in `left_out` at its top. "Problem" is a link to a folder: what it leads to isn't the build's.
add_files_below :: (folder: string, below: string, files: *[..] string, left_out: [] string = .[]) -> problem: string {
    for entries_in(ifx below.count then tprint("%/%", folder, below) else folder) {
        if has(left_out, it.name) continue;   // at the top only: the call below gives none
        name := copy_string(ifx below.count then tprint("%/%", below, it.name) else it.name);
        if !it.is_folder { array_add(files, name); continue; }
        if link_at(tprint("%/%", folder, name)) != .NOT_A_LINK return tprint("%/% is a link", folder, name);
        problem := add_files_below(folder, name, files);
        if problem.count return problem;
    }
    return "";
}

// The files in a library's folder, or in a copy of it, as paths in it. "Problem" is for a link to a folder.
library_files :: (folder: string) -> files: [..] string, problem: string {
    files: [..] string;
    problem := add_files_below(folder, "", *files, NOT_FOR_THE_BUILD);
    return files, problem;
}

this_process :: () -> int {
    #if OS == .WINDOWS return GetCurrentProcessId();
    else               return Posix.getpid();
}

// "" when it isn't set, or is set to nothing.
environment :: (name: string) -> string {
    #if OS == .WINDOWS {
        space: [4096] u16;
        length := GetEnvironmentVariableW(wide(name), space.data, space.count);
        if length == 0 return "";
        if length >= space.count return "(a value too long to read)";
        text, ok := Wide_Text.wide_to_utf8(space.data);
        return ifx ok then copy_string(text) else "(a value that can't be read)";
    } else {
        value := c_getenv(temp_c_string(name));
        if !value return "";
        return copy_string(to_string(value));
    }
}

// On Windows, what the build starts ends when the build does, however that happens. Process starts a program suspended and only then puts it in a job of its own, so a build that was killed in between
// left a program that never ran and never ended, with its file in use. With the build itself in a job, a program is in it from the moment that there is one. Elsewhere there's no such moment.
end_children_with_this :: () {
    #if OS == .WINDOWS {
        job := CreateJobObjectW(null, null);
        if !job return;
        limits: [18] u64;   // JOBOBJECT_EXTENDED_LIMIT_INFORMATION, 144 bytes; LimitFlags is the 32 bits at byte 16
        KILL_ON_JOB_CLOSE :: 0x2000;
        limits[2] = KILL_ON_JOB_CLOSE;
        EXTENDED_LIMITS :: 9;
        // Never closed: it closes when this process ends.
        if SetInformationJobObject(job, EXTENDED_LIMITS, limits.data, size_of(type_of(limits))) AssignProcessToJobObject(job, GetCurrentProcess());
    }
}

// PATH can be longer than what environment() reads. "" when it can't be read.
#if OS == .WINDOWS {
whole_environment :: (name: string) -> string {
    space := NewArray(PATH_SPACE, u16);
    defer array_free(space);
    length := GetEnvironmentVariableW(wide(name), space.data, PATH_SPACE);
    if length == 0 || length >= PATH_SPACE return "";
    text, ok := Wide_Text.wide_to_utf8(space.data);
    return ifx ok then copy_string(text) else "";
}
}

// For this process and what it starts.
set_environment :: (name: string, value: string) {
    #if OS == .WINDOWS SetEnvironmentVariableW(wide(name), wide(value));
    else               c_setenv(temp_c_string(name), temp_c_string(value), 1);
}

// All of a file whose size isn't known beforehand, such as Linux's /proc files, which say 0. "" if it can't be read.
#if OS != .WINDOWS {
read_unsized_file :: (path: string) -> string {
    file := c_fopen(temp_c_string(path), temp_c_string("r"));
    if !file return "";
    b: String_Builder;
    chunk: [4096] u8;
    while true {
        count := c_fread(chunk.data, 1, chunk.count, file);
        if count <= 0 break;
        append(*b, to_string(chunk.data, cast(int) count));
    }
    c_fclose(file);
    return builder_to_string(*b);
}
}
