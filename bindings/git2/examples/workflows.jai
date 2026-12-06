// The everyday commands beyond commit, in a repository made in a temporary folder: `git config` to set who's
// committing, `git merge` with a conflict resolved by hand, `git stash` and `git stash pop`, `git rebase`, and
// `git blame`. No network needed.
//   jaic examples/workflows.jai -import_dir .. -exe workflows && ./workflows
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Extensions/Environment";
#import "Sort";
#import "git2";

main :: () {
    path := tprint("%/jai-git2-workflows", temporary_folder());
    remove_tree(path);
    repo, error := init_repository(path, .{ initial_branch = "main" });
    defer close(*repo);
    check(error);

    // git config user.name / user.email, then read back as a signature.
    config: Git_Config;
    config, error = open_config(repo);
    defer close(*config);
    check(error);
    check(set_string(config, "user.name", "Ada Lovelace"));
    check(set_string(config, "user.email", "ada@example.com"));
    // Files as written, whatever the system says: Git for Windows sets core.autocrlf, which would check files out with
    // CR LF and make the checks below fail.
    check(set_bool(config, "core.autocrlf", false));
    me := Git_Signature.{ time = 1700000000 };
    me.name, error = get_string(config, "user.name");
    check(error);
    me.email, error = get_string(config, "user.email");
    check(error);

    list := tprint("%/list.txt", path);
    write_entire_file(list, "milk\neggs\nbread\n");
    base := commit_everything(repo, me, "Start a list\n");

    // Two branches change the same line.
    check(create_branch(repo, "topic", base));
    check(checkout_branch(repo, "topic"));
    write_entire_file(list, "milk\nduck eggs\nbread\n");
    me.time += 60;
    topic := commit_everything(repo, me, "Duck eggs\n");
    check(checkout_branch(repo, "main"));
    write_entire_file(list, "milk\nfree-range eggs\nbread\n");
    me.time += 60;
    ours := commit_everything(repo, me, "Free-range eggs\n");

    // git merge topic: a conflict, resolved by hand, then committed with both parents.
    analysis, _, analysis_error := merge_analysis(repo, "topic");
    check(analysis_error);
    print("merge analysis: %\n", analysis);
    check(merge(repo, "topic"));
    index: Git_Index;
    index, error = open_index(repo);
    defer close(*index);
    check(error);
    for conflicts(index) print("conflict in %: ours %, theirs %\n", it.path, to_hex(it.ours.id, 7), to_hex(it.theirs.id, 7));
    print("%", read_text(list));
    write_entire_file(list, "milk\nfree-range duck eggs\nbread\n");
    check(add_path(*index, "list.txt"));
    check(write(*index));
    tree: Git_Oid;
    tree, error = write_tree(*index);
    check(error);
    msg: string;
    msg, error = merge_message(repo);
    check(error);
    me.time += 60;
    merged: Git_Oid;
    merged, error = create_commit(repo, "HEAD", me, me, msg, tree, .[ours, topic]);
    check(error);
    check(cleanup_state(repo));
    print("merged as %, state %\n", to_hex(merged, 7), repository_state(repo));

    // git stash, git stash list, git stash pop.
    write_entire_file(list, "milk\nfree-range duck eggs\nbread\nbutter\n");
    me.time += 60;
    _, error = stash_save(repo, me, .{ message = "butter, maybe" });
    check(error);
    for stashes(repo) print("stash@{%}: %\n", it.index, it.message);
    expect(read_text(list) == "milk\nfree-range duck eggs\nbread\n", "the stash didn't put the edit away");
    check(stash_pop(repo));
    expect(read_text(list) == "milk\nfree-range duck eggs\nbread\nbutter\n", "the stash didn't come back");
    check(checkout_head(repo, .{ strategy = .FORCE }));

    // git rebase main, for a branch that started at the first commit.
    check(create_branch(repo, "notes", base));
    check(checkout_branch(repo, "notes"));
    write_entire_file(tprint("%/notes.txt", path), "shop on Saturday\n");
    me.time += 60;
    commit_everything(repo, me, "Add a note\n");
    rebase: Git_Rebase;
    rebase, error = start_rebase(repo, merged);
    defer close(*rebase);
    check(error);
    for operations(*rebase) {
        id: Git_Oid;
        id, error = commit_operation(*rebase, me);
        check(error);
        print("rebased % as %\n", to_hex(it.id, 7), to_hex(id, 7));
    }
    check(rebase.error);
    check(finish(*rebase));
    notes, notes_error := reference_id(repo, "refs/heads/notes");
    check(notes_error);
    on_main, descendant_error := is_descendant(repo, notes, merged);
    check(descendant_error);
    expect(on_main, "notes isn't on main now");

    // git blame list.txt
    check(checkout_branch(repo, "main"));
    blame: Git_Blame;
    blame, error = blame_file(repo, "list.txt");
    defer close(*blame);
    check(error);
    for hunks(blame) {
        commit, lookup_error := lookup_commit(repo, it.commit_id);
        defer close(*commit);
        check(lookup_error);
        print("lines %-%: % %\n", it.start_line, it.start_line + it.line_count - 1, to_hex(it.commit_id, 7), summary(commit));
    }

    close(*blame);
    close(*rebase);
    close(*index);
    close(*config);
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

// The file's text, in temporary storage; "" if it can't be read.
read_text :: (path: string) -> string {
    text, ok := read_entire_file(path,, temp);
    if !ok return "";
    return text;
}

expect :: (ok: bool, what: string) {
    if ok return;
    print("%\n", what);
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
