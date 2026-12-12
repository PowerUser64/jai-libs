// Patches that copy a file. libgit2's git_apply deletes the file copied from, in the working tree, and makes the copy of a file that the
// same patch has changed before from what it's changed to. Those are refused, whole and by hunk, and nothing changes.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

TEN :: "1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n";
TEN_ONE_CHANGED :: "one\n2\n3\n4\n5\n6\n7\n8\n9\n10\n";
TEN_LAST_CHANGED :: "1\n2\n3\n4\n5\n6\n7\n8\n9\nten\n";

copy_text :: (to: string) -> string { return replace("diff --git a/m.txt b/TO\nsimilarity index 100%\ncopy from m.txt\ncopy to TO\n", "TO", to,, temp); }
edited_copy_text :: (to: string) -> string {
    return replace("diff --git a/m.txt b/TO\nsimilarity index 90%\ncopy from m.txt\ncopy to TO\nindex 1111111..2222222 100644\n--- a/m.txt\n+++ b/TO\n@@ -7,4 +7,4 @@\n 7\n 8\n 9\n-10\n+ten\n", "TO", to,, temp);
}
CHANGE_M :: "diff --git a/m.txt b/m.txt\nindex 1111111..3333333 100644\n--- a/m.txt\n+++ b/m.txt\n@@ -1,4 +1,4 @@\n-1\n+one\n 2\n 3\n 4\n";
CHANGE_G :: "diff --git a/g.txt b/g.txt\nindex 1111111..3333333 100644\n--- a/g.txt\n+++ b/g.txt\n@@ -1 +1 @@\n-g\n+G\n";
MODE_OF_M :: "diff --git a/m.txt b/m.txt\nold mode 100644\nnew mode 100755\n";
M_RENAMED :: "diff --git a/m.txt b/z.txt\nsimilarity index 100%\nrename from m.txt\nrename to z.txt\n";

copy_case :: (t: *Test, name: string) -> Git_Repository, path: string {
    repo, path := new_repository(t, name);
    write_file(t, repo, "m.txt", TEN);
    write_file(t, repo, "g.txt", "g\n");
    commit_all(t, repo, "Base\n");
    return repo, path;
}

// The working tree and the index, as text.
copy_state :: (repo: Git_Repository, path: string) -> string {
    text: String_Builder;
    text.allocator = temp;
    for string.["a.txt", "g.txt", "m.txt", "n.txt", "z.txt"] {
        contents, ok := read_entire_file(tprint("%/%", path, it), log_errors = false,, temp);
        print_to_builder(*text, "%: %\n", it, ifx ok then contents else "(none)");
    }
    index := open_index(repo);
    defer close(*index);
    for entries(index) print_to_builder(*text, "% % %\n", it.path, it.mode, to_hex(it.id));
    return builder_to_string(*text,, temp);
}

Copy_Case :: struct {
    patch: string;
    hunks: [] int;
    in_index := true; // Whether it's applied to `.INDEX`, and to the others.
    in_files := true;
    a: string; // What a.txt, m.txt, n.txt and z.txt hold then, if they're there.
    m: string;
    n: string;
    z: string;
}

