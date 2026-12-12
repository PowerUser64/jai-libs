// Patches that delete a file. libgit2's git_apply deletes whatever is at the path; `git apply` only what the patch says is there,
// and what doesn't fit changes nothing at all.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

LOCATIONS :: Git_Apply_Location.[.WORKDIR, .INDEX, .BOTH];

// f.txt has `contents`, committed; g.txt is "g\n" and z.txt "z\n".
deletion_case :: (t: *Test, name: string, contents: string) -> Git_Repository, path: string {
    repo, path := new_repository(t, name);
    write_file(t, repo, "f.txt", contents);
    write_file(t, repo, "g.txt", "g\n");
    write_file(t, repo, "z.txt", "z\n");
    commit_all(t, repo, "Base\n");
    return repo, path;
}

// All that applying a patch could change, as text.
everything :: (repo: Git_Repository, path: string) -> string {
    text: String_Builder;
    text.allocator = temp;
    for string.["a.txt", "f.txt", "g.txt", "r.txt", "z.txt"] {
        contents, ok := read_entire_file(tprint("%/%", path, it), log_errors = false,, temp);
        print_to_builder(*text, "%: %\n", it, ifx ok then contents else "(none)");
    }
    index := open_index(repo);
    defer close(*index);
    for entries(index) print_to_builder(*text, "% % %\n", it.path, it.mode, to_hex(it.id));
    bytes := read_entire_file(tprint("%/.git/index", path),, temp);
    append(*text, bytes);
    return builder_to_string(*text,, temp);
}

// A diff from a commit where f.txt is `contents` to one without it, as libgit2 makes it. With `more`, it changes g.txt too, adds
// a.txt and deletes z.txt.
diff_of_deletion :: (t: *Test, name: string, contents: string, more := false) -> Git_Repository, Git_Diff {
    repo, path := deletion_case(t, name, contents);
    expect(file_delete(tprint("%/f.txt", path)));
    if more {
        write_file(t, repo, "a.txt", "a\n");
        write_file(t, repo, "g.txt", "changed\n");
        expect(file_delete(tprint("%/z.txt", path)));
    }
    commit_all(t, repo, "Deleted\n");
    before := lookup_tree(repo, resolve_revision(repo, "HEAD~1^{tree}"));
    defer close(*before);
    after := lookup_tree(repo, resolve_revision(repo, "HEAD^{tree}"));
    defer close(*after);
    diff := diff_trees(repo, before, after);
    expect_equal(delta_count(diff), ifx more then 4 else 1);
    return repo, diff;
}

Deletion_Contents :: struct { patch: string; file: string; }

a_deletion_that_doesnt_fit_changes_nothing :: (t: *Test) {
    pin_temp_dir(t);
    CASES :: Deletion_Contents.[
        .{ "one\n", "two\n" }, .{ "one\n", "one\nmore\n" }, .{ "one\n", "more\none\n" }, .{ "one\nmore\n", "one\n" },
        .{ "one\n", "one" }, .{ "one", "one\n" }, .{ "one\n", "" }, .{ "one\n", "one\r\n" }, .{ "one\r\n", "one\n" },
        .{ "", "one\n" }, // No hunks.
        .{ "\0\x01\x02", "\0\x01\x03" }, .{ "\0\x01\x02", "one\n" }, .{ "one\n", "\0\x01\x02" },
    ];
    for c, number: CASES for more: bool.[false, true] for location: LOCATIONS {
        source, diff := diff_of_deletion(t, tprint("from-%-%-%", number, more, location), c.patch, more);
        defer { close(*diff); close(*source); }
        repo, path := deletion_case(t, tprint("to-%-%-%", number, more, location), c.file);
        defer close(*repo);
        before := everything(repo, path);
        error := apply(repo, diff, location);
        expect(error.code == .APPLY_FAIL, tprint("case %, %, more %: %", number, location, more, error.code));
        expect(contains(error.message, "f.txt"), error.message);
        expect(everything(repo, path) == before, tprint("case %, %, more %: something changed", number, location, more));
        expect(!file_exists(tprint("%/.git/index.lock", path)));
    }
} @test

