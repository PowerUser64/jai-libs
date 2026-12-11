// Repositories: opening and failing to, HEAD, references and branches, merge bases, history walks, the index,
// status, diffs compared as text, and checkout.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

opening_a_non_repository_fails :: (t: *Test) {
    isolate_config(t);
    folder := tprint("%/plain-folder", temp_dir(t));
    make_directory_if_it_does_not_exist(folder);
    repo, error := open_repository(folder);
    defer close(*repo);
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    expect_equal(error.error_class, Git_Error_Class.REPOSITORY);
    expect(begins_with(error.message, "git2.open_repository: "), error.message);
    expect(begins_with(error_text(error), "NOT_FOUND (REPOSITORY): git2.open_repository: "), error_text(error));
    expect(repo.handle == null);

    _, error = open_repository(tprint("%/does/not/exist", temp_dir(t)));
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
} @test

new_repositories_open_and_search :: (t: *Test) {
    repo, path := new_repository(t, "fresh");
    defer close(*repo);
    expect(is_head_unborn(repo));
    expect(!is_bare(repo));
    expect(ends_with(workdir(repo), "fresh/"), workdir(repo));
    expect(ends_with(git_dir(repo), "fresh/.git/"), git_dir(repo));
    _, error := head_id(repo);
    expect_equal(error.code, Git_Error_Code.UNBORN_BRANCH);
    branch: string;
    branch, error = head_branch(repo);
    expect_equal(branch, "refs/heads/main");

    commit := commit_file(t, repo, "a.txt", "a\n", "A\n", update_ref = "HEAD");
    expect(!is_head_unborn(repo));
    head: Git_Oid;
    head, error = head_id(repo);
    expect(error.code == .OK && head == commit);

    // A folder inside the working tree finds the repository only when asked to search.
    inner := tprint("%/sub/dir", path);
    make_directory_if_it_does_not_exist(inner, recursive = true);
    found, found_error := open_repository(inner, search_parents = true);
    defer close(*found);
    expect_equal(found_error.code, Git_Error_Code.OK);
    expect_equal(git_dir(found), git_dir(repo));
    not_found, not_found_error := open_repository(inner);
    defer close(*not_found);
    expect_equal(not_found_error.code, Git_Error_Code.NOT_FOUND);

    bare, bare_path := new_repository(t, "bare.git", bare = true);
    defer close(*bare);
    expect(is_bare(bare));
    expect_equal(workdir(bare), "");
    expect(file_exists(tprint("%/HEAD", bare_path)));

    // Doubled separators, as joining "/tmp/" and "x" with a "/" gives, are fine.
    doubled, doubled_error := init_repository(tprint("%//doubled//slashes", temp_dir(t)));
    defer close(*doubled);
    expect(doubled_error.code == .OK, error_text(doubled_error));
    expect(ends_with(git_dir(doubled), "/doubled/slashes/.git/"), git_dir(doubled));

    // Running init again on a repository reopens it.
    again, again_error := init_repository(path);
    defer close(*again);
    expect_equal(again_error.code, Git_Error_Code.OK);
    again_head, _ := head_id(again);
    expect(again_head == commit);
} @test