a_copy_keeps_its_source_or_is_refused :: (t: *Test) {
    pin_temp_dir(t);
    cases: [..] Copy_Case;
    cases.allocator = temp;
    // The source isn't in the patch otherwise.
    array_add(*cases, .{ patch = copy_text("n.txt"), in_files = false, m = TEN, n = TEN });
    array_add(*cases, .{ patch = edited_copy_text("n.txt"), in_files = false, m = TEN, n = TEN_LAST_CHANGED });
    array_add(*cases, .{ patch = join(copy_text("a.txt"), edited_copy_text("n.txt"), copy_text("z.txt"),, temp), in_files = false, a = TEN, m = TEN, n = TEN_LAST_CHANGED, z = TEN });
    array_add(*cases, .{ patch = join(CHANGE_G, copy_text("n.txt"),, temp), in_files = false, m = TEN, n = TEN });
    // It is, after the copy.
    array_add(*cases, .{ patch = join(copy_text("a.txt"), CHANGE_M,, temp), a = TEN, m = TEN_ONE_CHANGED });
    array_add(*cases, .{ patch = join(edited_copy_text("a.txt"), CHANGE_M,, temp), a = TEN_LAST_CHANGED, m = TEN_ONE_CHANGED });
    array_add(*cases, .{ patch = join(copy_text("a.txt"), M_RENAMED,, temp), a = TEN, z = TEN });
    // And before it.
    array_add(*cases, .{ patch = join(CHANGE_M, copy_text("n.txt"),, temp), in_index = false, in_files = false });
    array_add(*cases, .{ patch = join(CHANGE_M, edited_copy_text("n.txt"),, temp), in_index = false, in_files = false });
    array_add(*cases, .{ patch = join(copy_text("a.txt"), CHANGE_M, copy_text("z.txt"),, temp), in_index = false, in_files = false });
    array_add(*cases, .{ patch = join(MODE_OF_M, copy_text("n.txt"),, temp), m = TEN, n = TEN });
    // By hunk: only the chosen files count.
    array_add(*cases, .{ patch = edited_copy_text("n.txt"), hunks = .[0], in_files = false, m = TEN, n = TEN_LAST_CHANGED });
    array_add(*cases, .{ patch = join(edited_copy_text("a.txt"), CHANGE_M,, temp), hunks = .[0], in_files = false, a = TEN_LAST_CHANGED, m = TEN });
    array_add(*cases, .{ patch = join(edited_copy_text("a.txt"), CHANGE_M,, temp), hunks = .[1], m = TEN_ONE_CHANGED });
    array_add(*cases, .{ patch = join(CHANGE_M, edited_copy_text("n.txt"),, temp), hunks = .[0, 1], in_index = false, in_files = false });
    array_add(*cases, .{ patch = join(CHANGE_M, edited_copy_text("n.txt"),, temp), hunks = .[0], m = TEN_ONE_CHANGED });

    for c, number: cases for location: Git_Apply_Location.[.WORKDIR, .INDEX, .BOTH] {
        repo, path := copy_case(t, tprint("copy-%-%", number, location));
        defer close(*repo);
        before := copy_state(repo, path);
        diff, parse_error := parse_patch(c.patch);
        defer close(*diff);
        expect(parse_error.code == .OK, tprint("case %: %", number, error_text(parse_error)));
        error := apply(repo, diff, location, .{ only_hunks = c.hunks });
        if !(ifx location == .INDEX then c.in_index else c.in_files) {
            expect(error.code == .APPLY_FAIL, tprint("case %, %: %", number, location, error_text(error)));
            expect(contains(error.message, "copies m.txt to "), error.message);
            expect(copy_state(repo, path) == before, tprint("case %, %: something changed", number, location));
            continue;
        }
        expect(error.code == .OK, tprint("case %, %: %", number, location, error_text(error)));
        names := string.["a.txt", "m.txt", "n.txt", "z.txt"];
        wanted: [4] string;
        wanted[0], wanted[1], wanted[2], wanted[3] = c.a, c.m, c.n, c.z;
        for name, i: names {
            if location != .INDEX {
                contents := read_entire_file(tprint("%/%", path, name), log_errors = false,, temp);
                expect(contents == wanted[i], tprint("case %, %: % on disk is '%'", number, location, name, contents));
            }
            if location != .WORKDIR {
                id: Git_Oid;
                index := open_index(repo);
                for entries(index) if it.path == name id = it.id;
                close(*index);
                expect(id == (ifx wanted[i] then blob_id(wanted[i]) else Git_Oid.{}), tprint("case %, %: % in the index", number, location, name));
            }
        }
    }
} @test

// The same for a diff in which a program has had libgit2 look for copies.
copies_libgit2_finds_are_refused_too :: (t: *Test) {
    pin_temp_dir(t);
    for location: Git_Apply_Location.[.WORKDIR, .INDEX, .BOTH] {
        repo, path := copy_case(t, tprint("found-%", location));
        defer close(*repo);
        write_file(t, repo, "n.txt", TEN_LAST_CHANGED);
        commit_all(t, repo, "Copied\n");
        before := lookup_tree(repo, resolve_revision(repo, "HEAD~1^{tree}"));
        defer close(*before);
        after := lookup_tree(repo, resolve_revision(repo, "HEAD^{tree}"));
        defer close(*after);
        expect_equal(reset(repo, resolve_revision(repo, "HEAD~1"), .HARD).code, Git_Error_Code.OK);

        options: C.git_diff_options;
        C.git_diff_options_init(*options, C.GIT_DIFF_OPTIONS_VERSION);
        options.flags |= cast(u32) C.git_diff_option_t.INCLUDE_UNMODIFIED;
        diff: Git_Diff;
        defer close(*diff);
        expect(C.git_diff_tree_to_tree(*diff.handle, repo.handle, before.handle, after.handle, *options) == 0);
        find: C.git_diff_find_options;
        C.git_diff_find_options_init(*find, C.GIT_DIFF_FIND_OPTIONS_VERSION);
        find.flags = (cast(u32) C.git_diff_find_t.FIND_COPIES) | (cast(u32) C.git_diff_find_t.FIND_COPIES_FROM_UNMODIFIED) | (cast(u32) C.git_diff_find_t.FIND_REMOVE_UNMODIFIED);
        expect(C.git_diff_find_similar(diff.handle, *find) == 0);
        expect_equal(delta_count(diff), 1);

        state := copy_state(repo, path);
        error := apply(repo, diff, location);
        if location == .INDEX {
            expect(error.code == .OK, error_text(error));
        } else {
            expect(error.code == .APPLY_FAIL, error_text(error));
            expect(copy_state(repo, path) == state, "something changed");
        }
        expect_equal(read_file(t, tprint("%/m.txt", path)), TEN);
    }
} @test
