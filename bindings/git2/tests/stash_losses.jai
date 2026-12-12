// Stashes that would lose something without an error. libgit2 makes or applies them all the same. Here they're refused, and everything
// is as it was: what's on disk, what's staged, and the list of stashes.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
StashThread :: #import "Thread";
StashC :: #import "git2/c";
#import,dir "support";

stash_repo :: (t: *Test, name: string, ignore_case: bool) -> Git_Repository, path: string {
    repo, path := new_repository(t, name);
    config := open_config(repo, .LOCAL);
    expect_equal(set_bool(config, "core.ignorecase", ignore_case).code, Git_Error_Code.OK);
    // Off on Windows by default, and then libgit2 takes a file where a link was for a link.
    expect_equal(set_bool(config, "core.symlinks", true).code, Git_Error_Code.OK);
    close(*config);
    close(*repo);
    repo = open_repository(path); // The index asks when it's opened.
    write_file(t, repo, "g.txt", "g\n");
    return repo, path;
}

// ---- Applying one

// The stash makes the folder "config" a file, and there's a file in it that's in no commit.
an_untracked_file_in_a_folder_that_a_stash_makes_a_file_is_kept :: (t: *Test) {
    pin_temp_dir(t);
    for ignore_case: bool.[false, true] for pop: bool.[false, true] for new_file: bool.[false, true] for moved_on: bool.[false, true] for secret: bool.[true, false] {
        repo, path := stash_repo(t, tprint("pop-%-%-%-%-%", ignore_case, pop, new_file, moved_on, secret), ignore_case);
        defer close(*repo);
        folder := tprint("%/config", path);
        make_directory_if_it_does_not_exist(folder);
        write_file(t, repo, "config/x", "x\n");
        commit_all(t, repo, "Base\n");
        expect(file_delete(tprint("%/x", folder)));
        expect(delete_directory(folder));
        write_file(t, repo, "config", "from the stash\n");
        index := open_index(repo);
        expect_equal(remove_path(*index, "config/x").code, Git_Error_Code.OK);
        if !new_file expect_equal(add_path(*index, "config").code, Git_Error_Code.OK); // Else it's among the untracked files, in a tree of its own.
        expect_equal(write(*index).code, Git_Error_Code.OK);
        close(*index);
        _, error := stash_save(repo, ADA, .{ include_untracked = new_file });
        expect(error.code == .OK, error_text(error));
        if moved_on {
            write_file(t, repo, "later.txt", "later\n");
            commit_all(t, repo, "Later\n");
        }
        expect_equal(read_file(t, tprint("%/x", folder)), "x\n");
        if secret write_file(t, repo, "config/secret.txt", "only here\n");

        before := disk_and_index(repo, path);
        error = ifx pop then stash_pop(repo) else stash_apply(repo);
        what := tprint("ignorecase %, pop %, new file %, moved on %, secret %", ignore_case, pop, new_file, moved_on, secret);
        if secret {
            expect(error.code == .CONFLICT, tprint("%: %", what, error_text(error)));
            after := disk_and_index(repo, path);
            expect(after == before, tprint("%:\n%\nbefore:\n%", what, after, before));
            expect_equal(stash_count(repo), 1);
        } else if !new_file {
            // With nothing else in the folder, it's applied as before.
            expect(error.code == .OK, tprint("%: %", what, error_text(error)));
            expect_equal(read_file(t, folder), "from the stash\n");
        }
    }
} @test

// What the stash has at "at", and what's on disk when it's applied.
Over :: enum { FILE_ON_FILE; FILE_ON_FOLDER; FOLDER_ON_FILE; }