references_and_branches :: (t: *Test) {
    repo := new_repository(t, "refs");
    defer close(*repo);
    one := commit_file(t, repo, "f", "1\n", "One\n", update_ref = "HEAD");
    two := commit_file(t, repo, "f", "2\n", "Two\n", parents = .[one], update_ref = "HEAD");

    expect_equal(create_branch(repo, "topic", one).code, Git_Error_Code.OK);
    expect_equal(create_branch(repo, "topic", two).code, Git_Error_Code.EXISTS);
    expect_equal(create_branch(repo, "topic", two, force = true).code, Git_Error_Code.OK);
    expect_equal(create_branch(repo, "old", one).code, Git_Error_Code.OK);
    expect(create_branch(repo, "bad..name", one).code != .OK, "a name with .. was taken");

    seen := 0;
    error: Git_Error;
    for branches(repo, error = *error) {
        seen += 1;
        if it.name == "main" expect(it.is_head && it.target == two && it.reference == "refs/heads/main" && it.type == .LOCAL);
        else if it.name == "topic" expect(!it.is_head && it.target == two);
        else if it.name == "old" expect(!it.is_head && it.target == one);
        else fail(t, tprint("unexpected branch %", it.name));
        expect_equal(it_index, seen - 1);
    }
    expect_equal(seen, 3);
    expect_equal(error.code, Git_Error_Code.OK);

    expect_equal(delete_branch(repo, "old").code, Git_Error_Code.OK);
    expect_equal(delete_branch(repo, "old").code, Git_Error_Code.NOT_FOUND);
    expect(delete_branch(repo, "main").code != .OK, "deleted the branch HEAD is on");

    expect_equal(create_reference(repo, "refs/notes/custom", one).code, Git_Error_Code.OK);
    names: [..] string;
    names.allocator = temp;
    for references(repo) array_add(*names, copy_string(it.name,, temp));
    expect_equal(names.count, 3);
    expect(array_find(names, "refs/heads/main") && array_find(names, "refs/heads/topic") && array_find(names, "refs/notes/custom"));
    globbed := 0;
    for references(repo, "refs/heads/*") {
        globbed += 1;
        expect(begins_with(it.name, "refs/heads/") && it.symbolic_target == "" && !is_zero(it.target));
        expect_equal(it.shorthand, slice(it.name, 11, it.name.count - 11));
    }
    expect_equal(globbed, 2);
    expect_equal(delete_reference(repo, "refs/notes/custom").code, Git_Error_Code.OK);
    _, error = reference_id(repo, "refs/notes/custom");
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);

    // Revision expressions, as `git rev-parse` reads them.
    parent:, error = resolve_revision(repo, "main~1");
    expect(error.code == .OK && parent == one);
    short:, error = resolve_revision(repo, to_hex(two, 10));
    expect(error.code == .OK && short == two);
    _, error = resolve_revision(repo, "main~5");
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    _, error = resolve_revision(repo, "main@@{");
    expect(error.code != .OK, "a malformed revision resolved");

    // HEAD can be detached and moved back.
    expect_equal(set_head_detached(repo, one).code, Git_Error_Code.OK);
    branch:, error = head_branch(repo);
    expect(error.code == .OK && branch == "");
    head:, error = head_id(repo);
    expect(head == one);
    expect_equal(set_head(repo, "refs/heads/topic").code, Git_Error_Code.OK);
    branch, error = head_branch(repo);
    expect_equal(branch, "refs/heads/topic");
} @test

//   A - B - C        main
//        \
//         D          topic
//   M = merge of C and D
history_walks_and_merge_bases :: (t: *Test) {
    repo := new_repository(t, "history");
    defer close(*repo);
    sig := ADA;
    a := commit_file(t, repo, "f", "a\n", "A\n", sig = sig);
    sig.time += 10;
    b := commit_file(t, repo, "f", "b\n", "B\n", parents = .[a], sig = sig);
    sig.time += 10;
    c := commit_file(t, repo, "f", "c\n", "C\n", parents = .[b], sig = sig);
    sig.time += 10;
    d := commit_file(t, repo, "g", "d\n", "D\n", parents = .[b], sig = sig);
    sig.time += 10;
    m := commit_file(t, repo, "f", "m\n", "Merge\n", parents = .[c, d], sig = sig);

    base, error := merge_base(repo, c, d);
    expect(error.code == .OK && base == b);
    base, error = merge_base(repo, m, d);
    expect(base == d);
    yes, no: bool;
    yes, error = is_descendant(repo, m, a);
    expect(yes);
    no, error = is_descendant(repo, c, d);
    expect(!no);
    no, error = is_descendant(repo, a, a);
    expect(!no, "a commit counted as its own descendant");
    unrelated := commit_file(t, repo, "x", "x\n", "Unrelated\n");
    _, error = merge_base(repo, c, unrelated);
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);

    walk: Git_Revwalk;
    walk, error = open_revwalk(repo);
    defer close(*walk);
    expect_equal(push(*walk, m).code, Git_Error_Code.OK);
    order: [..] Git_Oid;
    order.allocator = temp;
    for commits(*walk) array_add(*order, it);
    expect_equal(walk.error.code, Git_Error_Code.OK);
    // Children before parents, newest first: M, D, C, B, A.
    expected := Git_Oid.[m, d, c, b, a];
    expect_equal(order.count, 5);
    if order.count == 5 for expected expect(order[it_index] == it, tprint("commit % of the walk", it_index));

    // Reversed, and with B's history hidden.
    close(*walk);
    walk, error = open_revwalk(repo, .TOPOLOGICAL | .TIME | .REVERSE);
    push(*walk, m);
    hide(*walk, b);
    reversed: [..] Git_Oid;
    reversed.allocator = temp;
    for commits(*walk) array_add(*reversed, it);
    expect_equal(reversed.count, 3);
    if reversed.count == 3 expect(reversed[0] == c && reversed[1] == d && reversed[2] == m);

    // Walking empties the walk.
    count := 0;
    for commits(*walk) count += 1;
    expect_equal(count, 0);

    missing, _ := parse_oid("2222222222222222222222222222222222222222");
    expect(push(*walk, missing).code != .OK, "pushed a missing commit");
} @test

