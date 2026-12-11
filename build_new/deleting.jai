// The only code in the build that deletes folders, or anything it didn't just name itself.
//
// The official compiler has no delete_directory_tree, and on 2026-12-10 a wrong deletion cost this project's user real files. So
// delete_build_folder can't be aimed: it takes no path, only a library and one of a fixed list of kinds of folder, and puts the
// path together from this repository's own place. Before anything goes it must be sure of all this, and "can't tell" is a no:
//
//   - the repository is here, and the library is one of its own (a plain name in bindings/, libs/ or ports/, with a jai-libs.toml);
//   - no folder on the way from the repository down to the one to delete is a link, nor is that one;
//   - with every link followed, its path is the repository's own plus exactly what was put together;
//   - the home folder and the working folder aren't it, or inside it;
//   - everything inside is known to be a file, a folder or a link. A link is removed itself and never followed.
//
// The last step deletes files by name and then folders, deepest first, with calls that can't remove a folder holding anything. So
// something that appears meanwhile, or wasn't seen, makes it fail and say so, and stays.
//
// Deciding and deleting are apart. refusal_to_delete and plan_deletion ask their questions through a Disk, so tests/build/deletion.jai
// gives them a made-up one, and every bad case there is only ever decided on, never tried. They assume nobody swaps a folder
// for a link between the look and the deletion: these are folders that only the build writes, under its lock.

Folder_Kind :: enum {
    LIB;                // lib/<platform>: only to put back what was there before a build from source that was stopped
    LIB_BEFORE_BUILD;   // lib/<platform>.before-build
    LIB_AFTER_BUILD;    // lib/<platform>.after-build
    LOCK;               // lib/<platform>.lock
    STALE_LOCK;         // lib/<platform>.lock.stale-<number>: a lock taken over
    UNPACKING;          // lib/<platform>.unpacking
    TEST_FILES;         // .build/tests: the temporary folders of the last test run
}

// Where a kind of folder is in its library. `number` is for STALE_LOCK.
place_in_library :: (kind: Folder_Kind, number := 0) -> string {
    if kind == {
        case .LIB;              return tprint("lib/%", HOST);
        case .LIB_BEFORE_BUILD; return tprint("lib/%.before-build", HOST);
        case .LIB_AFTER_BUILD;  return tprint("lib/%.after-build", HOST);
        case .LOCK;             return tprint("lib/%.lock", HOST);
        case .STALE_LOCK;       return tprint("lib/%.lock.stale-%", HOST, number);
        case .UNPACKING;        return tprint("lib/%.unpacking", HOST);
        case .TEST_FILES;       return ".build/tests";
    }
    return "";
}

// What a decision asks. `data` is the callbacks' own.
Disk :: struct {
    data: *void;
    link:      (path: string, data: *void) -> Link_Answer;
    resolve:   (path: string, data: *void) -> real_path: string, ok: bool;
    is_file:   (path: string, data: *void) -> bool;
    entries:   (folder: string, data: *void) -> [] Entry;
    never: [] string;   // folders that must survive: home and the working folder
}

Deletion :: struct {
    refusal: string;       // why not, or ""
    files: [..] string;    // files, and links whatever they lead to
    folders: [..] string;  // each after the one it's in, so delete them from the last
}

// Deletes one of the build's own folders, if it's there. Returns "" when it's gone, or why it isn't.
delete_build_folder :: (library_folder: string, kind: Folder_Kind, number := 0) -> problem: string {
    return delete_build_folder_under(repository, library_folder, kind, number);
}

// The same for a repository somewhere else, which only a test has.
delete_build_folder_under :: (root: string, library_folder: string, kind: Folder_Kind, number := 0) -> problem: string {
    disk := the_real_disk();
    place := tprint("%/%/%", root, library_folder, place_in_library(kind, number));
    plan := plan_deletion(root, library_folder, kind, number, *disk);
    if plan.refusal.count return tprint("not deleting %: %", place, plan.refusal);
    for plan.files if !remove_file_or_link(it) return tprint("couldn't delete %", it);
    i := plan.folders.count - 1;
    while i >= 0 {
        if !remove_empty_folder(plan.folders[i]) return tprint("couldn't delete the folder %", plan.folders[i]);
        i -= 1;
    }
    return "";
}

