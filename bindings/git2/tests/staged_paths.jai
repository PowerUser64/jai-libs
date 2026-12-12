// Patches that add, rename or copy a file to a path where something is staged. libgit2's git_apply replaces it. `git apply --cached`
// refuses, unless the patch deletes that itself or renames it away.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

ADD_T :: "diff --git a/t.txt b/t.txt\nnew file mode 100644\n--- /dev/null\n+++ b/t.txt\n@@ -0,0 +1 @@\n+new\n";
ADD_T_AGAIN :: "diff --git a/t.txt b/t.txt\nnew file mode 100644\n--- /dev/null\n+++ b/t.txt\n@@ -0,0 +1 @@\n+again\n";
ADD_BELOW_T :: "diff --git a/t.txt/x/y b/t.txt/x/y\nnew file mode 100644\n--- /dev/null\n+++ b/t.txt/x/y\n@@ -0,0 +1 @@\n+new\n";
ADD_DIR :: "diff --git a/dir b/dir\nnew file mode 100644\n--- /dev/null\n+++ b/dir\n@@ -0,0 +1 @@\n+new\n";
ADD_NEAR :: "diff --git a/di b/di\nnew file mode 100644\n--- /dev/null\n+++ b/di\n@@ -0,0 +1 @@\n+new\ndiff --git a/t.txtx b/t.txtx\nnew file mode 100644\n--- /dev/null\n+++ b/t.txtx\n@@ -0,0 +1 @@\n+new\n";
DELETE_T :: "diff --git a/t.txt b/t.txt\ndeleted file mode 100644\n--- a/t.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-mine\n";
DELETE_T_NEW :: "diff --git a/t.txt b/t.txt\ndeleted file mode 100644\n--- a/t.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-again\n";
DELETE_IN_DIR :: "diff --git a/dir/y b/dir/y\ndeleted file mode 100644\n--- a/dir/y\n+++ /dev/null\n@@ -1 +0,0 @@\n-y\n";
RENAME_TO_T :: "diff --git a/src.txt b/t.txt\nsimilarity index 100%\nrename from src.txt\nrename to t.txt\n";
COPY_TO_T :: "diff --git a/src.txt b/t.txt\nsimilarity index 100%\ncopy from src.txt\ncopy to t.txt\n";
T_AWAY :: "diff --git a/t.txt b/o.txt\nsimilarity index 100%\nrename from t.txt\nrename to o.txt\n";
T_COPIED :: "diff --git a/t.txt b/o.txt\nsimilarity index 100%\ncopy from t.txt\ncopy to o.txt\n";
G_CHANGED_TOO :: "diff --git a/g.txt b/g.txt\n--- a/g.txt\n+++ b/g.txt\n@@ -1 +1 @@\n-g\n+G\n";