// Files changed, added, deleted and staged, as `git status --porcelain` would list them.
status_follows_edits :: (t: *Test) {
    repo := new_repository(t, "status");
    defer close(*repo);
    write_file(t, repo, "keep.txt", "keep\n");
    write_file(t, repo, "change.txt", "before\n");
    write_file(t, repo, "remove.txt", "remove me\n");
    write_file(t, repo, "dir/inner.txt", "inner\n");
    commit_all(t, repo, "Start\n");

    entries, error := status(repo);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(entries.count, 0);
    free_status(*entries);

    write_file(t, repo, "change.txt", "after\n");
    file_delete(tprint("%remove.txt", workdir(repo)));
    write_file(t, repo, "new.txt", "new\n");
    write_file(t, repo, "staged.txt", "staged\n");
    index: Git_Index;
    index, error = open_index(repo);
    defer close(*index);
    expect_equal(add_path(*index, "staged.txt").code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);

    entries, error = status(repo);
    defer free_status(*entries);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(entries.count, 4);
    if entries.count == 4 {
        // Sorted by path.
        expect(entries[0].path == "change.txt" && entries[0].status == .WT_MODIFIED, tprint("%", entries[0]));
        expect(entries[1].path == "new.txt" && entries[1].status == .WT_NEW, tprint("%", entries[1]));
        expect(entries[2].path == "remove.txt" && entries[2].status == .WT_DELETED, tprint("%", entries[2]));
        expect(entries[3].path == "staged.txt" && entries[3].status == .INDEX_NEW, tprint("%", entries[3]));
    }
    untracked_too, without_error := status(repo, .{ include_untracked = false });
    defer free_status(*untracked_too);
    expect_equal(untracked_too.count, 3);

    one, one_error := file_status(repo, "change.txt");
    expect(one_error.code == .OK && one == .WT_MODIFIED);
    clean:, one_error = file_status(repo, "keep.txt");
    expect(one_error.code == .OK && clean == 0);
    _, one_error = file_status(repo, "never-existed.txt");
    expect_equal(one_error.code, Git_Error_Code.NOT_FOUND);

    // Staging the change and the deletion moves them to the index side.
    expect_equal(add_path(*index, "change.txt").code, Git_Error_Code.OK);
    expect_equal(remove_path(*index, "remove.txt").code, Git_Error_Code.OK);
    write(*index);
    changed:, one_error = file_status(repo, "change.txt");
    expect(changed == .INDEX_MODIFIED);
    removed:, one_error = file_status(repo, "remove.txt");
    expect(removed == .INDEX_DELETED);
} @test