// Deletes what's in a library's lib/<platform> and isn't listed, and the folders which that leaves empty. `listed` are paths in that folder. It's
// for what a stopped build left beside a fetched archive. Says what goes. Returns why not everything did, or "".
delete_unlisted :: (library_folder: string, listed: [] string) -> problem: string {
    return delete_unlisted_under(repository, library_folder, listed);
}

delete_unlisted_under :: (root: string, library_folder: string, listed: [] string) -> problem: string {
    disk := the_real_disk();
    plan := plan_deletion(root, library_folder, .LIB, 0, *disk);
    if plan.refusal.count return plan.refusal;
    if !plan.folders.count return "";
    going := without_listed(plan, listed);
    for going.files {
        print("note  removing %, which the stopped build left\n", it);
        if !remove_file_or_link(it) return tprint("couldn't delete %", it);
    }
    i := going.folders.count - 1;
    while i >= 0 {
        if !remove_empty_folder(going.folders[i]) return tprint("couldn't delete the folder %", going.folders[i]);
        i -= 1;
    }
    return "";
}

// A plan less the files listed, every folder that holds one of them, and the folder itself. Deletes nothing.
without_listed :: (plan: Deletion, listed: [] string) -> Deletion {
    going: Deletion;
    top := plan.folders[0];
    for plan.files if !has(listed, from(it, top.count + 1)) array_add(*going.files, it);
    for folder: plan.folders {
        if it_index == 0 continue;
        keeps := false;
        for listed if begins(it, tprint("%/", from(folder, top.count + 1))) keeps = true;
        if !keeps array_add(*going.folders, folder);
    }
    return going;
}

// Why the folder must not be deleted, or "" if it may be. Says nothing about what's inside it. Deletes nothing.
refusal_to_delete :: (root: string, library_folder: string, kind: Folder_Kind, number: int, disk: *Disk) -> string {
    if !root.count return "there's no repository to look in";
    group, name, two_parts := group_and_name(library_folder);
    if !two_parts return tprint("\"%\" isn't a library's folder", library_folder);
    if !has(LIBRARY_GROUPS, group) || !is_plain_name(name) return tprint("\"%\" isn't a library's folder", library_folder);
    if kind == .STALE_LOCK && number <= 0 return "a stale lock has no number";
    if kind != .STALE_LOCK && number != 0 return "only a stale lock has a number";
    place := place_in_library(kind, number);
    if !place.count return "that isn't one of the build's folders";
    if !disk.is_file(tprint("%/build_new.jai", root), disk.data) return tprint("% isn't this repository", root);
    if !disk.is_file(tprint("%/%/%", root, library_folder, MANIFEST), disk.data) return tprint("% has no %", library_folder, MANIFEST);

    real_root, root_ok := disk.resolve(root, disk.data);
    if !root_ok return tprint("the real path of % can't be found", root);
    if folder_depth(real_root) < 1 return "the repository is a whole disk";

    // Down from the repository, a step at a time.
    relative := tprint("%/%", library_folder, place);
    so_far := root;
    for parts_of(relative, #char "/") {
        so_far = tprint("%/%", so_far, it);
        answer := disk.link(so_far, disk.data);
        if answer == .LINK          return tprint("% is a link", so_far);
        if answer == .NOTHING_THERE return tprint("% isn't there", so_far);
        if answer != .NOT_A_LINK    return tprint("there's no telling whether % is a link", so_far);
    }
    target := tprint("%/%", root, relative);
    real_target, target_ok := disk.resolve(target, disk.data);
    if !target_ok return "its real path can't be found";
    if real_target != tprint("%/%", real_root, relative) return tprint("it's really %", real_target);

    for disk.never {
        if !it.count continue;
        kept, ok := disk.resolve(it, disk.data);
        if !ok return tprint("the real path of %, which must stay, can't be found", it);
        if kept == real_target || begins(kept, tprint("%/", real_target)) return tprint("% is in it", it);
    }
    return "";
}

