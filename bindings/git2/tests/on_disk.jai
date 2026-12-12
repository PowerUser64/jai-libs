// Patches that add or rename a file to where there's one on disk already, or where a folder is needed and a file has its name. libgit2's
// checkout writes over some of those or deletes them. `git apply` refuses them all, unless the patch takes them away itself.
// Every test looks at what's on disk, with its contents, and is the same on every disk but for names in another case, which are only
// tried on a disk that ignores case.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Sort";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

// What's at t.txt before the patch.
There :: enum { COMMITTED; CHANGED; UNTRACKED; IGNORED; }

// g.txt, h.txt and, as `there` says, t.txt, which is "mine\n" or, if it's not what's committed, "only here\n".
disk_case :: (t: *Test, name: string, there: There, ignore_case: bool) -> Git_Repository, path: string {
    repo, path := new_repository(t, name);
    config := open_config(repo, .LOCAL);
    expect_equal(set_bool(config, "core.ignorecase", ignore_case).code, Git_Error_Code.OK);
    close(*config);
    close(*repo);
    repo = open_repository(path); // The index asks when it's opened.
    write_file(t, repo, "g.txt", "g\n");
    write_file(t, repo, "h.txt", "h\n");
    if there == .COMMITTED || there == .CHANGED write_file(t, repo, "t.txt", "mine\n");
    commit_all(t, repo, "Base\n");
    if there == .IGNORED expect(write_entire_file(tprint("%/.git/info/exclude", path), "t.txt\n"));
    if there != .COMMITTED write_file(t, repo, "t.txt", "only here\n");
    return repo, path;
}

// Every file in the working tree with its content, and every entry of the index.
disk_and_index :: (repo: Git_Repository, path: string) -> string {
    text: String_Builder;
    text.allocator = temp;
    files: [..] string;
    files.allocator = temp;
    visit_files(path, true, *files, (info: *File_Visit_Info, files: *[..] string) {
        if info.is_directory || contains(info.full_name, "/.git/") || contains(info.full_name, "\\.git\\") return;
        array_add(files, copy_string(info.full_name,, temp));
    });
    for quick_sort(files, compare_strings) {
        contents := read_entire_file(it,, temp);
        name := it;
        name.data += path.count;
        name.count -= path.count;
        print_to_builder(*text, "%: %\n", name, contents);
    }
    index := open_index(repo);
    defer close(*index);
    expect_equal(read(*index, force = true).code, Git_Error_Code.OK);
    for entries(index) print_to_builder(*text, "% % % %\n", it.path, it.mode, it.stage, to_hex(it.id));
    return builder_to_string(*text,, temp);
}

disk_ignores_case :: (t: *Test) -> bool {
    expect(write_entire_file(tprint("%/Case-Probe", temp_dir(t)), "x"));
    return file_exists(tprint("%/case-probe", temp_dir(t)));
}

add_text :: (path: string) -> string { return replace("diff --git a/TO b/TO\nnew file mode 100644\n--- /dev/null\n+++ b/TO\n@@ -0,0 +1 @@\n+patch\n", "TO", path,, temp); }
rename_text :: (path: string) -> string { return replace("diff --git a/g.txt b/TO\nsimilarity index 100%\nrename from g.txt\nrename to TO\n", "TO", path,, temp); }
DELETE_MINE :: "diff --git a/t.txt b/t.txt\ndeleted file mode 100644\n--- a/t.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-mine\n";
DEEP_DELETED :: "diff --git a/deep/one b/deep/one\ndeleted file mode 100644\n--- a/deep/one\n+++ /dev/null\n@@ -1 +0,0 @@\n-1\ndiff --git a/deep/er/two b/deep/er/two\ndeleted file mode 100644\n--- a/deep/er/two\n+++ /dev/null\n@@ -1 +0,0 @@\n-2\n";
DEEP_MOVED :: "diff --git a/deep/one b/one\nsimilarity index 100%\nrename from deep/one\nrename to one\ndiff --git a/deep/er/two b/two\nsimilarity index 100%\nrename from deep/er/two\nrename to two\n";
CHANGE_H :: "diff --git a/h.txt b/h.txt\n--- a/h.txt\n+++ b/h.txt\n@@ -1 +1 @@\n-h\n+H\n";
T_TO_O :: "diff --git a/t.txt b/o.txt\nsimilarity index 100%\nrename from t.txt\nrename to o.txt\n";

