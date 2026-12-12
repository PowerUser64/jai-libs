// Edits that leave a file with the size and time it had when it was checked out, as one made in the same tick of the file
// system's clock does. Nothing may take such a file as unchanged. The tests set the times, so they don't depend on a clock.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

// f.txt is "one\n"; "side" adds side.txt, "other-f" makes f.txt "xxx\n", and main has gone on from where both began.
Recent_Case :: struct {
    repo: Git_Repository;
    path: string;
    f: string;
    time: Apollo_Time; // f.txt's, in the index and on disk, and the index file's: within one tick.
}

index_path :: (c: Recent_Case) -> string { return tprint("%/.git/index", c.path); }

recent_case :: (t: *Test, name: string) -> Recent_Case {
    c: Recent_Case;
    c.repo, c.path = new_repository(t, name);
    c.f = tprint("%/f.txt", c.path);
    write_file(t, c.repo, "f.txt", "one\n");
    write_file(t, c.repo, "g.txt", "1\n");
    base := commit_all(t, c.repo, "Base\n");
    make_branch(t, c.repo, "side", base);
    make_branch(t, c.repo, "other-f", base);
    switch_to(t, c.repo, "side");
    write_file(t, c.repo, "side.txt", "side\n");
    commit_all(t, c.repo, "Side\n");
    switch_to(t, c.repo, "other-f");
    write_file(t, c.repo, "f.txt", "xxx\n");
    commit_all(t, c.repo, "Another f\n");
    switch_to(t, c.repo, "main");
    write_file(t, c.repo, "main.txt", "main\n");
    commit_all(t, c.repo, "Main\n");
    // The other time Git compares can't be set, so it's left out, as Git has a setting for.
    config := open_config(c.repo, .LOCAL);
    defer close(*config);
    expect_equal(set_bool(config, "core.trustctime", false).code, Git_Error_Code.OK);
    start_tick(t, *c);
    return c;
}

