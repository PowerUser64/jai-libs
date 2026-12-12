// Patches where `core.ignorecase` is on, as it is by default on Windows and macOS. libgit2's index then takes names that differ only in
// case as one. The tests set it themselves, so they're the same on every file system, and look at the index.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

README_RENAMED :: "diff --git a/readme.txt b/README.txt\nsimilarity index 100%\nrename from readme.txt\nrename to README.txt\n";
README_DELETED :: "diff --git a/readme.txt b/readme.txt\ndeleted file mode 100644\n--- a/readme.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-read\n";
README_ADDED :: "diff --git a/README.txt b/README.txt\nnew file mode 100644\n--- /dev/null\n+++ b/README.txt\n@@ -0,0 +1 @@\n+read\n";
README_ADDED_BELOW :: "diff --git a/README.txt/x b/README.txt/x\nnew file mode 100644\n--- /dev/null\n+++ b/README.txt/x\n@@ -0,0 +1 @@\n+x\n";
SMALL_README_ADDED :: "diff --git a/readme.txt b/readme.txt\nnew file mode 100644\n--- /dev/null\n+++ b/readme.txt\n@@ -0,0 +1 @@\n+small\n";
FOLDER_RENAMED :: "diff --git a/src/a b/Src/a\nsimilarity index 100%\nrename from src/a\nrename to Src/a\n";
OTHER_RENAMED_ONTO :: "diff --git a/g.txt b/README.txt\nsimilarity index 100%\nrename from g.txt\nrename to README.txt\n";
NEW_ADDED_AND_DELETED :: "diff --git a/zz b/zz\nnew file mode 100644\n--- /dev/null\n+++ b/zz\n@@ -0,0 +1 @@\n+z\ndiff --git a/zz b/zz\ndeleted file mode 100644\n--- a/zz\n+++ /dev/null\n@@ -1 +0,0 @@\n-z\n";

ignore_case_repo :: (t: *Test, name: string) -> Git_Repository, path: string {
    repo, path := new_repository(t, name);
    config := open_config(repo, .LOCAL);
    expect_equal(set_bool(config, "core.ignorecase", true).code, Git_Error_Code.OK);
    close(*config);
    close(*repo);
    repo = open_repository(path); // The index asks when it's opened.
    write_file(t, repo, "readme.txt", "read\n");
    write_file(t, repo, "g.txt", "g\n");
    make_directory_if_it_does_not_exist(tprint("%/src", path));
    write_file(t, repo, "src/a", "a\n");
    commit_all(t, repo, "Base\n");
    return repo, path;
}

staged_names :: (repo: Git_Repository) -> string {
    text: String_Builder;
    text.allocator = temp;
    index := open_index(repo);
    defer close(*index);
    for entries(index) print_to_builder(*text, "% ", it.path);
    return builder_to_string(*text,, temp);
}

a_name_can_change_its_case :: (t: *Test) {
    pin_temp_dir(t);
    Case :: struct { patch: string; has: string; hasnt: string; }
    for c, number: Case.[
        .{ README_RENAMED, "README.txt ", "readme.txt " },
        .{ join(README_DELETED, README_ADDED,, temp), "README.txt ", "readme.txt " },
        .{ join(README_ADDED, README_DELETED,, temp), "README.txt ", "readme.txt " },
        .{ FOLDER_RENAMED, "Src/a ", "src/a " },
        .{ join(README_DELETED, README_ADDED_BELOW,, temp), "README.txt/x ", "readme.txt " },
    ] for location: Git_Apply_Location.[.INDEX, .BOTH] {
        repo, path := ignore_case_repo(t, tprint("case-%-%", number, location));
        defer close(*repo);
        diff, parse_error := parse_patch(c.patch);
        defer close(*diff);
        expect(parse_error.code == .OK, error_text(parse_error));
        error := apply(repo, diff, location);
        expect(error.code == .OK, tprint("patch %, %: %", number, location, error_text(error)));
        names := staged_names(repo);
        expect(contains(names, c.has) && !contains(names, c.hasnt), tprint("patch %, %: staged: %", number, location, names));
    }
} @test

// There's room for one of them, so a second isn't put in its place.
a_name_taken_in_another_case_is_taken :: (t: *Test) {
    pin_temp_dir(t);
    for text, number: string.[README_ADDED, OTHER_RENAMED_ONTO, README_ADDED_BELOW, join(README_RENAMED, SMALL_README_ADDED,, temp)] {
        repo, path := ignore_case_repo(t, tprint("taken-%", number));
        defer close(*repo);
        before := staged_names(repo);
        diff := parse_patch(text);
        defer close(*diff);
        error := apply(repo, diff, .INDEX);
        expect(error.code == .APPLY_FAIL && contains(error.message, "already exists in index"), tprint("patch %: %", number, error_text(error)));
        expect(staged_names(repo) == before, tprint("patch %: staged: %", number, staged_names(repo)));
    }
} @test

// What's put back after a failure has the name it had, not the patch's.
a_failed_change_of_case_is_undone :: (t: *Test) {
    pin_temp_dir(t);
    for text, number: string.[README_RENAMED, join(README_DELETED, README_ADDED,, temp), FOLDER_RENAMED] {
        repo, path := ignore_case_repo(t, tprint("undone-%", number));
        defer close(*repo);
        index := open_index(repo);
        defer close(*index);
        before := whole_index(index);
        diff := parse_patch(join(text, NEW_ADDED_AND_DELETED,, temp));
        defer close(*diff);
        error := apply(repo, diff, .INDEX);
        expect(error.code == .NOT_FOUND, tprint("patch %: %", number, error_text(error)));
        expect(whole_index(index) == before, tprint("patch %: the index in memory:\n%\nbefore:\n%", number, whole_index(index), before));
    }
} @test