// The index's tree is the tree Git would write for the same files.
index_writes_trees :: (t: *Test) {
    repo := new_repository(t, "index");
    defer close(*repo);
    write_file(t, repo, "b.txt", "bee\n");
    write_file(t, repo, "a.txt", "ay\n");
    write_file(t, repo, "src/main.c", "int main(void) { return 0; }\n");

    index, error := open_index(repo);
    defer close(*index);
    expect_equal(entry_count(index), 0);
    expect_equal(add_all(*index).code, Git_Error_Code.OK);
    expect_equal(entry_count(index), 3);
    expect(!has_conflicts(index));
    paths: [..] string;
    paths.allocator = temp;
    for entries(index) {
        array_add(*paths, copy_string(it.path,, temp));
        expect_equal(it.stage, 0);
        expect_equal(it.mode, Git_File_Mode.BLOB);
        expect_equal(it_index, paths.count - 1);
        if it.path == "a.txt" expect(to_hex(it.id) == git_object_hex("blob", "ay\n") && it.file_size == 3);
    }
    expect(paths.count == 3 && paths[0] == "a.txt" && paths[1] == "b.txt" && paths[2] == "src/main.c");

    tree, tree_error := write_tree(*index);
    expect_equal(tree_error.code, Git_Error_Code.OK);
    src := git_object_hex("tree", tree_content(.["100644", "main.c", git_object_hex("blob", "int main(void) { return 0; }\n")]));
    top := tree_content(.["100644", "a.txt", git_object_hex("blob", "ay\n")], .["100644", "b.txt", git_object_hex("blob", "bee\n")], .["40000", "src", src]);
    expect_equal(to_hex(tree), git_object_hex("tree", top));

    // Data staged with no file behind it, as in a bare repository.
    expect_equal(add_data(*index, "virtual.txt", "virtual\n").code, Git_Error_Code.OK);
    expect_equal(add_data(*index, "run.sh", "#!/bin/sh\n", .BLOB_EXECUTABLE).code, Git_Error_Code.OK);
    with_data:, tree_error = write_tree(*index);
    built: Git_Tree;
    built, error = lookup_tree(repo, with_data);
    defer close(*built);
    entry, found := find_entry(built, "run.sh");
    expect(found && entry.mode == .BLOB_EXECUTABLE && to_hex(entry.id) == git_object_hex("blob", "#!/bin/sh\n"));
    _, found = find_entry(built, "virtual.txt");
    expect(found);

    expect(add_path(*index, "missing.txt").code != .OK, "staged a missing file");

    // Reading a tree back replaces what's staged.
    first: Git_Tree;
    first, error = lookup_tree(repo, tree);
    defer close(*first);
    expect_equal(read_tree(*index, first).code, Git_Error_Code.OK);
    expect_equal(entry_count(index), 3);
} @test

// Unequal counts, so swapped insertions and deletions show: a.txt loses one line and gains four, gone.txt loses two,
// new.txt gains three. 7 insertions and 3 deletions in 3 files, which `git diff --numstat` must also give, file by file.
diff_stats_match_git_numstat :: (t: *Test) {
    isolate_config(t);
    repo, path := new_repository(t, "diff-stats");
    defer close(*repo);
    write_file(t, repo, "a.txt", "1\n2\n3\n4\n5\n6\n");
    write_file(t, repo, "gone.txt", "bye\nnow\n");
    first := commit_all(t, repo, "First\n");
    write_file(t, repo, "a.txt", "1\n2\nx\ny\nz\n4\n5\n6\nw\n");
    file_delete(tprint("%gone.txt", workdir(repo)));
    write_file(t, repo, "new.txt", "p\nq\nr\n");
    second := commit_all(t, repo, "Second\n");

    c1 := lookup_commit(repo, first);
    defer close(*c1);
    c2 := lookup_commit(repo, second);
    defer close(*c2);
    t1 := lookup_tree(repo, tree_id(c1));
    defer close(*t1);
    t2 := lookup_tree(repo, tree_id(c2));
    defer close(*t2);
    diff, error := diff_trees(repo, t1, t2);
    defer close(*diff);
    expect_equal(error.code, Git_Error_Code.OK);
    stats, stats_error := diff_stats(diff);
    expect_equal(stats_error.code, Git_Error_Code.OK);
    expect_equal(stats.files_changed, 3);
    expect_equal(stats.insertions, 7);
    expect_equal(stats.deletions, 3);

    if !have_git() skip(t, "git isn't installed: the known counts held, but there's nothing to compare with");
    // "<added>\t<deleted>\t<path>" a file.
    output := run_git(t, path, "diff", "--numstat", to_hex(first), to_hex(second));
    expect_equal(output, "4\t1\ta.txt\n0\t2\tgone.txt\n3\t0\tnew.txt\n");
    added, deleted, files := 0, 0, 0;
    for line: split(trim(output), "\n",, temp) {
        fields := split(line, "\t",, temp);
        if fields.count != 3 continue;
        added += string_to_int(fields[0]);
        deleted += string_to_int(fields[1]);
        files += 1;
    }
    expect_equal(stats.files_changed, files);
    expect_equal(stats.insertions, added);
    expect_equal(stats.deletions, deleted);
} @test

