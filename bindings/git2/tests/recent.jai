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

// Makes every file, as it is, and the index file have one time, long ago, as just after a checkout that took no time.
start_tick :: (t: *Test, c: *Recent_Case) {
    // In whole, even seconds, which every file system can store.
    now := to_nanoseconds(current_time_consensus() - APOLLO_TIME_FOR_JAN_1_1970) / 1_000_000_000;
    c.time = APOLLO_TIME_FOR_JAN_1_1970 + seconds_to_apollo((now / 2) * 2 - 1000);
    index := open_index(c.repo);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    for string.["f.txt", "g.txt", "main.txt", "side.txt"] if file_exists(tprint("%/%", c.path, it)) {
        set_file_time(t, tprint("%/%", c.path, it), c.time);
        expect_equal(add_path(*index, it).code, Git_Error_Code.OK);
    }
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

// A diff with no files in it, as of two trees that are the same.
apply_nothing :: (repo: Git_Repository, location: Git_Apply_Location) -> Git_Error {
    tree := lookup_tree(repo, resolve_revision(repo, "HEAD^{tree}"));
    defer close(*tree);
    diff := diff_trees(repo, tree, tree);
    defer close(*diff);
    expect_equal(delta_count(diff), 0);
    return apply(repo, diff, location);
}

// As `git` writes the index with `index.skipHash`, which `feature.manyFiles` turns on: zeros for its checksum.
leave_out_checksum :: (t: *Test, c: Recent_Case) {
    bytes := read_file(t, index_path(c));
    memset(bytes.data + bytes.count - 20, 0, 20);
    expect(write_entire_file(index_path(c), bytes));
    set_file_time(t, index_path(c), c.time);
}

// What every operation here is run on, in the tests below.
After :: enum {
    NOTHING; CHERRY_PICK; REVERT; MERGE; MERGE_NOT_INDEXED; APPLY; APPLY_INDEX; APPLY_BOTH; RESET_MIXED; UNSTAGE; READ_TREE; WRITE; CHECKOUT;
    STASH_APPLY; STASH_POP; STASH_POP_INDEX; REBASE_STEP; ABORT_OF_PATHS; APPLY_NOTHING; APPLY_NOTHING_INDEX; APPLY_NOTHING_BOTH;
}

// What has to be there first.
prepare_after :: (t: *Test, c: *Recent_Case, after: After) {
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
            start_tick(t, c);
        case .REBASE_STEP; #through;
        case .ABORT_OF_PATHS;
            main := resolve_revision(c.repo, "main");
            switch_to(t, c.repo, "side");
            started, start_error := start_rebase(c.repo, main);
            expect(start_error.code == .OK, error_text(start_error));
            close(*started);
            start_tick(t, c);
    }
}