// What would be deleted, or why nothing may be. Deletes nothing. Nothing to do for a folder that isn't there.
plan_deletion :: (root: string, library_folder: string, kind: Folder_Kind, number: int, disk: *Disk) -> Deletion {
    plan: Deletion;
    target := tprint("%/%/%", root, library_folder, place_in_library(kind, number));
    group, name, two_parts := group_and_name(library_folder);
    if two_parts && is_plain_name(name) && disk.link(target, disk.data) == .NOTHING_THERE return plan;
    plan.refusal = refusal_to_delete(root, library_folder, kind, number, disk);
    if plan.refusal.count return plan;

    array_add(*plan.folders, copy_string(target));
    i := 0;
    while i < plan.folders.count {
        folder := plan.folders[i];
        for disk.entries(folder, disk.data) {
            if !it.name.count || it.name == "." || it.name == ".." || find_byte(it.name, #char "/") >= 0 || (OS == .WINDOWS && find_byte(it.name, #char "\\") >= 0) {
                return refused_plan(tprint("% lists something called \"%\"", folder, it.name));
            }
            path := copy_string(tprint("%/%", folder, it.name));
            answer := disk.link(path, disk.data);
            if answer == .NOTHING_THERE continue;  // gone since it was listed
            if answer == .UNKNOWN return refused_plan(tprint("there's no telling whether % is a link", path));
            if answer == .NOT_A_LINK && it.is_folder array_add(*plan.folders, path);
            else                                     array_add(*plan.files, path);
        }
        i += 1;
    }
    return plan;
}

// With nothing in it, so that ignoring the refusal would delete nothing.
refused_plan :: (why: string) -> Deletion {
    plan: Deletion;
    plan.refusal = why;
    return plan;
}

the_real_disk :: () -> Disk {
    disk: Disk;
    disk.link    = (path: string, data: *void) -> Link_Answer { return link_at(path); };
    disk.resolve = (path: string, data: *void) -> real_path: string, ok: bool { result, ok := resolved_path(path); return result, ok; };
    disk.is_file = (path: string, data: *void) -> bool { return file_exists(path); };
    disk.entries = (folder: string, data: *void) -> [] Entry { return entries_in(folder); };
    never: [..] string;
    array_add(*never, copy_string(get_working_directory()));
    for HOME_VARIABLES array_add(*never, environment(it));
    disk.never = never;
    return disk;
}

#if OS == .WINDOWS HOME_VARIABLES :: string.["USERPROFILE", "HOME"];
else               HOME_VARIABLES :: string.["HOME"];

#scope_file

// How many folders deep a real path is: 0 for "/" and "C:/".
folder_depth :: (path: string) -> int {
    depth := 0;
    for parts_of(path, #char "/") if it.count && !ends(it, ":") depth += 1;
    return depth;
}

#if OS == .WINDOWS {
    kernel32_for_deleting :: #system_library "kernel32";
    DeleteFileW        :: (path: *u16) -> s32 #foreign kernel32_for_deleting;
    RemoveDirectoryW   :: (path: *u16) -> s32 #foreign kernel32_for_deleting;
    SetFileAttributesW :: (path: *u16, attributes: u32) -> s32 #foreign kernel32_for_deleting;

    remove_file_or_link :: (path: string) -> bool {
        w := wide(path);
        if !w return false;
        attributes := GetFileAttributesW(w);
        if attributes == 0xffff_ffff return false;
        FOLDER    :: 0x10;
        READ_ONLY :: 0x1;
        REPARSE   :: 0x400;
        // A link to a folder, such as a junction: this removes the link.
        if attributes & FOLDER return (attributes & REPARSE) != 0 && RemoveDirectoryW(w) != 0;
        if DeleteFileW(w) != 0 return true;
        // Git makes its objects read-only, and Windows won't delete those.
        if !(attributes & READ_ONLY) || attributes & REPARSE return false;
        NORMAL :: 0x80;
        return SetFileAttributesW(w, NORMAL) != 0 && DeleteFileW(w) != 0;
    }

    remove_empty_folder :: (path: string) -> bool {
        w := wide(path);
        return w != null && RemoveDirectoryW(w) != 0;
    }
} else {
    libc_for_deleting :: #system_library "libc";
    c_unlink :: (path: *u8) -> s32 #foreign libc_for_deleting "unlink";  // removes a file or a link, and no folder
    c_rmdir  :: (path: *u8) -> s32 #foreign libc_for_deleting "rmdir";   // removes an empty folder, and no link

    remove_file_or_link :: (path: string) -> bool { return c_unlink(temp_c_string(path)) == 0; }
    remove_empty_folder :: (path: string) -> bool { return c_rmdir(temp_c_string(path)) == 0; }
}
