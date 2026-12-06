// Builds a small history in a temporary folder through the working tree and the index, as `git add` and `git commit`
// do, then shows what `git log`, `git status` and `git diff` would: a walk over the commits, the status of edited
// files, and a patch. No network needed.
//   jaic examples/history.jai -import_dir .. -exe history && ./history
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Extensions/Environment";
#import "Sort";
#import "git2";

main :: () {
    path := tprint("%/jai-git2-history", temporary_folder());
    remove_tree(path);
    repo, error := init_repository(path, .{ initial_branch = "main" });
    defer close(*repo);
    check(error);

    me := Git_Signature.{ name = "Ada Lovelace", email = "ada@example.com", time = 1700000000 };
    write_entire_file(tprint("%/notes.txt", path), "milk\neggs\n");
    first := commit_everything(repo, me, "Start a list\n");
    me.time += 60;
    write_entire_file(tprint("%/notes.txt", path), "milk\neggs\nflour\n");
    write_entire_file(tprint("%/todo.txt", path), "bake\n");
    second := commit_everything(repo, me, "Add flour and a plan\n");

    // git log
    walk: Git_Revwalk;
    walk, error = open_revwalk(repo);
    defer close(*walk);
    check(push_head(*walk));
    for id: commits(*walk) {
        commit, lookup_error := lookup_commit(repo, id);
        defer close(*commit);
        check(lookup_error);
        print("% % (%)\n", to_hex(id, 7), summary(commit), author(commit).name);
    }
    check(walk.error);

    // git status, after some edits
    write_entire_file(tprint("%/notes.txt", path), "milk\nflour\n");
    write_entire_file(tprint("%/new.txt", path), "?\n");
    changed: [..] Git_Status_Entry;
    changed, error = status(repo);
    defer free_status(*changed);
    check(error);
    for changed print("%  %\n", it.status, it.path);

    // git diff HEAD~1 HEAD
    old_commit, e1 := lookup_commit(repo, first);
    defer close(*old_commit);
    new_commit, e2 := lookup_commit(repo, second);
    defer close(*new_commit);
    old_tree, e3 := lookup_tree(repo, tree_id(old_commit));
    defer close(*old_tree);
    new_tree, e4 := lookup_tree(repo, tree_id(new_commit));
    defer close(*new_tree);
    diff: Git_Diff;
    diff, error = diff_trees(repo, old_tree, new_tree);
    defer close(*diff);
    check(error);
    for deltas(diff) print("% %\n", it.status, it.new_path);
    patch: string;
    patch, error = patch_text(diff);
    defer free(patch);
    print("%", patch);

    close(*diff);
    close(*new_tree);
    close(*old_tree);
    close(*new_commit);
    close(*old_commit);
    close(*walk);
    close(*repo);
    remove_tree(path);
}

// Stages every file and commits it on HEAD.
commit_everything :: (repo: Git_Repository, me: Git_Signature, message: string) -> Git_Oid {
    index, error := open_index(repo);
    defer close(*index);
    check(error);
    check(add_all(*index));
    check(write(*index));
    tree: Git_Oid;
    tree, error = write_tree(*index);
    check(error);
    parents: [..] Git_Oid;
    head, head_error := head_id(repo);
    if head_error.code == .OK array_add(*parents, head);
    defer array_free(parents);
    commit: Git_Oid;
    commit, error = create_commit(repo, "HEAD", me, me, message, tree, parents);
    check(error);
    return commit;
}

check :: (error: Git_Error, loc := #caller_location) {
    if error.code == .OK return;
    print("%:%: %\n", loc.fully_pathed_filename, loc.line_number, error_text(error));
    exit(1);
}

// The system's folder for temporary files: $TMPDIR, %TEMP% or %TMP% if it names a folder, else /tmp.
temporary_folder :: () -> string {
    for string.["TMPDIR", "TEMP", "TMP"] {
        folder := copy_string(environment_variable(it));
        if folder && is_directory(folder) return folder;
    }
    return "/tmp";
}

// Deletes the folder `path` and everything in it. Git makes its object files read-only, which stops Windows deleting
// them, so each file is made writable first.
remove_tree :: (path: string) {
    Found :: struct {
        files: [..] string;
        folders: [..] string;
    }
    found: Found;
    found.files.allocator = temp;
    found.folders.allocator = temp;
    visit_files(path, true, *found, (info: *File_Visit_Info, found: *Found) {
        if info.is_directory && !info.is_symlink array_add(*found.folders, copy_string(info.full_name,, temp));
        else array_add(*found.files, copy_string(info.full_name,, temp));
    }, visit_directories = true, follow_directory_symlinks = false);
    for found.files {
        make_writable(it);
        file_delete(it);
    }
    // The deepest first, so each is empty when its turn comes.
    quick_sort(found.folders, (a: string, b: string) -> s64 {
        return b.count - a.count;
    });
    for found.folders delete_directory(it);
    delete_directory(path);
}

make_writable :: (path: string) {
    #if OS == .WINDOWS {
        wide, ok := Windows_Utf8.utf8_to_wide(path,, temp);
        if ok SetFileAttributesW(wide, FILE_ATTRIBUTE_NORMAL);
    } else {
        P :: #import "POSIX";
        P.chmod(temp_c_string(path), 0x1a4); // 0644
    }
}

#scope_file
#if OS == .WINDOWS {
    Windows_Utf8 :: #import "Windows_Utf8";

    kernel32 :: #system_library "kernel32";
    SetFileAttributesW :: (name: *u16, attributes: u32) -> s32 #foreign kernel32;
    FILE_ATTRIBUTE_NORMAL :: 0x80;
}
