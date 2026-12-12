// What owned.jai does, on Linux and macOS: calls that name something in a folder that's open already, so no path is followed a second time. Only owned.jai uses these.
//
// The constants are the systems' own, and differ between processors on Linux.

Kind :: enum { UNKNOWN; NOTHING; LINK; FOLDER; FILE; }
Made :: enum { FAILED; THERE; MADE; }

Open_Folder :: struct { descriptor: s32; path: string; }   // the path is for messages only

open_root :: (path: string) -> Open_Folder, ok: bool {
    f: Open_Folder;
    // The repository may itself be reached through links: it's where the user put it.
    f.descriptor = c_openat(AT_FDCWD, temp_c_string(path), O_DIRECTORY | O_CLOEXEC, 0);
    f.path = copy_string(path);
    return f, f.descriptor >= 0;
}

// `name` is one step. FOLDER comes with the folder, open.
open_in :: (folder: *Open_Folder, name: string) -> Open_Folder, Kind {
    f: Open_Folder;
    f.descriptor = c_openat(folder.descriptor, temp_c_string(name), O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC, 0);
    if f.descriptor >= 0 {
        f.path = copy_string(tprint("%/%", folder.path, name));
        return f, .FOLDER;
    }
    error := Posix.errno();
    if error == NO_ENTRY return f, .NOTHING;
    if error != NOT_A_FOLDER && error != A_LINK return f, .UNKNOWN;
    target: [16] u8;
    if c_readlinkat(folder.descriptor, temp_c_string(name), target.data, target.count) >= 0 return f, .LINK;
    error = Posix.errno();
    if error == NOT_A_LINK_AT_ALL return f, .FILE;
    if error == NO_ENTRY return f, .NOTHING;
    return f, .UNKNOWN;
}

kind_in :: (folder: *Open_Folder, name: string) -> Kind {
    f, kind := open_in(folder, name);
    if kind == .FOLDER close_folder(*f);
    return kind;
}

close_folder :: (folder: *Open_Folder) {
    if folder.descriptor >= 0 c_close(folder.descriptor);
    folder.descriptor = -1;
}

make_in :: (folder: *Open_Folder, name: string) -> Made {
    if c_mkdirat(folder.descriptor, temp_c_string(name), 0x1ff) == 0 return .MADE;   // 0777, less the umask
    return ifx Posix.errno() == THERE_ALREADY then .THERE else .FAILED;
}

// Every name in a folder but "." and "..".
names_in :: (folder: *Open_Folder) -> [..] string {
    names: [..] string;
    // One of its own, which closedir closes.
    again := c_openat(folder.descriptor, temp_c_string("."), O_DIRECTORY | O_CLOEXEC, 0);
    if again < 0 return names;
    stream := c_fdopendir(again);
    if !stream { c_close(again); return names; }
    while true {
        entry := c_readdir(stream);
        if !entry break;
        name := to_string(entry + NAME_IN_ENTRY);
        if name != "." && name != ".." array_add(*names, copy_string(name));
    }
    c_closedir(stream);
    return names;
}

// Writes a file with a new name, and gives the name. Never opens one that's there.
write_new_in :: (folder: *Open_Folder, text: string) -> name: string, ok: bool {
    file, name := create_new_in(folder);
    if file < 0 return "", false;
    if !write_all(file, text) { c_close(file); return name, false; }
    return name, c_close(file) == 0;
}

// The same, with what's in another file. A piece at a time, as an archive can be larger than what a compiler likes to hold.
copy_new_in :: (folder: *Open_Folder, source: string) -> name: string, ok: bool {
    from_file := c_openat(AT_FDCWD, temp_c_string(source), O_CLOEXEC, 0);
    if from_file < 0 return "", false;
    defer c_close(from_file);
    file, name := create_new_in(folder);
    if file < 0 return "", false;
    if !copy_space.count copy_space = NewArray(1 << 20, u8);
    while true {
        count := c_read(from_file, copy_space.data, cast(u64) copy_space.count);
        if !count break;
        if count < 0 || !write_all(file, to_string(copy_space.data, cast(int) count)) { c_close(file); return name, false; }
    }
    return name, c_close(file) == 0;
}

// Fails if there's anything with that name.
link_in :: (folder: *Open_Folder, name: string, target: string) -> bool { return c_symlinkat(temp_c_string(target), folder.descriptor, temp_c_string(name)) == 0; }

// Takes the place of a file or a link that's there, if `replace`. The caller has looked: another process could still put something there in between.
rename_in :: (a: *Open_Folder, a_name: string, b: *Open_Folder, b_name: string, replace: bool) -> bool {
    if !replace && kind_in(b, b_name) != .NOTHING return false;
    return c_renameat(a.descriptor, temp_c_string(a_name), b.descriptor, temp_c_string(b_name)) == 0;
}

