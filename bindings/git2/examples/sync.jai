// Clones a repository over a `file://` URL, fetches new work into the clone, and pushes from it to a bare
// repository, as `git clone`, `git fetch` and `git push` would. Everything is in a temporary folder; no network needed.
// Over HTTPS it's the same calls with an https:// URL: see clone_https.jai.
//   jaic examples/sync.jai -import_dir .. -exe sync && ./sync
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Extensions/Environment";
#import "Sort";
#import "git2";

main :: () {
    root := tprint("%/jai-git2-sync", temporary_folder());
    remove_tree(root);
    me := Git_Signature.{ name = "Ada Lovelace", email = "ada@example.com", time = 1700000000 };

    // An upstream repository with one commit.
    upstream_path := tprint("%/upstream", root);
    upstream, error := init_repository(upstream_path, .{ initial_branch = "main" });
    defer close(*upstream);
    check(error);
    first := commit_file(upstream, me, "README", "Hello\n", "First\n", .[]);

    // git clone file://.../upstream
    Progress :: struct {
        objects: int;
    }
    progress: Progress;
    options: Git_Clone_Options;
    on_progress(*options.callbacks, *progress, (p: *Progress, transfer: Git_Transfer_Progress) -> bool {
        p.objects = transfer.received_objects;
        return true;
    });
    clone_path := tprint("%/clone", root);
    copy: Git_Repository;
    copy, error = clone(file_url(upstream_path), clone_path, options);
    defer close(*copy);
    check(error);
    print("cloned % objects; README says %", progress.objects, read_entire_file(tprint("%/README", clone_path)));

    // New work upstream, then git fetch
    me.time += 60;
    second := commit_file(upstream, me, "README", "Hello again\n", "Second\n", .[first]);
    origin: Git_Remote;
    origin, error = lookup_remote(copy, "origin");
    defer close(*origin);
    check(error);
    check(fetch(*origin));
    tracking: Git_Oid;
    tracking, error = reference_id(copy, "refs/remotes/origin/main");
    check(error);
    print("origin/main is now % (%)\n", to_hex(tracking, 7), ifx tracking == second then "the new commit" else "unexpected!");

    // git push to a bare repository
    bare_path := tprint("%/backup.git", root);
    bare: Git_Repository;
    bare, error = init_repository(bare_path, .{ bare = true });
    defer close(*bare);
    check(error);
    backup: Git_Remote;
    backup, error = create_remote(copy, "backup", file_url(bare_path));
    defer close(*backup);
    check(error);
    check(push(*backup, .["refs/remotes/origin/main:refs/heads/main"]));
    pushed: Git_Oid;
    pushed, error = reference_id(bare, "refs/heads/main");
    check(error);
    print("backup has main at %\n", to_hex(pushed, 7));
    if pushed != second || tracking != second exit(1);

    close(*backup);
    close(*bare);
    close(*origin);
    close(*copy);
    close(*upstream);
    remove_tree(root);
}

// Commits one file on HEAD, built from a blob and a tree rather than the working tree.
commit_file :: (repo: Git_Repository, me: Git_Signature, name: string, content: string, message: string, parents: [] Git_Oid) -> Git_Oid {
    blob, error := write_blob(repo, content);
    check(error);
    builder: Git_Tree_Builder;
    builder, error = make_tree_builder(repo);
    defer close(*builder);
    check(error);
    check(insert(*builder, name, blob, .BLOB));
    tree: Git_Oid;
    tree, error = write_tree(*builder);
    check(error);
    commit: Git_Oid;
    commit, error = create_commit(repo, "HEAD", me, me, message, tree, parents);
    check(error);
    return commit;
}

// A `file://` URL for a local folder: file:///home/x, or file:///C:/x on Windows.
file_url :: (path: string) -> string {
    forward := copy_string(path,, temp);
    for 0..forward.count - 1 if forward[it] == #char "\\" forward[it] = #char "/";
    if forward.count && forward[0] == #char "/" return tprint("file://%", forward);
    return tprint("file:///%", forward);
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
