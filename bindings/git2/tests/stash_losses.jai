// Stashes that would lose something without an error. libgit2 makes or applies them all the same. Here they're refused, and everything
// is as it was: what's on disk, what's staged, and the list of stashes.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

stash_repo :: (t: *Test, name: string, ignore_case: bool) -> Git_Repository, path: string {
    repo, path := new_repository(t, name);
    config := open_config(repo, .LOCAL);
    expect_equal(set_bool(config, "core.ignorecase", ignore_case).code, Git_Error_Code.OK);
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

// With paths, a file that's out of the index and still on disk: it's neither in the stash nor, after the reset, on disk.
a_path_thats_out_of_the_index_isnt_stashed_away :: (t: *Test) {
    pin_temp_dir(t);
    for ignore_case: bool.[false, true] {
        repo, path := stash_repo(t, tprint("out-%", ignore_case), ignore_case);
        defer close(*repo);
        write_file(t, repo, "f", "committed\n");
        commit_all(t, repo, "Base\n");
        write_file(t, repo, "f", "only here\n");
        write_file(t, repo, "g.txt", "changed\n");
        index := open_index(repo);
        expect_equal(remove_path(*index, "f").code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
        close(*index);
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