a_file_in_the_way_of_a_patch_is_kept :: (t: *Test) {
    pin_temp_dir(t);
    folds := disk_ignores_case(t);
    places := string.["t.txt", "t.txt/x", "t.txt/x/y", "T.txt", "T.txt/x", "T.TXT/x/y"];
    number := 0;
    for place, place_index: places for rename: bool.[false, true] for value: enum_values_as_s64(There) for ignore_case: bool.[false, true] for location: LOCATIONS {
        there := cast(There) value;
        other_case := place_index >= 3;
        if other_case && !folds continue; // Another file there.
        // With `.INDEX`, what's only on disk isn't in the way.
        if location == .INDEX && (there == .UNTRACKED || there == .IGNORED) continue;
        // And what's staged is compared as `core.ignorecase` says.
        if location == .INDEX && other_case && !ignore_case continue;
        number += 1;
        repo, path := disk_case(t, tprint("way-%", number), there, ignore_case);
        defer close(*repo);
        before := disk_and_index(repo, path);
        // After a change that fits, to see that nothing is written before it's refused.
        diff, parse_error := parse_patch(join(CHANGE_H, ifx rename then rename_text(place) else add_text(place),, temp));
        defer close(*diff);
        expect(parse_error.code == .OK, error_text(parse_error));
        error := apply(repo, diff, location);
        what := tprint("%, rename %, %, ignorecase %, %", place, rename, there, ignore_case, location);
        expect(error.code == .CONFLICT || error.code == .APPLY_FAIL, tprint("%: %", what, error_text(error)));
        after := disk_and_index(repo, path);
        expect(after == before, tprint("%:\n%\nbefore:\n%", what, after, before));
    }
    expect(number >= 70, tprint("% cases", number));
} @test