// A known change, compared with the patch `git diff` prints for it.
diffs_give_patch_text :: (t: *Test) {
    repo := new_repository(t, "diff");
    defer close(*repo);
    write_file(t, repo, "a.txt", "one\ntwo\nthree\n");
    write_file(t, repo, "gone.txt", "bye\n");
    first := commit_all(t, repo, "First\n");
    write_file(t, repo, "a.txt", "one\n2\nthree\n");
    file_delete(tprint("%gone.txt", workdir(repo)));
    write_file(t, repo, "new.txt", "hi\n");
    second := commit_all(t, repo, "Second\n");

    c1, e1 := lookup_commit(repo, first);
    defer close(*c1);
    c2, e2 := lookup_commit(repo, second);
    defer close(*c2);
    t1, e3 := lookup_tree(repo, tree_id(c1));
    defer close(*t1);
    t2, e4 := lookup_tree(repo, tree_id(c2));
    defer close(*t2);

    diff, error := diff_trees(repo, t1, t2);
    defer close(*diff);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(delta_count(diff), 3);

    old_a := git_object_hex("blob", "one\ntwo\nthree\n");
    new_a := git_object_hex("blob", "one\n2\nthree\n");
    gone := git_object_hex("blob", "bye\n");
    new_file := git_object_hex("blob", "hi\n");
    statuses: [..] Git_Delta_Status;
    statuses.allocator = temp;
    for deltas(diff) {
        array_add(*statuses, it.status);
        expect_equal(it_index, statuses.count - 1);
        if it.new_path == "a.txt" {
            expect(it.status == .MODIFIED && to_hex(it.old_id) == old_a && to_hex(it.new_id) == new_a);
            expect(it.old_mode == .BLOB && it.new_mode == .BLOB && it.binary == .UNKNOWN);
        }
        if it.old_path == "gone.txt" expect(it.status == .DELETED && is_zero(it.new_id) && to_hex(it.old_id) == gone);
        if it.new_path == "new.txt" expect(it.status == .ADDED && is_zero(it.old_id));
    }
    expect(statuses.count == 3 && statuses[0] == .MODIFIED && statuses[1] == .DELETED && statuses[2] == .ADDED);

    // What `git diff <first> <second>` prints: abbreviated IDs of seven digits.
    expected := tprint(#string END
diff --git a/a.txt b/a.txt
index %1..%2 100644
--- a/a.txt
+++ b/a.txt
@@ -1,3 +1,3 @@
 one
-two
+2
 three
diff --git a/gone.txt b/gone.txt
deleted file mode 100644
index %3..0000000
--- a/gone.txt
+++ /dev/null
@@ -1 +0,0 @@
-bye
diff --git a/new.txt b/new.txt
new file mode 100644
index 0000000..%4
--- /dev/null
+++ b/new.txt
@@ -0,0 +1 @@
+hi
END, slice(old_a, 0, 7), slice(new_a, 0, 7), slice(gone, 0, 7), slice(new_file, 0, 7));
    text: string;
    text, error = patch_text(diff);
    defer free(text);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(text, expected);

    stats, stats_error := diff_stats(diff);
    expect(stats_error.code == .OK && stats.files_changed == 3 && stats.insertions == 2 && stats.deletions == 2, tprint("%", stats));

    // Only some paths, and no context.
    narrow, narrow_error := diff_trees(repo, t1, t2, .{ paths = .["a.txt"], context_lines = 0 });
    defer close(*narrow);
    narrow_text: string;
    narrow_text, narrow_error = patch_text(narrow);
    defer free(narrow_text);
    expect_equal(delta_count(narrow), 1);
    // The hunk header names the line above it, as git's default function-name rule does for text.
    expect(contains(narrow_text, "@@ -2 +2 @@ one\n-two\n+2\n") && !contains(narrow_text, "\n one\n"), narrow_text);

    // An empty tree on one side shows everything as added.
    everything, everything_error := diff_trees(repo, .{}, t2);
    defer close(*everything);
    added := 0;
    for deltas(everything) if it.status == .ADDED added += 1;
    expect_equal(added, 2);

    // Against the working tree: an unstaged edit and an untracked file.
    write_file(t, repo, "a.txt", "one\n2\n3\n");
    write_file(t, repo, "untracked.txt", "u\n");
    work, work_error := diff_index_to_workdir(repo);
    defer close(*work);
    expect_equal(delta_count(work), 1);
    for deltas(work) expect(it.new_path == "a.txt" && it.status == .MODIFIED, tprint("%", it));
    with_untracked, with_untracked_error := diff_tree_to_workdir(repo, t2, .{ include_untracked = true });
    defer close(*with_untracked);
    found_untracked := false;
    for deltas(with_untracked) if it.new_path == "untracked.txt" found_untracked = it.status == .UNTRACKED;
    expect(found_untracked);
    expect_equal(delta_count(with_untracked), 2);
    work_text: string;
    work_text, work_error = patch_text(work);
    defer free(work_text);
    expect(contains(work_text, "-three\n+3\n"), work_text);

    // Staged changes, as `git diff --cached` shows them.
    index, index_error := open_index(repo);
    defer close(*index);
    add_path(*index, "a.txt");
    write(*index);
    cached, cached_error := diff_tree_to_index(repo, t2);
    defer close(*cached);
    expect_equal(delta_count(cached), 1);

    // Renames are found when asked.
    expect(file_move(tprint("%new.txt", workdir(repo)), tprint("%renamed.txt", workdir(repo))));
    index_renamed, _ := open_index(repo);
    defer close(*index_renamed);
    add_all(*index_renamed);
    remove_path(*index_renamed, "new.txt");
    write(*index_renamed);
    renames, renames_error := diff_tree_to_index(repo, t2, .{ find_renames = true, paths = .["new.txt", "renamed.txt"] });
    defer close(*renames);
    renamed := false;
    for deltas(renames) if it.status == .RENAMED renamed = it.old_path == "new.txt" && it.new_path == "renamed.txt" && it.similarity == 100;
    expect(renamed);
} @test