do_after :: (t: *Test, c: Recent_Case, after: After, edited := true, compare := true) -> Git_Error {
    side := resolve_revision(c.repo, "side");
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
        case .APPLY_NOTHING; error = apply_nothing(c.repo, .WORKDIR);
        case .APPLY_NOTHING_INDEX; error = apply_nothing(c.repo, .INDEX);
        case .APPLY_NOTHING_BOTH; error = apply_nothing(c.repo, .BOTH);
        case .RESET_MIXED; error = reset(c.repo, head_id(c.repo), .MIXED);
        case .UNSTAGE; error = unstage(c.repo, .["."]);
        case .READ_TREE;
            tree := lookup_tree(c.repo, resolve_revision(c.repo, "HEAD^{tree}"));
            defer close(*tree);
            index := open_index(c.repo);
            defer close(*index);
            error = read_tree(*index, tree);
            if compare {
                // Before it's written, too.
                diff := diff_index_to_workdir(c.repo);
                defer close(*diff);
                expect(delta_count(diff) == cast(int) edited, tprint("after read_tree, a diff has % files", delta_count(diff)));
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
    return error;
}

an_edit_in_a_checkouts_tick_is_seen_after_everything :: (t: *Test) {
    pin_temp_dir(t);
    for value: enum_values_as_s64(After) for with_checksum: bool.[true, false] {
        after := cast(After) value;
        c := recent_case(t, tprint("recent-%-%", after, with_checksum));
        defer close(*c.repo);
        prepare_after(t, *c, after);
        if !with_checksum {
            leave_out_checksum(t, c);
            reopen(t, *c);
        }
        edit_f(t, c);

        error := do_after(t, c, after);
        expect(error.code == .OK, tprint("%: %", after, error_text(error)));
        expect_edit_seen(t, *c, tprint("%, checksum %", after, with_checksum));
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
    for value: enum_values_as_s64(Kind) for with_checksum: bool.[true, false] {
        kind := cast(Kind) value;
        c := recent_case(t, tprint("recent-stash-%-%", kind, with_checksum));
        defer close(*c.repo);
        if !with_checksum {
            leave_out_checksum(t, c);
            reopen(t, *c);
        }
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

// Where the index file has no checksum, libgit2 is kept from loading it again, but only for the one operation.
an_index_without_a_checksum_is_loaded_after_an_operation :: (t: *Test) {
    pin_temp_dir(t);
    Kind :: enum { FAILED_APPLY; APPLY; FAILED_STASH; STASH; }
    for value: enum_values_as_s64(Kind) {
        kind := cast(Kind) value;
        c := recent_case(t, tprint("recent-unhashed-%", kind));
        defer close(*c.repo);
        leave_out_checksum(t, c);
        reopen(t, *c);
        held := open_index(c.repo);
        defer close(*held);
        error: Git_Error;
        if kind == {
            case .FAILED_APPLY;
                write_file(t, c.repo, "f.txt", "another\n");
                error = apply_text(c.repo, F_PATCH, .WORKDIR);
                expect(error.code == .APPLY_FAIL, error_text(error));
            case .APPLY;
                error = apply_text(c.repo, G_PATCH, .WORKDIR);
                expect(error.code == .OK, error_text(error));
                // It wrote the index, so what's in memory is what's in the file, and this has nothing to load.
                expect_equal(add_data(*held, "unsaved.txt", "unsaved\n").code, Git_Error_Code.OK);
                expect_equal(read(*held).code, Git_Error_Code.OK);
                expect_equal(entry_count(held), 4);
            case .FAILED_STASH;
                _, error = stash_save(c.repo, ADA);
                expect(error.code == .NOT_FOUND, error_text(error));
            case .STASH;
                edit_f(t, c);
                _, error = stash_save(c.repo, ADA);
                expect(error.code == .OK, error_text(error));
        }
        {
            other := open_repository(c.path);
            defer close(*other);
            write_file(t, other, "theirs.txt", "theirs\n");
            index := open_index(other);
            defer close(*index);
            expect_equal(add_path(*index, "theirs.txt").code, Git_Error_Code.OK);
            expect_equal(write(*index).code, Git_Error_Code.OK);
        }
        leave_out_checksum(t, c);
        expect_equal(read(*held).code, Git_Error_Code.OK);
        found := false;
        for entries(held) if it.path == "theirs.txt" found = true;
        expect(found, tprint("%: what another process staged afterwards isn't loaded", kind));
    }
} @test

// An apply that fails halfway puts f.txt's entry back as it was, and not as one just read, which nothing would look at.
an_edit_is_seen_after_an_apply_that_failed_halfway :: (t: *Test) {
    pin_temp_dir(t);
    c := recent_case(t, "recent-failed");
    defer close(*c.repo);
    index := open_index(c.repo);
    defer close(*index);
    N_ADDED_AND_DELETED :: "diff --git a/n.txt b/n.txt\nnew file mode 100644\n--- /dev/null\n+++ b/n.txt\n@@ -0,0 +1 @@\n+n\ndiff --git a/n.txt b/n.txt\ndeleted file mode 100644\n--- a/n.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-n\n";
    F_REMOVED :: "diff --git a/f.txt b/f.txt\ndeleted file mode 100644\n--- a/f.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-one\n";
    time := C.git_index_get_bypath(index.handle, "f.txt".data, 0).mtime;
    error := apply_text(c.repo, join(F_REMOVED, N_ADDED_AND_DELETED,, temp), .INDEX);
    expect(error.code == .NOT_FOUND, error_text(error));
    edit_f(t, c);
    expect(C.git_index_get_bypath(index.handle, "f.txt".data, 0).mtime.seconds == time.seconds);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    expect_edit_seen(t, *c, "an apply that failed");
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

// ---- Files nobody changed stay clean, to `git`'s plumbing too, which doesn't look again by itself

files_nobody_changed_stay_clean_to_git :: (t: *Test) {
    pin_temp_dir(t);
    if !have_git() skip(t, no_git(t));
    for value: enum_values_as_s64(After) for with_carriage_returns: bool.[false, true] {
        after := cast(After) value;
        c := recent_case(t, tprint("clean-%-%", after, with_carriage_returns));
        defer close(*c.repo);
        if with_carriage_returns {
            // As a checkout gives f.txt where line endings are Windows': four bytes staged, five in the file.
            write_entire_file(tprint("%/.git/info/attributes", c.path), "*.txt text eol=crlf\n");
            write_entire_file(c.f, "one\r\n");
            reopen(t, *c);
            start_tick(t, *c);
        }
        prepare_after(t, *c, after);
        expect_equal(run_git(t, c.path, "diff-files", "--name-only"), "");
        error := do_after(t, c, after, edited = false);
        expect(error.code == .OK, tprint("%: %", after, error_text(error)));
        // An abort of some paths leaves side.txt missing, which is a change.
        dirty := run_git(t, c.path, "diff-files", "--name-only", "--", "f.txt", "main.txt", ifx after == .ABORT_OF_PATHS then "f.txt" else "side.txt");
        expect(dirty == "", tprint("after %, git has as changed: %", after, dirty));
        cleanup_state(c.repo);
        reset_temporary_storage();
        pin_temp_dir(t);
    }
} @test

an_edit_behind_line_endings_is_seen :: (t: *Test) {
    pin_temp_dir(t);
    c := recent_case(t, "recent-crlf");
    defer close(*c.repo);
    write_entire_file(tprint("%/.git/info/attributes", c.path), "*.txt text eol=crlf\n");
    write_entire_file(c.f, "one\r\n");
    reopen(t, *c);
    start_tick(t, *c);
    write_entire_file(c.f, "two\r\n");
    set_file_time(t, c.f, c.time);
    expect_equal(merge(c.repo, "side").code, Git_Error_Code.OK);
    reopen(t, *c);
    expect(is_modified(c.repo, "f.txt"));
} @test

// ---- Another process's changes to the index, and the caller's own that aren't written

staged :: (t: *Test, path: string, name: string) -> bool {
    fresh, error := open_repository(path);
    defer close(*fresh);
    expect(error.code == .OK, error_text(error));
    index := open_index(fresh);
    defer close(*index);
    for entries(index) if it.path == name return true;
    return false;
}

// The other process stages theirs.txt, in the checkout's tick, after the caller staged unsaved.txt and wrote nothing.
//
// A merge and its like refuse over anything staged, so for those it's g.txt with a new time, as `git status` would write it.
stage_both :: (t: *Test, c: Recent_Case, index: *Git_Index, refresh := false, unsaved := true) {
    if unsaved expect_equal(add_data(index, "unsaved.txt", "unsaved\n").code, Git_Error_Code.OK);
    other := open_repository(c.path);
    defer close(*other);
    theirs := open_index(other);
    defer close(*theirs);
    if refresh {
        set_file_time(t, tprint("%/g.txt", c.path), c.time - seconds_to_apollo(50));
        expect_equal(add_path(*theirs, "g.txt").code, Git_Error_Code.OK);
    } else expect_equal(add_data(*theirs, "theirs.txt", "theirs\n").code, Git_Error_Code.OK);
    expect_equal(write(*theirs).code, Git_Error_Code.OK);
    set_file_time(t, index_path(c), c.time);
}

what_another_process_staged_is_kept :: (t: *Test) {
    pin_temp_dir(t);
    for After.[.CHERRY_PICK, .REVERT, .MERGE, .APPLY, .APPLY_BOTH, .REBASE_STEP] {
        after := it;
        c := recent_case(t, tprint("theirs-%", after));
        defer close(*c.repo);
        prepare_after(t, *c, after);
        index := open_index(c.repo);
        merging := after != .APPLY && after != .APPLY_BOTH;
        // These refuse over what the caller staged, written or not: a merge has loaded the file again by then.
        refuses := after == .CHERRY_PICK || after == .REVERT || after == .REBASE_STEP;
        stage_both(t, c, *index, refresh = merging, unsaved = !refuses);
        edit_f(t, c);
        error := do_after(t, c, after);
        expect(error.code == .OK, tprint("%: %", after, error_text(error)));
        close(*index);
        if !merging expect(staged(t, c.path, "theirs.txt"), tprint("after %, what another process staged is gone", after));
        else if have_git() expect_equal(run_git(t, c.path, "diff-files", "--name-only", "--", "g.txt"), "");
        expect(!staged(t, c.path, "unsaved.txt"), tprint("after %, what the caller hadn't written is written", after));
        expect_edit_seen(t, *c, tprint("%", after));
        reset_temporary_storage();
        pin_temp_dir(t);
    }
    // A stash takes it.
    c := recent_case(t, "theirs-stash");
    defer close(*c.repo);
    index := open_index(c.repo);
    defer close(*index);
    stage_both(t, c, *index);
    edit_f(t, c);
    id, error := stash_save(c.repo, ADA);
    expect(error.code == .OK, error_text(error));
    expect(resolve_revision(c.repo, tprint("%^2:theirs.txt", to_hex(id))) == blob_id("theirs\n"));
    expect(resolve_revision(c.repo, tprint("%:f.txt", to_hex(id))) == blob_id("two\n"));
    _, missing := resolve_revision(c.repo, tprint("%^2:unsaved.txt", to_hex(id)));
    expect(missing.code == .NOT_FOUND, "the stash has what the caller hadn't written");
} @test

a_failure_after_another_process_wrote_changes_nothing :: (t: *Test) {
    pin_temp_dir(t);
    for reason_value: enum_values_as_s64(Reason) for Failing.[.CHERRY_PICK, .MERGE, .APPLY, .APPLY_BOTH, .STASH_SAVE, .RESET_MIXED] {
        failing, reason := it, cast(Reason) reason_value;
        if (failing == .RESET_MIXED || failing == .STASH_SAVE) && reason == .IN_THE_WAY continue;
        c := recent_case(t, tprint("theirs-%-%", failing, reason));
        defer close(*c.repo);
        index := open_index(c.repo);
        defer close(*index);
        stage_both(t, c, *index, refresh = failing == .MERGE || failing == .CHERRY_PICK);
        edit_f(t, c);
        lock := tprint("%/.git/index.lock", c.path);
        if reason == .LOCKED write_entire_file(lock, "");
        before := repository_text(t, c, failing == .MERGE);
        error: Git_Error;
        if failing == {
            case .CHERRY_PICK; error = cherry_pick(c.repo, resolve_revision(c.repo, "other-f"));
            case .MERGE; error = merge(c.repo, "other-f");
            case .APPLY; error = apply_text(c.repo, F_PATCH, .WORKDIR);
            case .APPLY_BOTH; error = apply_text(c.repo, F_PATCH, .BOTH);
            case .STASH_SAVE; _, error = stash_save(c.repo, ADA);
            case .RESET_MIXED; error = reset(c.repo, head_id(c.repo), .MIXED);
        }
        expect(error.code != .OK, tprint("% with %: it succeeded", failing, reason));
        after := repository_text(t, c, failing == .MERGE);
        expect(after == before, tprint("% with % changed something:\n%\nwas\n%", failing, reason, after, before));
        if failing == .APPLY || failing == .APPLY_BOTH {
            // The patch doesn't fit, which is known before the index is loaded again.
            kept := false;
            for entries(index) if it.path == "unsaved.txt" kept = true;
            expect(kept, tprint("% with %: what wasn't written is gone", failing, reason));
        }
        if reason == .LOCKED file_delete(lock);
        reset_temporary_storage();
        pin_temp_dir(t);
    }
} @test

// The other process saw the edit and wrote that down, later. These write the index from memory, where it isn't.
an_index_held_for_longer_is_looked_at_too :: (t: *Test) {
    pin_temp_dir(t);
    for After.[.APPLY_INDEX, .READ_TREE, .RESET_MIXED, .WRITE] {
        after := it;
        c := recent_case(t, tprint("held-%", after));
        defer close(*c.repo);
        held := open_index(c.repo);
        edit_f(t, c);
        {
            other := open_repository(c.path);
            defer close(*other);
            index := open_index(other);
            defer close(*index);
            expect_equal(add_data(*index, "theirs.txt", "theirs\n").code, Git_Error_Code.OK);
            expect_equal(write(*index).code, Git_Error_Code.OK);
        }
        error := do_after(t, c, after, compare = false); // That would load the other's.
        expect(error.code == .OK, tprint("%: %", after, error_text(error)));
        close(*held);
        expect_edit_seen(t, *c, tprint("%", after));
        reset_temporary_storage();
        pin_temp_dir(t);
    }
} @test

// Staging a patch stages it with what the caller has staged and not written, as it always did.
staging_a_patch_keeps_what_isnt_written :: (t: *Test) {
    pin_temp_dir(t);
    c := recent_case(t, "recent-stage-unsaved");
    defer close(*c.repo);
    index := open_index(c.repo);
    defer close(*index);
    stage_both(t, c, *index);
    edit_f(t, c);
    error := apply_text(c.repo, G_PATCH, .INDEX);
    expect(error.code == .OK, error_text(error));
    expect(staged(t, c.path, "unsaved.txt"), "what the caller staged is gone");
} @test

// Tried first, then applied: the hunks are counted from the start again.
chosen_hunks_are_right_when_another_process_wrote_the_index :: (t: *Test) {
    pin_temp_dir(t);
    c := recent_case(t, "recent-hunks");
    defer close(*c.repo);
    index := open_index(c.repo);
    defer close(*index);
    stage_both(t, c, *index);
    diff := parse_patch(tprint("%1%2", F_PATCH, G_PATCH));
    defer close(*diff);
    error := apply(c.repo, diff, .WORKDIR, .{ only_hunks = .[0, 1] });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, c.f), "two\n");
    expect_equal(read_file(t, tprint("%/g.txt", c.path)), "3\n");
    expect(staged(t, c.path, "theirs.txt"), "what another process staged is gone");
} @test

// Only [write] may write the index file: anything else would do it from a copy read before it had the lock, over what another
// process has written since.
only_write_writes_the_index_file :: (t: *Test) {
    source, ok := read_entire_file(tprint("%../module.jai", #filepath),, temp);
    expect(ok, "couldn't read module.jai");
    procedure := "";
    found := 0;
    for line: split(source, "\n",, temp) {
        if contains(line, " :: (") && line.count && line[0] != #char " " && line[0] != #char "/" procedure = line;
        if !contains(line, "git_index_write(") || begins_with(trim_left(line), "//") continue;
        found += 1;
        expect(begins_with(procedure, "write :: (index: *Git_Index) -> Git_Error"), tprint("the index file is written in: %", procedure));
    }
    expect_equal(found, 1);
} @test

// What's looked at inside an operation is read in a context of its own, whose memory the test's allocator doesn't see. So this
// asks malloc what's in use, which mustn't grow with the number of operations. Linux only: the code is the same elsewhere.
#if OS == .LINUX {
    Mallinfo :: struct {
        arena, ordblks, smblks, hblks, hblkhd, usmblks, fsmblks, uordblks, fordblks, keepcost: s32;
    }
    mallinfo :: () -> Mallinfo #c_call #foreign libc;
    libc :: #system_library "libc";

    looking_inside_an_operation_leaks_nothing :: (t: *Test) {
        pin_temp_dir(t);
        c := recent_case(t, "recent-leak");
        defer close(*c.repo);
        head := head_id(c.repo);

        round :: (t: *Test, c: Recent_Case, head: Git_Oid, after: After) {
            auto_release_temp();
            // Every file in the index file's tick, so that all of them are looked at.
            for string.["f.txt", "g.txt", "main.txt"] set_file_time(t, tprint("%/%", c.path, it), c.time);
            index := open_index(c.repo);
            read(*index, force = true);
            for string.["f.txt", "g.txt", "main.txt"] add_path(*index, it);
            expect_equal(write(*index).code, Git_Error_Code.OK);
            close(*index);
            set_file_time(t, index_path(c), c.time);

            error := do_after(t, c, after);
            expect(error.code == .OK, tprint("%: %", after, error_text(error)));
            error = reset(c.repo, head, .HARD);
            expect(error.code == .OK, error_text(error));
            cleanup_state(c.repo);
        }

        // malloc's number also counts blocks that were freed and that it keeps for the next call, some KB of them, differing by
        // machine. Those stop growing. A leak grows in every group of rounds, so the group that grew least tells them apart:
        // one path kept in each round would be more than 2 KB.
        for after: After.[.MERGE, .CHERRY_PICK, .REVERT] {
            least := 0x7fff_ffff;
            for 1..4 {
                before := mallinfo().uordblks;
                for 1..25 round(t, c, head, after);
                least = min(least, cast(int) (mallinfo().uordblks - before));
            }
            print("%: malloc grew by at least % bytes in 25 rounds\n", after, least);
            expect(least < 2048, tprint("%: % bytes leaked in 25 rounds", after, least));
        }
    } @test
}

// ---- Kinds of entries

entries_keep_their_flags :: (t: *Test) {
    pin_temp_dir(t);
    if !have_git() skip(t, no_git(t));
    for flag: string.["--assume-unchanged", "--skip-worktree"] for After.[.MERGE, .CHERRY_PICK, .APPLY, .APPLY_INDEX, .READ_TREE, .WRITE, .RESET_MIXED] {
        after := it;
        c := recent_case(t, tprint("flag%-%", flag, after));
        defer close(*c.repo);
        // Intended to be added, which a merge takes as staged.
        later := after != .MERGE && after != .CHERRY_PICK;
        if later {
            write_file(t, c.repo, "later.txt", "later\n");
            run_git(t, c.path, "add", "-N", "later.txt");
        }
        run_git(t, c.path, "update-index", flag, "f.txt");
        set_file_time(t, index_path(c), c.time);
        reopen(t, *c);
        edit_f(t, c);
        before := run_git(t, c.path, "ls-files", "-v", "--debug", "f.txt");
        // read_tree makes new entries, so the flags go there, as they do in libgit2 alone.
        keeps := after != .READ_TREE && after != .RESET_MIXED;
        error: Git_Error;
        if keeps error = do_after(t, c, after);
        else if after == .RESET_MIXED error = reset(c.repo, head_id(c.repo), .MIXED);
        expect(error.code == .OK, tprint("%, %: %", flag, after, error_text(error)));
        if keeps {
            expect_equal(run_git(t, c.path, "ls-files", "-v", "--debug", "f.txt"), before);
            if later expect_equal(run_git(t, c.path, "diff", "--name-only", "--diff-filter=A"), "later.txt\n");
        }
        reset_temporary_storage();
        pin_temp_dir(t);
    }
} @test

#if OS != .WINDOWS {

// Links have a time and a size, too.
a_link_changed_in_a_checkouts_tick_is_seen :: (t: *Test) {
    pin_temp_dir(t);
    if !have_git() skip(t, no_git(t));
    for retargeted: bool.[true, false] {
        c := recent_case(t, tprint("recent-link-%", retargeted));
        defer close(*c.repo);
        link := tprint("%/link", c.path);
        if !make_symlink("f.txt", link) skip(t, no_links(t));
        commit_all(t, c.repo, "A link\n");
        set_file_time(t, link, c.time, of_link = true);
        index := open_index(c.repo);
        expect_equal(add_path(*index, "link").code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
        close(*index);
        set_file_time(t, index_path(c), c.time);
        reopen(t, *c);
        if retargeted {
            file_delete(link);
            make_symlink("g.txt", link);
            set_file_time(t, link, c.time, of_link = true);
        }
        error := merge(c.repo, "side");
        expect(error.code == .OK, error_text(error));
        // `git` goes by the same entry. It also has the link's inode, unless told to leave that out.
        expect_equal(run_git(t, c.path, "-c", "core.checkStat=minimal", "diff-files", "--name-only"), ifx retargeted then "link\n" else "");
    }
} @test

}

// A file whose own time is the one an entry has when there's none to go by.
a_file_from_1970_is_still_looked_at :: (t: *Test) {
    pin_temp_dir(t);
    c := recent_case(t, "recent-1970");
    defer close(*c.repo);
    edit_f(t, c);
    expect_equal(merge(c.repo, "side").code, Git_Error_Code.OK);
    cleanup_state(c.repo);
    set_file_time(t, c.f, APOLLO_TIME_FOR_JAN_1_1970);
    reopen(t, *c);
    expect(is_modified(c.repo, "f.txt"), "status doesn't see the edit");
    expect_equal(checkout_head(c.repo, .{ strategy = .FORCE }).code, Git_Error_Code.OK);
    expect_equal(read_file(t, c.f), "one\n");
} @test

// As on FAT, whose clock has 2 s ticks: staged near the end of the one it was written in.
two_seconds_are_one_tick_somewhere :: (t: *Test) {
    pin_temp_dir(t);
    c := recent_case(t, "recent-fat");
    defer close(*c.repo);
    write_file(t, c.repo, "f.txt", "six\n");
    tick := current_time_consensus() - seconds_to_apollo(2);
    set_file_time(t, c.f, tick);
    tick = file_time(t, c.f);
    index := open_index(c.repo);
    expect_equal(add_path(*index, "f.txt").code, Git_Error_Code.OK);
    write_file(t, c.repo, "f.txt", "two\n");
    set_file_time(t, c.f, tick);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    close(*index);
    reopen(t, *c);
    expect(is_modified(c.repo, "f.txt"), "status doesn't see the edit");
} @test

// ---- Nothing more than was asked

a_dry_run_leaves_the_index_file_alone :: (t: *Test) {
    pin_temp_dir(t);
    dry := Git_Merge_Options.{ checkout = .{ strategy = .DRY_RUN } };
    for After.[.MERGE, .CHERRY_PICK, .REVERT, .CHECKOUT] {
        c := recent_case(t, tprint("recent-dry-%", it));
        defer close(*c.repo);
        edit_f(t, c);
        before := read_file(t, index_path(c));
        time := file_time(t, index_path(c));
        error: Git_Error;
        if it == {
            case .MERGE; error = merge(c.repo, "side", dry);
            case .CHERRY_PICK; error = cherry_pick(c.repo, resolve_revision(c.repo, "side"), .{ merge = dry });
            case .REVERT; error = revert(c.repo, head_id(c.repo), .{ merge = dry });
            case .CHECKOUT; error = checkout_tree(c.repo, resolve_revision(c.repo, "side"), dry.checkout);
        }
        expect(error.code == .OK, tprint("%: %", it, error_text(error)));
        expect(read_file(t, index_path(c)) == before && file_time(t, index_path(c)) == time, tprint("a dry run of % wrote the index", it));
        reopen(t, *c);
        expect(is_modified(c.repo, "f.txt"));
    }
} @test

a_finished_rebase_says_so_with_the_index_locked :: (t: *Test) {
    pin_temp_dir(t);
    c := recent_case(t, "recent-rebase-end");
    defer close(*c.repo);
    prepare_after(t, *c, .REBASE_STEP);
    rebase := open_rebase(c.repo);
    defer close(*rebase);
    for operations(*rebase) {
        _, commit_error := commit_operation(*rebase, ADA);
        expect(commit_error.code == .OK, error_text(commit_error));
    }
    write_entire_file(tprint("%/.git/index.lock", c.path), "");
    defer file_delete(tprint("%/.git/index.lock", c.path));
    _, more, error := next_operation(*rebase);
    expect(!more && error.code == .OK, error_text(error));
} @test