// A file, or a link itself. Fails on a folder.
remove_file_in :: (folder: *Open_Folder, name: string) -> bool { return c_unlinkat(folder.descriptor, temp_c_string(name), 0) == 0; }

// A new file that has lost its name already, open for writing and reading. -1 if there's none.
new_without_name_in :: (folder: *Open_Folder) -> s32 {
    file, name := create_new_in(folder);
    if file < 0 return -1;
    if remove_file_in(folder, name) return file;
    c_close(file);
    return -1;
}

close_file_without_name :: (descriptor: s32) { c_close(descriptor); }

// An empty folder. Fails on anything else.
remove_folder_in :: (folder: *Open_Folder, name: string) -> bool { return c_unlinkat(folder.descriptor, temp_c_string(name), AT_REMOVEDIR) == 0; }

Lock_Handle :: struct { descriptor: s32; }   // never closed while the run goes on

// Locks a file, which is made if it isn't there. It's never deleted, or two runs could each have a lock on a file of that name.
lock_in :: (folder: *Open_Folder, name: string) -> Lock_Handle, Got {
    h: Lock_Handle;
    h.descriptor = -1;
    if kind_in(folder, name) == .NOTHING {
        // By another name first, and then given this one, which fails if another run was quicker.
        new_name, written := write_new_in(folder, "Held by a run of build_new.jai while it works. It can stay.\n");
        if !written return h, .CAN_NOT;
        c_linkat(folder.descriptor, temp_c_string(new_name), folder.descriptor, temp_c_string(name), 0);
        remove_file_in(folder, new_name);
    }
    if kind_in(folder, name) != .FILE return h, .CAN_NOT;
    h.descriptor = c_openat(folder.descriptor, temp_c_string(name), O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0);
    if h.descriptor < 0 return h, .CAN_NOT;
    EXCLUSIVE :: 2;
    AT_ONCE   :: 4;
    if c_flock(h.descriptor, EXCLUSIVE | AT_ONCE) == 0 return h, .HELD;
    error := Posix.errno();
    c_close(h.descriptor);
    h.descriptor = -1;
    return h, ifx error == WOULD_BLOCK then Got.TAKEN else .CAN_NOT;
}

unlock :: (h: Lock_Handle) { if h.descriptor >= 0 c_close(h.descriptor); }

// Lets this user do everything in a folder that's open already.
allow_all :: (folder: *Open_Folder) { c_fchmod(folder.descriptor, 0x1c0); }   // 0700

// The same for one that can't be opened, without following a link: on Linux by a handle that only names it, as fchmodat can't there.
allow_all_in :: (folder: *Open_Folder, name: string) -> bool {
    #if OS == .MACOS {
        NO_FOLLOWING :: 0x20;
        return c_fchmodat(folder.descriptor, temp_c_string(name), 0x1c0, NO_FOLLOWING) == 0;
    } else {
        only_a_name := c_openat(folder.descriptor, temp_c_string(name), O_PATH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC, 0);
        if only_a_name < 0 return false;
        defer c_close(only_a_name);
        return c_chmod(temp_c_string(tprint("/proc/self/fd/%", only_a_name)), 0x1c0) == 0;
    }
}

random_bytes :: (bytes: [] u8) -> bool {
    file := c_fopen(temp_c_string("/dev/urandom"), temp_c_string("r"));
    if !file return false;
    count := c_fread(bytes.data, 1, cast(u64) bytes.count, file);
    c_fclose(file);
    return count == cast(u64) bytes.count;
}

#scope_file

// A new file, open for writing, and its name.
create_new_in :: (folder: *Open_Folder) -> file: s32, name: string {
    name := "";
    file: s32 = -1;
    #if OS == .MACOS {
        // openat takes the new file's permissions as a variable argument, which Apple's processors pass in another way than this declares. This takes none.
        space := copy_string(tprint(".new-%-XXXXXXXXXX\0", Posix.getpid()));
        file = c_mkstempsat_np(folder.descriptor, space.data, 0);
        if file >= 0 c_fchmod(file, 0x1a4);   // 0644
        name = cut(space, 0, space.count - 1);
    } else {
        for 1..100 {
            new_files += 1;
            name = copy_string(tprint(".new-%-%", Posix.getpid(), new_files));
            file = c_openat(folder.descriptor, temp_c_string(name), O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0x1b6);   // 0666, less the umask
            if file >= 0 || Posix.errno() != THERE_ALREADY break;
        }
    }
    return file, name;
}