a_deletion_that_fits_is_applied :: (t: *Test) {
    pin_temp_dir(t);
    for contents, number: string.["one\n", "one\nmore\n", "one", "", "\n", "one\r\n", "\0\x01\x02"] for more: bool.[false, true] for location: LOCATIONS {
        source, diff := diff_of_deletion(t, tprint("from-%-%-%", number, more, location), contents, more);
        defer { close(*diff); close(*source); }
        repo, path := deletion_case(t, tprint("to-%-%-%", number, more, location), contents);
        defer close(*repo);
        error := apply(repo, diff, location);
        expect(error.code == .OK, tprint("case %, %, more %: %", number, location, more, error_text(error)));
        expect(file_exists(tprint("%/f.txt", path)) == (location == .INDEX));
        expect(file_exists(tprint("%/z.txt", path)) == (location == .INDEX || !more));
        index := open_index(repo);
        defer close(*index);
        staged := false;
        for entries(index) if it.path == "f.txt" staged = true;
        expect(staged == (location == .WORKDIR));
    }
} @test

F_DELETED :: "diff --git a/f.txt b/f.txt\ndeleted file mode 100644\n--- a/f.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-one\n";
G_CHANGED :: "diff --git a/g.txt b/g.txt\n--- a/g.txt\n+++ b/g.txt\n@@ -1 +1 @@\n-g\n+G\n";