checkout_moves_the_working_tree :: (t: *Test) {
    repo := new_repository(t, "checkout");
    defer close(*repo);
    write_file(t, repo, "f.txt", "first\n");
    first := commit_all(t, repo, "First\n");
    expect_equal(create_branch(repo, "old", first).code, Git_Error_Code.OK);
    write_file(t, repo, "f.txt", "second\n");
    write_file(t, repo, "added.txt", "added\n");
    second := commit_all(t, repo, "Second\n");

    path := tprint("%f.txt", workdir(repo));
    expect_equal(read_file(t, path), "second\n");

    // Safe checkout refuses to overwrite a local change.
    write_file(t, repo, "f.txt", "local edit\n");
    error := checkout_tree(repo, first);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect_equal(read_file(t, path), "local edit\n");

    // Forced, it goes back to the first commit's files.
    error = checkout_tree(repo, first, .{ strategy = .FORCE });
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(read_file(t, path), "first\n");
    expect(!file_exists(tprint("%added.txt", workdir(repo))), "a file of the later commit stayed");

    // checkout_head puts back HEAD's version of one path.
    error = checkout_head(repo, .{ strategy = .FORCE, paths = .["f.txt"] });
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(read_file(t, path), "second\n");

    error = checkout_head(repo, .{ strategy = .FORCE });
    expect(file_exists(tprint("%added.txt", workdir(repo))));

    // Switching branches moves HEAD too.
    error = checkout_branch(repo, "old");
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(read_file(t, path), "first\n");
    branch, _ := head_branch(repo);
    expect_equal(branch, "refs/heads/old");
    head, _ := head_id(repo);
    expect(head == first);
    expect_equal(checkout_branch(repo, "no-such-branch").code, Git_Error_Code.NOT_FOUND);

    // A dry run changes nothing.
    error = checkout_tree(repo, second, .{ strategy = .FORCE | .DRY_RUN });
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(read_file(t, path), "first\n");
} @test