// Something that's in no commit has come to where the stash adds a file. It may be ignored, as a ".env" or a "build" is.
what_a_stash_would_write_over_is_kept :: (t: *Test) {
    pin_temp_dir(t);
    for ignore_case: bool.[false, true] for pop: bool.[false, true] for staged: bool.[false, true] for ignored: bool.[false, true] for force: bool.[false, true] for way: Over.[.FILE_ON_FILE, .FILE_ON_FOLDER, .FOLDER_ON_FILE] {
        repo, path := stash_repo(t, tprint("over-%-%-%-%-%-%", ignore_case, pop, staged, ignored, force, way), ignore_case);
        defer close(*repo);
        at := tprint("%/at", path);
        stashed := ifx way == .FOLDER_ON_FILE then "at/x" else "at";
        mine := ifx way == .FILE_ON_FOLDER then "at/mine" else "at";
        commit_all(t, repo, "Base\n");
        if way == .FOLDER_ON_FILE make_directory_if_it_does_not_exist(at);
        write_file(t, repo, stashed, "from the stash\n");
        if staged {
            index := open_index(repo);
            expect_equal(add_path(*index, stashed).code, Git_Error_Code.OK);
            expect_equal(write(*index).code, Git_Error_Code.OK);
            close(*index);
        }
        _, error := stash_save(repo, ADA, .{ include_untracked = !staged });
        expect(error.code == .OK, error_text(error));
        is_folder, exists := is_directory(at);
        if exists && is_folder expect(delete_directory(at));
        expect(!file_exists(at));

        if ignored write_file(t, repo, ".git/info/exclude", "at\n");
        if way == .FILE_ON_FOLDER make_directory_if_it_does_not_exist(at);
        write_file(t, repo, mine, "only here\n");
        options: Git_Stash_Apply_Options;
        if force options.checkout.strategy = .FORCE;
        before := disk_and_index(repo, path);
        error = ifx pop then stash_pop(repo, 0, options) else stash_apply(repo, 0, options);
        what := tprint("ignorecase %, pop %, staged %, ignored %, force %, %", ignore_case, pop, staged, ignored, force, way);
        if force && way == .FILE_ON_FILE {
            expect(error.code == .OK, tprint("%: %", what, error_text(error)));
            expect_equal(read_file(t, at), "from the stash\n"); // That's what .FORCE is.
            continue;
        }
        expect(error.code == .CONFLICT, tprint("%: %", what, error_text(error)));
        after := disk_and_index(repo, path);
        expect(after == before, tprint("%:\n%\nbefore:\n%", what, after, before));
        expect_equal(stash_count(repo), 1);
    }
} @test

// The same text is there already, and ignored: nothing to lose.
a_stash_may_be_applied_over_the_same_text :: (t: *Test) {
    pin_temp_dir(t);
    for staged: bool.[false, true] {
        repo, path := stash_repo(t, tprint("same-%", staged), false);
        defer close(*repo);
        commit_all(t, repo, "Base\n");
        write_file(t, repo, "at", "the same\n");
        if staged {
            index := open_index(repo);
            expect_equal(add_path(*index, "at").code, Git_Error_Code.OK);
            expect_equal(write(*index).code, Git_Error_Code.OK);
            close(*index);
        }
        _, error := stash_save(repo, ADA, .{ include_untracked = !staged });
        expect(error.code == .OK, error_text(error));
        write_file(t, repo, ".git/info/exclude", "at\n");
        write_file(t, repo, "at", "the same\n");
        error = stash_pop(repo);
        expect(error.code == .OK, tprint("staged %: %", staged, error_text(error)));
        expect_equal(read_file(t, tprint("%/at", path)), "the same\n");
        expect_equal(stash_count(repo), 0);
    }
} @test

// A folder that HEAD has got since, and the stash knows nothing of, isn't in its way.
a_stash_may_be_applied_beside_files_it_doesnt_touch :: (t: *Test) {
    pin_temp_dir(t);
    for ignore_case: bool.[false, true] {
        repo, path := stash_repo(t, tprint("beside-%", ignore_case), ignore_case);
        defer close(*repo);
        write_file(t, repo, "config", "a file then\n");
        commit_all(t, repo, "Base\n");
        write_file(t, repo, "g.txt", "stashed\n");
        _, error := stash_save(repo, ADA);
        expect(error.code == .OK, error_text(error));
        expect(file_delete(tprint("%/config", path)));
        make_directory_if_it_does_not_exist(tprint("%/config", path));
        write_file(t, repo, "config/x", "x\n");
        commit_all(t, repo, "A folder now\n");
        write_file(t, repo, "config/secret.txt", "only here\n");
        error = stash_pop(repo);
        expect(error.code == .OK, tprint("ignorecase %: %", ignore_case, error_text(error)));
        expect_equal(read_file(t, tprint("%/g.txt", path)), "stashed\n");
        expect_equal(read_file(t, tprint("%/config/secret.txt", path)), "only here\n");
    }
} @test

// ---- Making one

Thing :: enum { NOTHING; FILE; LINK; }

// At "f": an ordinary file with this text, or a symbolic link with this target.
put :: (t: *Test, repo: Git_Repository, path: string, thing: Thing, text: string) -> bool {
    at := tprint("%/f", path);
    expect(begins_with(at, temp_dir(t)), at);
    file_delete(at);
    if thing == {
        case .FILE; write_file(t, repo, "f", text);
        case .LINK; return make_symlink(text, at); // The target first.
    }
    return true;
}