// Makes f.txt, as it is, and the index file have one time, long ago, as just after a checkout that took no time.
start_tick :: (t: *Test, c: *Recent_Case) {
    // In whole, even seconds, which every file system can store.
    now := to_nanoseconds(current_time_consensus() - APOLLO_TIME_FOR_JAN_1_1970) / 1_000_000_000;
    c.time = APOLLO_TIME_FOR_JAN_1_1970 + seconds_to_apollo((now / 2) * 2 - 1000);
    set_file_time(t, c.f, c.time);
    index := open_index(c.repo);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    expect_equal(add_path(*index, "f.txt").code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    close(*index);
    set_file_time(t, index_path(c.*), c.time);
    reopen(t, c);
}

reopen :: (t: *Test, c: *Recent_Case) {
    close(*c.repo);
    error: Git_Error;
    c.repo, error = open_repository(c.path);
    expect(error.code == .OK, error_text(error));
}

// The edit, in the same tick.
edit_f :: (t: *Test, c: Recent_Case) {
    write_file(t, c.repo, "f.txt", "two\n");
    set_file_time(t, c.f, c.time);
}

is_modified :: (repo: Git_Repository, path: string) -> bool {
    list := status(repo);
    defer free_status(*list);
    for list if it.path == path return (it.status & .WT_MODIFIED) != 0;
    return false;
}

// The edit is seen, kept by a checkout that has another f.txt, and undone by a forced one. Opened again too: that's what
// another program finds.
expect_edit_seen :: (t: *Test, c: *Recent_Case, after: string) {
    expect(is_modified(c.repo, "f.txt"), tprint("after %: status doesn't see the edit", after));
    cleanup_state(c.repo);
    reopen(t, c);
    expect(is_modified(c.repo, "f.txt"), tprint("after %, opened again: status doesn't see the edit", after));
    error := checkout_tree(c.repo, resolve_revision(c.repo, "other-f"));
    expect(error.code == .CONFLICT, tprint("after %: checking out another f.txt gave %", after, error_text(error)));
    expect(read_file(t, c.f) == "two\n", tprint("after %: the edit was overwritten", after));
    expect_equal(checkout_head(c.repo, .{ strategy = .FORCE }).code, Git_Error_Code.OK);
    expect(read_file(t, c.f) == "one\n", tprint("after %: a forced checkout left the edit", after));
}

G_PATCH :: "diff --git a/g.txt b/g.txt\n--- a/g.txt\n+++ b/g.txt\n@@ -1 +1 @@\n-1\n+3\n";
F_PATCH :: "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1 +1 @@\n-one\n+two\n";

apply_text :: (repo: Git_Repository, text: string, location: Git_Apply_Location) -> Git_Error {
    diff, error := parse_patch(text);
    defer close(*diff);
    if error.code == .OK error = apply(repo, diff, location);
    return error;
}

After :: enum {
    NOTHING; CHERRY_PICK; REVERT; MERGE; MERGE_NOT_INDEXED; APPLY; APPLY_INDEX; APPLY_BOTH; RESET_MIXED; UNSTAGE; READ_TREE; WRITE; CHECKOUT;
    STASH_APPLY; STASH_POP; STASH_POP_INDEX; REBASE_STEP; ABORT_OF_PATHS;
}

an_edit_in_a_checkouts_tick_is_seen_after_everything :: (t: *Test) {
    pin_temp_dir(t);
    for value: enum_values_as_s64(After) {
        after := cast(After) value;
        c := recent_case(t, tprint("recent-%", after));
        defer close(*c.repo);
        side := resolve_revision(c.repo, "side");
        if after == {
            case .STASH_APPLY; #through;
            case .STASH_POP; #through;
            case .STASH_POP_INDEX;
                // A stash of other files, one of them staged and one new.
                write_file(t, c.repo, "g.txt", "longer\n");
                index := open_index(c.repo);
                if after == .STASH_POP_INDEX add_path(*index, "g.txt");
                write(*index);
                close(*index);
                write_file(t, c.repo, "new.txt", "new\n");
                _, stash_error := stash_save(c.repo, ADA, .{ include_untracked = true });
                expect(stash_error.code == .OK, error_text(stash_error));
                start_tick(t, *c);
            case .REBASE_STEP; #through;
            case .ABORT_OF_PATHS;
                main := resolve_revision(c.repo, "main");
                switch_to(t, c.repo, "side");
                started, start_error := start_rebase(c.repo, main);
                expect(start_error.code == .OK, error_text(start_error));
                close(*started);
                start_tick(t, *c);
        }
        edit_f(t, c);

        error: Git_Error;
        if after == {
            case .NOTHING;
            case .CHERRY_PICK; error = cherry_pick(c.repo, side);
            case .REVERT; error = revert(c.repo, head_id(c.repo));
            case .MERGE; error = merge(c.repo, "side");
            case .MERGE_NOT_INDEXED; error = merge(c.repo, "side", .{ checkout = .{ strategy = .DONT_UPDATE_INDEX } });
            case .APPLY; error = apply_text(c.repo, G_PATCH, .WORKDIR);
            case .APPLY_INDEX; error = apply_text(c.repo, G_PATCH, .INDEX);
            case .APPLY_BOTH; error = apply_text(c.repo, G_PATCH, .BOTH);
            case .RESET_MIXED; error = reset(c.repo, head_id(c.repo), .MIXED);
            case .UNSTAGE; error = unstage(c.repo, .["."]);
            case .READ_TREE;
                tree := lookup_tree(c.repo, resolve_revision(c.repo, "HEAD^{tree}"));
                defer close(*tree);
                index := open_index(c.repo);
                defer close(*index);
                error = read_tree(*index, tree);
                {
                    // Before it's written, too.
                    diff := diff_index_to_workdir(c.repo);
                    defer close(*diff);
                    expect(delta_count(diff) == 1, tprint("after read_tree, a diff has % files", delta_count(diff)));
                }
                if error.code == .OK error = write(*index);
            case .WRITE;
                index := open_index(c.repo);
                defer close(*index);
                add_data(*index, "data.txt", "data\n");
                error = write(*index);
            case .CHECKOUT; error = checkout_tree(c.repo, side);
            case .STASH_APPLY; error = stash_apply(c.repo);
            case .STASH_POP; error = stash_pop(c.repo);
            case .STASH_POP_INDEX; error = stash_pop(c.repo, 0, .{ reinstate_index = true });
            case .REBASE_STEP;
                rebase := open_rebase(c.repo);
                defer close(*rebase);
                _, _, error = next_operation(*rebase);
            case .ABORT_OF_PATHS;
                rebase := open_rebase(c.repo, .{ merge = .{ checkout = .{ paths = .["g.txt", "main.txt"] } } });
                defer close(*rebase);
                error = abort(*rebase);
        }
        expect(error.code == .OK, tprint("%: %", after, error_text(error)));
        expect_edit_seen(t, *c, tprint("%", after));
        reset_temporary_storage();
        pin_temp_dir(t);
    }
} @test

// `apply` itself writes the file, in the tick of the checkout before it.
what_apply_writes_in_a_checkouts_tick_is_seen :: (t: *Test) {
    pin_temp_dir(t);
    for whole: bool.[true, false] {
        c := recent_case(t, tprint("recent-apply-%", whole));
        defer close(*c.repo);
        diff := parse_patch(F_PATCH);
        defer close(*diff);
        options: Git_Apply_Options;
        if !whole options.only_hunks = .[0];
        error := apply(c.repo, diff, .WORKDIR, options);
        expect(error.code == .OK, error_text(error));
        set_file_time(t, c.f, c.time);
        expect_edit_seen(t, *c, "apply");
    }
} @test

// Neither the stash nor the file had it.
a_stash_takes_an_edit_in_a_checkouts_tick :: (t: *Test) {
    pin_temp_dir(t);
    Kind :: enum { PLAIN; WITH_ANOTHER; UNTRACKED; KEEP_INDEX; PATHS; }
    for value: enum_values_as_s64(Kind) {
        kind := cast(Kind) value;
        c := recent_case(t, tprint("recent-stash-%", kind));
        defer close(*c.repo);
        edit_f(t, c);
        if kind == .WITH_ANOTHER write_file(t, c.repo, "g.txt", "longer\n");
        options := Git_Stash_Options.{ include_untracked = kind == .UNTRACKED, keep_index = kind == .KEEP_INDEX };
        if kind == .PATHS options.paths = .["f.txt"];
        id, error := stash_save(c.repo, ADA, options);
        expect(error.code == .OK, tprint("%: %", kind, error_text(error)));
        expect_equal(read_file(t, c.f), "one\n");
        expect(resolve_revision(c.repo, tprint("%:f.txt", to_hex(id))) == blob_id("two\n"), tprint("%: the edit isn't in the stash", kind));
        error = stash_pop(c.repo);
        expect(error.code == .OK, tprint("%: %", kind, error_text(error)));
        expect_equal(read_file(t, c.f), "two\n");
    }
} @test

// Another handle, as another process would, has written the index since this one read it. Most operations then
// load the file halfway, and staging a patch writes over it.
an_edit_is_seen_when_another_process_wrote_the_index :: (t: *Test) {
    pin_temp_dir(t);
    Kind :: enum { MERGE; STASH; STAGE; }
    for value: enum_values_as_s64(Kind) {
        kind := cast(Kind) value;
        c := recent_case(t, tprint("recent-other-%", kind));
        defer close(*c.repo);
        held := open_index(c.repo);
        defer close(*held);
        expect(entry_count(held) == 3);
        {
            other := open_repository(c.path);
            defer close(*other);
            index := open_index(other);
            defer close(*index);
            set_file_time(t, tprint("%/g.txt", c.path), c.time - seconds_to_apollo(50));
            expect_equal(add_path(*index, "g.txt").code, Git_Error_Code.OK);
            expect_equal(write(*index).code, Git_Error_Code.OK);
        }
        // Written in the tick, too.
        set_file_time(t, index_path(c), c.time);
        edit_f(t, c);
        if kind != .STASH {
            error := ifx kind == .MERGE then merge(c.repo, "side") else apply_text(c.repo, G_PATCH, .INDEX);
            expect(error.code == .OK, error_text(error));
            close(*held);
            expect_edit_seen(t, *c, tprint("%", kind));
        } else {
            id, error := stash_save(c.repo, ADA);
            expect(error.code == .OK, error_text(error));
            expect(resolve_revision(c.repo, tprint("%:f.txt", to_hex(id))) == blob_id("two\n"), "the edit isn't in the stash");
        }
    }
} @test

// Edited between staging it and writing the index, with nothing to tell by but its content.
an_edit_between_staging_and_writing_is_seen :: (t: *Test) {
    pin_temp_dir(t);
    Kind :: enum { ADD_PATH; ADD_ALL; FIRST_INDEX; AFTER_READ_TREE; }
    for value: enum_values_as_s64(Kind) {
        kind := cast(Kind) value;
        c := recent_case(t, tprint("recent-add-%", kind));
        defer close(*c.repo);
        if kind == .FIRST_INDEX {
            expect(file_delete(index_path(c)));
            reopen(t, *c);
        }
        index := open_index(c.repo);
        if kind == .AFTER_READ_TREE {
            tree := lookup_tree(c.repo, resolve_revision(c.repo, "HEAD^{tree}"));
            defer close(*tree);
            expect_equal(read_tree(*index, tree).code, Git_Error_Code.OK);
        }
        write_file(t, c.repo, "f.txt", "six\n");
        staged_at := file_time(t, c.f);
        error := ifx kind == .ADD_PATH || kind == .AFTER_READ_TREE then add_path(*index, "f.txt") else add_all(*index);
        expect(error.code == .OK, error_text(error));
        write_file(t, c.repo, "f.txt", "two\n");
        set_file_time(t, c.f, staged_at);
        expect_equal(write(*index).code, Git_Error_Code.OK);
        close(*index);
        // The index file was written some time after.
        set_file_time(t, index_path(c), staged_at + seconds_to_apollo(10));
        reopen(t, *c);
        expect(is_modified(c.repo, "f.txt"), tprint("%: status doesn't see the edit", kind));
        // What was staged is what's committed.
        index = open_index(c.repo);
        for entries(index) if it.path == "f.txt" expect(it.id == blob_id("six\n"));
        close(*index);
    }
} @test

// ---- Nothing is written for this that the caller, or the operation, wouldn't

Failing :: enum { CHERRY_PICK; REVERT; MERGE; APPLY; APPLY_INDEX; APPLY_BOTH; STASH_POP; STASH_SAVE; RESET_MIXED; READ_TREE; }
Reason :: enum { IN_THE_WAY; LOCKED; }

// What's in a repository that an operation could change, as text.
// Without ORIG_HEAD after a merge: `git` writes it before refusing one, too.
repository_text :: (t: *Test, c: Recent_Case, merging: bool) -> string {
    b: String_Builder;
    b.allocator = temp;
    for string.[".git/HEAD", ".git/refs/heads/main", ".git/index", "f.txt", "g.txt", "main.txt"] print_to_builder(*b, "%: %\n", it, read_file(t, tprint("%/%", c.path, it)));
    for string.["MERGE_HEAD", "MERGE_MSG", "MERGE_MODE", "CHERRY_PICK_HEAD", "REVERT_HEAD", "refs/stash"] print_to_builder(*b, "%: %\n", it, file_exists(tprint("%/.git/%", c.path, it)));
    if !merging print_to_builder(*b, "ORIG_HEAD: %\n", file_exists(tprint("%/.git/ORIG_HEAD", c.path)));
    print_to_builder(*b, "side.txt: %\n", file_exists(tprint("%/side.txt", c.path)));
    return builder_to_string(*b,, temp);
}

an_operation_that_fails_writes_nothing_of_the_callers :: (t: *Test) {
    pin_temp_dir(t);
    for reason_value: enum_values_as_s64(Reason) for value: enum_values_as_s64(Failing) {
        failing, reason := cast(Failing) value, cast(Reason) reason_value;
        if failing == .READ_TREE && reason == .IN_THE_WAY continue; // It can't fail so.
        if (failing == .RESET_MIXED || failing == .STASH_SAVE || failing == .APPLY_INDEX) && reason == .IN_THE_WAY continue;
        c := recent_case(t, tprint("recent-%-%", failing, reason));
        defer close(*c.repo);
        other_f := resolve_revision(c.repo, "other-f");
        if failing == .STASH_POP {
            write_file(t, c.repo, "f.txt", "stashed\n");
            _, stash_error := stash_save(c.repo, ADA);
            expect(stash_error.code == .OK, error_text(stash_error));
            start_tick(t, *c);
        }
        if failing == .REVERT {
            // A commit to revert that changed f.txt.
            write_file(t, c.repo, "f.txt", "new\n");
            commit_all(t, c.repo, "New f\n");
            start_tick(t, *c);
        }
        edit_f(t, c);

        // Staged by the caller, and not written.
        index := open_index(c.repo);
        defer close(*index);
        if failing != .STASH_POP expect_equal(add_data(*index, "unsaved.txt", "unsaved\n").code, Git_Error_Code.OK);
        lock := tprint("%/.git/index.lock", c.path);
        if reason == .LOCKED write_entire_file(lock, "");
        before := repository_text(t, c, failing == .MERGE);

        error: Git_Error;
        if failing == {
            case .CHERRY_PICK; error = cherry_pick(c.repo, other_f);
            case .REVERT; error = revert(c.repo, head_id(c.repo));
            case .MERGE; error = merge(c.repo, "other-f");
            case .APPLY; error = apply_text(c.repo, F_PATCH, .WORKDIR);
            case .APPLY_INDEX; error = apply_text(c.repo, F_PATCH, .INDEX);
            case .APPLY_BOTH; error = apply_text(c.repo, F_PATCH, .BOTH);
            case .STASH_POP; error = stash_pop(c.repo);
            case .STASH_SAVE; _, error = stash_save(c.repo, ADA);
            case .RESET_MIXED; error = reset(c.repo, head_id(c.repo), .MIXED);
            case .READ_TREE;
                tree := lookup_tree(c.repo, resolve_revision(c.repo, "HEAD^{tree}"));
                defer close(*tree);
                error = read_tree(*index, tree);
                if error.code == .OK error = write(*index);
        }
        expect(error.code != .OK, tprint("% with %: it succeeded", failing, reason));
        if reason == .LOCKED expect(error.code == .LOCKED, tprint("% with %: %", failing, reason, error_text(error)));
        after := repository_text(t, c, failing == .MERGE);
        expect(after == before, tprint("% with % changed something:\n%\nwas\n%", failing, reason, after, before));
        if reason == .LOCKED file_delete(lock);
        // And the edit is still seen.
        expect(is_modified(c.repo, "f.txt"), tprint("% with %: status doesn't see the edit", failing, reason));
        reset_temporary_storage();
        pin_temp_dir(t);
    }
} @test

// The caller's index in memory keeps what was staged, and no file was written for it.
looking_again_keeps_what_isnt_written :: (t: *Test) {
    pin_temp_dir(t);
    c := recent_case(t, "recent-unsaved");
    defer close(*c.repo);
    index := open_index(c.repo);
    defer close(*index);
    expect_equal(add_data(*index, "unsaved.txt", "unsaved\n").code, Git_Error_Code.OK);
    before := read_file(t, index_path(c));
    _, error := stash_save(c.repo, ADA, .{ paths = .["g.txt"] }); // Nothing to stash there.
    expect(error.code != .OK);
    error = merge(c.repo, "no-such-branch");
    expect(error.code != .OK);
    edit_f(t, c);
    error = merge(c.repo, "other-f");
    expect(error.code == .CONFLICT, error_text(error));
    expect(read_file(t, index_path(c)) == before, "the index file was written");
    found := false;
    for entries(index) if it.path == "unsaved.txt" found = true;
    expect(found, "what was staged and not written is gone");
    for entries(index) if it.path == "f.txt" expect_equal(it.file_size, 4);
} @test