a_patch_may_use_the_place_of_a_file_it_takes_away :: (t: *Test) {
    pin_temp_dir(t);
    Place :: struct { patch: string; at: string; moved: bool; }
    for c, number: Place.[
        .{ join(DELETE_MINE, add_text("t.txt"),, temp), "t.txt", false },
        .{ join(DELETE_MINE, add_text("t.txt/x"),, temp), "t.txt/x", false },
        .{ join(T_TO_O, add_text("t.txt"),, temp), "t.txt", true },
        .{ join(T_TO_O, add_text("t.txt/x/y"),, temp), "t.txt/x/y", true },
        .{ add_text("folder/new"), "folder/new", false }, // A folder isn't in the way.
        .{ add_text("folder/below/new"), "folder/below/new", false },
        .{ add_text("empty"), "empty", false },
        .{ join(DEEP_DELETED, add_text("deep"),, temp), "deep", false }, // Folders that are empty once its files are gone.
        .{ join(DEEP_MOVED, add_text("deep"),, temp), "deep", false },
    ] for ignore_case: bool.[false, true] for location: Git_Apply_Location.[.WORKDIR, .BOTH] {
        repo, path := disk_case(t, tprint("place-%-%-%", number, ignore_case, location), .COMMITTED, ignore_case);
        defer close(*repo);
        make_directory_if_it_does_not_exist(tprint("%/folder/below", path), recursive = true);
        write_file(t, repo, "folder/below/old", "old\n");
        make_directory_if_it_does_not_exist(tprint("%/empty", path));
        make_directory_if_it_does_not_exist(tprint("%/deep/er", path), recursive = true);
        write_file(t, repo, "deep/one", "1\n");
        write_file(t, repo, "deep/er/two", "2\n");
        index := open_index(repo);
        expect_equal(add_path(*index, "deep/one").code, Git_Error_Code.OK);
        expect_equal(add_path(*index, "deep/er/two").code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
        close(*index);
        diff := parse_patch(c.patch);
        defer close(*diff);
        error := apply(repo, diff, location);
        expect(error.code == .OK, tprint("%, %, %: %", number, ignore_case, location, error_text(error)));
        expect_equal(read_file(t, tprint("%/folder/below/old", path)), "old\n");
        expect_equal(read_file(t, tprint("%/%", path, c.at)), "patch\n");
        if c.moved expect_equal(read_file(t, tprint("%/o.txt", path)), "mine\n");
    }
} @test

// On a disk that ignores case, the old name and the new one are the same file: it mustn't go with the old one.
a_file_survives_a_change_of_its_names_case :: (t: *Test) {
    pin_temp_dir(t);
    for location: Git_Apply_Location.[.WORKDIR, .BOTH] for value: enum_values_as_s64(There) {
        there := cast(There) value;
        if there != .COMMITTED && !(there == .CHANGED && location == .WORKDIR) continue; // `.BOTH` wants what's staged.
        repo, path := disk_case(t, tprint("survives-%-%", location, there), there, true);
        defer close(*repo);
        diff := parse_patch("diff --git a/t.txt b/T.txt\nsimilarity index 100%\nrename from t.txt\nrename to T.txt\n");
        defer close(*diff);
        error := apply(repo, diff, location);
        expect(error.code == .OK, tprint("%, %: %", location, there, error_text(error)));
        expect_equal(read_file(t, tprint("%/T.txt", path)), ifx there == .COMMITTED then "mine\n" else "only here\n");
    }
} @test

// A folder where the patch makes a file. What's in it goes only if the patch takes it away.
a_folder_in_the_way_of_a_patch_is_kept :: (t: *Test) {
    pin_temp_dir(t);
    X_DELETED :: "diff --git a/config/x b/config/x\ndeleted file mode 100644\n--- a/config/x\n+++ /dev/null\n@@ -1 +0,0 @@\n-x\n";
    X_RENAMED :: "diff --git a/config/x b/config\nsimilarity index 100%\nrename from config/x\nrename to config\n";
    // What's in the folder beside x, which the patch takes away where it's tracked.
    Inside :: enum { NOTHING; EMPTY_FOLDER; UNTRACKED; IGNORED; BELOW; TRACKED; ALL_IGNORED; }
    folds := disk_ignores_case(t);
    refused, applied := 0;
    for value: enum_values_as_s64(Inside) for rename: bool.[false, true] for ignore_case: bool.[false, true] for other_case: bool.[false, true] for location: Git_Apply_Location.[.WORKDIR, .BOTH] {
        inside := cast(Inside) value;
        if other_case && (!folds || !ignore_case || rename) continue;
        if inside == .ALL_IGNORED && rename continue; // Nothing there is tracked, to be renamed.
        repo, path := disk_case(t, tprint("folder-%-%-%-%-%", inside, rename, ignore_case, other_case, location), .COMMITTED, ignore_case);
        defer close(*repo);
        make_directory_if_it_does_not_exist(tprint("%/config/below", path), recursive = true);
        if inside != .ALL_IGNORED {
            write_file(t, repo, "config/x", "x\n");
            if inside == .TRACKED write_file(t, repo, "config/tracked", "tracked\n");
            commit_all(t, repo, "With a folder\n");
        }
        if inside != .EMPTY_FOLDER && inside != .BELOW && inside != .NOTHING delete_directory(tprint("%/config/below", path));
        if inside == {
            case .NOTHING; delete_directory(tprint("%/config/below", path));
            case .UNTRACKED; write_file(t, repo, "config/secret.txt", "only here\n");
            case .IGNORED; expect(write_entire_file(tprint("%/.git/info/exclude", path), "secret.txt\n")); write_file(t, repo, "config/secret.txt", "only here\n");
            case .BELOW; write_file(t, repo, "config/below/secret.txt", "only here\n");
            case .ALL_IGNORED; expect(write_entire_file(tprint("%/.git/info/exclude", path), "config/\n")); write_file(t, repo, "config/secret.txt", "only here\n");
        }
        before := disk_and_index(repo, path);
        name := ifx other_case then "CONFIG" else "config";
        text := ifx rename then X_RENAMED else ifx inside == .ALL_IGNORED then add_text(name) else join(X_DELETED, add_text(name),, temp);
        diff, parse_error := parse_patch(join(CHANGE_H, text,, temp));
        defer close(*diff);
        expect(parse_error.code == .OK, error_text(parse_error));
        error := apply(repo, diff, location);
        what := tprint("%, rename %, ignorecase %, other case %, %", inside, rename, ignore_case, other_case, location);
        // An empty folder in it stays in the way, but where case is ignored: libgit2 removes it there.
        if inside == .NOTHING || (inside == .EMPTY_FOLDER && ignore_case) {
            applied += 1;
            expect(error.code == .OK, tprint("%: %", what, error_text(error)));
            expect_equal(read_file(t, tprint("%/%", path, name)), ifx rename then "x\n" else "patch\n");
        } else {
            refused += 1;
            expect(error.code == .CONFLICT || error.code == .APPLY_FAIL, tprint("%: %", what, error_text(error)));
            after := disk_and_index(repo, path);
            expect(after == before, tprint("%:\n%\nbefore:\n%", what, after, before));
        }
    }
    expect(applied >= 12 && refused >= 40, tprint("% applied, % refused", applied, refused));
} @test