write_all :: (file: s32, text: string) -> bool {
    rest := text;
    while rest.count {
        count := c_write(file, rest.data, cast(u64) rest.count);
        if count <= 0 return false;
        rest = from(rest, cast(int) count);
    }
    return true;
}

copy_space: [] u8;

new_files := 0;

NO_ENTRY          :: 2;    // ENOENT
THERE_ALREADY     :: 17;   // EEXIST
NOT_A_FOLDER      :: 20;   // ENOTDIR
NOT_A_LINK_AT_ALL :: 22;   // EINVAL, of readlink

#if OS == .MACOS {
    A_LINK       :: 62;    // ELOOP
    WOULD_BLOCK  :: 35;
    O_NONBLOCK   :: 4;
    AT_FDCWD     :: -2;
    AT_REMOVEDIR :: 0x80;
    O_DIRECTORY  :: 0x10_0000;
    O_NOFOLLOW   :: 0x100;
    O_CLOEXEC    :: 0x100_0000;
    NAME_IN_ENTRY :: 21;   // in a dirent: after d_ino, d_seekoff, d_reclen, d_namlen and d_type
} else {
    A_LINK       :: 40;
    WOULD_BLOCK  :: 11;
    O_NONBLOCK   :: 0x800;
    O_PATH       :: 0x20_0000;
    AT_FDCWD     :: -100;
    AT_REMOVEDIR :: 0x200;
    O_RDWR       :: 2;
    O_CREAT      :: 0x40;
    O_EXCL       :: 0x80;
    O_CLOEXEC    :: 0x8_0000;
    #if CPU == .ARM64 { O_DIRECTORY :: 0x4000;   O_NOFOLLOW :: 0x8000; }
    else              { O_DIRECTORY :: 0x1_0000; O_NOFOLLOW :: 0x2_0000; }
    NAME_IN_ENTRY :: 19;   // in a dirent: after d_ino, d_off, d_reclen and d_type
}

libc_for_owned :: #system_library "libc";
c_openat     :: (folder: s32, path: *u8, flags: s32, mode: u32) -> s32 #foreign libc_for_owned "openat";
c_readlinkat :: (folder: s32, path: *u8, target: *u8, size: u64) -> s64 #foreign libc_for_owned "readlinkat";
c_mkdirat    :: (folder: s32, path: *u8, mode: u32) -> s32 #foreign libc_for_owned "mkdirat";
c_renameat   :: (a: s32, a_path: *u8, b: s32, b_path: *u8) -> s32 #foreign libc_for_owned "renameat";
c_unlinkat   :: (folder: s32, path: *u8, flags: s32) -> s32 #foreign libc_for_owned "unlinkat";
c_symlinkat  :: (target: *u8, folder: s32, path: *u8) -> s32 #foreign libc_for_owned "symlinkat";
c_read       :: (file: s32, data: *void, size: u64) -> s64 #foreign libc_for_owned "read";
c_write      :: (file: s32, data: *void, size: u64) -> s64 #foreign libc_for_owned "write";
c_close      :: (file: s32) -> s32 #foreign libc_for_owned "close";
c_linkat     :: (a: s32, a_path: *u8, b: s32, b_path: *u8, flags: s32) -> s32 #foreign libc_for_owned "linkat";
c_flock      :: (file: s32, what: s32) -> s32 #foreign libc_for_owned "flock";
c_fchmod     :: (file: s32, mode: u32) -> s32 #foreign libc_for_owned "fchmod";
c_closedir   :: (stream: *void) -> s32 #foreign libc_for_owned "closedir";
#if OS == .MACOS {
    c_mkstempsat_np :: (folder: s32, name: *u8, suffix: s32) -> s32 #foreign libc_for_owned "mkstempsat_np";
    c_fchmodat      :: (folder: s32, path: *u8, mode: u32, flags: s32) -> s32 #foreign libc_for_owned "fchmodat";
} else {
    c_chmod         :: (path: *u8, mode: u32) -> s32 #foreign libc_for_owned "chmod";
}
#if OS == .MACOS && CPU == .X64 {
    // Without the suffix, Intel Macs have an older dirent.
    c_fdopendir :: (folder: s32) -> *void #foreign libc_for_owned "fdopendir$INODE64";
    c_readdir   :: (stream: *void) -> *u8 #foreign libc_for_owned "readdir$INODE64";
} else {
    c_fdopendir :: (folder: s32) -> *void #foreign libc_for_owned "fdopendir";
    c_readdir   :: (stream: *void) -> *u8 #foreign libc_for_owned "readdir";
}