// src.txt, g.txt and dir/y are committed; t.txt, "mine\n", is staged and nowhere else, not even on disk.
staged_case :: (t: *Test, name: string) -> Git_Repository, path: string {
    repo, path := new_repository(t, name);
    write_file(t, repo, "src.txt", "src\n");
    write_file(t, repo, "g.txt", "g\n");
    make_directory_if_it_does_not_exist(tprint("%/dir", path));
    write_file(t, repo, "dir/y", "y\n");
    commit_all(t, repo, "Base\n");
    write_file(t, repo, "t.txt", "mine\n");
    index := open_index(repo);
    defer close(*index);
    expect_equal(add_path(*index, "t.txt").code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    expect(file_delete(tprint("%/t.txt", path)));
    return repo, path;
}

staged_text :: (repo: Git_Repository) -> string {
    text: String_Builder;
    text.allocator = temp;
    index := open_index(repo);
    defer close(*index);
    for entries(index) print_to_builder(*text, "% % % %\n", it.path, it.mode, it.stage, to_hex(it.id));
    return builder_to_string(*text,, temp);
}

staged_id :: (repo: Git_Repository, path: string) -> Git_Oid {
    index := open_index(repo);
    defer close(*index);
    for entries(index) if it.path == path return it.id;
    return .{};
}

what_is_staged_isnt_replaced_by_a_patch :: (t: *Test) {
    pin_temp_dir(t);
    patches := string.[
        ADD_T, RENAME_TO_T, COPY_TO_T, ADD_BELOW_T, ADD_DIR, join(G_CHANGED_TOO, ADD_T,, temp), join(ADD_T, G_CHANGED_TOO,, temp),
        join(T_COPIED, ADD_T,, temp), // A copy leaves it where it was.
        join(DELETE_T, ADD_T, ADD_T_AGAIN,, temp), // The second finds the first.
        join(DELETE_T, ADD_T, ADD_T_AGAIN, DELETE_T_NEW,, temp),
    ];
    for text, number: patches for location: Git_Apply_Location.[.INDEX, .BOTH] for by_hunk: bool.[false, true] {
        // libgit2 refuses these itself for `.BOTH`, as t.txt isn't on disk to be changed.
        if location == .BOTH && number >= 7 continue;
        if location == .BOTH && number == 2 continue; // A copy there is refused anyway: see copies.jai.
        diff, parse_error := parse_patch(text);
        defer close(*diff);
        expect(parse_error.code == .OK, tprint("patch %: %", number, error_text(parse_error)));
        options: Git_Apply_Options;
        // Of the first patches, the ones whose every file has a hunk.
        if by_hunk {
            if number == 0 || number == 3 || number == 4 options.only_hunks = .[0];
            else if number == 5 || number == 6 options.only_hunks = .[0, 1];
            else continue;
        }
        repo, path := staged_case(t, tprint("staged-%-%-%", number, location, by_hunk));
        defer close(*repo);
        before := staged_text(repo);
        file := read_file(t, tprint("%/.git/index", path));
        error := apply(repo, diff, location, options);
        expect(error.code == .APPLY_FAIL, tprint("patch %, %: %", number, location, error_text(error)));
        expect(contains(error.message, "already exists in index"), error.message);
        expect(staged_text(repo) == before, tprint("patch %, %: what's staged has changed", number, location));
        expect(read_file(t, tprint("%/.git/index", path)) == file, "the index file was written");
        expect_equal(read_file(t, tprint("%/g.txt", path)), "g\n");
        expect_equal(read_file(t, tprint("%/src.txt", path)), "src\n");
        expect_equal(read_file(t, tprint("%/dir/y", path)), "y\n");
        expect(!file_exists(tprint("%/t.txt", path)));
    }
} @test

a_patch_can_take_the_place_of_what_it_removes :: (t: *Test) {
    pin_temp_dir(t);
    Place_Case :: struct { patch: string; path: string; contents: string; } // What's staged afterwards.
    cases := Place_Case.[
        .{ join(DELETE_T, ADD_T,, temp), "t.txt", "new\n" },
        .{ join(T_AWAY, ADD_T,, temp), "t.txt", "new\n" },
        .{ join(ADD_T, T_AWAY,, temp), "o.txt", "mine\n" }, // As `git` does: what's renamed is what was there.
        .{ join(T_AWAY, RENAME_TO_T,, temp), "t.txt", "src\n" },
        .{ join(DELETE_T, COPY_TO_T,, temp), "t.txt", "src\n" },
        .{ join(DELETE_T, ADD_BELOW_T,, temp), "t.txt/x/y", "new\n" },
        .{ join(T_AWAY, ADD_BELOW_T,, temp), "t.txt/x/y", "new\n" },
        .{ join(DELETE_IN_DIR, ADD_DIR,, temp), "dir", "new\n" },
        .{ ADD_NEAR, "t.txtx", "new\n" }, // Names that only begin alike.
    ];
    for c, number: cases {
        repo, path := staged_case(t, tprint("place-%", number));
        defer close(*repo);
        diff, parse_error := parse_patch(c.patch);
        defer close(*diff);
        expect(parse_error.code == .OK, tprint("patch %: %", number, error_text(parse_error)));
        error := apply(repo, diff, .INDEX);
        expect(error.code == .OK, tprint("patch %: %", number, error_text(error)));
        expect(staged_id(repo, c.path) == blob_id(c.contents), tprint("patch %: % isn't what it should be", number, c.path));
    }
} @test

// `git add --intent-to-add` stages a name with no content: a patch may give it some, which is how a new file's hunks are staged.
a_path_only_meant_to_be_added_is_free :: (t: *Test) {
    pin_temp_dir(t);
    if !have_git() skip(t, no_git(t));
    repo, path := staged_case(t, "intent");
    defer close(*repo);
    run_git(t, path, "rm", "-q", "--cached", "t.txt");
    write_file(t, repo, "t.txt", "new\n");
    run_git(t, path, "add", "-N", "t.txt");
    index := open_index(repo);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    close(*index);
    diff := parse_patch(ADD_T);
    defer close(*diff);
    error := apply(repo, diff, .INDEX);
    expect(error.code == .OK, error_text(error));
    expect(staged_id(repo, "t.txt") == blob_id("new\n"));
} @test