// What the link at `path` says, or "" if it isn't one. On Windows "" always: there the tests look at the rest.
link_text :: (path: string) -> string {
    #if OS == .WINDOWS return "";
    else {
        readlink :: (path: *u8, buffer: *u8, size: u64) -> s64 #foreign libc_for_stashes;
        buffer := NewArray(256, u8, false,, temp);
        count := readlink(temp_c_string(path), buffer.data, cast(u64) buffer.count);
        return ifx count < 0 then "" else string.{ count, buffer.data };
    }
}
#if OS != .WINDOWS libc_for_stashes :: #system_library "libc";

// What's a link in the commit, staged, and on disk, or a file, or not there: the stash holds what was on disk, or nothing has changed.
a_stash_keeps_what_was_on_disk_whatever_kind_it_is :: (t: *Test) {
    pin_temp_dir(t);
    refused, stashed := 0;
    for ignore_case: bool.[false, true] for a: 0..2 for b: 0..2 for c: 0..2 for keep_index: bool.[false, true] {
        committed, staged, on_disk := cast(Thing) a, cast(Thing) b, cast(Thing) c;
        if staged == .NOTHING && committed == .NOTHING continue; // Not tracked then, and nothing to stash of it.
        another_kind := committed != .NOTHING && staged != .NOTHING && committed != staged;
        if on_disk == .NOTHING && !another_kind continue;
        repo, path := stash_repo(t, tprint("kind-%-%-%-%-%", ignore_case, a, b, c, keep_index), ignore_case);
        defer close(*repo);
        if !put(t, repo, path, committed, "committed") skip(t, no_links(t));
        commit_all(t, repo, "Base\n");
        put(t, repo, path, staged, "staged");
        index := open_index(repo);
        expect_equal(add_all(*index).code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
        close(*index);
        write_file(t, repo, "g.txt", "changed, so that there's something to stash\n");
        put(t, repo, path, on_disk, "on disk");
        id, error := stash_save(repo, ADA, .{ keep_index = keep_index });
        what := tprint("ignorecase %, % in the commit, % staged, % on disk, keep_index %", ignore_case, committed, staged, on_disk, keep_index);
        if on_disk == .NOTHING {
            // Nothing there to lose, so it isn't refused. With the setting off, libgit2 can't find the file, and says so.
            expect(error.code == (ifx ignore_case then Git_Error_Code.OK else .NOT_FOUND), tprint("%: %", what, error_text(error)));
            continue;
        }
        if another_kind && ignore_case {
            refused += 1;
            expect(error.code == .CONFLICT && contains(error.message, "'f'"), tprint("%: %", what, error_text(error)));
            expect_equal(stash_count(repo), 0);
            if OS != .WINDOWS expect((link_text(tprint("%/f", path)) == "on disk") == (on_disk == .LINK), what);
            if on_disk == .FILE expect_equal(read_file(t, tprint("%/f", path)), "on disk");
            expect_equal(read_file(t, tprint("%/g.txt", path)), "changed, so that there's something to stash\n");
            continue;
        }
        stashed += 1;
        expect(error.code == .OK, tprint("%: %", what, error_text(error)));
        commit := lookup_commit(repo, id);
        defer close(*commit);
        tree := lookup_tree(repo, tree_id(commit));
        defer close(*tree);
        entry, entry_error := entry_by_path(tree, "f");
        expect(entry_error.code == .OK, tprint("%: it isn't in the stash", what));
        expect(entry.mode == (ifx on_disk == .LINK then Git_File_Mode.LINK else .BLOB), tprint("%: it's % in the stash", what, entry.mode));
        expect(entry.id == blob_id("on disk"), tprint("%: the stash has something else", what));
    }
    expect(refused == 8 && stashed >= 40, tprint("% refused, % stashed", refused, stashed));
} @test

// Whether the stash has this text at `path`: in its own tree, or in that of its new files.
in_stash :: (repo: Git_Repository, id: Git_Oid, path: string, text: string) -> bool {
    commit, error := lookup_commit(repo, id);
    if error.code != .OK return false;
    defer close(*commit);
    for tree_of: 0..1 {
        tree: Git_Tree;
        if tree_of == 0 tree = lookup_tree(repo, tree_id(commit));
        else {
            if parent_count(commit) < 3 continue;
            new_files := lookup_commit(repo, parent_id(commit, 2));
            defer close(*new_files);
            tree = lookup_tree(repo, tree_id(new_files));
        }
        defer close(*tree);
        entry, entry_error := entry_by_path(tree, path);
        if entry_error.code == .OK && entry.id == blob_id(text) return true;
    }
    return false;
}

take_out_of_index :: (repo: Git_Repository, path: string) {
    index := open_index(repo);
    expect_equal(remove_path(*index, path).code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    close(*index);
}

WAYS :: Git_Stash_Options.[
    .{}, .{ keep_index = true }, .{ include_untracked = true }, .{ include_untracked = true, keep_index = true },
    .{ include_untracked = true, include_ignored = true }, .{ include_ignored = true },
];

// Local settings that were taken out of Git, as with `git rm --cached`, and edited since. Ignored or not, and with every kind of stash,
// they're in the stash, or nothing has changed.
a_file_thats_out_of_the_index_isnt_lost :: (t: *Test) {
    pin_temp_dir(t);
    for ignore_case: bool.[false, true] for ignored: bool.[false, true] for file: string.["f", "folder/f"] for way: 0..WAYS.count - 1 {
        repo, path := stash_repo(t, tprint("out-%-%-%-%", ignore_case, ignored, file.count, way), ignore_case);
        defer close(*repo);
        options := WAYS[way];
        make_directory_if_it_does_not_exist(tprint("%/folder", path));
        write_file(t, repo, file, "committed\n");
        commit_all(t, repo, "Base\n");
        write_file(t, repo, "g.txt", "in an older stash\n");
        older, error := stash_save(repo, ADA);
        expect(error.code == .OK, error_text(error));

        take_out_of_index(repo, file);
        if ignored write_file(t, repo, ".git/info/exclude", "f\n");
        write_file(t, repo, file, "only here\n");
        write_file(t, repo, "g.txt", "changed\n");
        before := disk_and_index(repo, path);
        what := tprint("ignorecase %, ignored %, '%', %", ignore_case, ignored, file, options);
        id:, error = stash_save(repo, ADA, options);
        // libgit2 doesn't look into a folder that has nothing tracked left in it, unless it stashes new files.
        left_out := ifx ignored then !options.include_ignored else file != "f" && !options.include_untracked;
        if ignored && file != "f" && !options.include_untracked left_out = true;
        if left_out {
            expect(error.code == .CONFLICT && contains(error.message, tprint("'%'", file)), tprint("%: %", what, error_text(error)));
            after := disk_and_index(repo, path);
            expect(after == before, tprint("%:\n%\nbefore:\n%", what, after, before));
            expect_equal(stash_count(repo), 1);
            // The older one is the newest again, also for `git`, which goes by this file.
            expect_equal(read_file(t, tprint("%/.git/refs/stash", path)), tprint("%\n", to_hex(older)));
            expect_equal(stash_drop(repo).code, Git_Error_Code.OK);
            expect_equal(stash_count(repo), 0);
            continue;
        }
        expect(error.code == .OK, tprint("%: %", what, error_text(error)));
        text, found := read_entire_file(tprint("%/%", path, file),, temp);
        expect(in_stash(repo, id, file, "only here\n") || (found && text == "only here\n"), tprint("%: it's nowhere", what));
        expect_equal(stash_count(repo), 2);
    }
} @test

// With paths it's the same, and the others are left alone.
a_path_thats_out_of_the_index_isnt_stashed_away :: (t: *Test) {
    pin_temp_dir(t);
    for ignore_case: bool.[false, true] {
        repo, path := stash_repo(t, tprint("out-%", ignore_case), ignore_case);
        defer close(*repo);
        write_file(t, repo, "f", "committed\n");
        commit_all(t, repo, "Base\n");
        write_file(t, repo, "f", "only here\n");
        write_file(t, repo, "g.txt", "changed\n");
        take_out_of_index(repo, "f");
        before := disk_and_index(repo, path);
        _, error := stash_save(repo, ADA, .{ paths = .["g.txt", "f"] });
        expect(error.code == .CONFLICT && contains(error.message, "'f'"), error_text(error));
        expect(disk_and_index(repo, path) == before, "something changed");
        expect_equal(stash_count(repo), 0);
        // The other path alone is stashed, and one that's really gone too.
        _, error = stash_save(repo, ADA, .{ paths = .["g.txt"] });
        expect(error.code == .OK, error_text(error));
        expect_equal(read_file(t, tprint("%/f", path)), "only here\n");
        expect(file_delete(tprint("%/f", path)));
        _, error = stash_save(repo, ADA, .{ paths = .["f"] });
        expect(error.code == .OK, error_text(error));
        expect_equal(read_file(t, tprint("%/f", path)), "committed\n");
        expect_equal(stash_count(repo), 2);
    }
} @test

// What's at "at": nothing, a file, or a folder with the file "x" in it, or "y".
At_Shape :: enum { NOTHING; FILE; FOLDER; OTHER; }
SHAPE_PATHS :: string.["", "at", "at/x", "at/y"];

take_shape :: (t: *Test, repo: Git_Repository, path: string, before: At_Shape, shape: At_Shape, text: string) {
    at := tprint("%/at", path);
    expect(begins_with(at, temp_dir(t)), at);
    if before != .NOTHING file_delete(tprint("%/%", path, SHAPE_PATHS[before]));
    if before == .FOLDER || before == .OTHER delete_directory(at);
    if shape == .FOLDER || shape == .OTHER make_directory_if_it_does_not_exist(at);
    if shape != .NOTHING write_file(t, repo, SHAPE_PATHS[shape], text);
}

// Every combination of what's committed, staged and on disk, ignored or not, with every kind of stash. What was on disk is in the stash or
// still there, and a pop that works brings it back; or it's refused, and nothing has changed.
no_stash_loses_what_was_on_disk :: (t: *Test) {
    pin_temp_dir(t);
    refused, stashed := 0;
    for ignore_case: bool.[false, true] for a: 0..2 for b: 0..3 for c: 1..3 for ignored: bool.[false, true] for way: 0..WAYS.count - 1 {
        committed, staged, on_disk := cast(At_Shape) a, cast(At_Shape) b, cast(At_Shape) c;
        options := WAYS[way];
        repo, path := stash_repo(t, tprint("all-%-%-%-%-%-%", ignore_case, a, b, c, ignored, way), ignore_case);
        defer close(*repo);
        take_shape(t, repo, path, .NOTHING, committed, "committed\n");
        commit_all(t, repo, "Base\n");
        take_shape(t, repo, path, committed, staged, ifx committed == staged then "committed\n" else "staged\n");
        index := open_index(repo);
        expect_equal(add_all(*index).code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
        close(*index);
        take_shape(t, repo, path, staged, on_disk, "only here\n");
        if ignored write_file(t, repo, ".git/info/exclude", "at\n");
        write_file(t, repo, "g.txt", "changed\n");
        mine := SHAPE_PATHS[on_disk];

        before := disk_and_index(repo, path);
        what := tprint("ignorecase %, % committed, % staged, % on disk, ignored %, %", ignore_case, committed, staged, on_disk, ignored, options);
        id, error := stash_save(repo, ADA, options);
        if error.code != .OK {
            refused += 1;
            after := disk_and_index(repo, path);
            expect(after == before, tprint("%: %\n%\nbefore:\n%", what, error_text(error), after, before));
            expect_equal(stash_count(repo), 0);
            // Nothing to refuse: a file of the same name in all three, only new files, and a staged deletion that stays.
            needless := (committed == staged && staged == on_disk) || (committed == .NOTHING && staged == .NOTHING);
            if committed == .FILE && staged == .NOTHING && on_disk != .FILE && options.keep_index needless = true;
            expect(!needless, tprint("%: %", what, error_text(error)));
            continue;
        }
        stashed += 1;
        // Where a file and a folder want the same name, libgit2 names the file "at~Stashed changes".
        is_there :: () -> bool #expand { return contains(disk_and_index(`repo, `path), ": only here\n"); }
        expect(in_stash(repo, id, mine, "only here\n") || is_there(), tprint("%: it's nowhere", what));
        error = stash_pop(repo);
        if error.code == .OK expect(is_there(), tprint("%: it's nowhere after a pop", what));
        else expect(stash_count(repo) == 1, what);
    }
    expect(refused > 50 && stashed > 400, tprint("% refused, % stashed", refused, stashed));
} @test

// The other way round: every combination of what's committed, in the stash, and on disk when it's applied.
no_stash_is_applied_over_what_was_on_disk :: (t: *Test) {
    pin_temp_dir(t);
    refused, applied := 0;
    for ignore_case: bool.[false, true] for a: 0..2 for b: 0..3 for c: 1..3 for new: bool.[false, true] for out_of_index: bool.[false, true] for ignored: bool.[false, true] for with_index: bool.[false, true] {
        committed, stashed, on_disk := cast(At_Shape) a, cast(At_Shape) b, cast(At_Shape) c;
        if committed == .NOTHING && out_of_index continue;
        repo, path := stash_repo(t, tprint("all-%-%-%-%-%-%-%-%", ignore_case, a, b, c, new, out_of_index, ignored, with_index), ignore_case);
        defer close(*repo);
        take_shape(t, repo, path, .NOTHING, committed, "committed\n");
        commit_all(t, repo, "Base\n");
        take_shape(t, repo, path, committed, stashed, "from the stash\n");
        write_file(t, repo, "g.txt", "changed\n");
        index := open_index(repo);
        if !new expect_equal(add_all(*index).code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
        close(*index);
        _, error := stash_save(repo, ADA, .{ include_untracked = new });
        if error.code != .OK continue; // The test above looks at these.

        if out_of_index {
            // Committed, so that the index is as HEAD is, which a pop asks for.
            index = open_index(repo);
            expect_equal(remove_path(*index, SHAPE_PATHS[committed]).code, Git_Error_Code.OK);
            expect_equal(write(*index).code, Git_Error_Code.OK);
            tree := write_tree(*index);
            close(*index);
            head := head_id(repo);
            _, error = create_commit(repo, "HEAD", ADA, ADA, "Out\n", tree, .[head]);
            expect(error.code == .OK, error_text(error));
        }
        take_shape(t, repo, path, committed, on_disk, "only here\n");
        if ignored write_file(t, repo, ".git/info/exclude", "at\n");
        before := disk_and_index(repo, path);
        what := tprint("ignorecase %, % committed, % stashed, new %, % on disk, out of the index %, ignored %, reinstate_index %", ignore_case, committed, stashed, new, on_disk, out_of_index, ignored, with_index);
        error = stash_pop(repo, 0, .{ reinstate_index = with_index });
        after := disk_and_index(repo, path);
        if error.code == .OK applied += 1; else refused += 1;
        // Nothing to refuse: the stash only deletes a file that's no longer tracked.
        if stashed == .NOTHING && out_of_index expect(error.code == .OK, tprint("%: %", what, error_text(error)));
        expect(contains(after, "only here\n"), tprint("%: %: it's nowhere\n%", what, error_text(error), after));
        if error.code != .OK expect(after == before && stash_count(repo) == 1, tprint("%: %\n%\nbefore:\n%", what, error_text(error), after, before));
    }
    expect(refused > 50 && applied > 50, tprint("% refused, % applied", refused, applied));
} @test

// Where case is ignored, libgit2's stash has a file whose name changed only in that by neither name, and a pop then deleted it.
a_change_of_case_isnt_lost :: (t: *Test) {
    pin_temp_dir(t);
    for file: string.["f", "folder/f"] for staged: bool.[true, false] for way: 0..WAYS.count - 1 {
        if !staged && !disk_ignores_case(t) continue; // Elsewhere it's another file.
        repo, path := stash_repo(t, tprint("case-%-%-%", file.count, staged, way), true);
        defer close(*repo);
        make_directory_if_it_does_not_exist(tprint("%/folder", path));
        upper := ifx file == "f" then "F" else "folder/F";
        write_file(t, repo, file, "committed\n");
        commit_all(t, repo, "Base\n");
        expect(file_delete(tprint("%/%", path, file)));
        write_file(t, repo, upper, "only here\n");
        if staged {
            take_out_of_index(repo, file);
            index := open_index(repo);
            expect_equal(add_path(*index, upper).code, Git_Error_Code.OK);
            expect_equal(write(*index).code, Git_Error_Code.OK);
            close(*index);
        }
        options := WAYS[way];
        before := disk_and_index(repo, path);
        what := tprint("'%', staged %, %", upper, staged, options);
        id, error := stash_save(repo, ADA, options);
        // With `keep_index`, what's staged stays, so it needn't be refused.
        if staged && (!options.keep_index || error.code != .OK) {
            expect(error.code == .CONFLICT, tprint("%: %", what, error_text(error)));
            after := disk_and_index(repo, path);
            expect(after == before, tprint("%:\n%\nbefore:\n%", what, after, before));
            expect_equal(stash_count(repo), 0);
            continue;
        }
        expect(error.code == .OK, tprint("%: %", what, error_text(error)));
        if staged expect_equal(read_file(t, tprint("%/%", path, upper)), "only here\n");
        else {
            expect(in_stash(repo, id, file, "only here\n"), what);
            error = stash_pop(repo);
            expect(error.code == .OK, tprint("%: %", what, error_text(error)));
            expect_equal(read_file(t, tprint("%/%", path, file)), "only here\n");
        }
    }
} @test

// What's on disk is compared as it would be committed and as it is, so line endings aren't taken for a loss.
converted_line_endings_arent_a_loss :: (t: *Test) {
    pin_temp_dir(t);
    repo, path := stash_repo(t, "endings", false);
    defer close(*repo);
    write_file(t, repo, "local", "with\r\nCR LF in the commit\r\n");
    write_file(t, repo, "text", "a\n");
    commit_all(t, repo, "Base\n");
    config := open_config(repo, .LOCAL);
    expect_equal(set_string(config, "core.autocrlf", "true").code, Git_Error_Code.OK);
    close(*config);
    close(*repo);
    repo = open_repository(path);
    // Out of the index and ignored, but as in the commit. And an edit with line endings that are converted.
    take_out_of_index(repo, "local");
    write_file(t, repo, ".git/info/exclude", "local\n");
    write_file(t, repo, "text", "a\r\nedited\r\n");
    write_file(t, repo, "new", "new\r\n");
    _, error := stash_save(repo, ADA, .{ include_untracked = true });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/local", path)), "with\r\nCR LF in the commit\r\n");
} @test

// A repository inside the working tree is neither stashed nor taken away.
a_repository_in_the_working_tree_is_left_there :: (t: *Test) {
    pin_temp_dir(t);
    repo, path := stash_repo(t, "outer", false);
    defer close(*repo);
    commit_all(t, repo, "Base\n");
    inner, error := init_repository(tprint("%/inner", path));
    expect(error.code == .OK, error_text(error));
    write_file(t, inner, "x", "only here\n");
    close(*inner);
    write_file(t, repo, "g.txt", "changed\n");
    write_file(t, repo, "new", "new\n");
    _, error = stash_save(repo, ADA, .{ include_untracked = true });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/inner/x", path)), "only here\n");
    expect(!file_exists(tprint("%/new", path)));
} @test

// ---- Files that Git is told not to look at

// As `git update-index --skip-worktree` or `--assume-unchanged`.
mark :: (repo: Git_Repository, path: string, skip_worktree: bool) {
    index: *StashC.git_index;
    expect(StashC.git_repository_index(*index, repo.handle) == 0);
    defer StashC.git_index_free(index);
    expect(StashC.git_index_read(index, 1) == 0);
    entry := StashC.git_index_get_bypath(index, temp_c_string(path), 0).*;
    if skip_worktree entry.flags_extended |= cast(u16) StashC.GIT_IDXENTRY_SKIP_WORKTREE; else entry.flags |= cast(u16) StashC.GIT_IDXENTRY_VALID;
    expect(StashC.git_index_add(index, *entry) == 0);
    expect(StashC.git_index_write(index) == 0);
    entry = StashC.git_index_get_bypath(index, temp_c_string(path), 0).*;
    expect((entry.flags_extended & cast(u16) StashC.GIT_IDXENTRY_SKIP_WORKTREE) != 0 || (entry.flags & cast(u16) StashC.GIT_IDXENTRY_VALID) != 0, "it isn't marked");
}

// Local settings in a tracked file. Neither a stash nor what discards all changes takes them away.
edits_in_a_marked_file_arent_lost :: (t: *Test) {
    pin_temp_dir(t);
    Action :: enum { STASH; STASH_PATH; STASH_OTHER_PATH; RESET; CHECKOUT; }
    for skip_worktree: bool.[true, false] for edited: bool.[true, false] for action: cast(Action) 0..Action.CHECKOUT for way: 0..WAYS.count - 1 {
        if action != .STASH && way > 1 continue;
        repo, path := stash_repo(t, tprint("marked-%-%-%-%", skip_worktree, edited, action, way), false);
        defer close(*repo);
        write_file(t, repo, "config", "committed\n");
        commit_all(t, repo, "Base\n");
        mark(repo, "config", skip_worktree);
        if edited write_file(t, repo, "config", "only here\n");
        write_file(t, repo, "g.txt", "changed\n");
        before := disk_and_index(repo, path);
        options := WAYS[way];
        error: Git_Error;
        if action == {
            case .STASH; _, error = stash_save(repo, ADA, options);
            case .STASH_PATH;
                options.paths = .["g.txt", "config"];
                if !edited continue; // Nothing to stash in one of them.
                _, error = stash_save(repo, ADA, options);
            case .STASH_OTHER_PATH;
                options.paths = .["g.txt"];
                _, error = stash_save(repo, ADA, options);
            case .RESET; error = reset(repo, head_id(repo), .HARD);
            case .CHECKOUT; error = checkout_head(repo, .{ strategy = .FORCE });
        }
        what := tprint("skip-worktree %, edited %, %, %: %", skip_worktree, edited, action, options, error_text(error));
        refused := edited && action != .STASH_OTHER_PATH;
        if !skip_worktree && (action == .RESET || action == .CHECKOUT) refused = false; // `git` discards them too.
        if refused {
            expect(error.code == .CONFLICT && contains(error.message, "'config'"), what);
            expect(disk_and_index(repo, path) == before, what);
            expect_equal(stash_count(repo), 0);
            continue;
        }
        expect(error.code == .OK, what);
        if !edited expect_equal(read_file(t, tprint("%/config", path)), "committed\n");
        if action == .STASH_OTHER_PATH && edited expect_equal(read_file(t, tprint("%/config", path)), "only here\n");
        expect_equal(read_file(t, tprint("%/g.txt", path)), "g\n");
    }
} @test

// libgit2 doesn't write to a marked file, says that it has applied the stash, and drops it.
a_stash_that_changes_a_marked_file_is_kept :: (t: *Test) {
    pin_temp_dir(t);
    for skip_worktree: bool.[true, false] for pop: bool.[true, false] for same: bool.[true, false] {
        repo, path := stash_repo(t, tprint("marked-pop-%-%-%", skip_worktree, pop, same), false);
        defer close(*repo);
        write_file(t, repo, "config", "committed\n");
        commit_all(t, repo, "Base\n");
        write_file(t, repo, "config", "from the stash\n");
        _, error := stash_save(repo, ADA);
        expect(error.code == .OK, error_text(error));
        mark(repo, "config", skip_worktree);
        if same write_file(t, repo, "config", "from the stash\n");
        before := disk_and_index(repo, path);
        error = ifx pop then stash_pop(repo) else stash_apply(repo);
        what := tprint("skip-worktree %, pop %, the same on disk %: %", skip_worktree, pop, same, error_text(error));
        expect(error.code == (ifx same then Git_Error_Code.OK else .CONFLICT), what);
        expect(disk_and_index(repo, path) == before, what);
        expect_equal(stash_count(repo), ifx same && pop then 0 else 1);
    }
} @test

// The stash has what's staged in a marked file, so it isn't refused if that's what's on disk.
a_staged_edit_in_a_marked_file_is_stashed :: (t: *Test) {
    pin_temp_dir(t);
    for skip_worktree: bool.[true, false] {
        repo, path := stash_repo(t, tprint("marked-staged-%", skip_worktree), false);
        defer close(*repo);
        write_file(t, repo, "config", "committed\n");
        commit_all(t, repo, "Base\n");
        write_file(t, repo, "config", "staged\n");
        index := open_index(repo);
        expect_equal(add_path(*index, "config").code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
        close(*index);
        mark(repo, "config", skip_worktree);
        id, error := stash_save(repo, ADA);
        expect(error.code == .OK, tprint("skip-worktree %: %", skip_worktree, error_text(error)));
        expect(in_stash(repo, id, "config", "staged\n"));
    }
} @test

// Somebody else makes a stash after ours is in the list, and before it's refused. Ours goes, and not the other.
only_the_refused_stash_is_taken_back :: (t: *Test) {
    pin_temp_dir(t);
    for earlier: 0..1 {
        repo, path := stash_repo(t, tprint("taken-back-%", earlier), false);
        defer close(*repo);
        // Out of the index, ignored, and so large that comparing it takes a while.
        write_file(t, repo, "local", "committed\n");
        write_file(t, repo, "theirs", "committed\n");
        commit_all(t, repo, "Base\n");
        if earlier {
            write_file(t, repo, "g.txt", "earlier\n");
            _, error := stash_save(repo, ADA, .{ message = "earlier" });
            expect(error.code == .OK, error_text(error));
        }
        take_out_of_index(repo, "local");
        write_file(t, repo, ".git/info/exclude", "local\n");
        large := alloc_string(64 * 1024 * 1024);
        defer free(large);
        memset(large.data, #char "x", large.count);
        write_file(t, repo, "local", large);
        write_file(t, repo, "theirs", "their edit\n");

        Other :: struct { path: string; list_before: string; error: Git_Error_Code; }
        other: Other;
        other.path = path;
        list := tprint("%/.git/refs/stash", path);
        if earlier other.list_before = read_file(t, list);
        other.error = .ERROR;
        thread: StashThread.Thread;
        expect(StashThread.thread_init(*thread, (thread: *StashThread.Thread) -> s64 {
            other := cast(*Other) thread.data;
            for 1..20000 {
                now, found := read_entire_file(tprint("%/.git/refs/stash", other.path), log_errors = false,, temp);
                if found && now.count >= 40 && now != other.list_before {
                    repo := open_repository(other.path);
                    _, error := stash_save(repo, ADA, .{ message = "theirs", paths = .["theirs"] });
                    other.error = error.code;
                    close(*repo);
                    break;
                }
                reset_temporary_storage();
                sleep_milliseconds(1);
            }
            return 0;
        }));
        thread.data = *other;
        StashThread.thread_start(*thread);
        _, error := stash_save(repo, ADA, .{ message = "ours" });
        // Ours is refused in any case. If theirs was too late, the list is the same.
        expect(error.code == .CONFLICT && !contains(error.message, "couldn't be removed"), error_text(error));
        while !StashThread.thread_is_done(*thread, 1000) {}
        StashThread.thread_deinit(*thread);
        if other.error == .OK {
            names: [..] string;
            names.allocator = temp;
            for stashes(repo) array_add(*names, copy_string(it.message,, temp));
            expect(names.count == 1 + earlier, tprint("%", names));
            if names.count expect(contains(names[0], "theirs"), tprint("%", names));
            if names.count > 1 expect(contains(names[1], "earlier"), tprint("%", names));
        } else expect(stash_count(repo) == earlier, tprint("theirs: %", other.error));
    }
} @test