// A patch's text, whole and by hunk.
a_deletion_in_a_patchs_text_has_to_fit :: (t: *Test) {
    pin_temp_dir(t);
    Parsed_Case :: struct { patch: string; file: string; hunks: [] int; fits: bool; }
    NO_NEWLINE :: "diff --git a/f.txt b/f.txt\ndeleted file mode 100644\n--- a/f.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-one\n\\ No newline at end of file\n";
    KEPT_LINE :: "diff --git a/f.txt b/f.txt\ndeleted file mode 100644\n--- a/f.txt\n+++ /dev/null\n@@ -1,2 +1 @@\n one\n-two\n";
    SHORT_ID :: "diff --git a/f.txt b/f.txt\ndeleted file mode 100644\nindex 5626abf..0000000\nBinary files a/f.txt and /dev/null differ\n";
    cases: [..] Parsed_Case;
    cases.allocator = temp;
    array_add(*cases, .{ F_DELETED, "one\n", .[], true });
    array_add(*cases, .{ F_DELETED, "two\n", .[], false });
    array_add(*cases, .{ NO_NEWLINE, "one", .[], true });
    array_add(*cases, .{ NO_NEWLINE, "one\n", .[], false });
    array_add(*cases, .{ KEPT_LINE, "one\ntwo\n", .[], false }); // "removal patch leaves file contents", says `git`.
    array_add(*cases, .{ KEPT_LINE, "two\n", .[], false });
    array_add(*cases, .{ SHORT_ID, "one\n", .[], false });
    both := join(G_CHANGED, F_DELETED,, temp);
    array_add(*cases, .{ both, "one\n", .[], true });
    array_add(*cases, .{ both, "two\n", .[], false });
    array_add(*cases, .{ both, "one\n", .[1], true });
    array_add(*cases, .{ both, "two\n", .[1], false });
    array_add(*cases, .{ both, "two\n", .[0, 1], false });
    for c, number: cases for location: LOCATIONS {
        repo, path := deletion_case(t, tprint("text-%-%", number, location), c.file);
        defer close(*repo);
        before := everything(repo, path);
        diff, parse_error := parse_patch(c.patch);
        defer close(*diff);
        expect(parse_error.code == .OK, tprint("case %: %", number, error_text(parse_error)));
        error := apply(repo, diff, location, .{ only_hunks = c.hunks });
        expect(error.code == (ifx c.fits then Git_Error_Code.OK else .APPLY_FAIL), tprint("case %, %: %", number, location, error_text(error)));
        if c.fits {
            if location != .INDEX expect(!file_exists(tprint("%/f.txt", path)));
        } else {
            expect(everything(repo, path) == before, tprint("case %, %: something changed", number, location));
        }
    }
    // The other file's hunk alone doesn't touch this one.
    repo, path := deletion_case(t, "text-other", "two\n");
    defer close(*repo);
    diff := parse_patch(both);
    defer close(*diff);
    expect_equal(apply(repo, diff, .WORKDIR, .{ only_hunks = .[0] }).code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/f.txt", path)), "two\n");
    expect_equal(read_file(t, tprint("%/g.txt", path)), "G\n");
} @test

// What's compared is the file as it would be committed, as for the rest of a patch, or just as it is.
a_deletion_is_compared_with_line_endings_converted :: (t: *Test) {
    pin_temp_dir(t);
    Line_Case :: struct { patch: string; committed: string; file: string; convert: bool; fits: bool; }
    CRLF_DELETED :: "diff --git a/f.txt b/f.txt\ndeleted file mode 100644\n--- a/f.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-one\r\n";
    for c, number: Line_Case.[
        .{ F_DELETED, "one\n", "one\r\n", true, true },
        .{ F_DELETED, "one\n", "two\r\n", true, false },
        .{ F_DELETED, "one\n", "one\r\n", false, false },
        .{ CRLF_DELETED, "one\r\n", "one\r\n", false, true },
        .{ CRLF_DELETED, "one\n", "one\r\n", true, true },
        .{ CRLF_DELETED, "one\n", "two\r\n", true, false },
    ] {
        repo, path := deletion_case(t, tprint("crlf-%", number), c.committed);
        defer close(*repo);
        if c.convert {
            config := open_config(repo, .LOCAL);
            expect_equal(set_bool(config, "core.autocrlf", true).code, Git_Error_Code.OK);
            close(*config);
            close(*repo);
            repo = open_repository(path); // It may have read the setting already.
        }
        write_file(t, repo, "f.txt", c.file);
        diff := parse_patch(c.patch);
        defer close(*diff);
        error := apply(repo, diff, .WORKDIR);
        expect(error.code == (ifx c.fits then Git_Error_Code.OK else .APPLY_FAIL), tprint("case %: %", number, error_text(error)));
        if c.fits expect(!file_exists(tprint("%/f.txt", path)));
        else expect_equal(read_file(t, tprint("%/f.txt", path)), c.file);
    }
} @test

// The same file more than once. As `git` does: a file that the patch changes and then deletes stays as it was changed.
a_patch_that_deletes_a_file_it_also_makes_or_changes :: (t: *Test) {
    pin_temp_dir(t);
    CHANGED :: "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1 +1 @@\n-zero\n+one\n";
    ADDED :: "diff --git a/f.txt b/f.txt\nnew file mode 100644\n--- /dev/null\n+++ b/f.txt\n@@ -0,0 +1 @@\n+new\n";
    for name: string.["changed-deleted", "deleted-added", "deleted-added-wrong"] {
        repo, path := deletion_case(t, name, ifx name == "changed-deleted" then "zero\n" else ifx name == "deleted-added" then "one\n" else "mine\n");
        defer close(*repo);
        diff := parse_patch(ifx name == "changed-deleted" then join(CHANGED, F_DELETED,, temp) else join(F_DELETED, ADDED,, temp));
        defer close(*diff);
        error := apply(repo, diff, .WORKDIR);
        wrong := name == "deleted-added-wrong";
        expect(error.code == (ifx wrong then Git_Error_Code.APPLY_FAIL else .OK), tprint("%: %", name, error_text(error)));
        expect_equal(read_file(t, tprint("%/f.txt", path)), ifx wrong then "mine\n" else ifx name == "deleted-added" then "new\n" else "one\n");
    }
} @test

// Undoing an added file with a reversed diff: what it deletes is the index's file or the working tree's, whole or by hunk.
an_added_file_can_be_undone_with_a_reversed_diff :: (t: *Test) {
    pin_temp_dir(t);
    for contents, number: string.["new\n", "new", "", "\0\x01\x02"] for location: LOCATIONS for changed: bool.[false, true] {
        repo, path := deletion_case(t, tprint("undo-%-%-%", number, location, changed), "one\n");
        defer close(*repo);
        write_file(t, repo, "a.txt", contents);
        stage :: (repo: Git_Repository) {
            index := open_index(repo);
            defer close(*index);
            expect_equal(add_path(*index, "a.txt").code, Git_Error_Code.OK);
            expect_equal(write(*index).code, Git_Error_Code.OK);
        }
        stage(repo);
        tree := lookup_tree(repo, resolve_revision(repo, "HEAD^{tree}"));
        defer close(*tree);
        diff: Git_Diff;
        error: Git_Error;
        if location == .INDEX diff, error = diff_tree_to_index(repo, tree, .{ reverse = true });
        else diff, error = diff_tree_to_workdir(repo, tree, .{ reverse = true });
        defer close(*diff);
        expect(error.code == .OK, error_text(error));
        expect_equal(delta_count(diff), 1);
        if !patch_text(diff,, temp) fail(t, "no patch"); // Reads the file now, as a program that shows the diff first does.
        if changed {
            write_file(t, repo, "a.txt", "changed since\n");
            stage(repo);
        }
        before := everything(repo, path);
        error = apply(repo, diff, location);
        if changed {
            // libgit2 may find first that the file it made the diff of isn't there any more.
            expect(error.code != .OK, tprint("case %, %: applied", number, location));
            expect(everything(repo, path) == before);
            expect_equal(read_file(t, tprint("%/a.txt", path)), "changed since\n");
        } else {
            expect(error.code == .OK, tprint("case %, %: %", number, location, error_text(error)));
            expect(file_exists(tprint("%/a.txt", path)) == (location == .INDEX));
        }
    }
} @test

// Another handle, as another process would, has written the index since this one read it.
a_deletion_is_compared_when_another_process_wrote_the_index :: (t: *Test) {
    pin_temp_dir(t);
    for fits: bool.[true, false] for location: Git_Apply_Location.[.WORKDIR, .BOTH] for by_hunk: bool.[false, true] {
        repo, path := deletion_case(t, tprint("stale-%-%-%", fits, location, by_hunk), ifx fits then "one\n" else "two\n");
        defer close(*repo);
        held := open_index(repo);
        defer close(*held);
        expect_equal(entry_count(held), 3);
        {
            other := open_repository(path);
            defer close(*other);
            write_file(t, other, "theirs.txt", "theirs\n");
            index := open_index(other);
            defer close(*index);
            expect_equal(add_path(*index, "theirs.txt").code, Git_Error_Code.OK);
            expect_equal(write(*index).code, Git_Error_Code.OK);
        }
        before := everything(repo, path);
        diff := parse_patch(join(G_CHANGED, F_DELETED,, temp));
        defer close(*diff);
        options: Git_Apply_Options;
        if by_hunk options.only_hunks = .[0, 1];
        error := apply(repo, diff, location, options);
        expect(error.code == (ifx fits then Git_Error_Code.OK else .APPLY_FAIL), tprint("fits %, %: %", fits, location, error_text(error)));
        if fits {
            expect(!file_exists(tprint("%/f.txt", path)));
            expect_equal(read_file(t, tprint("%/g.txt", path)), "G\n");
        } else {
            expect(contains(error.message, "f.txt"), error.message);
            expect(everything(repo, path) == before, "something changed");
        }
    }
} @test
