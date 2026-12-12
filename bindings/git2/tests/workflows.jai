// What real programs built on libgit2 do most, beyond the plumbing: a prompt's branch, upstream and counts; showing a
// diff hunk by hunk and staging part of one; unstaging; undoing; submodules; ignore rules; listing a remote. Results
// are worked out by hand from the text each test writes, and compared with `git` where it's installed.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";
Socket :: #import "Socket";
Thread :: #import "Thread";

TWELVE_LINES :: "one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\nnine\nten\neleven\ntwelve\n";
// Two hunks against TWELVE_LINES: line 2 changed, and line 11 deleted with a line added at the end.
TWELVE_EDITED :: "one\nTWO\nthree\nfour\nfive\nsix\nseven\neight\nnine\nten\ntwelve\nthirteen\n";

head_tree :: (t: *Test, repo: Git_Repository) -> Git_Tree {
    tree, error := lookup_tree(repo, resolve_revision(repo, "HEAD^{tree}"));
    expect_equal(error.code, Git_Error_Code.OK);
    return tree;
}

two_changes :: (t: *Test, name: string) -> Git_Repository, path: string, base: Git_Oid {
    repo, path := new_repository(t, name);
    write_file(t, repo, "f.txt", TWELVE_LINES);
    base := commit_all(t, repo, "Base\n");
    write_file(t, repo, "f.txt", TWELVE_EDITED);
    return repo, path, base;
}

// ---- Hunks and lines

a_patch_gives_each_hunk_and_line :: (t: *Test) {
    repo, _, _ := two_changes(t, "hunks");
    defer close(*repo);
    diff, error := diff_index_to_workdir(repo);
    defer close(*diff);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(delta_count(diff), 1);

    patch: Git_Patch;
    patch, error = open_patch(diff, 0);
    defer close(*patch);
    expect_equal(error.code, Git_Error_Code.OK);
    expect(!is_binary(patch));
    expect_equal(delta(patch).new_path, "f.txt");
    insertions, deletions := line_stats(patch);
    expect_equal(insertions, 2);
    expect_equal(deletions, 2);

    // The hunks and line numbers `git diff` prints for these two files, worked out by hand.
    Want :: struct { old_start: int; old_lines: int; new_start: int; new_lines: int; }
    want := Want.[.{ 1, 5, 1, 5 }, .{ 8, 5, 8, 5 }];
    seen := 0;
    text: String_Builder;
    for h: hunks(patch) {
        expect_equal(h.old_start, want[it_index].old_start);
        expect_equal(h.old_lines, want[it_index].old_lines);
        expect_equal(h.new_start, want[it_index].new_start);
        expect_equal(h.new_lines, want[it_index].new_lines);
        expect(begins_with(h.header, tprint("@@ -%,% +%,% @@", h.old_start, h.old_lines, h.new_start, h.new_lines)));
        expect_equal(h.line_count, 6);
        seen += 1;
        for l: lines(patch, it_index) {
            print_to_builder(*text, "%|%|%|%", cast(string) .[cast(u8) l.origin], l.old_line, l.new_line, l.content);
        }
    }
    expect_equal(seen, 2);
    expected := #string END
 |1|1|one
-|2|-1|two
+|-1|2|TWO
 |3|3|three
 |4|4|four
 |5|5|five
 |8|8|eight
 |9|9|nine
 |10|10|ten
-|11|-1|eleven
 |12|11|twelve
+|-1|12|thirteen
END;
    got := builder_to_string(*text,, temp);
    expect_equal(got, expected);
} @test

a_patch_outlives_its_diff_and_prints_as_git_does :: (t: *Test) {
    repo, path, _ := two_changes(t, "patch-text");
    defer close(*repo);
    diff, error := diff_index_to_workdir(repo);
    expect_equal(error.code, Git_Error_Code.OK);
    whole := patch_text(diff);
    defer free(whole);
    patch: Git_Patch;
    patch, error = open_patch(diff, 0);
    defer close(*patch);
    close(*diff);
    text := patch_text(patch);
    defer free(text);
    expect_equal(text, whole);
    if !have_git() skip(t, no_git(t));
    output := run_git(t, path, "diff", "--no-color", "--abbrev=7");
    expect_equal(text, output);
} @test

bad_patch_indexes_fail :: (t: *Test) {
    repo, _, _ := two_changes(t, "patch-index");
    defer close(*repo);
    diff := diff_index_to_workdir(repo);
    defer close(*diff);
    patch, error := open_patch(diff, 1);
    close(*patch);
    expect_equal(error.code, Git_Error_Code.INVALID);
    patch, error = open_patch(diff, -1);
    close(*patch);
    expect_equal(error.code, Git_Error_Code.INVALID);
    empty: Git_Diff;
    patch, error = open_patch(empty, 0);
    expect_equal(error.code, Git_Error_Code.INVALID);
    zero: Git_Patch;
    for hunks(zero) expect(false, "a zero patch has no hunks");
    for lines(zero, 0) expect(false, "a zero patch has no lines");
    patch, error = open_patch(diff, 0);
    defer close(*patch);
    for lines(patch, 2) expect(false, "this patch has no third hunk");
} @test

// A diff alone doesn't read files, so whether one is binary isn't known until something does.
binary_state_is_unknown_until_read :: (t: *Test) {
    repo, _ := new_repository(t, "binary");
    defer close(*repo);
    write_file(t, repo, "t.txt", "text\n");
    base := commit_all(t, repo, "Base\n");
    write_file(t, repo, "b.dat", "a\0b\n");
    write_file(t, repo, "t.txt", "more text\n");
    index, error := open_index(repo);
    defer close(*index);
    expect_equal(add_path(*index, "b.dat").code, Git_Error_Code.OK);
    expect_equal(add_path(*index, "t.txt").code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    tree := head_tree(t, repo);
    defer close(*tree);

    diff: Git_Diff;
    diff, error = diff_tree_to_index(repo, tree);
    defer close(*diff);
    expect_equal(error.code, Git_Error_Code.OK);
    for deltas(diff) expect_equal(it.binary, Git_Binary_State.UNKNOWN);

    // b.dat sorts first.
    binary, text: Git_Patch;
    binary, error = open_patch(diff, 0);
    defer close(*binary);
    expect_equal(error.code, Git_Error_Code.OK);
    text, error = open_patch(diff, 1);
    defer close(*text);
    expect(is_binary(binary));
    expect(!is_binary(text));
    expect_equal(delta(binary).new_path, "b.dat");
    for hunks(binary) expect(false, "a binary file has no hunks");
    for deltas(diff) {
        expect_equal(it.binary, ifx it.new_path == "b.dat" then Git_Binary_State.BINARY else Git_Binary_State.TEXT);
    }
} @test

diff_text_needs_no_repository :: (t: *Test) {
    patch, error := diff_text("one\ntwo\n", "one\n2\nno newline", "old.txt", "new.txt");
    defer close(*patch);
    expect_equal(error.code, Git_Error_Code.OK);
    added, removed := line_stats(patch);
    expect_equal(added, 2);
    expect_equal(removed, 1);
    text := patch_text(patch);
    defer free(text);
    expected := tprint(#string END
diff --git a/old.txt b/new.txt
index %..% 100644
--- a/old.txt
+++ b/new.txt
@@ -1,2 +1,3 @@
 one
-two
+2
+no newline
\ No newline at end of file
END, to_hex(blob_id("one\ntwo\n"), 7), to_hex(blob_id("one\n2\nno newline"), 7));
    expect_equal(text, expected);
    origins: [..] Git_Line_Origin;
    origins.allocator = temp;
    for lines(patch, 0) array_add(*origins, it.origin);
    expect_equal(origins.count, 5);
    expect(origins[0] == .CONTEXT && origins[1] == .DELETION && origins[2] == .ADDITION && origins[3] == .ADDITION && origins[4] == .DEL_EOFNL);
} @test

// ---- Staging part of a change

staging_one_hunk_leaves_the_other_unstaged :: (t: *Test) {
    repo, path, _ := two_changes(t, "stage-hunk");
    defer close(*repo);
    diff, error := diff_index_to_workdir(repo, .{ paths = .["f.txt"] });
    defer close(*diff);
    expect_equal(error.code, Git_Error_Code.OK);
    error = apply(repo, diff, .INDEX, .{ only_hunks = .[1] });
    expect_equal(error.code, Git_Error_Code.OK);

    // The index now has the second change alone; the file on disk has both.
    want := "one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\nnine\nten\ntwelve\nthirteen\n";
    index, index_error := open_index(repo);
    defer close(*index);
    expect_equal(index_error.code, Git_Error_Code.OK);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    found := false;
    for entries(index) if it.path == "f.txt" {
        found = true;
        expect(it.id == blob_id(want), tprint("the index has % instead of the second change alone", to_hex(it.id)));
    }
    expect(found);
    expect_equal(read_file(t, tprint("%/f.txt", path)), TWELVE_EDITED);
    list := status(repo);
    defer free_status(*list);
    expect_equal(list.count, 1);
    expect_equal(list[0].status, Git_Status.INDEX_MODIFIED | .WT_MODIFIED);

    // And taking it back out, by the reverse of what's staged.
    tree := head_tree(t, repo);
    defer close(*tree);
    staged: Git_Diff;
    staged, error = diff_tree_to_index(repo, tree, .{ paths = .["f.txt"], reverse = true });
    defer close(*staged);
    expect_equal(error.code, Git_Error_Code.OK);
    error = apply(repo, staged, .INDEX);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    for entries(index) if it.path == "f.txt" expect(it.id == blob_id(TWELVE_LINES));
} @test

parsed_patches_apply_to_the_working_tree :: (t: *Test) {
    repo, path, _ := two_changes(t, "apply-text");
    defer close(*repo);
    write_file(t, repo, "f.txt", TWELVE_LINES);
    text := #string END
diff --git a/f.txt b/f.txt
--- a/f.txt
+++ b/f.txt
@@ -1,3 +1,3 @@
 one
-two
+deux
 three
END;
    with_deux := replace(TWELVE_LINES, "two", "deux",, temp);
    diff, error := parse_patch(text);
    defer close(*diff);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(apply(repo, diff, .WORKDIR).code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/f.txt", path)), with_deux);
    // Again: "two" is gone, so it can't fit, and nothing changes.
    expect_equal(apply(repo, diff, .WORKDIR).code, Git_Error_Code.APPLY_FAIL);
    expect_equal(read_file(t, tprint("%/f.txt", path)), with_deux);
    _, bad := parse_patch("this isn't a patch\n");
    expect_equal(bad.code, Git_Error_Code.NOT_FOUND);
} @test

// ---- Unstaging and resetting

unstage_undoes_add_and_keeps_the_file :: (t: *Test) {
    repo, path, base := two_changes(t, "unstage");
    defer close(*repo);
    write_file(t, repo, "new.txt", "new\n");
    index, error := open_index(repo);
    defer close(*index);
    expect_equal(add_path(*index, "f.txt").code, Git_Error_Code.OK);
    expect_equal(add_path(*index, "new.txt").code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);

    error = unstage(repo, .["f.txt", "new.txt"]);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    list := status(repo);
    defer free_status(*list);
    expect_equal(list.count, 2);
    expect_equal(list[0].path, "f.txt");
    expect_equal(list[0].status, Git_Status.WT_MODIFIED);
    expect_equal(list[1].path, "new.txt");
    expect_equal(list[1].status, Git_Status.WT_NEW);
    expect_equal(read_file(t, tprint("%/f.txt", path)), TWELVE_EDITED);
    expect_equal(unstage(repo, .[]).code, Git_Error_Code.INVALID);
} @test

unstage_works_before_the_first_commit :: (t: *Test) {
    repo, _ := new_repository(t, "unstage-unborn");
    defer close(*repo);
    write_file(t, repo, "a.txt", "a\n");
    index := open_index(repo);
    defer close(*index);
    expect_equal(add_path(*index, "a.txt").code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    expect_equal(entry_count(index), 1);
    expect_equal(unstage(repo, .["a.txt"]).code, Git_Error_Code.OK);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    expect_equal(entry_count(index), 0);
} @test

reset_moves_the_branch_as_far_as_asked :: (t: *Test) {
    repo, path, base := two_changes(t, "reset");
    defer close(*repo);
    second := commit_all(t, repo, "Second\n");
    expect(head_id(repo) == second);

    // Soft: the branch moves; the second commit's change is left staged.
    expect_equal(reset(repo, base, .SOFT).code, Git_Error_Code.OK);
    expect(head_id(repo) == base);
    list := status(repo);
    expect_equal(list.count, 1);
    expect_equal(list[0].status, Git_Status.INDEX_MODIFIED);
    free_status(*list);

    // Mixed: left unstaged.
    expect_equal(reset(repo, base, .MIXED).code, Git_Error_Code.OK);
    list = status(repo);
    expect_equal(list.count, 1);
    expect_equal(list[0].status, Git_Status.WT_MODIFIED);
    free_status(*list);
    expect_equal(read_file(t, tprint("%/f.txt", path)), TWELVE_EDITED);

    // Hard: gone.
    expect_equal(reset(repo, base, .HARD).code, Git_Error_Code.OK);
    list = status(repo);
    expect_equal(list.count, 0);
    free_status(*list);
    expect_equal(read_file(t, tprint("%/f.txt", path)), TWELVE_LINES);

    // To a tag's commit, and not to a missing one.
    tag, tag_error := create_tag(repo, "v1", second, ADA, "One\n");
    expect_equal(tag_error.code, Git_Error_Code.OK);
    expect_equal(reset(repo, tag, .HARD).code, Git_Error_Code.OK);
    expect(head_id(repo) == second);
    missing := blob_id("no such object\n");
    expect_equal(reset(repo, missing, .HARD).code, Git_Error_Code.NOT_FOUND);
} @test

hard_reset_ends_a_merge :: (t: *Test) {
    repo, path, base := two_changes(t, "reset-merge");
    defer close(*repo);
    write_file(t, repo, "f.txt", TWELVE_LINES);
    make_branch(t, repo, "topic", base);
    switch_to(t, repo, "topic");
    write_file(t, repo, "f.txt", "theirs\n");
    commit_all(t, repo, "Theirs\n");
    switch_to(t, repo, "main");
    write_file(t, repo, "f.txt", "ours\n");
    ours := commit_all(t, repo, "Ours\n");
    expect_equal(merge(repo, "topic").code, Git_Error_Code.OK);
    expect_equal(repository_state(repo), Git_Repository_State.MERGE);
    expect_equal(reset(repo, ours, .HARD).code, Git_Error_Code.OK);
    expect_equal(repository_state(repo), Git_Repository_State.NONE);
    expect_equal(read_file(t, tprint("%/f.txt", path)), "ours\n");
    list := status(repo);
    defer free_status(*list);
    expect_equal(list.count, 0);
} @test

// The index isn't reloaded by itself: this is what a program that keeps a repository open sees when `git` runs.
read_sees_what_another_process_wrote :: (t: *Test) {
    repo, path := new_repository(t, "index-read");
    defer close(*repo);
    write_file(t, repo, "a.txt", "a\n");
    commit_all(t, repo, "Base\n");
    index := open_index(repo);
    defer close(*index);
    expect_equal(entry_count(index), 1);

    // Another handle on the same repository, as another process would be.
    other, other_error := open_repository(path);
    defer close(*other);
    expect_equal(other_error.code, Git_Error_Code.OK);
    other_index := open_index(other);
    defer close(*other_index);
    write_file(t, other, "b.txt", "b\n");
    expect_equal(add_path(*other_index, "b.txt").code, Git_Error_Code.OK);
    expect_equal(write(*other_index).code, Git_Error_Code.OK);

    expect_equal(entry_count(index), 1);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    expect_equal(entry_count(index), 2);

    // Unwritten changes go only when the file changed, or with force.
    expect_equal(add_data(*index, "c.txt", "c\n").code, Git_Error_Code.OK);
    expect_equal(entry_count(index), 3);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    expect_equal(entry_count(index), 3);
    expect_equal(read(*index, force = true).code, Git_Error_Code.OK);
    expect_equal(entry_count(index), 2);
    zero: Git_Index;
    expect_equal(read(*zero).code, Git_Error_Code.INVALID);
} @test

// ---- A prompt's questions

upstream_and_counts_are_a_prompts_numbers :: (t: *Test) {
    source, source_path := new_repository(t, "up-source");
    defer close(*source);
    write_file(t, source, "a.txt", "1\n");
    c1 := commit_all(t, source, "One\n");
    write_file(t, source, "a.txt", "2\n");
    c2 := commit_all(t, source, "Two\n");
    write_file(t, source, "a.txt", "3\n");
    c3 := commit_all(t, source, "Three\n");

    work_path := tprint("%-clone", source_path);
    repo, error := clone(file_url(source_path), work_path);
    defer close(*repo);
    expect_equal(error.code, Git_Error_Code.OK);

    head := head_branch(repo);
    expect_equal(head, "refs/heads/main");
    upstream, target, up_error := branch_upstream(repo, head);
    expect_equal(up_error.code, Git_Error_Code.OK);
    expect_equal(upstream, "refs/remotes/origin/main");
    expect(target == c3);
    upstream, target, up_error = branch_upstream(repo, "main");
    expect_equal(upstream, "refs/remotes/origin/main");

    ahead, behind, ab_error := ahead_behind(repo, c3, target);
    expect_equal(ab_error.code, Git_Error_Code.OK);
    expect_equal(ahead, 0);
    expect_equal(behind, 0);

    // One back from the remote's tip, and two commits of its own: diverged, +2 -1.
    expect_equal(reset(repo, c2, .HARD).code, Git_Error_Code.OK);
    write_file(t, repo, "a.txt", "local 1\n");
    commit_all(t, repo, "Local one\n");
    write_file(t, repo, "a.txt", "local 2\n");
    local := commit_all(t, repo, "Local two\n");
    ahead, behind, ab_error = ahead_behind(repo, local, target);
    expect_equal(ab_error.code, Git_Error_Code.OK);
    expect_equal(ahead, 2);
    expect_equal(behind, 1);

    make_branch(t, repo, "alone", local);
    _, _, none := branch_upstream(repo, "alone");
    expect_equal(none.code, Git_Error_Code.NOT_FOUND);
    expect_equal(set_branch_upstream(repo, "alone", "origin/main").code, Git_Error_Code.OK);
    upstream, _, up_error = branch_upstream(repo, "alone");
    expect_equal(up_error.code, Git_Error_Code.OK);
    expect_equal(upstream, "refs/remotes/origin/main");
    expect_equal(set_branch_upstream(repo, "refs/heads/alone", "").code, Git_Error_Code.OK);
    _, _, none = branch_upstream(repo, "alone");
    expect_equal(none.code, Git_Error_Code.NOT_FOUND);
    expect_equal(set_branch_upstream(repo, "alone", "origin/nope").code, Git_Error_Code.NOT_FOUND);
    _, _, none = branch_upstream(repo, "nope");
    expect_equal(none.code, Git_Error_Code.NOT_FOUND);

    if !have_git() skip(t, no_git(t));
    if have_git() {
        counts := run_git(t, work_path, "rev-list", "--left-right", "--count", "HEAD...origin/main");
        expect_equal(counts, "2\t1\n");
    }
} @test

renaming_a_branch_moves_head_and_its_upstream :: (t: *Test) {
    source, source_path := new_repository(t, "rename-source");
    defer close(*source);
    write_file(t, source, "a.txt", "1\n");
    c1 := commit_all(t, source, "One\n");
    repo, error := clone(file_url(source_path), tprint("%-clone", source_path));
    defer close(*repo);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(rename_branch(repo, "refs/heads/main", "trunk").code, Git_Error_Code.OK);
    expect_equal(head_branch(repo), "refs/heads/trunk");
    up := branch_upstream(repo, "trunk");
    expect_equal(up, "refs/remotes/origin/main");
    _, missing := reference_id(repo, "refs/heads/main");
    expect_equal(missing.code, Git_Error_Code.NOT_FOUND);

    make_branch(t, repo, "other", c1);
    expect_equal(rename_branch(repo, "other", "trunk").code, Git_Error_Code.EXISTS);
    expect_equal(rename_branch(repo, "nope", "x").code, Git_Error_Code.NOT_FOUND);
    expect_equal(rename_branch(repo, "other", "refs/heads/x").code, Git_Error_Code.INVALID);
} @test

branches_take_names_either_way_and_tags_as_targets :: (t: *Test) {
    repo, path := new_repository(t, "branch-names");
    defer close(*repo);
    write_file(t, repo, "a.txt", "1\n");
    c1 := commit_all(t, repo, "One\n");
    tag := create_tag(repo, "v1", c1, ADA, "One\n");
    expect(tag != c1);

    // A tag's ID comes down to its commit, as `git branch from-tag v1` does.
    expect_equal(create_branch(repo, "from-tag", tag).code, Git_Error_Code.OK);
    expect(reference_id(repo, "refs/heads/from-tag") == c1);

    // A full name is refused here, not made into refs/heads/refs/heads/x.
    expect_equal(create_branch(repo, "refs/heads/x", c1).code, Git_Error_Code.INVALID);
    _, junk := reference_id(repo, "refs/heads/refs/heads/x");
    expect_equal(junk.code, Git_Error_Code.NOT_FOUND);

    expect_equal(checkout_branch(repo, "refs/heads/from-tag").code, Git_Error_Code.OK);
    expect_equal(head_branch(repo), "refs/heads/from-tag");
    expect_equal(checkout_branch(repo, "main").code, Git_Error_Code.OK);
    expect_equal(delete_branch(repo, "refs/heads/from-tag").code, Git_Error_Code.OK);
    blob := write_blob(repo, "x\n");
    expect_equal(create_branch(repo, "from-blob", blob).code, Git_Error_Code.NOT_FOUND);
} @test

peeling_comes_down_to_the_commit :: (t: *Test) {
    repo, _ := new_repository(t, "peel");
    defer close(*repo);
    write_file(t, repo, "a.txt", "1\n");
    c1 := commit_all(t, repo, "One\n");
    tag := create_tag(repo, "v1", c1, ADA, "One\n");
    tag_of_tag := create_tag(repo, "v1-again", tag, ADA, "Again\n");
    blob := write_blob(repo, "x\n");
    blob_tag := create_tag(repo, "b", blob, ADA, "A blob\n");
    expect(peel_to_commit(repo, c1) == c1);
    expect(peel_to_commit(repo, tag) == c1);
    expect(peel_to_commit(repo, tag_of_tag) == c1);
    _, e1 := peel_to_commit(repo, blob);
    expect_equal(e1.code, Git_Error_Code.NOT_FOUND);
    _, e2 := peel_to_commit(repo, blob_tag);
    expect_equal(e2.code, Git_Error_Code.NOT_FOUND);
    _, e3 := peel_to_commit(repo, blob_id("no such object\n"));
    expect_equal(e3.code, Git_Error_Code.NOT_FOUND);
} @test

status_limits_to_paths_and_says_where_renames_came_from :: (t: *Test) {
    repo, _ := new_repository(t, "status-paths");
    defer close(*repo);
    text := "a file long enough to be seen as the same one after moving it\nwith several lines\nof text in it\n";
    write_file(t, repo, "old-name.txt", text);
    write_file(t, repo, "keep.txt", "keep\n");
    commit_all(t, repo, "Base\n");
    write_file(t, repo, "new-name.txt", text);
    write_file(t, repo, "keep.txt", "changed\n");
    file_delete(tprint("%old-name.txt", workdir(repo)));
    index := open_index(repo);
    defer close(*index);
    expect_equal(add_path(*index, "new-name.txt").code, Git_Error_Code.OK);
    expect_equal(remove_path(*index, "old-name.txt").code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);

    list := status(repo, .{ find_renames = true });
    defer free_status(*list);
    expect_equal(list.count, 2);
    expect_equal(list[0].path, "keep.txt");
    expect_equal(list[0].old_path, "");
    expect_equal(list[1].path, "new-name.txt");
    expect_equal(list[1].status, Git_Status.INDEX_RENAMED);
    expect_equal(list[1].old_path, "old-name.txt");

    only := status(repo, .{ paths = .["keep.txt"] });
    defer free_status(*only);
    expect_equal(only.count, 1);
    expect_equal(only[0].path, "keep.txt");
    expect_equal(only[0].status, Git_Status.WT_MODIFIED);
} @test

add_all_stages_deletions_as_git_add_does :: (t: *Test) {
    repo, path := new_repository(t, "add-all");
    defer close(*repo);
    write_file(t, repo, "gone.txt", "bye\n");
    write_file(t, repo, "kept.txt", "kept\n");
    commit_all(t, repo, "Base\n");
    file_delete(tprint("%gone.txt", workdir(repo)));
    index := open_index(repo);
    defer close(*index);
    expect_equal(add_all(*index).code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    list := status(repo);
    defer free_status(*list);
    expect_equal(list.count, 1);
    expect_equal(list[0].path, "gone.txt");
    expect_equal(list[0].status, Git_Status.INDEX_DELETED);
    // Removing what isn't there is no failure, as its doc says.
    expect_equal(remove_path(*index, "never-was.txt").code, Git_Error_Code.OK);
    // add_path of a deleted file does fail: the deletion goes through remove_path.
    expect_equal(add_path(*index, "gone.txt").code, Git_Error_Code.NOT_FOUND);
} @test

ignore_rules_answer_for_paths_that_dont_exist :: (t: *Test) {
    repo, path := new_repository(t, "ignored");
    defer close(*repo);
    write_file(t, repo, ".gitignore", "*.log\nbuild/\n!keep.log\n");
    Case :: struct { path: string; ignored: bool; }
    cases := Case.[
        .{ "a.log", true }, .{ "deep/down/a.log", true }, .{ "keep.log", false }, .{ "a.txt", false },
        .{ "build/", true }, .{ "build/x.o", true }, .{ "src/build/y.o", true },
    ];
    for cases {
        got, error := is_ignored(repo, it.path);
        expect_equal(error.code, Git_Error_Code.OK);
        expect(got == it.ignored, tprint("% should be %", it.path, it.ignored));
    }
    // add_path takes an ignored file, unlike `git add`, as its doc warns.
    write_file(t, repo, "x.log", "l\n");
    index := open_index(repo);
    defer close(*index);
    expect_equal(add_path(*index, "x.log").code, Git_Error_Code.OK);
    zero: Git_Repository;
    _, closed := is_ignored(zero, "a");
    expect_equal(closed.code, Git_Error_Code.INVALID);

    if !have_git() skip(t, no_git(t));
    for cases {
        _, ok := run_git(t, path, "check-ignore", "--no-index", "-q", it.path, expect_exit = ifx it.ignored then cast(s32) 0 else 1);
        expect(ok, tprint("git disagrees about %", it.path));
    }
} @test

// ---- Commits

default_signature_reads_the_configuration :: (t: *Test) {
    repo, path := new_repository(t, "default-sig");
    defer close(*repo);
    // `git`'s order: the environment over the configuration. This test's own may set either.
    env_author := environment_value("GIT_AUTHOR_NAME");
    env_author_email := environment_value("GIT_AUTHOR_EMAIL");
    env_committer := environment_value("GIT_COMMITTER_NAME");
    env_committer_email := environment_value("GIT_COMMITTER_EMAIL");
    if !env_author && !env_author_email && !env_committer && !env_committer_email && !environment_value("EMAIL") {
        _, _, unset := default_signature(repo);
        expect(unset.code == .NOT_FOUND, tprint("%", error_text(unset)));
    }
    config := open_config(repo, .LOCAL);
    defer close(*config);
    expect_equal(set_string(config, "user.name", "Config Name").code, Git_Error_Code.OK);
    expect_equal(set_string(config, "user.email", "config@example.com").code, Git_Error_Code.OK);
    author, committer, error := default_signature(repo);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(author.name, ifx env_author then env_author else "Config Name");
    expect_equal(committer.name, ifx env_committer then env_committer else "Config Name");
    expect_equal(committer.email, ifx env_committer_email then env_committer_email else "config@example.com");
    expect(author.time > 1700000000);
} @test

clean_message_does_what_git_commit_does :: (t: *Test) {
    got, error := clean_message("Merge branch 'topic'\n\n#Conflicts:\n#\tf.txt\n", strip_comments = true);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(got, "Merge branch 'topic'\n");
    got = clean_message("  Subject  \n\n\n\nBody   \n\n");
    expect_equal(got, "  Subject\n\nBody\n");
    got = clean_message("Keep\n;not this\n#this\n", strip_comments = true, comment_char = #char ";");
    expect_equal(got, "Keep\n#this\n");
} @test

body_is_the_message_below_the_summary :: (t: *Test) {
    repo, _ := new_repository(t, "body");
    defer close(*repo);
    write_file(t, repo, "a.txt", "1\n");
    one := commit_all(t, repo, "Subject only\n");
    write_file(t, repo, "a.txt", "2\n");
    two := commit_all(t, repo, "Subject\n\nFirst paragraph.\n\nSecond.\n");
    c1 := lookup_commit(repo, one);
    defer close(*c1);
    c2 := lookup_commit(repo, two);
    defer close(*c2);
    expect_equal(body(c1), "");
    expect_equal(body(c2), "First paragraph.\n\nSecond.");
    zero: Git_Commit;
    expect_equal(body(zero), "");
} @test

// ---- Walking

// main: base - m1 - merge(m1, t1) - m2; topic: base - t1.
branching_history :: (t: *Test, name: string) -> Git_Repository, path: string, base: Git_Oid, m1: Git_Oid, t1: Git_Oid, merged: Git_Oid, m2: Git_Oid {
    repo, path := new_repository(t, name);
    write_file(t, repo, "a.txt", "a\n");
    base := commit_all(t, repo, "Base\n");
    make_branch(t, repo, "topic", base);
    write_file(t, repo, "m.txt", "m\n");
    m1 := commit_all(t, repo, "M1\n");
    switch_to(t, repo, "topic");
    write_file(t, repo, "t.txt", "t\n");
    t1 := commit_all(t, repo, "T1\n");
    switch_to(t, repo, "main");
    expect_equal(merge(repo, "topic").code, Git_Error_Code.OK);
    index := open_index(repo);
    defer close(*index);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    tree := write_tree(*index);
    merged, error := create_commit(repo, "HEAD", ADA, ADA, "Merge\n", tree, .[m1, t1]);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(cleanup_state(repo).code, Git_Error_Code.OK);
    write_file(t, repo, "after.txt", "after\n");
    m2 := commit_all(t, repo, "M2\n");
    return repo, path, base, m1, t1, merged, m2;
}

walk_ids :: (walk: *Git_Revwalk) -> [] Git_Oid {
    ids: [..] Git_Oid;
    ids.allocator = temp;
    for commits(walk) array_add(*ids, it);
    return ids;
}

same_set :: (got: [] Git_Oid, want: [] Git_Oid) -> bool {
    if got.count != want.count return false;
    for w: want {
        found := false;
        for g: got if g == w found = true;
        if !found return false;
    }
    return true;
}

walks_follow_first_parents_globs_and_ranges :: (t: *Test) {
    repo, path, base, m1, t1, merged, m2 := branching_history(t, "walks");
    defer close(*repo);

    // --first-parent: t1 isn't on it.
    walk, error := open_revwalk(repo);
    defer close(*walk);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(first_parent_only(*walk).code, Git_Error_Code.OK);
    expect_equal(push(*walk, m2).code, Git_Error_Code.OK);
    expect(same_set(walk_ids(*walk), .[m2, merged, m1, base]));

    // topic..main.
    walk2 := open_revwalk(repo);
    defer close(*walk2);
    expect_equal(push_range(*walk2, "topic..main").code, Git_Error_Code.OK);
    expect(same_set(walk_ids(*walk2), .[m2, merged, m1]));
    walk3 := open_revwalk(repo);
    defer close(*walk3);
    expect(push_range(*walk3, "topic...main").code != .OK);

    // --all, with a branch off to one side and an annotated tag.
    make_branch(t, repo, "side", base);
    switch_to(t, repo, "side");
    write_file(t, repo, "s.txt", "s\n");
    side := commit_all(t, repo, "Side\n");
    switch_to(t, repo, "main");
    tag := create_tag(repo, "v1", side, ADA, "Tag\n");
    all := open_revwalk(repo);
    defer close(*all);
    expect_equal(push_glob(*all, "refs/*").code, Git_Error_Code.OK);
    expect(same_set(walk_ids(*all), .[m2, merged, m1, t1, base, side]));

    // Only the tags, then hiding them.
    tags_only := open_revwalk(repo);
    defer close(*tags_only);
    expect_equal(push_glob(*tags_only, "refs/tags/*").code, Git_Error_Code.OK);
    expect(same_set(walk_ids(*tags_only), .[side, base]));
    hidden := open_revwalk(repo);
    defer close(*hidden);
    expect_equal(push(*hidden, m2).code, Git_Error_Code.OK);
    expect_equal(hide_glob(*hidden, "refs/tags/*").code, Git_Error_Code.OK);
    expect(same_set(walk_ids(*hidden), .[m2, merged, m1, t1]));

    zero: Git_Revwalk;
    expect_equal(push_glob(*zero, "refs/*").code, Git_Error_Code.INVALID);
    expect_equal(first_parent_only(*zero).code, Git_Error_Code.INVALID);

    if !have_git() skip(t, no_git(t));
    if have_git() {
        lines_of :: (s: string) -> int {
            n := 0;
            for 0..s.count - 1 if s[it] == #char "\n" n += 1;
            return n;
        }
        expect_equal(lines_of(run_git(t, path, "rev-list", "--first-parent", "main")), 4);
        expect_equal(lines_of(run_git(t, path, "rev-list", "--all")), 6);
        expect_equal(lines_of(run_git(t, path, "rev-list", "topic..main")), 3);
    }
} @test

// ---- Undoing commits

cherry_pick_applies_and_leaves_the_commit_to_you :: (t: *Test) {
    repo, path := new_repository(t, "pick");
    defer close(*repo);
    write_file(t, repo, "a.txt", "1\n2\n3\n");
    base := commit_all(t, repo, "Base\n");
    make_branch(t, repo, "topic", base);
    switch_to(t, repo, "topic");
    write_file(t, repo, "picked.txt", "p\n");
    picked := commit_all(t, repo, "Pick me\n\nBecause.\n", sig = GRACE);
    switch_to(t, repo, "main");
    write_file(t, repo, "m.txt", "m\n");
    tip := commit_all(t, repo, "Tip\n");

    expect_equal(cherry_pick(repo, picked).code, Git_Error_Code.OK);
    expect_equal(repository_state(repo), Git_Repository_State.CHERRYPICK);
    expect_equal(read_file(t, tprint("%/picked.txt", path)), "p\n");
    expect_equal(merge_message(repo), "Pick me\n\nBecause.\n");
    index := open_index(repo);
    defer close(*index);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    tree := write_tree(*index);
    source := lookup_commit(repo, picked);
    defer close(*source);
    id, error := create_commit(repo, "HEAD", author(source), ADA, message(source), tree, .[tip]);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(cleanup_state(repo).code, Git_Error_Code.OK);
    expect_equal(repository_state(repo), Git_Repository_State.NONE);
    expect(head_id(repo) == id);
    // Revert the same: the file goes and its state is `.REVERT`.
    expect_equal(revert(repo, id).code, Git_Error_Code.OK);
    expect_equal(repository_state(repo), Git_Repository_State.REVERT);
    expect(!file_exists(tprint("%/picked.txt", path)));
    expect(begins_with(merge_message(repo), "Revert \"Pick me\"\n\nThis reverts commit "));
    expect(contains(merge_message(repo), to_hex(id)));
    expect_equal(cleanup_state(repo).code, Git_Error_Code.OK);
    expect_equal(cherry_pick(repo, blob_id("no such commit\n")).code, Git_Error_Code.NOT_FOUND);
    zero: Git_Repository;
    expect_equal(revert(zero, id).code, Git_Error_Code.INVALID);
} @test

cherry_pick_conflicts_like_a_merge :: (t: *Test) {
    repo, path := new_repository(t, "pick-conflict");
    defer close(*repo);
    write_file(t, repo, "a.txt", "base\n");
    base := commit_all(t, repo, "Base\n");
    make_branch(t, repo, "topic", base);
    switch_to(t, repo, "topic");
    write_file(t, repo, "a.txt", "theirs\n");
    theirs := commit_all(t, repo, "Theirs\n");
    switch_to(t, repo, "main");
    write_file(t, repo, "a.txt", "ours\n");
    commit_all(t, repo, "Ours\n");
    expect_equal(cherry_pick(repo, theirs).code, Git_Error_Code.OK);
    index := open_index(repo);
    defer close(*index);
    expect_equal(read(*index).code, Git_Error_Code.OK);
    expect(has_conflicts(index));
    count := 0;
    for conflicts(index) {
        count += 1;
        expect_equal(it.path, "a.txt");
        expect(it.ours.id == blob_id("ours\n") && it.theirs.id == blob_id("theirs\n") && it.ancestor.id == blob_id("base\n"));
    }
    expect_equal(count, 1);
    text := read_file(t, tprint("%/a.txt", path));
    expect(contains(text, "<<<<<<< ") && contains(text, "ours\n=======\ntheirs\n>>>>>>> "), tprint("got %", text));
} @test

merges_need_a_mainline :: (t: *Test) {
    repo, path, base, m1, t1, merged, m2 := branching_history(t, "mainline");
    defer close(*repo);
    no_line := revert(repo, merged);
    expect_equal(no_line.code, Git_Error_Code.ERROR);
    expect_equal(reset(repo, m2, .HARD).code, Git_Error_Code.OK);
    // Reverting the merge against main undoes what topic brought: t.txt.
    expect_equal(revert(repo, merged, .{ mainline = 1 }).code, Git_Error_Code.OK);
    expect(!file_exists(tprint("%/t.txt", path)));
    expect(file_exists(tprint("%/m.txt", path)));
} @test

// ---- Describing

describe_names_commits_after_tags :: (t: *Test) {
    repo, path := new_repository(t, "describe");
    defer close(*repo);
    write_file(t, repo, "a.txt", "1\n");
    c1 := commit_all(t, repo, "One\n");
    _, none := describe(repo);
    expect_equal(none.code, Git_Error_Code.NOT_FOUND);
    got := describe(repo, .{ fallback_to_id = true });
    expect_equal(got, to_hex(c1, 7));

    create_tag(repo, "v1.0", c1, ADA, "One\n");
    expect_equal(describe(repo), "v1.0");
    expect_equal(describe(repo, .{ long = true }), tprint("v1.0-0-g%", to_hex(c1, 7)));

    write_file(t, repo, "a.txt", "2\n");
    c2 := commit_all(t, repo, "Two\n");
    expect_equal(describe(repo), tprint("v1.0-1-g%", to_hex(c2, 7)));
    expect_equal(describe(repo, .{ abbrev = 10 }), tprint("v1.0-1-g%", to_hex(c2, 10)));
    expect_equal(describe(repo, .{ abbrev = 0 }), "v1.0");
    expect_equal(describe(repo, c1), "v1.0");

    create_lightweight_tag(repo, "light", c2);
    expect_equal(describe(repo), tprint("v1.0-1-g%", to_hex(c2, 7)));
    expect_equal(describe(repo, .{ strategy = .TAGS }), "light");
    expect_equal(describe(repo, c2, .{ pattern = "v*", strategy = .TAGS }), tprint("v1.0-1-g%", to_hex(c2, 7)));

    write_file(t, repo, "a.txt", "dirty\n");
    expect_equal(describe(repo, .{ dirty_suffix = "-dirty" }), tprint("v1.0-1-g%-dirty", to_hex(c2, 7)));


    if !have_git() skip(t, no_git(t));
    if have_git() {
        output := run_git(t, path, "describe", "--dirty=-dirty");
        expect_equal(output, tprint("v1.0-1-g%-dirty\n", to_hex(c2, 7)));
    }
} @test

// ---- Remotes

remotes_list_and_ls_remote_see_the_other_side :: (t: *Test) {
    source, source_path := new_repository(t, "ls-source");
    defer close(*source);
    write_file(t, source, "a.txt", "1\n");
    c1 := commit_all(t, source, "One\n");
    tag := create_tag(source, "v1", c1, ADA, "One\n");
    make_branch(t, source, "topic", c1);

    work_path := tprint("%-clone", source_path);
    repo, error := clone(file_url(source_path), work_path);
    defer close(*repo);
    expect_equal(error.code, Git_Error_Code.OK);
    other, create_error := create_remote(repo, "another", file_url(source_path));
    defer close(*other);
    expect_equal(create_error.code, Git_Error_Code.OK);
    names: [..] string;
    names.allocator = temp;
    for remotes(repo) array_add(*names, copy_string(it,, temp));
    expect_equal(names.count, 2);
    expect_equal(names[0], "another");
    expect_equal(names[1], "origin");

    // Through a named remote, and through a URL with no repository at all.
    remote := lookup_remote(repo, "origin");
    defer close(*remote);
    list: [..] Git_Remote_Reference;
    list, error = remote_references(*remote);
    defer free_remote_references(*list);
    expect_equal(error.code, Git_Error_Code.OK);
    check_list :: (t: *Test, list: [] Git_Remote_Reference, c1: Git_Oid, tag: Git_Oid) {
        found := 0;
        for list {
            if it.name == "HEAD" {
                expect(it.id == c1);
                expect_equal(it.symbolic_target, "refs/heads/main");
                found += 1;
            }
            if it.name == "refs/heads/main" { expect(it.id == c1); found += 1; }
            if it.name == "refs/heads/topic" { expect(it.id == c1); found += 1; }
            if it.name == "refs/tags/v1" { expect(it.id == tag); found += 1; }
            if it.name == "refs/tags/v1^{}" { expect(it.id == c1); found += 1; }
        }
        expect_equal(found, 5);
    }
    check_list(t, list, c1, tag);

    alone: Git_Remote;
    alone, error = anonymous_remote(file_url(source_path));
    defer close(*alone);
    expect_equal(error.code, Git_Error_Code.OK);
    second := remote_references(*alone);
    defer free_remote_references(*second);
    check_list(t, second, c1, tag);
    gone: Git_Remote;
    gone, error = anonymous_remote(tprint("%-nothing-here", file_url(source_path)));
    defer close(*gone);
    third: [..] Git_Remote_Reference;
    third, error = remote_references(*gone);
    expect(error.code != .OK);
    expect_equal(third.count, 0);
    zero: Git_Remote;
    _, closed := remote_references(*zero);
    expect_equal(closed.code, Git_Error_Code.INVALID);

    // Fetching by URL alone, into a reference named in the refspec.
    write_file(t, source, "a.txt", "2\n");
    c2 := commit_all(t, source, "Two\n");
    by_url: Git_Remote;
    by_url, error = anonymous_remote(repo, file_url(source_path));
    defer close(*by_url);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(fetch(*by_url, .["refs/heads/main:refs/incoming/main"]).code, Git_Error_Code.OK);
    expect(reference_id(repo, "refs/incoming/main") == c2);
} @test

a_mirror_gets_every_reference :: (t: *Test) {
    source, source_path := new_repository(t, "mirror-source");
    defer close(*source);
    write_file(t, source, "a.txt", "1\n");
    c1 := commit_all(t, source, "One\n");
    make_branch(t, source, "topic", c1);
    create_lightweight_tag(source, "v1", c1);

    // As the doc on Git_Remote says to, unlike a bare clone, whose branches go to refs/remotes/origin.
    mirror, error := init_repository(tprint("%-mirror.git", source_path), .{ bare = true });
    defer close(*mirror);
    expect_equal(error.code, Git_Error_Code.OK);
    remote: Git_Remote;
    remote, error = anonymous_remote(mirror, file_url(source_path));
    defer close(*remote);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(fetch(*remote, .["+refs/*:refs/*"]).code, Git_Error_Code.OK);
    expect(reference_id(mirror, "refs/heads/main") == c1);
    expect(reference_id(mirror, "refs/heads/topic") == c1);
    expect(reference_id(mirror, "refs/tags/v1") == c1);
    _, none := reference_id(mirror, "refs/remotes/origin/main");
    expect_equal(none.code, Git_Error_Code.NOT_FOUND);
} @test

// ---- Submodules

submodules_list_update_and_open :: (t: *Test) {
    lib, lib_path := new_repository(t, "sub-lib");
    defer close(*lib);
    write_file(t, lib, "lib.txt", "library\n");
    lib_commit := commit_all(t, lib, "Library\n");

    // A parent whose tree records it: a gitlink and a .gitmodules, written out by hand.
    repo, path := new_repository(t, "sub-parent");
    defer close(*repo);
    gitmodules := tprint("[submodule \"vendor-lib\"]\n\tpath = vendor/lib\n\turl = %\n\tbranch = main\n", file_url(lib_path));
    write_file(t, repo, ".gitmodules", gitmodules);
    index := open_index(repo);
    defer close(*index);
    expect_equal(add_path(*index, ".gitmodules").code, Git_Error_Code.OK);
    vendor, builder_error := make_tree_builder(repo);
    defer close(*vendor);
    expect_equal(builder_error.code, Git_Error_Code.OK);
    expect_equal(insert(*vendor, "lib", lib_commit, .COMMIT).code, Git_Error_Code.OK);
    vendor_tree := write_tree(*vendor);
    root, root_error := make_tree_builder(repo);
    defer close(*root);
    expect_equal(root_error.code, Git_Error_Code.OK);
    expect_equal(insert(*root, ".gitmodules", blob_id(gitmodules), .BLOB).code, Git_Error_Code.OK);
    expect_equal(insert(*root, "vendor", vendor_tree, .TREE).code, Git_Error_Code.OK);
    root_tree := write_tree(*root);
    expect_equal(write_object_ok(repo, gitmodules), true);
    commit, commit_error := create_commit(repo, "HEAD", ADA, ADA, "With a submodule\n", root_tree);
    expect_equal(commit_error.code, Git_Error_Code.OK);
    tree_handle := lookup_tree(repo, root_tree);
    defer close(*tree_handle);
    expect_equal(read_tree(*index, tree_handle).code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);

    // A checkout of this commit makes the submodule's folder, empty.
    expect_equal(checkout_head(repo, .{ strategy = .FORCE }).code, Git_Error_Code.OK);

    // Before it's cloned.
    count := 0;
    error: Git_Error;
    for s: submodules(repo, *error) {
        count += 1;
        expect_equal(s.name, "vendor-lib");
        expect_equal(s.path, "vendor/lib");
        expect_equal(s.url, file_url(lib_path));
        expect_equal(s.branch, "main");
        expect(s.head_id == lib_commit && s.index_id == lib_commit && is_zero(s.workdir_id));
        expect(s.status & .IN_HEAD && s.status & .IN_INDEX && s.status & .IN_CONFIG);
    }
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(count, 1);
    info, info_error := lookup_submodule(repo, "vendor-lib");
    expect_equal(info_error.code, Git_Error_Code.OK);
    expect(info.status & .WORKDIR_UNINITIALIZED != 0, tprint("status %", info.status));
    _, unopened := open_submodule(repo, "vendor-lib");
    expect(unopened.code != .OK);

    // Cloned and checked out, with progress reported.
    objects := 0;
    options: Git_Submodule_Update_Options;
    on_progress(*options.callbacks, *objects, (o: *int, p: Git_Transfer_Progress) -> bool {
        o.* = p.total_objects;
        return true;
    });
    expect_equal(update_submodule(repo, "vendor-lib", options).code, Git_Error_Code.OK);
    expect_equal(objects, 3); // A commit, a tree and a blob.
    expect_equal(read_file(t, tprint("%/vendor/lib/lib.txt", path)), "library\n");
    info, info_error = lookup_submodule(repo, "vendor-lib");
    expect_equal(info_error.code, Git_Error_Code.OK);
    expect(info.workdir_id == lib_commit);
    expect(!(info.status & .WORKDIR_UNINITIALIZED), tprint("status %", info.status));

    inner, inner_error := open_submodule(repo, "vendor-lib");
    defer close(*inner);
    expect_equal(inner_error.code, Git_Error_Code.OK);
    expect(head_id(inner) == lib_commit);

    // Changes inside it show up.
    write_file(t, inner, "lib.txt", "changed\n");
    info = lookup_submodule(repo, "vendor-lib");
    expect(info.status & .WORKDIR_WD_MODIFIED != 0, tprint("status %", info.status));

    _, missing := lookup_submodule(repo, "nope");
    expect_equal(missing.code, Git_Error_Code.NOT_FOUND);
    expect_equal(update_submodule(repo, "nope").code, Git_Error_Code.NOT_FOUND);
    zero: Git_Repository;
    zero_error: Git_Error;
    for submodules(zero, *zero_error) expect(false, "a zero repository has no submodules");
    expect_equal(zero_error.code, Git_Error_Code.INVALID);

    if !have_git() skip(t, no_git(t));
    if have_git() {
        output := run_git(t, path, "submodule", "status");
        expect(contains(output, to_hex(lib_commit)) && contains(output, "vendor/lib"), tprint("got %", output));
    }
} @test

write_object_ok :: (repo: Git_Repository, text: string) -> bool {
    id, error := write_blob(repo, text);
    return error.code == .OK;
}

// ---- A server refusing logins, on this computer

// Answers every request on 127.0.0.1 with 401, until told to stop. The credentials callback decides what happens next.
Refusing_Server :: struct {
    listener: Socket.Socket;
    address: Socket.sockaddr_in;
    port: int;
    requests: int;
    thread: Thread.Thread;
}

serve_refusals :: (thread: *Thread.Thread) -> s64 {
    server := cast(*Refusing_Server) thread.data;
    while true {
        peer, _ := Socket.accept(server.listener);
        if peer == Socket.INVALID_SOCKET break;
        defer Socket.close_and_reset(*peer);
        buffer: [4096] u8;
        got := Socket.recv(peer, buffer.data, buffer.count, cast(Socket.MSG) 0);
        if got <= 0 continue;
        request: string;
        request.data = buffer.data;
        request.count = got;
        if begins_with(request, "STOP") break;
        answer := "HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"test\"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        Socket.send(peer, answer.data, xx answer.count, cast(Socket.MSG) 0);
        server.requests += 1;
    }
    return 0;
}

start_refusing_server :: (server: *Refusing_Server) {
    Socket.socket_init();
    server.listener = Socket.socket(Socket.AF_INET, .SOCK_STREAM, .TCP);
    assert(server.listener != Socket.INVALID_SOCKET);
    assert(Socket.bind(server.listener, "127.0.0.1", 0) == 0);
    assert(Socket.listen(server.listener, 8) == 0);
    length: Socket.socklen_t = size_of(Socket.sockaddr_in);
    assert(Socket.getsockname(server.listener, cast(*Socket.sockaddr) *server.address, *length) == 0);
    server.port = cast(int) Socket.ntohs(server.address.sin_port);
    server.thread.data = server;
    assert(Thread.thread_init(*server.thread, serve_refusals));
    Thread.thread_start(*server.thread);
}

stop_refusing_server :: (server: *Refusing_Server) {
    client := Socket.socket(Socket.AF_INET, .SOCK_STREAM, .TCP);
    defer Socket.close_and_reset(*client);
    Socket.connect(client, cast(*Socket.sockaddr) *server.address, size_of(Socket.sockaddr_in));
    Socket.send(client, "STOP".data, 4, cast(Socket.MSG) 0);
    Thread.thread_is_done(*server.thread, -1);
    Thread.thread_deinit(*server.thread);
    Socket.close_and_reset(*server.listener);
}

giving_up_on_a_login_says_so :: (t: *Test) {
    pin_temp_dir(t);
    server: Refusing_Server;
    start_refusing_server(*server);
    defer stop_refusing_server(*server);
    url_text := tprint("http://127.0.0.1:%/r.git", server.port);

    Asked :: struct {
        attempts: int;
        url: string;
    }
    asked: Asked;
    options: Git_Clone_Options;
    on_credentials(*options.callbacks, *asked, (a: *Asked, request: Git_Credential_Request) -> Git_Credential {
        a.attempts = request.attempt;
        a.url = copy_string(request.url,, temp);
        if request.attempt > 1 return .{};
        return user_pass_credential("someone", "wrong");
    });
    repo, error := clone(url_text, tprint("%/clone", temp_dir(t)), options);
    close(*repo);
    expect_equal(error.code, Git_Error_Code.AUTH);
    expect_equal(asked.attempts, 2);
    expect_equal(asked.url, url_text);
    expect(contains(error.message, "git2.clone: the server refused the login, and the credentials callback gave up on request 2"), error.message);
    expect(!contains(error.message, "no callback set"), error.message);

    // Refusing at once, through a listing.
    remote: Git_Remote;
    remote, error = anonymous_remote(url_text);
    defer close(*remote);
    expect_equal(error.code, Git_Error_Code.OK);
    callbacks: Git_Remote_Callbacks;
    on_credentials(*callbacks, null, (user: *void, request: Git_Credential_Request) -> Git_Credential {
        return .{};
    });
    list: [..] Git_Remote_Reference;
    list, error = remote_references(*remote, callbacks);
    expect_equal(error.code, Git_Error_Code.AUTH);
    expect(contains(error.message, "the server asked for a login, and the credentials callback gave none"), error.message);
    free_remote_references(*list);

    // With no callback at all, it's libgit2's own answer, which WinHTTP's transport gives differently.
    second: Git_Repository;
    second, error = clone(url_text, tprint("%/clone-2", temp_dir(t)));
    close(*second);
    #if OS == .WINDOWS expect_equal(error.code, Git_Error_Code.ERROR);
    else expect_equal(error.code, Git_Error_Code.AUTH);
} @test

// ---- A symbolic link in the way of a forced checkout: never written through

// A repository with a.txt and d/f.txt, a commit adding fresh.txt, and a folder outside it that must stay as it is.
Link_Case :: struct {
    repo: Git_Repository;
    path: string;
    outside: string;
    outside_file: string;
    outside_folder: string;
    base: Git_Oid;
    tip: Git_Oid;
    links_work: bool;
}

OUTSIDE_TEXT :: "PRECIOUS\n";

link_case :: (t: *Test, name: string) -> Link_Case {
    pin_temp_dir(t);
    result: Link_Case;
    result.repo, result.path = new_repository(t, name);
    write_file(t, result.repo, "a.txt", "tracked\n");
    write_file(t, result.repo, "d/f.txt", "inner\n");
    result.base = commit_all(t, result.repo, "Base\n");
    write_file(t, result.repo, "fresh.txt", "fresh\n");
    result.tip = commit_all(t, result.repo, "Tip\n");
    result.outside = tprint("%/%-outside", temp_dir(t), name);
    make_directory_if_it_does_not_exist(tprint("%/folder", result.outside), recursive = true);
    result.outside_file = tprint("%/file.txt", result.outside);
    result.outside_folder = tprint("%/folder", result.outside);
    write_entire_file(result.outside_file, OUTSIDE_TEXT);
    write_entire_file(tprint("%/f.txt", result.outside_folder), OUTSIDE_TEXT);
    // Does this system make links at all? Windows may not, for this user.
    result.links_work = make_symlink(result.outside_file, tprint("%/probe", result.outside));
    return result;
}

replace_with_link :: (t: *Test, c: Link_Case, name: string, target: string, to_folder := false) {
    full := tprint("%/%", c.path, name);
    if file_exists(full) {
        if !file_delete(full) expect(delete_directory_tree(full), tprint("couldn't clear %", full));
    }
    expect(make_symlink(target, full, to_folder), tprint("couldn't link %", full));
}

delete_directory_tree :: (path: string) -> bool {
    for file_list(path, recursive = true,, temp) if !file_delete(it) return false;
    return delete_directory(path);
}

expect_outside_untouched :: (t: *Test, c: Link_Case, loc := #caller_location) {
    expect_equal(read_file(t, c.outside_file), OUTSIDE_TEXT);
    expect_equal(read_file(t, tprint("%/f.txt", c.outside_folder)), OUTSIDE_TEXT);
    names := file_list(c.outside_folder,, temp);
    expect_equal(names.count, 1);
}

expect_clean :: (t: *Test, repo: Git_Repository) {
    list := status(repo);
    defer free_status(*list);
    for list expect(false, tprint("% is % after a forced checkout", it.path, it.status));
}

a_link_to_a_folder_where_a_file_belongs_is_replaced :: (t: *Test) {
    c := link_case(t, "link-to-folder");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    replace_with_link(t, c, "a.txt", c.outside_folder, to_folder = true);
    error := reset(c.repo, c.tip, .HARD);
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), "tracked\n");
    expect_outside_untouched(t, c);
    expect_clean(t, c.repo);
} @test

links_stay_where_nothing_could_replace_them_safely :: (t: *Test) {
    c := link_case(t, "link-paths");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    replace_with_link(t, c, "a.txt", c.outside_file);
    write_file(t, c.repo, "fresh.txt", "edited\n");

    // A dry run changes nothing, and says nothing's wrong.
    error := checkout_head(c.repo, .{ strategy = .FORCE | .DRY_RUN });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), OUTSIDE_TEXT); // Still the link, read through.

    // `paths` doesn't narrow what's looked at, and nothing's replaced for a narrowed checkout, even if the link's named.
    for string.["fresh.txt", "*.txt", "a.txt", "./a.txt", "a.txt/"] {
        expect_equal(checkout_head(c.repo, .{ strategy = .FORCE, paths = .[it] }).code, Git_Error_Code.CONFLICT);
        expect_equal(read_file(t, tprint("%/a.txt", c.path)), OUTSIDE_TEXT);
    }
    // So would "only what exists".
    expect_equal(checkout_head(c.repo, .{ strategy = .FORCE | .UPDATE_ONLY }).code, Git_Error_Code.CONFLICT);
    expect_outside_untouched(t, c);

    // The whole tree: replaced.
    error = checkout_head(c.repo, .{ strategy = .FORCE });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), "tracked\n");

    // A folder above a path: refused, naming the link, whatever the paths.
    replace_with_link(t, c, "d", c.outside_folder, to_folder = true);
    error = checkout_head(c.repo, .{ strategy = .FORCE, paths = .["a.txt"] });
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect(contains(error.message, "symbolic link 'd'"), error.message);
    expect_outside_untouched(t, c);
} @test

stashing_over_a_link_writes_nothing_through_it :: (t: *Test) {
    c := link_case(t, "stash-link");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    replace_with_link(t, c, "a.txt", c.outside_file);
    id, error := stash_save(c.repo, ADA);
    expect(error.code == .OK, error_text(error));
    expect_outside_untouched(t, c);
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), "tracked\n");
    expect_clean(t, c.repo);
    expect(!is_zero(id));
    // And the stash has the link: popping it brings it back.
    expect_equal(stash_pop(c.repo).code, Git_Error_Code.OK);
    // With core.symlinks on, read through the link it brought back. Off, as on Windows by default, Git keeps a link as a
    // plain file holding its target's path, and that's what comes back.
    config := open_config(c.repo);
    defer close(*config);
    symlinks, symlinks_error := get_bool(config, "core.symlinks");
    if symlinks_error.code == .OK && !symlinks {
        // libgit2 stores a link's target with "/".
        expect_equal(read_file(t, tprint("%/a.txt", c.path)), replace(c.outside_file, "\\", "/",, temp));
    } else {
        expect_equal(read_file(t, tprint("%/a.txt", c.path)), OUTSIDE_TEXT);
    }
    expect_outside_untouched(t, c);

    // Keeping the index, and with new files, by the same route.
    expect_equal(reset(c.repo, c.tip, .HARD).code, Git_Error_Code.OK);
    replace_with_link(t, c, "a.txt", c.outside_file);
    write_file(t, c.repo, "new.txt", "new\n");
    _, error = stash_save(c.repo, ADA, .{ include_untracked = true });
    expect(error.code == .OK, error_text(error));
    expect_outside_untouched(t, c);
    expect(!file_exists(tprint("%/new.txt", c.path)));
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), "tracked\n");
} @test

aborting_a_rebase_over_a_link_writes_nothing_through_it :: (t: *Test) {
    c := link_case(t, "abort-link");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    make_branch(t, c.repo, "other", c.base);
    switch_to(t, c.repo, "other");
    write_file(t, c.repo, "o.txt", "o\n");
    commit_all(t, c.repo, "Other\n");
    switch_to(t, c.repo, "main");
    other := reference_id(c.repo, "refs/heads/other");
    rebase, error := start_rebase(c.repo, other);
    defer close(*rebase);
    expect(error.code == .OK, error_text(error));
    replace_with_link(t, c, "a.txt", c.outside_file);
    error = abort(*rebase);
    expect(error.code == .OK, error_text(error));
    expect_outside_untouched(t, c);
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), "tracked\n");
} @test

// Without force, a link in the way is a conflict. With it, what these will write isn't known beforehand: refused.
merge_family_never_writes_through_a_link :: (t: *Test) {
    c := link_case(t, "merge-family");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    make_branch(t, c.repo, "side", c.base);
    switch_to(t, c.repo, "side");
    write_file(t, c.repo, "a.txt", "side changed\n");
    write_file(t, c.repo, "d/f.txt", "side changed\n");
    side := commit_all(t, c.repo, "Side\n");
    switch_to(t, c.repo, "main");
    write_file(t, c.repo, "a.txt", "main changed\n");
    write_file(t, c.repo, "d/f.txt", "main changed\n");
    tip := commit_all(t, c.repo, "Main\n");
    replace_with_link(t, c, "a.txt", c.outside_file);
    replace_with_link(t, c, "d", c.outside_folder, to_folder = true);

    expect_equal(cherry_pick(c.repo, side).code, Git_Error_Code.CONFLICT);
    expect_equal(revert(c.repo, tip).code, Git_Error_Code.CONFLICT);
    expect_equal(merge(c.repo, side).code, Git_Error_Code.CONFLICT);
    expect_outside_untouched(t, c);

    forced := Git_Merge_Options.{ checkout = .{ strategy = .FORCE } };
    expect_equal(cherry_pick(c.repo, side, .{ merge = forced }).code, Git_Error_Code.CONFLICT);
    expect_equal(revert(c.repo, tip, .{ merge = forced }).code, Git_Error_Code.CONFLICT);
    expect_equal(merge(c.repo, side, forced).code, Git_Error_Code.CONFLICT);
    rebase, error := start_rebase(c.repo, side, .{ merge = forced });
    close(*rebase);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect_outside_untouched(t, c);
    expect_equal(repository_state(c.repo), Git_Repository_State.NONE);

    // Applying a patch to a link fails on its content, and over a new file's link it's a conflict.
    write_file(t, c.repo, "x", "");
    text := "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-main changed\n+patched\n";
    diff, parse_error := parse_patch(text);
    defer close(*diff);
    expect_equal(parse_error.code, Git_Error_Code.OK);
    expect_equal(apply(c.repo, diff, .WORKDIR).code, Git_Error_Code.CONFLICT);
    expect_equal(apply(c.repo, diff, .WORKDIR, .{ only_hunks = .[0] }).code, Git_Error_Code.CONFLICT);
    added := "diff --git a/n.txt b/n.txt\nnew file mode 100644\n--- /dev/null\n+++ b/n.txt\n@@ -0,0 +1 @@\n+new\n";
    expect(make_symlink(c.outside_file, tprint("%/n.txt", c.path)));
    new_file, new_error := parse_patch(added);
    defer close(*new_file);
    expect_equal(new_error.code, Git_Error_Code.OK);
    expect_equal(apply(c.repo, new_file, .WORKDIR).code, Git_Error_Code.CONFLICT);
    expect_outside_untouched(t, c);
} @test

// ---- Files and folders changing places

reset_refuses_rather_than_lose_a_file_to_a_new_folder :: (t: *Test) {
    repo, path := new_repository(t, "file-to-folder");
    defer close(*repo);
    write_file(t, repo, "d/i.txt", "inner\n");
    with_folder := commit_all(t, repo, "Folder\n");
    expect(delete_directory_tree(tprint("%/d", path)));
    write_file(t, repo, "d", "a file\n");
    with_file := commit_all(t, repo, "File\n");
    expect(file_delete(tprint("%/d", path)));
    write_file(t, repo, "d/u.txt", "precious\n");

    error := reset(repo, with_folder, .HARD);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect(contains(error.message, "d/u.txt"), error.message);
    expect_equal(read_file(t, tprint("%/d/u.txt", path)), "precious\n");
    expect(head_id(repo) == with_file);

    // With only what the target has there, it goes through.
    expect(file_delete(tprint("%/d/u.txt", path)));
    write_file(t, repo, "d/i.txt", "old copy\n");
    error = reset(repo, with_folder, .HARD);
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/d/i.txt", path)), "inner\n");
    expect_clean(t, repo);
} @test

reset_refuses_before_failing_on_a_folder_becoming_a_file :: (t: *Test) {
    repo, path := new_repository(t, "folder-to-file");
    defer close(*repo);
    write_file(t, repo, "d", "a file\n");
    with_file := commit_all(t, repo, "File\n");
    expect(file_delete(tprint("%/d", path)));
    write_file(t, repo, "d/i.txt", "inner\n");
    with_folder := commit_all(t, repo, "Folder\n");
    write_file(t, repo, "d/u.txt", "precious\n");

    // libgit2 alone removes d/i.txt, then fails to write d, leaving a mess: this changes nothing instead.
    error := reset(repo, with_file, .HARD);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect_equal(read_file(t, tprint("%/d/i.txt", path)), "inner\n");
    expect_equal(read_file(t, tprint("%/d/u.txt", path)), "precious\n");
    expect(head_id(repo) == with_folder);

    expect(file_delete(tprint("%/d/u.txt", path)));
    error = reset(repo, with_file, .HARD);
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/d", path)), "a file\n");
    expect_clean(t, repo);
} @test

// What its doc warns: this isn't `git merge --abort`.
hard_reset_loses_changes_a_merge_abort_keeps :: (t: *Test) {
    make :: (t: *Test, name: string) -> Git_Repository, string, Git_Oid {
        repo, path := new_repository(t, name);
        write_file(t, repo, "f.txt", "base\n");
        write_file(t, repo, "other.txt", "clean\n");
        base := commit_all(t, repo, "Base\n");
        make_branch(t, repo, "side", base);
        switch_to(t, repo, "side");
        write_file(t, repo, "f.txt", "theirs\n");
        commit_all(t, repo, "Theirs\n");
        switch_to(t, repo, "main");
        write_file(t, repo, "f.txt", "ours\n");
        ours := commit_all(t, repo, "Ours\n");
        write_file(t, repo, "other.txt", "dirty\n");
        return repo, path, ours;
    }
    repo, path, ours := make(t, "reset-not-abort");
    defer close(*repo);
    expect_equal(merge(repo, "side").code, Git_Error_Code.OK);
    expect_equal(reset(repo, ours, .HARD).code, Git_Error_Code.OK);
    expect_equal(repository_state(repo), Git_Repository_State.NONE);
    expect_equal(read_file(t, tprint("%/other.txt", path)), "clean\n");

    if !have_git() skip(t, no_git(t));
    other, other_path, _ := make(t, "real-abort");
    defer close(*other);
    run_git(t, other_path, "merge", "side", expect_exit = 1);
    run_git(t, other_path, "merge", "--abort");
    expect_equal(read_file(t, tprint("%/other.txt", other_path)), "dirty\n");
} @test

reset_records_orig_head :: (t: *Test) {
    repo, path, base := two_changes(t, "orig-head");
    defer close(*repo);
    second := commit_all(t, repo, "Second\n");
    expect_equal(reset(repo, base, .MIXED).code, Git_Error_Code.OK);
    expect(resolve_revision(repo, "ORIG_HEAD") == second);
    expect(trim_line(read_file(t, tprint("%.git/ORIG_HEAD", workdir(repo)))) == to_hex(second));
    if !have_git() skip(t, no_git(t));
    expect_equal(run_git(t, path, "rev-parse", "ORIG_HEAD"), tprint("%\n", to_hex(second)));
} @test

trim_line :: (s: string) -> string {
    result := s;
    while result.count && (result[result.count - 1] == #char "\n" || result[result.count - 1] == #char "\r") result.count -= 1;
    return result;
}

// ---- Choosing hunks

// del.txt deleted; f.txt with two hunks; new.txt added; b.dat a binary change.
four_kinds :: (t: *Test, name: string) -> Git_Repository, string {
    repo, path := new_repository(t, name);
    write_file(t, repo, "del.txt", "going\n");
    write_file(t, repo, "f.txt", TWELVE_LINES);
    write_file(t, repo, "b.dat", "a\0b\n");
    commit_all(t, repo, "Base\n");
    expect(file_delete(tprint("%/del.txt", path)));
    write_file(t, repo, "f.txt", TWELVE_EDITED);
    write_file(t, repo, "new.txt", "new\n");
    write_file(t, repo, "b.dat", "a\0c\n");
    return repo, path;
}

// Numbered through the whole diff: b.dat has none, del.txt's is 0, f.txt's are 1 and 2, new.txt's is 3.
FIRST_F_HUNK_ONLY :: "one\nTWO\nthree\nfour\nfive\nsix\nseven\neight\nnine\nten\neleven\ntwelve\n";

index_blob :: (repo: Git_Repository, path: string) -> Git_Oid, found: bool {
    index := open_index(repo);
    defer close(*index);
    read(*index, force = true);
    for entries(index) if it.path == path return it.id, true;
    return .{}, false;
}

staged_diff_with_all_kinds :: (t: *Test, repo: Git_Repository) -> Git_Diff {
    diff, error := diff_index_to_workdir(repo, .{ include_untracked = true, show_untracked_content = true });
    expect_equal(error.code, Git_Error_Code.OK);
    return diff;
}

chosen_hunks_touch_only_their_files :: (t: *Test) {
    repo, path := four_kinds(t, "hunks-index");
    defer close(*repo);
    diff := staged_diff_with_all_kinds(t, repo);
    defer close(*diff);
    expect_equal(apply(repo, diff, .INDEX, .{ only_hunks = .[1] }).code, Git_Error_Code.OK);

    // The first change in f.txt, which is hunk 1 only if del.txt's hunk is counted, and nothing else.
    id, found := index_blob(repo, "f.txt");
    expect(found && id == blob_id(FIRST_F_HUNK_ONLY), tprint("f.txt is % in the index", to_hex(id)));
    id, found = index_blob(repo, "del.txt");
    expect(found && id == blob_id("going\n"), "del.txt's deletion was staged");
    id, found = index_blob(repo, "b.dat");
    expect(found && id == blob_id("a\0b\n"), "b.dat's change was staged");
    _, found = index_blob(repo, "new.txt");
    expect(!found, "new.txt was staged");
    expect_equal(read_file(t, tprint("%/f.txt", path)), TWELVE_EDITED);
} @test

chosen_hunks_touch_only_their_files_in_the_working_tree :: (t: *Test) {
    repo, path := four_kinds(t, "hunks-workdir");
    defer close(*repo);
    text := #string END
diff --git a/del.txt b/del.txt
deleted file mode 100644
--- a/del.txt
+++ /dev/null
@@ -1 +0,0 @@
-going
diff --git a/f.txt b/f.txt
--- a/f.txt
+++ b/f.txt
@@ -1,3 +1,3 @@
 one
-two
+TWO
 three
@@ -10,3 +10,3 @@
 ten
-eleven
+ELEVEN
 twelve
diff --git a/new.txt b/new.txt
new file mode 100644
--- /dev/null
+++ b/new.txt
@@ -0,0 +1 @@
+added
diff --git a/mode.sh b/mode.sh
old mode 100644
new mode 100755
END;
    // Back to what the commit has.
    expect_equal(checkout_head(repo, .{ strategy = .FORCE | .REMOVE_UNTRACKED }).code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/del.txt", path)), "going\n");
    diff, error := parse_patch(text);
    defer close(*diff);
    expect_equal(error.code, Git_Error_Code.OK);

    // Hunk 1: f.txt's first.
    expect_equal(apply(repo, diff, .WORKDIR, .{ only_hunks = .[1] }).code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/f.txt", path)), replace(TWELVE_LINES, "two", "TWO",, temp));
    expect_equal(read_file(t, tprint("%/del.txt", path)), "going\n");
    expect(!file_exists(tprint("%/new.txt", path)), "the new file was made");
    expect_equal(checkout_head(repo, .{ strategy = .FORCE }).code, Git_Error_Code.OK);

    // Hunk 3: new.txt, whole, not empty.
    expect_equal(apply(repo, diff, .WORKDIR, .{ only_hunks = .[3] }).code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/new.txt", path)), "added\n");
    expect_equal(read_file(t, tprint("%/f.txt", path)), TWELVE_LINES);
    expect_equal(read_file(t, tprint("%/del.txt", path)), "going\n");
    expect_equal(checkout_head(repo, .{ strategy = .FORCE | .REMOVE_UNTRACKED }).code, Git_Error_Code.OK);

    // Hunk 0: del.txt goes, alone.
    expect_equal(apply(repo, diff, .WORKDIR, .{ only_hunks = .[0] }).code, Git_Error_Code.OK);
    expect(!file_exists(tprint("%/del.txt", path)), "del.txt should be gone");
    expect_equal(read_file(t, tprint("%/f.txt", path)), TWELVE_LINES);
    expect(!file_exists(tprint("%/new.txt", path)));
    expect_equal(checkout_head(repo, .{ strategy = .FORCE }).code, Git_Error_Code.OK);

    // No such hunk: refused, nothing changes.
    expect_equal(apply(repo, diff, .WORKDIR, .{ only_hunks = .[4] }).code, Git_Error_Code.INVALID);
    expect_equal(apply(repo, diff, .WORKDIR, .{ only_hunks = .[-1] }).code, Git_Error_Code.INVALID);
    expect_equal(read_file(t, tprint("%/del.txt", path)), "going\n");

    if !have_git() skip(t, no_git(t));
    // The same hunk given to `git apply`, as the one-hunk patch it is, gives the same file.
    one_hunk := "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1,3 +1,3 @@\n one\n-two\n+TWO\n three\n";
    patch_path := tprint("%/../one.patch", path);
    write_entire_file(patch_path, one_hunk);
    run_git(t, path, "apply", patch_path);
    expect_equal(read_file(t, tprint("%/f.txt", path)), replace(TWELVE_LINES, "two", "TWO",, temp));
} @test

// ---- Renames that would lose work

renaming_onto_the_checked_out_branch_is_refused :: (t: *Test) {
    repo, path := new_repository(t, "rename-force");
    defer close(*repo);
    write_file(t, repo, "a.txt", "1\n");
    one := commit_all(t, repo, "One\n");
    make_branch(t, repo, "topic", one);
    make_branch(t, repo, "other", one);
    write_file(t, repo, "a.txt", "2\n");
    two := commit_all(t, repo, "Two\n");

    // `git branch -M topic main` refuses; libgit2 alone moves main back and leaves a staged difference.
    error := rename_branch(repo, "topic", "main", force = true);
    expect_equal(error.code, Git_Error_Code.EXISTS);
    expect(head_id(repo) == two);
    expect(reference_id(repo, "refs/heads/topic") == one);
    expect_clean(t, repo);

    // Elsewhere, force does what it says, and without it there's no replacing.
    expect_equal(rename_branch(repo, "topic", "other").code, Git_Error_Code.EXISTS);
    expect(reference_id(repo, "refs/heads/topic") == one);
    expect_equal(rename_branch(repo, "topic", "other", force = true).code, Git_Error_Code.OK);
    _, gone := reference_id(repo, "refs/heads/topic");
    expect_equal(gone.code, Git_Error_Code.NOT_FOUND);
    expect(reference_id(repo, "refs/heads/other") == one);

    // Names `git` refuses.
    for string.["HEAD", "-x", "refs/heads/x", "refs/y", "a b"] {
        expect_equal(rename_branch(repo, "other", it).code, Git_Error_Code.INVALID);
    }
    expect_equal(create_branch(repo, "refs/y", one).code, Git_Error_Code.INVALID);
    expect(reference_id(repo, "refs/heads/other") == one);
} @test

// ---- Ignore rules, level by level

a_nested_ignore_file_beats_its_parents :: (t: *Test) {
    repo, path := new_repository(t, "ignore-nested");
    defer close(*repo);
    write_file(t, repo, ".gitignore", "*.log\n!top-only.log\n/rooted\nfoo/*\n!foo/keep\nbuild/\n**/deep/*.tmp\ndir/**/x\n\\#hash\n\\!bang\nsp\\ ace\n[ab]c.o\n?.q\n");
    write_file(t, repo, "a/.gitignore", "!important.log\nlocal.txt\n/anch\n");
    write_file(t, repo, "a/b/.gitignore", "*.log\n");
    write_file(t, repo, "reverse/.gitignore", "x.tmp\n");
    write_file(t, repo, ".git/info/exclude", "excluded.txt\n!a/nope\n/anchored-out\n");
    Case :: struct { path: string; ignored: bool; }
    cases := Case.[
        .{ "x.log", true }, .{ "top-only.log", false }, .{ "a/important.log", false }, .{ "a/other.log", true },
        .{ "a/b/important.log", true }, .{ "a/b/c/important.log", true },
        .{ "a/local.txt", true }, .{ "local.txt", false }, .{ "a/anch", true }, .{ "a/c/anch", false },
        .{ "rooted", true }, .{ "a/rooted", false }, .{ "foo/bar", true }, .{ "foo/keep", false }, .{ "foo/keep/x", false },
        .{ "foo/bar/baz", true }, .{ "build/", true }, .{ "build/x", true }, .{ "src/build/y", true }, .{ "build", false },
        .{ "n/deep/a.tmp", true }, .{ "deep/a.tmp", true }, .{ "n/deep/a.c", false },
        .{ "dir/x", true }, .{ "dir/1/2/x", true }, .{ "other/dir/x", false },
        .{ "#hash", true }, .{ "!bang", true }, .{ "sp ace", true }, .{ "ac.o", true }, .{ "cc.o", false }, .{ "z.q", true }, .{ "zz.q", false },
        .{ "excluded.txt", true }, .{ "a/excluded.txt", true },
    ];
    for cases {
        got, error := is_ignored(repo, it.path);
        expect_equal(error.code, Git_Error_Code.OK);
        expect(got == it.ignored, tprint("% should be %", it.path, it.ignored));
    }
    // The other way round: a parent's "!" doesn't beat a nested rule.
    write_file(t, repo, ".gitignore", "!x.tmp\n");
    got := is_ignored(repo, "reverse/x.tmp");
    expect(got, "a nested rule should beat the parent's negation");
    got = is_ignored(repo, "./anchored-out");
    expect(got, "./ should make no difference to .git/info/exclude");
    got = is_ignored(repo, "./reverse/x.tmp");
    expect(got, "./ should make no difference");
    got = is_ignored(repo, "other/x.tmp");
    expect(!got);
    write_file(t, repo, ".gitignore", "/rooted\n");
    got = is_ignored(repo, "./rooted");
    expect(got, "./ should make no difference to an anchored rule");

    if !have_git() skip(t, no_git(t));
    write_file(t, repo, ".gitignore", "*.log\n!top-only.log\n/rooted\nfoo/*\n!foo/keep\nbuild/\n**/deep/*.tmp\ndir/**/x\n\\#hash\n\\!bang\nsp\\ ace\n[ab]c.o\n?.q\n");
    for cases {
        _, ok := run_git(t, path, "check-ignore", "--no-index", "-q", "--", it.path, expect_exit = ifx it.ignored then cast(s32) 0 else 1);
        expect(ok, tprint("git disagrees about %", it.path));
    }
} @test

// ---- A commit's body, as `git log --format=%b`

bodies_are_found_as_git_finds_them :: (t: *Test) {
    repo, path := new_repository(t, "bodies");
    defer close(*repo);
    write_file(t, repo, "a.txt", "1\n");
    tree: Git_Oid;
    {
        index := open_index(repo);
        defer close(*index);
        expect_equal(add_all(*index).code, Git_Error_Code.OK);
        tree = write_tree(*index);
    }
    Case :: struct { message: string; body: string; }
    cases := Case.[
        .{ "one\n", "" },
        .{ "one", "" },
        .{ "one\n\nbody\n", "body" },
        .{ "one\ntwo\n\nbody\n", "body" },
        .{ "\n\none\n\nbody\n", "body" },
        .{ "one\n\n\n\nbody\n\n\n", "body" },
        .{ "one\r\n\r\nbody\r\n", "body" },
        .{ "one\n \t\nbody\n", "body" },
        .{ "one\n\n  indented\n  more\n", "  indented\n  more" },
        .{ "one\n\nb1\n\nb2\n", "b1\n\nb2" },
        .{ "one\n\n", "" },
        .{ "  \n\none\n\nbody\n", "body" },
    ];
    for cases {
        id, error := create_commit(repo, "", ADA, ADA, it.message, tree);
        expect_equal(error.code, Git_Error_Code.OK);
        commit := lookup_commit(repo, id);
        defer close(*commit);
        expect_equal(body(commit), it.body);
        if have_git() {
            shown := run_git(t, path, "log", "-1", "--format=%b", to_hex(id));
            while shown.count && (shown[shown.count - 1] == #char "\n" || shown[shown.count - 1] == #char "\r" || shown[shown.count - 1] == #char " ") shown.count -= 1;
            expect_equal(shown, it.body);
        }
    }
    if !have_git() skip(t, no_git(t));
} @test

// ---- A submodule's update setting, and local changes in it

submodule_with_commit :: (t: *Test, name: string) -> Git_Repository, path: string, lib: Git_Repository, lib_commit: Git_Oid {
    pin_temp_dir(t);
    lib, lib_path := new_repository(t, tprint("%-lib", name));
    write_file(t, lib, "lib.txt", "library\n");
    lib_commit := commit_all(t, lib, "Library\n");
    repo, path := new_repository(t, name);
    gitmodules := tprint("[submodule \"sub\"]\n\tpath = sub\n\turl = %\n", file_url(lib_path));
    write_file(t, repo, ".gitmodules", gitmodules);
    blob := write_blob(repo, gitmodules);
    root, root_error := make_tree_builder(repo);
    defer close(*root);
    expect_equal(root_error.code, Git_Error_Code.OK);
    expect_equal(insert(*root, ".gitmodules", blob, .BLOB).code, Git_Error_Code.OK);
    expect_equal(insert(*root, "sub", lib_commit, .COMMIT).code, Git_Error_Code.OK);
    tree := write_tree(*root);
    _, commit_error := create_commit(repo, "HEAD", ADA, ADA, "With a submodule\n", tree);
    expect_equal(commit_error.code, Git_Error_Code.OK);
    expect_equal(checkout_head(repo, .{ strategy = .FORCE }).code, Git_Error_Code.OK);
    return repo, path, lib, lib_commit;
}

update_setting_is_obeyed :: (t: *Test) {
    repo, path, lib, lib_commit := submodule_with_commit(t, "sub-none");
    defer close(*repo);
    defer close(*lib);
    config := open_config(repo, .LOCAL);
    defer close(*config);

    // .git/config says none: nothing's cloned, and that's not a failure, as `git` skips it.
    expect_equal(set_string(config, "submodule.sub.update", "none").code, Git_Error_Code.OK);
    expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.OK);
    expect(!file_exists(tprint("%/sub/lib.txt", path)), "update = none was ignored");

    // A way libgit2 can't update: refused, not done another way.
    for string.["rebase", "merge", "!echo"] {
        expect_equal(set_string(config, "submodule.sub.update", it).code, Git_Error_Code.OK);
        expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.NOT_SUPPORTED);
        expect(!file_exists(tprint("%/sub/lib.txt", path)));
    }

    // checkout does.
    expect_equal(set_string(config, "submodule.sub.update", "checkout").code, Git_Error_Code.OK);
    expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/sub/lib.txt", path)), "library\n");
} @test

update_setting_in_gitmodules_is_obeyed :: (t: *Test) {
    repo, path, lib, _ := submodule_with_commit(t, "sub-modules-none");
    defer close(*repo);
    defer close(*lib);
    write_file(t, repo, ".gitmodules", tprint("%\tupdate = none\n", read_file(t, tprint("%/.gitmodules", path))));
    expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.OK);
    expect(!file_exists(tprint("%/sub/lib.txt", path)), "update = none was ignored");
} @test

updating_a_submodule_keeps_local_changes :: (t: *Test) {
    repo, path, lib, first := submodule_with_commit(t, "sub-dirty");
    defer close(*repo);
    defer close(*lib);
    expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.OK);

    // The submodule moves on, the parent still records the first commit, and there's a local edit to the file that differs.
    write_file(t, lib, "lib.txt", "second\n");
    commit_all(t, lib, "Second\n");
    inner, error := open_submodule(repo, "sub");
    defer close(*inner);
    expect_equal(error.code, Git_Error_Code.OK);
    remote := lookup_remote(inner, "origin");
    defer close(*remote);
    expect_equal(fetch(*remote).code, Git_Error_Code.OK);
    expect_equal(reset(inner, reference_id(inner, "refs/remotes/origin/main"), .HARD).code, Git_Error_Code.OK);
    write_file(t, inner, "lib.txt", "local edit\n");

    expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.CONFLICT);
    expect_equal(read_file(t, tprint("%/sub/lib.txt", path)), "local edit\n");
} @test

forced_submodule_update_replaces_a_link :: (t: *Test) {
    repo, path, lib, first := submodule_with_commit(t, "sub-link");
    defer close(*repo);
    defer close(*lib);
    expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.OK);
    outside := tprint("%/sub-link-outside.txt", temp_dir(t));
    write_entire_file(outside, OUTSIDE_TEXT);
    expect(file_delete(tprint("%/sub/lib.txt", path)));
    if !make_symlink(outside, tprint("%/sub/lib.txt", path)) skip(t, no_links(t));
    // As `git submodule update --force`: the link goes, the file's back, and what it pointed to is as it was.
    error := update_submodule(repo, "sub", .{ checkout = .{ strategy = .FORCE } });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, outside), OUTSIDE_TEXT);
    expect_equal(read_file(t, tprint("%/sub/lib.txt", path)), "library\n");
} @test

// ---- Local changes survive a cherry-pick and a revert

picks_and_reverts_keep_local_changes :: (t: *Test) {
    repo, path := new_repository(t, "pick-dirty");
    defer close(*repo);
    write_file(t, repo, "a.txt", "1\n2\n3\n");
    base := commit_all(t, repo, "Base\n");
    make_branch(t, repo, "side", base);
    switch_to(t, repo, "side");
    write_file(t, repo, "a.txt", "1\nTWO\n3\n");
    side := commit_all(t, repo, "Side\n");
    switch_to(t, repo, "main");
    write_file(t, repo, "b.txt", "b\n");
    tip := commit_all(t, repo, "Tip\n");

    write_file(t, repo, "a.txt", "local\n");
    expect_equal(cherry_pick(repo, side).code, Git_Error_Code.CONFLICT);
    expect_equal(read_file(t, tprint("%/a.txt", path)), "local\n");
    expect_equal(repository_state(repo), Git_Repository_State.NONE);

    write_file(t, repo, "a.txt", "1\n2\n3\n");
    write_file(t, repo, "b.txt", "local b\n");
    expect_equal(revert(repo, tip).code, Git_Error_Code.CONFLICT);
    expect_equal(read_file(t, tprint("%/b.txt", path)), "local b\n");
    expect_equal(repository_state(repo), Git_Repository_State.NONE);

    // An unrelated local change stays through a pick that succeeds.
    write_file(t, repo, "b.txt", "b\n");
    write_file(t, repo, "c.txt", "c\n");
    index := open_index(repo);
    defer close(*index);
    expect_equal(add_path(*index, "c.txt").code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    expect_equal(unstage(repo, .["c.txt"]).code, Git_Error_Code.OK);
    expect_equal(cherry_pick(repo, side).code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/c.txt", path)), "c\n");
} @test

picking_a_merge_needs_a_mainline_too :: (t: *Test) {
    repo, path, base, m1, t1, merged, m2 := branching_history(t, "pick-mainline");
    defer close(*repo);
    expect_equal(reset(repo, base, .HARD).code, Git_Error_Code.OK);
    expect_equal(cherry_pick(repo, merged).code, Git_Error_Code.ERROR);
    expect(!file_exists(tprint("%/t.txt", path)));
    // Against main, a merge's change is what topic brought, t.txt; against topic, it's m.txt.
    expect_equal(cherry_pick(repo, merged, .{ mainline = 1 }).code, Git_Error_Code.OK);
    expect(file_exists(tprint("%/t.txt", path)));
    expect(!file_exists(tprint("%/m.txt", path)));
    expect_equal(reset(repo, base, .HARD).code, Git_Error_Code.OK);
    expect_equal(cherry_pick(repo, merged, .{ mainline = 2 }).code, Git_Error_Code.OK);
    expect(!file_exists(tprint("%/t.txt", path)));
    expect(file_exists(tprint("%/m.txt", path)));
} @test

// ---- Unstaging by "." and "./"

unstage_takes_dot_paths :: (t: *Test) {
    repo, path, _ := two_changes(t, "unstage-dot");
    defer close(*repo);
    write_file(t, repo, "new.txt", "new\n");
    staged_count :: (repo: Git_Repository) -> int {
        list := status(repo);
        defer free_status(*list);
        n := 0;
        for list if it.status & (.INDEX_NEW | .INDEX_MODIFIED) n += 1;
        return n;
    }
    stage :: (t: *Test, repo: Git_Repository) {
        index := open_index(repo);
        defer close(*index);
        expect_equal(add_all(*index).code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
    }
    stage(t, repo);
    expect_equal(staged_count(repo), 2);
    expect_equal(unstage(repo, .["./f.txt"]).code, Git_Error_Code.OK);
    expect_equal(staged_count(repo), 1);
    stage(t, repo);
    expect_equal(unstage(repo, .["."]).code, Git_Error_Code.OK);
    expect_equal(staged_count(repo), 0);
} @test

// ---- A tag as a side of a count; first parents in describe

ahead_and_behind_take_tags :: (t: *Test) {
    repo, _ := new_repository(t, "ab-tag");
    defer close(*repo);
    write_file(t, repo, "a.txt", "1\n");
    one := commit_all(t, repo, "One\n");
    tag := create_tag(repo, "v1", one, ADA, "One\n");
    write_file(t, repo, "a.txt", "2\n");
    two := commit_all(t, repo, "Two\n");
    ahead, behind, error := ahead_behind(repo, two, tag);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(ahead, 1);
    expect_equal(behind, 0);
    ahead, behind, error = ahead_behind(repo, tag, two);
    expect_equal(ahead, 0);
    expect_equal(behind, 1);
    blob := write_blob(repo, "x\n");
    _, _, error = ahead_behind(repo, blob, two);
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
} @test

describe_can_follow_first_parents :: (t: *Test) {
    repo, path, base, m1, t1, merged, m2 := branching_history(t, "describe-first-parent");
    defer close(*repo);
    create_tag(repo, "on-main", m1, ADA, "Main\n");
    create_tag(repo, "on-topic", t1, ADA, "Topic\n");
    // Both are one merge back from `merged`, but only m1 is on its first-parent line.
    first := describe(repo, merged, .{ first_parent = true, abbrev = 0 });
    expect_equal(first, "on-main");
    // t1 is newer on the other side: a walk of all parents may name either, and m2's distance is by commits counted.
    with_long := describe(repo, m2, .{ first_parent = true, long = true });
    expect_equal(with_long, tprint("on-main-2-g%", to_hex(m2, 7)));
    if !have_git() skip(t, no_git(t));
    output := run_git(t, path, "describe", "--first-parent", "--long", to_hex(m2));
    expect_equal(output, tprint("on-main-2-g%\n", to_hex(m2, 7)));
} @test


// ---- Each route's options really reach libgit2

pick_and_revert_leave_unrelated_tracked_changes_alone :: (t: *Test) {
    repo, path := new_repository(t, "pick-unrelated");
    defer close(*repo);
    write_file(t, repo, "a.txt", "1\n");
    write_file(t, repo, "other.txt", "clean\n");
    base := commit_all(t, repo, "Base\n");
    make_branch(t, repo, "side", base);
    switch_to(t, repo, "side");
    write_file(t, repo, "a.txt", "2\n");
    side := commit_all(t, repo, "Side\n");
    switch_to(t, repo, "main");
    write_file(t, repo, "b.txt", "b\n");
    tip := commit_all(t, repo, "Tip\n");

    write_file(t, repo, "other.txt", "dirty\n");
    expect_equal(cherry_pick(repo, side).code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/a.txt", path)), "2\n");
    expect_equal(read_file(t, tprint("%/other.txt", path)), "dirty\n");
    expect_equal(reset(repo, tip, .MIXED).code, Git_Error_Code.OK);
    write_file(t, repo, "a.txt", "1\n");
    expect_equal(revert(repo, tip).code, Git_Error_Code.OK);
    expect(!file_exists(tprint("%/b.txt", path)));
    expect_equal(read_file(t, tprint("%/other.txt", path)), "dirty\n");
} @test

picks_take_merge_options :: (t: *Test) {
    make :: (t: *Test, name: string) -> Git_Repository, string, Git_Oid, Git_Oid {
        repo, path := new_repository(t, name);
        write_file(t, repo, "a.txt", "base\n");
        base := commit_all(t, repo, "Base\n");
        make_branch(t, repo, "side", base);
        switch_to(t, repo, "side");
        write_file(t, repo, "a.txt", "theirs\n");
        side := commit_all(t, repo, "Theirs\n");
        switch_to(t, repo, "main");
        write_file(t, repo, "a.txt", "ours\n");
        tip := commit_all(t, repo, "Ours\n");
        return repo, path, side, tip;
    }
    repo, path, side, tip := make(t, "pick-favor");
    defer close(*repo);
    expect_equal(cherry_pick(repo, side, .{ merge = .{ favor = .OURS } }).code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/a.txt", path)), "ours\n");
    expect_equal(reset(repo, tip, .HARD).code, Git_Error_Code.OK);
    // A style set means a checkout strategy set: the conflict must still be allowed through, in that style.
    expect_equal(cherry_pick(repo, side, .{ merge = .{ conflict_style = .DIFF3 } }).code, Git_Error_Code.OK);
    expect(contains(read_file(t, tprint("%/a.txt", path)), "||||||| "), "not in diff3 style");
    expect_equal(reset(repo, tip, .HARD).code, Git_Error_Code.OK);

    // The same for a revert: reverting Ours' change where a later commit changed the same line.
    write_file(t, repo, "a.txt", "later\n");
    commit_all(t, repo, "Later\n");
    expect_equal(revert(repo, tip, .{ merge = .{ conflict_style = .DIFF3 } }).code, Git_Error_Code.OK);
    expect(contains(read_file(t, tprint("%/a.txt", path)), "||||||| "), "not in diff3 style");
} @test

// A pick's precheck catches a link at a path it changes, but not a folder's link above a file it adds.
forced_merges_refuse_for_a_link_above_a_new_file :: (t: *Test) {
    c := link_case(t, "force-parent");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    make_branch(t, c.repo, "side", c.tip);
    switch_to(t, c.repo, "side");
    write_file(t, c.repo, "d/added.txt", "added\n");
    side := commit_all(t, c.repo, "Adds in d\n");
    switch_to(t, c.repo, "main");
    write_file(t, c.repo, "d/extra.txt", "extra\n");
    with_extra := commit_all(t, c.repo, "Extra\n");
    expect(file_delete(tprint("%/d/extra.txt", c.path)));
    removal := commit_all(t, c.repo, "Removes extra\n");
    replace_with_link(t, c, "d", c.outside_folder, to_folder = true);

    forced := Git_Merge_Options.{ checkout = .{ strategy = .FORCE } };
    expect_equal(cherry_pick(c.repo, side, .{ merge = forced }).code, Git_Error_Code.CONFLICT);
    expect_outside_untouched(t, c);
    expect_equal(revert(c.repo, removal, .{ merge = forced }).code, Git_Error_Code.CONFLICT);
    expect_outside_untouched(t, c);
    expect_equal(merge(c.repo, side, forced).code, Git_Error_Code.CONFLICT);
    expect_outside_untouched(t, c);
    expect_equal(repository_state(c.repo), Git_Repository_State.NONE);
} @test

status_says_where_an_unstaged_rename_came_from :: (t: *Test) {
    repo, path := new_repository(t, "status-wt-rename");
    defer close(*repo);
    text := "a file long enough to be seen as the same one after moving it\nwith several lines\nof text in it\n";
    write_file(t, repo, "old.txt", text);
    commit_all(t, repo, "Base\n");
    expect(file_delete(tprint("%/old.txt", path)));
    write_file(t, repo, "moved.txt", text);
    list := status(repo, .{ find_renames = true });
    defer free_status(*list);
    expect_equal(list.count, 1);
    expect_equal(list[0].path, "moved.txt");
    expect_equal(list[0].status, Git_Status.WT_RENAMED);
    expect_equal(list[0].old_path, "old.txt");
} @test

apply_both_changes_both :: (t: *Test) {
    repo, path, _ := two_changes(t, "apply-both");
    defer close(*repo);
    diff := diff_index_to_workdir(repo);
    text := patch_text(diff);
    defer free(text);
    close(*diff);
    write_file(t, repo, "f.txt", TWELVE_LINES);
    parsed, error := parse_patch(text);
    defer close(*parsed);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(apply(repo, parsed, .BOTH).code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/f.txt", path)), TWELVE_EDITED);
    id, found := index_blob(repo, "f.txt");
    expect(found && id == blob_id(TWELVE_EDITED));
} @test

a_deleted_file_and_a_later_hunk_keep_their_numbers :: (t: *Test) {
    repo, path := four_kinds(t, "hunks-both-kinds");
    defer close(*repo);
    diff := staged_diff_with_all_kinds(t, repo);
    defer close(*diff);
    // 0 is del.txt's, 2 is f.txt's second, which libgit2 won't call anything for and must not lose count of.
    expect_equal(apply(repo, diff, .INDEX, .{ only_hunks = .[0, 2] }).code, Git_Error_Code.OK);
    _, found := index_blob(repo, "del.txt");
    expect(!found, "del.txt should be staged as deleted");
    id, f_found := index_blob(repo, "f.txt");
    want := "one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\nnine\nten\ntwelve\nthirteen\n";
    expect(f_found && id == blob_id(want), tprint("f.txt is % in the index", to_hex(id)));
} @test

line_origins_name_each_missing_newline :: (t: *Test) {
    origins_of :: (old: string, new: string) -> [] Git_Line_Origin {
        result: [..] Git_Line_Origin;
        result.allocator = temp;
        patch := diff_text(old, new);
        defer close(*patch);
        for lines(patch, 0) array_add(*result, it.origin);
        return result;
    }
    has :: (list: [] Git_Line_Origin, origin: Git_Line_Origin) -> bool {
        for list if it == origin return true;
        return false;
    }
    // Which line the marker follows is libgit2's business; which marker it is, is what `Git_Line_Origin` says.
    added := origins_of("one", "one\n");
    expect_equal(added.count, 3);
    expect(has(added, .DELETION) && has(added, .ADDITION) && has(added, .ADD_EOFNL) && !has(added, .DEL_EOFNL));
    removed := origins_of("one\n", "one");
    expect_equal(removed.count, 3);
    expect(has(removed, .DELETION) && has(removed, .ADDITION) && has(removed, .DEL_EOFNL) && !has(removed, .ADD_EOFNL));
    both := origins_of("a\nb", "A\nb");
    expect(has(both, .CONTEXT_EOFNL));
    expect_equal(cast(u8) Git_Line_Origin.ADD_EOFNL, #char ">");
    expect_equal(cast(u8) Git_Line_Origin.DEL_EOFNL, #char "<");
} @test

GitC :: #import "git2/c";

listing_a_remote_disconnects_after :: (t: *Test) {
    source, source_path := new_repository(t, "ls-disconnect");
    defer close(*source);
    write_file(t, source, "a.txt", "1\n");
    commit_all(t, source, "One\n");
    remote, error := anonymous_remote(file_url(source_path));
    defer close(*remote);
    expect_equal(error.code, Git_Error_Code.OK);
    list := remote_references(*remote);
    defer free_remote_references(*list);
    expect_equal(GitC.git_remote_connected(remote.handle), 0);
} @test

submodule_options_reach_libgit2 :: (t: *Test) {
    repo, path, lib, first := submodule_with_commit(t, "sub-options");
    defer close(*repo);
    defer close(*lib);

    // A lookup's strings stay good after others: they're copied.
    write_file(t, repo, ".gitmodules", tprint("%\tbranch = stable\n", read_file(t, tprint("%/.gitmodules", path))));
    info := lookup_submodule(repo, "sub");
    other := lookup_submodule(repo, "sub");
    expect_equal(info.branch, "stable");
    expect_equal(other.url, info.url);

    // Without init, a submodule that hasn't been initialized isn't cloned.
    expect(update_submodule(repo, "sub", .{ init = false }).code != .OK);
    expect(!file_exists(tprint("%/sub/lib.txt", path)));

    // A progress callback's cancelling is reported as that.
    options: Git_Submodule_Update_Options;
    on_progress(*options.callbacks, null, (user: *void, p: Git_Transfer_Progress) -> bool {
        return false;
    });
    cancelled := update_submodule(repo, "sub", options);
    expect_equal(cancelled.code, Git_Error_Code.USER);
    expect(contains(cancelled.message, "cancelled by the progress callback"), cancelled.message);
} @test

submodule_fetch_can_be_forbidden :: (t: *Test) {
    repo, path, lib, first := submodule_with_commit(t, "sub-no-fetch");
    defer close(*repo);
    defer close(*lib);
    expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.OK);

    // The parent now records a commit the submodule's clone doesn't have yet.
    write_file(t, lib, "lib.txt", "second\n");
    second := commit_all(t, lib, "Second\n");
    index := open_index(repo);
    defer close(*index);
    tree := lookup_tree(repo, resolve_revision(repo, "HEAD^{tree}"));
    defer close(*tree);
    builder := make_tree_builder(repo, tree);
    defer close(*builder);
    expect_equal(insert(*builder, "sub", second, .COMMIT).code, Git_Error_Code.OK);
    new_tree := write_tree(*builder);
    _, commit_error := create_commit(repo, "HEAD", ADA, ADA, "Moves the submodule\n", new_tree, .[head_id(repo)]);
    expect_equal(commit_error.code, Git_Error_Code.OK);
    changed := lookup_tree(repo, new_tree);
    defer close(*changed);
    expect_equal(read_tree(*index, changed).code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);

    expect(update_submodule(repo, "sub", .{ allow_fetch = false }).code != .OK);
    expect_equal(read_file(t, tprint("%/sub/lib.txt", path)), "library\n");
    expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/sub/lib.txt", path)), "second\n");
} @test

submodules_are_listed_sorted :: (t: *Test) {
    repo, path := new_repository(t, "sub-sorted");
    defer close(*repo);
    write_file(t, repo, ".gitmodules", "[submodule \"zeta\"]\n\tpath = zeta\n\turl = /nowhere/z\n[submodule \"alpha\"]\n\tpath = alpha\n\turl = /nowhere/a\n[submodule \"mid\"]\n\tpath = mid\n\turl = /nowhere/m\n");
    names: [..] string;
    names.allocator = temp;
    for submodules(repo) array_add(*names, copy_string(it.name,, temp));
    expect_equal(names.count, 3);
    expect_equal(join(..names, ",",, temp), "alpha,mid,zeta");
} @test

// Settings Windows has by default, and a case-sensitive file system, where libgit2 removes nothing by itself.
forced_checkouts_see_links_with_core_symlinks_off :: (t: *Test) {
    c := link_case(t, "symlinks-off");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    config := open_config(c.repo, .LOCAL);
    defer close(*config);
    expect_equal(set_bool(config, "core.symlinks", false).code, Git_Error_Code.OK);
    expect_equal(set_bool(config, "core.ignorecase", false).code, Git_Error_Code.OK);
    // libgit2 keeps those settings from when it first read them: a fresh open sees these.
    close(*c.repo);
    open_error: Git_Error;
    c.repo, open_error = open_repository(c.path);
    expect_equal(open_error.code, Git_Error_Code.OK);
    replace_with_link(t, c, "d", c.outside_folder, to_folder = true);
    expect_equal(reset(c.repo, c.tip, .HARD).code, Git_Error_Code.CONFLICT);
    expect_outside_untouched(t, c);
    expect(delete_link(tprint("%/d", c.path)));
    expect_equal(reset(c.repo, c.tip, .HARD).code, Git_Error_Code.OK);
    replace_with_link(t, c, "a.txt", c.outside_file);
    error := reset(c.repo, c.tip, .HARD);
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), "tracked\n");
    expect_outside_untouched(t, c);
} @test

delete_link :: (path: string) -> bool {
    return file_delete(path) || delete_directory(path);
}

// ---- Every procedure that writes to the working tree, against every shape of link

Shape :: enum {
    UNTRACKED_PARENT; // n -> outside, and the target adds n/new.txt.
    EXCLUDED_PARENT; // The same, excluded.
    NESTED_PARENT; // d/sub -> outside, and the target adds d/sub/deep.txt.
    TRACKED_PARENT; // d, tracked as a folder, -> outside.
    UNTRACKED_LEAF; // fresh.txt -> a file outside, and the target adds fresh.txt.
    IGNORED_LEAF; // The same, ignored.
    DANGLING_LEAF; // fresh.txt -> a file that isn't there yet, outside.
    TRACKED_LEAF; // a.txt, tracked as a file, -> a file outside.
    STAGED_PARENT; // n -> outside, and staged: tracked, but still a folder above n/new.txt.
}

Writer :: enum {
    RESET_HARD; CHECKOUT_TREE_FORCED; CHECKOUT_BRANCH_FORCED; FAST_FORWARD_FORCED;
    CHECKOUT_HEAD_FORCED; STASH_SAVE; REBASE_ABORT;
    CHECKOUT_TREE; CHECKOUT_BRANCH; FAST_FORWARD; MERGE; MERGE_FORCED; CHERRY_PICK; CHERRY_PICK_FORCED; REVERT; REVERT_FORCED;
    REBASE_START; REBASE_START_FORCED; REBASE_NEXT; STASH_APPLY; STASH_APPLY_FORCED; STASH_POP; APPLY_WORKDIR; APPLY_BOTH; APPLY_HUNKS;
    // Options can't narrow what's looked at.
    CHECKOUT_TREE_FORCED_DRY; CHECKOUT_TREE_DRY; CHECKOUT_TREE_FORCED_OTHER_PATH; CHECKOUT_TREE_FORCED_FOLDER_PATHS; CHECKOUT_TREE_UPDATE_ONLY;
    CHECKOUT_BRANCH_FORCED_OTHER_PATH; MERGE_OTHER_PATH; CHERRY_PICK_OTHER_PATH; MERGE_DRY;
}

// A link is refused unless the writer replaces a link standing in for a tracked file, or writes nothing near this shape:
// these three only put back what HEAD has, which has no n/new.txt or fresh.txt.
writer_result :: (writer: Writer, shape: Shape) -> ok: bool, replaced: bool {
    forced_whole_tree := writer == .RESET_HARD || writer == .CHECKOUT_TREE_FORCED || writer == .CHECKOUT_BRANCH_FORCED || writer == .FAST_FORWARD_FORCED;
    back_to_head := writer == .CHECKOUT_HEAD_FORCED || writer == .STASH_SAVE || writer == .REBASE_ABORT;
    if forced_whole_tree return shape == .TRACKED_LEAF, shape == .TRACKED_LEAF;
    // A dry run of that: told yes, and nothing is removed.
    if writer == .CHECKOUT_TREE_FORCED_DRY return shape == .TRACKED_LEAF, false;
    if back_to_head {
        if shape == .TRACKED_LEAF return true, true;
        return shape != .TRACKED_PARENT, false;
    }
    return false, false;
}

every_writer_against_every_link_shape :: (t: *Test) {
    pin_temp_dir(t);
    number := 0;
    for shape_value: enum_values_as_s64(Shape) for writer_value: enum_values_as_s64(Writer) {
        shape := cast(Shape) shape_value;
        writer := cast(Writer) writer_value;
        number += 1;
        name := tprint("w%", number);
        outside := tprint("%/%-out", temp_dir(t), name);
        make_directory_if_it_does_not_exist(tprint("%/folder", outside), recursive = true);
        outside_file := tprint("%/file.txt", outside);
        write_entire_file(outside_file, OUTSIDE_TEXT);
        write_entire_file(tprint("%/folder/kept.txt", outside), OUTSIDE_TEXT);
        if !make_symlink(outside_file, tprint("%/probe", outside)) skip(t, no_links(t));

        repo, path := new_repository(t, name);
        defer close(*repo);
        write_file(t, repo, "a.txt", "base\n");
        write_file(t, repo, "kept.txt", "kept\n");
        write_file(t, repo, "d/f.txt", "base\n");
        base := commit_all(t, repo, "Base\n");
        make_branch(t, repo, "side", base);
        make_branch(t, repo, "ahead", base);

        // What everything wants to write.
        switch_to(t, repo, "side");
        write_tip :: (t: *Test, repo: Git_Repository) {
            write_file(t, repo, "a.txt", "tip\n");
            write_file(t, repo, "d/f.txt", "tip\n");
            write_file(t, repo, "fresh.txt", "tip\n");
            write_file(t, repo, "n/new.txt", "tip\n");
            write_file(t, repo, "d/sub/deep.txt", "tip\n");
        }
        write_tip(t, repo);
        tip := commit_all(t, repo, "Tip\n");
        tip_tree := lookup_tree(repo, resolve_revision(repo, "HEAD^{tree}"));
        defer close(*tip_tree);
        base_tree := lookup_tree(repo, resolve_revision(repo, tprint("%^{tree}", to_hex(base))));
        defer close(*base_tree);
        diff := diff_trees(repo, base_tree, tip_tree);
        patch_bytes := patch_text(diff);
        defer free(patch_bytes);
        close(*diff);
        // The same taken away, so a revert of this puts it back.
        expect_equal(reset(repo, base, .HARD).code, Git_Error_Code.OK);
        expect_equal(reset(repo, tip, .SOFT).code, Git_Error_Code.OK);
        {
            index := open_index(repo);
            defer close(*index);
            expect_equal(read(*index).code, Git_Error_Code.OK);
            expect_equal(read_tree(*index, base_tree).code, Git_Error_Code.OK);
            expect_equal(write(*index).code, Git_Error_Code.OK);
            undo_tree := write_tree(*index);
            undone, undo_error := create_commit(repo, "refs/heads/undo", ADA, ADA, "Undo\n", undo_tree, .[tip]);
            expect_equal(undo_error.code, Git_Error_Code.OK);
        }
        expect_equal(reset(repo, tip, .SOFT).code, Git_Error_Code.OK);
        expect_equal(reset(repo, tip, .HARD).code, Git_Error_Code.OK);
        switch_to(t, repo, "main");
        expect_equal(checkout_head(repo, .{ strategy = .FORCE | .REMOVE_UNTRACKED }).code, Git_Error_Code.OK);

        // Each writer's starting point.
        rebase: Git_Rebase;
        defer close(*rebase);
        if writer == {
            case .REVERT; #through;
            case .REVERT_FORCED;
                switch_to(t, repo, "undo");
            case .STASH_APPLY; #through;
            case .STASH_APPLY_FORCED; #through;
            case .STASH_POP;
                write_tip(t, repo);
                _, stash_error := stash_save(repo, ADA, .{ include_untracked = true });
                expect(stash_error.code == .OK, error_text(stash_error));
            case .STASH_SAVE;
                write_file(t, repo, "kept.txt", "dirty\n");
            case .REBASE_ABORT;
                make_branch(t, repo, "other", base);
                switch_to(t, repo, "other");
                write_file(t, repo, "o.txt", "o\n");
                other := commit_all(t, repo, "Other\n");
                switch_to(t, repo, "main");
                write_file(t, repo, "m.txt", "m\n");
                commit_all(t, repo, "M\n");
                start_error: Git_Error;
                rebase, start_error = start_rebase(repo, other);
                expect(start_error.code == .OK, error_text(start_error));
            case .REBASE_NEXT;
                // Replaying the tip's commit, on a commit beside it.
                write_file(t, repo, "m.txt", "m\n");
                mine := commit_all(t, repo, "M\n");
                switch_to(t, repo, "side");
                start_error: Git_Error;
                rebase, start_error = start_rebase(repo, mine);
                expect(start_error.code == .OK, error_text(start_error));
        }

        // The link.
        file_target := tprint("%/file.txt", outside);
        folder_target := tprint("%/folder", outside);
        exclude :: (t: *Test, path: string, pattern: string) {
            write_entire_file(tprint("%/.git/info/exclude", path), tprint("%\n", pattern));
        }
        if shape == {
            case .UNTRACKED_PARENT; expect(make_symlink(folder_target, tprint("%/n", path), to_folder = true));
            case .EXCLUDED_PARENT;
                expect(make_symlink(folder_target, tprint("%/n", path), to_folder = true));
                exclude(t, path, "n");
            case .NESTED_PARENT; expect(make_symlink(folder_target, tprint("%/d/sub", path), to_folder = true));
            case .TRACKED_PARENT;
                expect(delete_directory_tree(tprint("%/d", path)));
                expect(make_symlink(folder_target, tprint("%/d", path), to_folder = true));
            case .UNTRACKED_LEAF; expect(make_symlink(file_target, tprint("%/fresh.txt", path)));
            case .IGNORED_LEAF;
                expect(make_symlink(file_target, tprint("%/fresh.txt", path)));
                exclude(t, path, "fresh.txt");
            case .DANGLING_LEAF; expect(make_symlink(tprint("%/dangling.txt", outside), tprint("%/fresh.txt", path)));
            case .TRACKED_LEAF;
                expect(file_delete(tprint("%/a.txt", path)));
                expect(make_symlink(file_target, tprint("%/a.txt", path)));
            case .STAGED_PARENT;
                expect(make_symlink(folder_target, tprint("%/n", path), to_folder = true));
                staging := open_index(repo);
                defer close(*staging);
                expect_equal(read(*staging).code, Git_Error_Code.OK);
                expect_equal(add_data(*staging, "n", folder_target, .LINK).code, Git_Error_Code.OK);
                expect_equal(write(*staging).code, Git_Error_Code.OK);
        }

        forced := Git_Checkout_Options.{ strategy = .FORCE };
        forced_merge := Git_Merge_Options.{ checkout = forced };
        error: Git_Error;
        if writer == {
            case .RESET_HARD; error = reset(repo, tip, .HARD);
            case .CHECKOUT_TREE_FORCED; error = checkout_tree(repo, tip, forced);
            case .CHECKOUT_BRANCH_FORCED; error = checkout_branch(repo, "side", forced);
            case .FAST_FORWARD_FORCED; error = fast_forward(repo, tip, forced);
            case .CHECKOUT_HEAD_FORCED; error = checkout_head(repo, forced);
            case .CHECKOUT_TREE_FORCED_DRY; error = checkout_tree(repo, tip, .{ strategy = .FORCE | .DRY_RUN });
            case .CHECKOUT_TREE_DRY; error = checkout_tree(repo, tip, .{ strategy = .DRY_RUN });
            case .CHECKOUT_TREE_FORCED_OTHER_PATH; error = checkout_tree(repo, tip, .{ strategy = .FORCE, paths = .["kept.txt"] });
            case .CHECKOUT_TREE_FORCED_FOLDER_PATHS; error = checkout_tree(repo, tip, .{ strategy = .FORCE, paths = .["d/", "n/"] });
            case .CHECKOUT_TREE_UPDATE_ONLY; error = checkout_tree(repo, tip, .{ strategy = .FORCE | .UPDATE_ONLY });
            case .CHECKOUT_BRANCH_FORCED_OTHER_PATH; error = checkout_branch(repo, "side", .{ strategy = .FORCE, paths = .["kept.txt"] });
            case .MERGE_OTHER_PATH; error = merge(repo, tip, .{ checkout = .{ paths = .["kept.txt"] } });
            case .CHERRY_PICK_OTHER_PATH; error = cherry_pick(repo, tip, .{ merge = .{ checkout = .{ paths = .["n/"] } } });
            case .MERGE_DRY; error = merge(repo, tip, .{ checkout = .{ strategy = .DRY_RUN } });
            case .STASH_SAVE; _, error = stash_save(repo, ADA);
            case .REBASE_ABORT; error = abort(*rebase);
            case .CHECKOUT_TREE; error = checkout_tree(repo, tip);
            case .CHECKOUT_BRANCH; error = checkout_branch(repo, "side");
            case .FAST_FORWARD; error = fast_forward(repo, tip);
            case .MERGE; error = merge(repo, tip);
            case .MERGE_FORCED; error = merge(repo, tip, forced_merge);
            case .CHERRY_PICK; error = cherry_pick(repo, tip);
            case .CHERRY_PICK_FORCED; error = cherry_pick(repo, tip, .{ merge = forced_merge });
            case .REVERT; error = revert(repo, head_id(repo));
            case .REVERT_FORCED; error = revert(repo, head_id(repo), .{ merge = forced_merge });
            case .REBASE_START;
                started: Git_Rebase;
                started, error = start_rebase(repo, tip);
                close(*started);
            case .REBASE_START_FORCED;
                started: Git_Rebase;
                started, error = start_rebase(repo, tip, .{ merge = forced_merge });
                close(*started);
            case .REBASE_NEXT; _, _, error = next_operation(*rebase);
            case .STASH_APPLY; error = stash_apply(repo);
            case .STASH_APPLY_FORCED; error = stash_apply(repo, 0, .{ checkout = forced });
            case .STASH_POP; error = stash_pop(repo);
            case .APPLY_WORKDIR; #through;
            case .APPLY_BOTH; #through;
            case .APPLY_HUNKS;
                parsed, parse_error := parse_patch(patch_bytes);
                defer close(*parsed);
                expect_equal(parse_error.code, Git_Error_Code.OK);
                if writer == .APPLY_WORKDIR error = apply(repo, parsed, .WORKDIR);
                if writer == .APPLY_BOTH error = apply(repo, parsed, .BOTH);
                if writer == .APPLY_HUNKS {
                    // Every hunk, so every file's in play.
                    count := 0;
                    for 0..delta_count(parsed) - 1 {
                        patch := open_patch(parsed, it);
                        defer close(*patch);
                        for hunks(patch) count += 1;
                    }
                    all := NewArray(count, int,, temp);
                    for 0..count - 1 all[it] = it;
                    error = apply(repo, parsed, .WORKDIR, .{ only_hunks = all });
                }
        }

        // Whatever else, nothing moved outside.
        label := tprint("% over %", writer, shape);
        expect_equal(read_file(t, outside_file), OUTSIDE_TEXT);
        expect_equal(read_file(t, tprint("%/folder/kept.txt", outside)), OUTSIDE_TEXT);
        names := file_list(outside, recursive = true, follow_directory_symlinks = false,, temp);
        expect(names.count == 3, tprint("%: % files outside, should be 3: %", label, names.count, names));

        want_ok, want_replaced := writer_result(writer, shape);
        if want_ok {
            expect(error.code == .OK, tprint("%: %", label, error_text(error)));
            if want_replaced expect(read_file(t, tprint("%/a.txt", path)) != OUTSIDE_TEXT, tprint("%: a.txt is still the link", label));
            else if shape == .TRACKED_LEAF expect(!want_replaced && writer == .CHECKOUT_TREE_FORCED_DRY && read_file(t, tprint("%/a.txt", path)) == OUTSIDE_TEXT, tprint("%: a dry run changed a.txt", label));
        } else {
            expect(error.code == .CONFLICT, tprint("%: should be refused, got %", label, error_text(error)));
            expect(contains(error.message, "symbolic link"), tprint("%: %", label, error.message));
            // Refused means left alone: the link is still there.
            if shape == .TRACKED_LEAF expect_equal(read_file(t, tprint("%/a.txt", path)), OUTSIDE_TEXT);
            if writer == .STASH_SAVE for stashes(repo) expect(false, tprint("%: a refused stash left a stash behind", label));
        }
        reset_temporary_storage();
        pin_temp_dir(t);
    }
} @test

// ---- A submodule's folder, or something inside it, being a link

two_commit_submodule :: (t: *Test, name: string) -> Git_Repository, string, Git_Repository, string {
    repo, path, lib, first := submodule_with_commit(t, name);
    return repo, path, lib, tprint("%/%-outside", temp_dir(t), name);
}

submodule_folder_as_a_link_is_refused :: (t: *Test) {
    repo, path, lib, outside := two_commit_submodule(t, "sub-is-link");
    defer close(*repo);
    defer close(*lib);
    make_directory_if_it_does_not_exist(outside, recursive = true);
    write_entire_file(tprint("%/kept.txt", outside), OUTSIDE_TEXT);
    delete_directory(tprint("%/sub", path));
    if !make_symlink(outside, tprint("%/sub", path), to_folder = true) skip(t, no_links(t));
    error := update_submodule(repo, "sub");
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect(contains(error.message, "symbolic link 'sub'"), error.message);
    names := file_list(outside, recursive = true, follow_directory_symlinks = false,, temp);
    expect_equal(names.count, 1);
} @test

submodule_folder_below_a_link_is_refused :: (t: *Test) {
    pin_temp_dir(t);
    lib, lib_path := new_repository(t, "below-link-lib");
    defer close(*lib);
    write_file(t, lib, "lib.txt", "library\n");
    lib_commit := commit_all(t, lib, "Library\n");
    repo, path := new_repository(t, "below-link");
    defer close(*repo);
    gitmodules := tprint("[submodule \"s\"]\n\tpath = vendor/s\n\turl = %\n", file_url(lib_path));
    write_file(t, repo, ".gitmodules", gitmodules);
    vendor := make_tree_builder(repo);
    defer close(*vendor);
    expect_equal(insert(*vendor, "s", lib_commit, .COMMIT).code, Git_Error_Code.OK);
    root := make_tree_builder(repo);
    defer close(*root);
    expect_equal(insert(*root, ".gitmodules", write_blob(repo, gitmodules), .BLOB).code, Git_Error_Code.OK);
    expect_equal(insert(*root, "vendor", write_tree(*vendor), .TREE).code, Git_Error_Code.OK);
    _, commit_error := create_commit(repo, "HEAD", ADA, ADA, "With\n", write_tree(*root));
    expect_equal(commit_error.code, Git_Error_Code.OK);
    expect_equal(checkout_head(repo, .{ strategy = .FORCE }).code, Git_Error_Code.OK);

    outside := tprint("%/below-link-outside", temp_dir(t));
    make_directory_if_it_does_not_exist(tprint("%/s", outside), recursive = true);
    expect(delete_directory(tprint("%/vendor/s", path)));
    expect(delete_directory(tprint("%/vendor", path)));
    if !make_symlink(outside, tprint("%/vendor", path), to_folder = true) skip(t, no_links(t));
    error := update_submodule(repo, "s");
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    names := file_list(outside, recursive = true, follow_directory_symlinks = false,, temp);
    expect_equal(names.count, 0);
} @test

// Inside it, once what's recorded has been fetched, the same guarded checkout as anywhere else.
inside_a_submodule_links_are_refused_too :: (t: *Test) {
    pin_temp_dir(t);
    Inner :: enum { FOLDER; LEAF; FORCED_LEAF; }
    for shape_value: enum_values_as_s64(Inner) {
        inner_shape := cast(Inner) shape_value;
        repo, path, lib, first := submodule_with_commit(t, tprint("sub-inner-%", inner_shape));
        defer close(*repo);
        defer close(*lib);
        expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.OK);

        // The library moves on, and the parent records that, so the update must fetch it and write these.
        write_file(t, lib, "lib.txt", "second\n");
        write_file(t, lib, "added.txt", "added\n");
        write_file(t, lib, "folder/new.txt", "new\n");
        second := commit_all(t, lib, "Second\n");
        tree := lookup_tree(repo, resolve_revision(repo, "HEAD^{tree}"));
        defer close(*tree);
        builder := make_tree_builder(repo, tree);
        defer close(*builder);
        expect_equal(insert(*builder, "sub", second, .COMMIT).code, Git_Error_Code.OK);
        new_tree := write_tree(*builder);
        _, commit_error := create_commit(repo, "HEAD", ADA, ADA, "Moves it\n", new_tree, .[head_id(repo)]);
        expect_equal(commit_error.code, Git_Error_Code.OK);
        index := open_index(repo);
        defer close(*index);
        changed := lookup_tree(repo, new_tree);
        defer close(*changed);
        expect_equal(read_tree(*index, changed).code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);

        outside := tprint("%/%-outside", temp_dir(t), inner_shape);
        make_directory_if_it_does_not_exist(outside, recursive = true);
        outside_file := tprint("%/file.txt", outside);
        write_entire_file(outside_file, OUTSIDE_TEXT);
        options: Git_Submodule_Update_Options;
        if inner_shape == .FOLDER {
            if !make_symlink(outside, tprint("%/sub/folder", path), to_folder = true) skip(t, no_links(t));
        } else {
            if !make_symlink(outside_file, tprint("%/sub/added.txt", path)) skip(t, no_links(t));
            if inner_shape == .FORCED_LEAF options.checkout.strategy = .FORCE;
        }
        error := update_submodule(repo, "sub", options);
        expect(error.code == .CONFLICT, tprint("%: %", inner_shape, error_text(error)));
        expect_equal(read_file(t, outside_file), OUTSIDE_TEXT);
        names := file_list(outside, recursive = true, follow_directory_symlinks = false,, temp);
        expect_equal(names.count, 1);
    }
} @test

// ---- A patch naming a way out

patches_cant_reach_outside :: (t: *Test) {
    repo, path := new_repository(t, "patch-escape");
    defer close(*repo);
    write_file(t, repo, "a.txt", "a\n");
    commit_all(t, repo, "Base\n");
    text := "diff --git a/../escaped.txt b/../escaped.txt\nnew file mode 100644\n--- /dev/null\n+++ b/../escaped.txt\n@@ -0,0 +1 @@\n+out\n";
    diff, error := parse_patch(text);
    defer close(*diff);
    if error.code == .OK {
        expect(apply(repo, diff, .WORKDIR).code != .OK);
    }
    expect(!file_exists(tprint("%/../escaped.txt", path)));
} @test

// ---- What can't be checked fails closed

a_name_that_cant_be_checked_is_refused :: (t: *Test) {
    repo, path := new_repository(t, "long-name");
    defer close(*repo);
    write_file(t, repo, "a.txt", "a\n");
    base := commit_all(t, repo, "Base\n");
    blob := write_blob(repo, "x\n");
    tree := lookup_tree(repo, resolve_revision(repo, "HEAD^{tree}"));
    defer close(*tree);
    builder := make_tree_builder(repo, tree);
    defer close(*builder);
    // Longer than any file system's name limit: link_state gets an error, not an answer.
    long_name := builder_to_string(*make_long_name(),, temp);
    expect_equal(insert(*builder, long_name, blob, .BLOB).code, Git_Error_Code.OK);
    with_long := create_commit(repo, "", ADA, ADA, "Long\n", write_tree(*builder), .[base]);
    error := reset(repo, with_long, .HARD);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect(contains(error.message, "couldn't tell"), error.message);
    expect(head_id(repo) == base);
} @test

make_long_name :: () -> String_Builder {
    b: String_Builder;
    b.allocator = temp;
    for 1..400 append(*b, "x");
    return b;
}

// ---- Tracked links, changing as `git` changes them

a_tracked_link_can_change :: (t: *Test) {
    pin_temp_dir(t);
    repo, path := new_repository(t, "tracked-link");
    defer close(*repo);
    write_file(t, repo, "real/f.txt", "f\n");
    write_file(t, repo, "x.txt", "x\n");
    if !make_symlink("x.txt", tprint("%/l", path)) skip(t, no_links(t));
    // Links work here, so core.symlinks goes on where it's off, as on Windows by default, for the link to be tracked as
    // one. The index reads it when it's opened, so the repository is opened again.
    {
        config := open_config(repo, .LOCAL);
        defer close(*config);
        expect_equal(set_bool(config, "core.symlinks", true).code, Git_Error_Code.OK);
    }
    close(*repo);
    reopen_error: Git_Error;
    repo, reopen_error = open_repository(path);
    expect(reopen_error.code == .OK, error_text(reopen_error));
    with_link := commit_all(t, repo, "With a link\n");
    expect(delete_link(tprint("%/l", path)));
    write_file(t, repo, "l", "now a file\n");
    with_file := commit_all(t, repo, "Now a file\n");

    // A clean link becoming a file, forced and not: libgit2 unlinks it. The file is there, and x.txt never changed.
    for forced: bool.[true, false] {
        expect_equal(reset(repo, with_link, .HARD).code, Git_Error_Code.OK);
        expect_equal(read_file(t, tprint("%/l", path)), "x\n");
        error: Git_Error;
        if forced error = reset(repo, with_file, .HARD);
        else error = checkout_tree(repo, with_file);
        expect(error.code == .OK, error_text(error));
        expect_equal(read_file(t, tprint("%/l", path)), "now a file\n");
        expect_equal(read_file(t, tprint("%/x.txt", path)), "x\n");
        if forced expect_clean(t, repo);
    }
    // And a retargeted one, forced: replaced, not written through. Without force, a conflict.
    expect_equal(reset(repo, with_link, .HARD).code, Git_Error_Code.OK);
    expect(delete_link(tprint("%/l", path)));
    expect(make_symlink("real/f.txt", tprint("%/l", path)));
    error := checkout_tree(repo, with_file);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    error = reset(repo, with_file, .HARD);
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/l", path)), "now a file\n");
    expect_equal(read_file(t, tprint("%/real/f.txt", path)), "f\n");
    // The other way, a file becoming a link.
    expect_equal(reset(repo, with_link, .HARD).code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/l", path)), "x\n");

    // A merge has its own baseline, so even a clean one is refused, as documented.
    expect_equal(merge(repo, with_file).code, Git_Error_Code.CONFLICT);

    // A link becoming a folder is refused too: it's a folder above a path.
    expect(delete_link(tprint("%/l", path)));
    write_file(t, repo, "l/inside.txt", "inside\n");
    with_folder := commit_all(t, repo, "Now a folder\n");
    expect_equal(checkout_tree(repo, with_link, .{ strategy = .FORCE }).code, Git_Error_Code.OK);
    expect(delete_link(tprint("%/l", path)));
    expect(make_symlink("real", tprint("%/l", path), to_folder = true));
    expect_equal(reset(repo, with_folder, .HARD).code, Git_Error_Code.CONFLICT);
    expect(!file_exists(tprint("%/real/inside.txt", path)), "written through the link");
} @test

// ---- is_ignored's own reading of the rules, where each could go wrong

ignore_rules_are_read_as_git_reads_them :: (t: *Test) {
    pin_temp_dir(t);
    Case :: struct { rules: string; path: string; ignored: bool; }
    cases := Case.[
        // The last matching line wins, not the first.
        .{ "*.x\n!a.x\n", "a.x", false },
        .{ "!a.x\n*.x\n", "a.x", true },
        // A byte-order mark on the first line.
        .{ "\xEF\xBB\xBFfirst\n", "first", true },
        // CR at line ends; comments; trailing spaces, and an escaped one.
        .{ "crlf\r\n", "crlf", true },
        .{ "#not\n", "#not", false },
        .{ "trail   \n", "trail", true },
        // Classes.
        .{ "[a-c].q\n", "b.q", true },
        .{ "[a-c].q\n", "d.q", false },
        .{ "[!a].q\n", "a.q", false },
        .{ "[!a].q\n", "b.q", true },
        .{ "[[:digit:]].q\n", "7.q", true },
        .{ "[[:digit:]].q\n", "x.q", false },
        // A star doesn't cross "/" in a path pattern; ** does.
        .{ "a/*.q\n", "a/b/c.q", false },
        .{ "a/**/c.q\n", "a/b/x/c.q", true },
    ];
    for cases {
        repo, path := new_repository(t, tprint("rule-%", it_index));
        defer close(*repo);
        write_file(t, repo, ".gitignore", it.rules);
        got, error := is_ignored(repo, it.path);
        expect_equal(error.code, Git_Error_Code.OK);
        expect(got == it.ignored, tprint("% with % should be %", it.path, it.rules, it.ignored));
        if have_git() {
            _, ok := run_git(t, path, "check-ignore", "--no-index", "-q", "--", it.path, expect_exit = ifx it.ignored then cast(s32) 0 else 1);
            expect(ok, tprint("git disagrees about % with %", it.path, it.rules));
        }
    }
    if !have_git() skip(t, no_git(t));
} @test

ignore_rules_look_at_the_disk_and_the_settings :: (t: *Test) {
    repo, path := new_repository(t, "ignore-disk");
    defer close(*repo);
    write_file(t, repo, ".gitignore", "out/\n*.low\n");
    // A folder on disk needs no trailing "/" to match; a file of that name doesn't match.
    write_file(t, repo, "out/x.txt", "x\n");
    got := is_ignored(repo, "out");
    expect(got, "a folder on disk should match out/");
    write_file(t, repo, "sub/out", "a file\n");
    got = is_ignored(repo, "sub/out");
    expect(!got, "a file shouldn't match out/");
    // The repository's own folder.
    got = is_ignored(repo, ".git");
    expect(got);
    got = is_ignored(repo, ".git/config");
    expect(got);
    // Case only with core.ignorecase on.
    config := open_config(repo, .LOCAL);
    defer close(*config);
    expect_equal(set_bool(config, "core.ignorecase", false).code, Git_Error_Code.OK);
    got = is_ignored(repo, "A.LOW");
    expect(!got, "case should matter");
    expect_equal(set_bool(config, "core.ignorecase", true).code, Git_Error_Code.OK);
    got = is_ignored(repo, "A.LOW");
    expect(got, "case shouldn't matter");
    expect_equal(set_bool(config, "core.ignorecase", false).code, Git_Error_Code.OK);

    // A link to a folder isn't a folder, and rules beyond a link aren't read.
    write_file(t, repo, "target/.gitignore", "inside\n");
    if !make_symlink("target", tprint("%/lnk", path), to_folder = true) skip(t, no_links(t));
    write_file(t, repo, ".gitignore", "lnk/\n");
    got = is_ignored(repo, "lnk");
    expect(!got, "a link to a folder isn't a folder");
    write_file(t, repo, ".gitignore", "");
    got = is_ignored(repo, "lnk/inside");
    expect(!got, "rules beyond a link shouldn't be read");
} @test

// ---- Each raw call that writes has its guard

every_raw_writer_is_guarded :: (t: *Test) {
    writers := string.[
        "C.git_checkout_head(", "C.git_checkout_tree(", "C.git_checkout_index(", "C.git_reset(", "C.git_merge(", "C.git_cherrypick(",
        "C.git_revert(", "C.git_rebase_init(", "C.git_rebase_next(", "C.git_rebase_abort(", "C.git_stash_apply(", "C.git_stash_pop(",
        "C.git_stash_save_with_opts(", "C.git_stash_save(", "C.git_submodule_update(", "C.git_submodule_clone(", "C.git_submodule_repo_init(", "C.git_submodule_add_setup(", "C.git_apply(", "C.git_reset_from_annotated(",
    ];
    source, ok := read_entire_file(tprint("%../module.jai", #filepath),, temp);
    expect(ok, "couldn't read module.jai");
    lines := split(source, "\n",, temp);

    // Only a `raw_` procedure taking a proof, or a pointer to one, may call one, and it must check the proof first.
    found := 0;
    procedure := 0;
    for line, line_index: lines {
        if contains(line, " :: (") && line.count && line[0] != #char " " && line[0] != #char "/" procedure = line_index;
        for writer: writers if contains(line, writer) {
            found += 1;
            takes_proof := contains(lines[procedure], "(proof: Guard_Passed,") || contains(lines[procedure], "(proof: *Guard_Passed,") || contains(lines[procedure], "(cloning: *Submodule_Clone,");
            expect(begins_with(lines[procedure], "raw_") && takes_proof,
                tprint("module.jai:%: % isn't in a raw_ procedure taking a proof", line_index + 1, writer));
            // Right before it, but for what some have to do first about recent files.
            check := line_index - 1;
            if contains(lines[check], "if code < 0 return code;") && contains(lines[check - 1], "code := ") && contains(lines[check - 1], "forget_recent_times(") check -= 2;
            expect(contains(lines[check], "if !proof.passed return GUARD_REFUSED;"), tprint("module.jai:%: % doesn't check its proof", line_index + 1, writer));
        }
    }
    expect(found >= 14, tprint("found only % raw writers: has the module changed?", found));
    // git_clone writes to a working tree too, unless it's told to check nothing out, as each call here must.
    clones, unchecked_clones := 0;
    for lines {
        if contains(it, " C.git_clone(") clones += 1;
        if contains(it, "checkout_opts.checkout_strategy = cast(u32) C.git_checkout_strategy_t.NONE;") unchecked_clones += 1;
    }
    expect_equal(clones, 2);
    expect_equal(unchecked_clones, clones);

    // The guards: each `guard_` procedure that returns a proof.
    guards: [..] string;
    guards.allocator = temp;
    for line, line_index: lines {
        if !begins_with(line, "guard_") || !contains(line, " :: (") || !ends_with(line, "-> Guard_Passed {") continue;
        name := slice(line, 0, find_index_from_left(line, " :: ("));
        if name == "guard_result" continue;
        // And it really looks: it starts a guard, or hands over to a guard that does.
        looks := false;
        for i: line_index + 1..lines.count - 1 {
            if begins_with(lines[i], "}") break;
            if contains(lines[i], "start_guard(") || contains(lines[i], "return guard_merge_result(") looks = true;
        }
        expect(looks, tprint("module.jai:%: % doesn't start a guard", line_index + 1, name));
        if looks array_add(*guards, name);
    }
    expect(guards.count >= 6, tprint("found only % guards: has the module changed?", guards.count));

    // A proof comes only from a guard, and only `guard_result` makes one.
    makers := 0;
    for line: lines if contains(line, "Guard_Passed.{") || contains(line, "Guard_Passed {") && !contains(line, "::") makers += 1;
    expect_equal(makers, 0);
    procedure = 0;
    for line, line_index: lines {
        if contains(line, " :: (") && line.count && line[0] != #char " " && line[0] != #char "/" procedure = line_index;
        // One raw procedure may hand its own proof to another: whoever called it is checked.
        if begins_with(lines[procedure], "raw_") && contains(lines[procedure], "(proof: Guard_Passed,") continue;
        if !contains(line, "raw_") || !(contains(line, "(proof,") || contains(line, "(*proof,") || contains(line, "(*cloning,")) continue;
        // In the procedure calling it, a real guard ran first, and a refusal returned. A real guard is one of the
        // `guard_` procedures declared in module.jai returning a `Guard_Passed`, other than `guard_result`.
        guarded := false;
        for i: procedure..line_index {
            at := find_index_from_left(lines[i], "proof = guard_");
            if at < 0 at = find_index_from_left(lines[i], "proof := guard_");
            if at < 0 continue;
            name := slice(lines[i], find_index_from_left(lines[i], "guard_"), lines[i].count);
            open := find_index_from_left(name, "(");
            if open < 0 continue;
            name.count = open;
            if !array_find(guards, name) continue;
            guarded = true;
        }
        expect(guarded, tprint("module.jai:%: no guard call before this raw call in its procedure", line_index + 1));
    }
} @test

// ---- A signature's two sides, from the environment

default_signature_tells_author_from_committer :: (t: *Test) {
    repo, _ := new_repository(t, "sig-env");
    defer close(*repo);
    config := open_config(repo, .LOCAL);
    defer close(*config);
    expect_equal(set_string(config, "user.name", "Config").code, Git_Error_Code.OK);
    expect_equal(set_string(config, "user.email", "config@example.com").code, Git_Error_Code.OK);
    saved := copy_string(environment_value("GIT_COMMITTER_NAME"),, temp);
    set_environment_value("GIT_COMMITTER_NAME", "Environment Committer");
    author, committer, error := default_signature(repo);
    set_environment_value("GIT_COMMITTER_NAME", saved);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(committer.name, "Environment Committer");
    expect(author.name != committer.name);
} @test

// A file meeting a folder in a merge: libgit2 writes the file as "<path>~<side>", checking only that nothing it can reach
// is there, which a dangling link passes.
a_merge_cant_write_a_side_file_through_a_link :: (t: *Test) {
    pin_temp_dir(t);
    repo, path := new_repository(t, "side-file");
    defer close(*repo);
    write_file(t, repo, "a.txt", "a\n");
    base := commit_all(t, repo, "Base\n");
    make_branch(t, repo, "side", base);
    switch_to(t, repo, "side");
    write_file(t, repo, "x/y.txt", "folder\n");
    side := commit_all(t, repo, "A folder\n");
    switch_to(t, repo, "main");
    write_file(t, repo, "x", "a file\n");
    commit_all(t, repo, "A file\n");
    outside := tprint("%/side-file-dangling.txt", temp_dir(t));
    if !make_symlink(outside, tprint("%/x~HEAD", path)) skip(t, no_links(t));
    error := merge(repo, side);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect(contains(error.message, "x~HEAD"), error.message);
    expect(!file_exists(outside), "written through the dangling link");
} @test

// HEAD's paths count too: the target removing d/f.txt mustn't reach it through a link at d.
a_link_above_a_path_being_removed_is_refused :: (t: *Test) {
    c := link_case(t, "removed-below");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    expect(file_delete(tprint("%/d/f.txt", c.path)));
    expect(delete_directory(tprint("%/d", c.path)));
    gone := commit_all(t, c.repo, "Without d\n");
    expect_equal(reset(c.repo, c.tip, .HARD).code, Git_Error_Code.OK);
    replace_with_link(t, c, "d", c.outside_folder, to_folder = true);
    error := reset(c.repo, gone, .HARD);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect(contains(error.message, "symbolic link 'd'"), error.message);
    expect_outside_untouched(t, c);
} @test

// The index isn't the working tree: a link there is no reason to refuse.
applying_to_the_index_ignores_links_in_the_working_tree :: (t: *Test) {
    c := link_case(t, "apply-index");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    replace_with_link(t, c, "d", c.outside_folder, to_folder = true);
    text := "diff --git a/d/f.txt b/d/f.txt\n--- a/d/f.txt\n+++ b/d/f.txt\n@@ -1 +1 @@\n-inner\n+changed\n";
    diff, parse_error := parse_patch(text);
    defer close(*diff);
    expect_equal(parse_error.code, Git_Error_Code.OK);
    error := apply(c.repo, diff, .INDEX);
    expect(error.code == .OK, error_text(error));
    id, found := index_blob(c.repo, "d/f.txt");
    expect(found && id == blob_id("changed\n"));
    expect_outside_untouched(t, c);
} @test

// A stash's own tree: a new file staged, so in no other commit of the stash, and not in HEAD.
applying_a_stash_looks_at_its_staged_new_files :: (t: *Test) {
    c := link_case(t, "stash-staged");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    write_file(t, c.repo, "s/new.txt", "new\n");
    index := open_index(c.repo);
    defer close(*index);
    expect_equal(add_path(*index, "s/new.txt").code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    _, stash_error := stash_save(c.repo, ADA);
    expect(stash_error.code == .OK, error_text(stash_error));
    replace_with_link(t, c, "s", c.outside_folder, to_folder = true);
    error := stash_apply(c.repo);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect_outside_untouched(t, c);
} @test

// A tracked link named as a submodule's folder: tracked or not, a submodule never goes through one.
a_tracked_link_as_a_submodule_folder_is_refused :: (t: *Test) {
    pin_temp_dir(t);
    repo, path := new_repository(t, "sub-tracked-link");
    defer close(*repo);
    outside := tprint("%/sub-tracked-link-outside", temp_dir(t));
    make_directory_if_it_does_not_exist(outside, recursive = true);
    if !make_symlink(outside, tprint("%/sub", path), to_folder = true) skip(t, no_links(t));
    write_file(t, repo, ".gitmodules", "[submodule \"sub\"]\n\tpath = sub\n\turl = /nowhere\n");
    index := open_index(repo);
    defer close(*index);
    expect_equal(add_data(*index, "sub", outside, .LINK).code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    error := update_submodule(repo, "sub");
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect(contains(error.message, "symbolic link 'sub'"), error.message);
    names := file_list(outside, recursive = true, follow_directory_symlinks = false,, temp);
    expect_equal(names.count, 0);
} @test

// A .gitignore that is a link isn't read, as `git` since 2.32 doesn't read one.
a_gitignore_that_is_a_link_isnt_read :: (t: *Test) {
    pin_temp_dir(t);
    repo, path := new_repository(t, "ignore-link-file");
    defer close(*repo);
    rules := tprint("%/rules-outside", temp_dir(t));
    write_entire_file(rules, "*.q\n");
    if !make_symlink(rules, tprint("%/.gitignore", path)) skip(t, no_links(t));
    got, error := is_ignored(repo, "a.q");
    expect_equal(error.code, Git_Error_Code.OK);
    expect(!got, "a .gitignore that's a link should not be read");
} @test

// .git/info/exclude beats core.excludesFile, which still counts where nothing else says.
ignore_files_rank_as_git_ranks_them :: (t: *Test) {
    pin_temp_dir(t);
    repo, path := new_repository(t, "ignore-rank");
    defer close(*repo);
    global_file := tprint("%/global-ignore", temp_dir(t));
    write_entire_file(global_file, "both.y\nonly-global.y\n");
    write_file(t, repo, ".git/info/exclude", "!both.y\n");
    config := open_config(repo, .LOCAL);
    defer close(*config);
    expect_equal(set_string(config, "core.excludesFile", global_file).code, Git_Error_Code.OK);
    got := is_ignored(repo, "both.y");
    expect(!got, ".git/info/exclude should beat core.excludesFile");
    got = is_ignored(repo, "only-global.y");
    expect(got, "core.excludesFile should count");
    if !have_git() skip(t, no_git(t));
    run_git(t, path, "check-ignore", "--no-index", "-q", "--", "both.y", expect_exit = 1);
    run_git(t, path, "check-ignore", "--no-index", "-q", "--", "only-global.y");
} @test

// ---- Each kind of path the guards look at, and each way of not being able to tell

// A plain file where a folder belongs: nothing to follow, so the file's children are simply absent, and it's restored.
a_file_where_a_folder_was_is_no_link :: (t: *Test) {
    repo, path := new_repository(t, "file-for-folder");
    defer close(*repo);
    write_file(t, repo, "d/f.txt", "inner\n");
    base := commit_all(t, repo, "Base\n");
    expect(file_delete(tprint("%/d/f.txt", path)));
    expect(delete_directory(tprint("%/d", path)));
    write_file(t, repo, "d", "a file now\n");
    error := reset(repo, base, .HARD);
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/d/f.txt", path)), "inner\n");
} @test

// What can't be looked at, in a merge result, whether it's the path or a folder above it.
merges_refuse_what_they_cant_check :: (t: *Test) {
    pin_temp_dir(t);
    long_name := builder_to_string(*make_long_name(),, temp);
    for as_folder: bool.[false, true] {
        repo, path := new_repository(t, tprint("merge-long-%", as_folder));
        defer close(*repo);
        write_file(t, repo, "a.txt", "a\n");
        base := commit_all(t, repo, "Base\n");
        blob := write_blob(repo, "x\n");
        tree := lookup_tree(repo, resolve_revision(repo, "HEAD^{tree}"));
        defer close(*tree);
        builder := make_tree_builder(repo, tree);
        defer close(*builder);
        if as_folder {
            inner := make_tree_builder(repo);
            defer close(*inner);
            expect_equal(insert(*inner, "f", blob, .BLOB).code, Git_Error_Code.OK);
            expect_equal(insert(*builder, long_name, write_tree(*inner), .TREE).code, Git_Error_Code.OK);
        } else {
            expect_equal(insert(*builder, long_name, blob, .BLOB).code, Git_Error_Code.OK);
        }
        side := create_commit(repo, "", ADA, ADA, "Long\n", write_tree(*builder), .[base]);
        write_file(t, repo, "b.txt", "b\n");
        commit_all(t, repo, "B\n");
        error := cherry_pick(repo, side);
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect(contains(error.message, "couldn't tell"), error.message);
    }
} @test

// HEAD's folders count in a merge and in a stash, where the result has lost d/f.txt.
merges_and_stashes_look_at_heads_folders :: (t: *Test) {
    {
        c := link_case(t, "merge-head-folder");
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        make_branch(t, c.repo, "side", c.tip);
        switch_to(t, c.repo, "side");
        expect(file_delete(tprint("%/d/f.txt", c.path)));
        side := commit_all(t, c.repo, "Removes d\n");
        switch_to(t, c.repo, "main");
        write_file(t, c.repo, "m.txt", "m\n");
        commit_all(t, c.repo, "M\n");
        replace_with_link(t, c, "d", c.outside_folder, to_folder = true);
        write_entire_file(tprint("%/f.txt", c.outside_folder), OUTSIDE_TEXT);
        error := merge(c.repo, side);
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect(contains(error.message, "symbolic link 'd'"), error.message);
        expect_outside_untouched(t, c);
    }
    {
        c := link_case(t, "stash-head-folder");
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        // A stash of d/f.txt being deleted, so neither of its trees has it. Only HEAD does.
        index := open_index(c.repo);
        defer close(*index);
        expect(file_delete(tprint("%/d/f.txt", c.path)));
        expect_equal(remove_path(*index, "d/f.txt").code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
        _, stash_error := stash_save(c.repo, ADA);
        expect(stash_error.code == .OK, error_text(stash_error));
        replace_with_link(t, c, "d", c.outside_folder, to_folder = true);
        error := stash_apply(c.repo);
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect(contains(error.message, "symbolic link 'd'"), error.message);
        expect_outside_untouched(t, c);
    }
} @test

// A stash whose index had a link and whose working tree a file: the file's in the stash's own tree alone.
a_stash_of_a_file_over_a_staged_link_cant_write_through_one :: (t: *Test) {
    pin_temp_dir(t); // Before the tprint below, which would otherwise overwrite the test's folder name.
    for ignore_case: bool.[false, true] {
        c := link_case(t, tprint("stash-own-tree-%", ignore_case));
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        // With core.ignorecase on, as on Windows and macOS by default, libgit2 stashes this differently: see below.
        // core.symlinks is on, where links work, so that it's the only difference. The index reads these when it's
        // opened, so the repository is opened again.
        {
            config := open_config(c.repo, .LOCAL);
            defer close(*config);
            expect_equal(set_bool(config, "core.ignorecase", ignore_case).code, Git_Error_Code.OK);
            expect_equal(set_bool(config, "core.symlinks", true).code, Git_Error_Code.OK);
        }
        close(*c.repo);
        reopen_error: Git_Error;
        c.repo, reopen_error = open_repository(c.path);
        expect(reopen_error.code == .OK, error_text(reopen_error));
        index := open_index(c.repo);
        defer close(*index);
        expect_equal(add_data(*index, "a.txt", c.outside_file, .LINK).code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
        write_file(t, c.repo, "a.txt", "work in progress\n");
        stash_id, stash_error := stash_save(c.repo, ADA);
        expect(stash_error.code == .OK, error_text(stash_error));
        stash_commit := lookup_commit(c.repo, stash_id);
        defer close(*stash_commit);
        own_tree := lookup_tree(c.repo, tree_id(stash_commit));
        defer close(*own_tree);
        own_entry, own_error := entry_by_path(own_tree, "a.txt");
        replace_with_link(t, c, "a.txt", c.outside_file);
        if !ignore_case {
            // The file is in the stash's own tree, to be written where the link is.
            expect(own_error.code == .OK, error_text(own_error));
            expect_equal(own_entry.mode, Git_File_Mode.BLOB);
            for 0..1 {
                options: Git_Stash_Apply_Options;
                if it == 1 options.checkout.strategy = .FORCE;
                error := stash_apply(c.repo, 0, options);
                expect_equal(error.code, Git_Error_Code.CONFLICT);
                expect(contains(error.message, "symbolic link 'a.txt'"), error.message);
                expect_outside_untouched(t, c);
            }
        } else {
            // libgit2 1.9.7 leaves a.txt out of the stash's own tree here, losing the file's text (seen on Windows in run
            // 48491225134, and on Linux with core.ignorecase on). HEAD has it as a file, so it's refused all the same.
            expect_equal(own_error.code, Git_Error_Code.NOT_FOUND);
            for 0..1 {
                options: Git_Stash_Apply_Options;
                if it == 1 options.checkout.strategy = .FORCE;
                expect_equal(stash_apply(c.repo, 0, options).code, Git_Error_Code.CONFLICT);
            }
            expect_outside_untouched(t, c);
        }
    }
} @test

// Both sides of a rename in a patch.
patches_are_checked_on_both_sides_of_a_rename :: (t: *Test) {
    c := link_case(t, "patch-rename");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    from_link := "diff --git a/d/f.txt b/moved.txt\nsimilarity index 100%\nrename from d/f.txt\nrename to moved.txt\n";
    to_link := "diff --git a/a.txt b/lk/moved.txt\nsimilarity index 100%\nrename from a.txt\nrename to lk/moved.txt\n";
    replace_with_link(t, c, "d", c.outside_folder, to_folder = true);
    expect(make_symlink(c.outside_folder, tprint("%/lk", c.path), to_folder = true));
    for text: string.[from_link, to_link] {
        diff, error := parse_patch(text);
        defer close(*diff);
        expect_equal(error.code, Git_Error_Code.OK);
        expect_equal(delta_count(diff), 1);
        for deltas(diff) expect(it.old_path != it.new_path);
        applied := apply(c.repo, diff, .WORKDIR);
        expect_equal(applied.code, Git_Error_Code.CONFLICT);
        expect(contains(applied.message, "symbolic link"), applied.message);
        expect_outside_untouched(t, c);
    }
} @test

// As `git check-ignore` reads a path with a trailing "/": as text, and by its own folder's rules.
a_trailing_slash_reads_the_folders_own_rules :: (t: *Test) {
    pin_temp_dir(t);
    Case :: struct { root: string; nested: string; path: string; ignored: bool; }
    cases := Case.[
        .{ "foo/**\n", "", "foo/", true },
        .{ "foo/**\n", "", "foo", false },
        .{ "", "**/\n", "foo/", true },
        .{ "", "  \n", "foo/", true },
        .{ "", "/\n", "foo/", true },
        .{ "", "*.log\n", "foo/", false },
        // A lone "/" is an empty pattern for folders, matched against the path from its file's folder, as
        // `git check-ignore --no-index` answered with these files on disk.
        .{ "", "/\n", "foo/inner/", true },
        .{ "", "/\n", "foo/inner", false },
        .{ "", "/\n", "foo/x", false },
        .{ "", "/\n", "e/", false },
        .{ "/\n", "", "e/", true },
        .{ "/\n", "", "foo/inner/", true },
        .{ "/\n", "", "top", false },
        // But only for a folder that's there: a lone spaces line has no such need.
        .{ "", "/\n", "foo/none/", false },
        .{ "", "/\n", "foo/x/", false },
        .{ "", "  \n", "foo/none/", true },
        .{ "", "  \n", "foo/x/", true },
        // A line of only "\r" is one too.
        .{ "", "x\n\r\n", "foo/none/", true },
        .{ "", "x\n\r\n", "foo/inner", false },
    ];
    for cases {
        repo, path := new_repository(t, tprint("slash-%", it_index));
        defer close(*repo);
        write_file(t, repo, ".gitignore", it.root);
        write_file(t, repo, "foo/.gitignore", it.nested);
        write_file(t, repo, "foo/x", "x\n");
        write_file(t, repo, "foo/inner/y", "y\n");
        write_file(t, repo, "e/z", "z\n");
        write_file(t, repo, "top", "top\n");
        got := is_ignored(repo, it.path);
        expect(got == it.ignored, tprint("% with % and % should be %", it.path, it.root, it.nested, it.ignored));
        if have_git() {
            _, ok := run_git(t, path, "check-ignore", "--no-index", "-q", "--", it.path, expect_exit = ifx it.ignored then cast(s32) 0 else 1);
            expect(ok, tprint("git disagrees about % with % and %", it.path, it.root, it.nested));
        }
    }
    if !have_git() skip(t, no_git(t));
} @test

// A link changed on both sides is a conflict whose every stage is a link. It's still refused where a link is on disk:
// what libgit2 writes for a conflict isn't the link it removes first for a clean one.
a_conflict_between_links_is_refused_over_a_link :: (t: *Test) {
    c := link_case(t, "link-conflict");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    {
        config := open_config(c.repo, .LOCAL);
        defer close(*config);
        expect_equal(set_bool(config, "core.symlinks", true).code, Git_Error_Code.OK);
    }
    close(*c.repo);
    reopen_error: Git_Error;
    c.repo, reopen_error = open_repository(c.path);
    expect(reopen_error.code == .OK, error_text(reopen_error));
    replace_with_link(t, c, "a.txt", "base-target");
    base := commit_all(t, c.repo, "Base link\n");
    make_branch(t, c.repo, "side", base);
    switch_to(t, c.repo, "side");
    expect(delete_link(tprint("%/a.txt", c.path)));
    replace_with_link(t, c, "a.txt", "side-target");
    side := commit_all(t, c.repo, "Side link\n");
    switch_to(t, c.repo, "main");
    expect(delete_link(tprint("%/a.txt", c.path)));
    replace_with_link(t, c, "a.txt", c.outside_file);
    ours := commit_all(t, c.repo, "Our link\n");
    for 0..1 {
        error: Git_Error;
        if it == 0 error = merge(c.repo, side);
        else error = cherry_pick(c.repo, side);
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect(contains(error.message, "symbolic link 'a.txt'"), error.message);
        expect_outside_untouched(t, c);
        expect(is_zero(resolve_revision(c.repo, "MERGE_HEAD")), "a refused merge left MERGE_HEAD");
    }
} @test

// A submodule whose folder HEAD tracks as a link, with the gitlink only staged: the link on disk is still refused.
a_submodule_over_a_tracked_link_is_refused :: (t: *Test) {
    pin_temp_dir(t);
    lib, lib_path := new_repository(t, "tracked-link-lib");
    defer close(*lib);
    write_file(t, lib, "lib.txt", "library\n");
    lib_commit := commit_all(t, lib, "Library\n");
    repo, path := new_repository(t, "tracked-link-sub");
    defer close(*repo);
    outside := tprint("%/tracked-link-sub-outside", temp_dir(t));
    make_directory_if_it_does_not_exist(outside, recursive = true);
    if !make_symlink(outside, tprint("%/s", path), to_folder = true) skip(t, no_links(t));
    gitmodules := tprint("[submodule \"s\"]\n\tpath = s\n\turl = %\n", file_url(lib_path));
    write_file(t, repo, ".gitmodules", gitmodules);
    with_link := make_tree_builder(repo);
    defer close(*with_link);
    expect_equal(insert(*with_link, ".gitmodules", write_blob(repo, gitmodules), .BLOB).code, Git_Error_Code.OK);
    expect_equal(insert(*with_link, "s", write_blob(repo, replace(outside, "\\", "/",, temp)), .LINK).code, Git_Error_Code.OK);
    _, commit_error := create_commit(repo, "HEAD", ADA, ADA, "A link\n", write_tree(*with_link));
    expect_equal(commit_error.code, Git_Error_Code.OK);
    with_gitlink := make_tree_builder(repo);
    defer close(*with_gitlink);
    expect_equal(insert(*with_gitlink, ".gitmodules", write_blob(repo, gitmodules), .BLOB).code, Git_Error_Code.OK);
    expect_equal(insert(*with_gitlink, "s", lib_commit, .COMMIT).code, Git_Error_Code.OK);
    staged, tree_error := lookup_tree(repo, write_tree(*with_gitlink));
    defer close(*staged);
    expect(tree_error.code == .OK, error_text(tree_error));
    index := open_index(repo);
    defer close(*index);
    expect_equal(read_tree(*index, staged).code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    error := update_submodule(repo, "s");
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect(contains(error.message, "symbolic link 's'"), error.message);
    names := file_list(outside, recursive = true, follow_directory_symlinks = false,, temp);
    expect_equal(names.count, 0);
} @test

// ---- What an independent check of the guard got past: each of these once wrote or deleted outside the repository

// link_case, with core.symlinks on for sure, so links are tracked as links: it's off on Windows by default, and libgit2 keeps
// what it first read, so the repository is opened again.
tracked_links_case :: (t: *Test, name: string) -> Link_Case {
    c := link_case(t, name);
    if !c.links_work return c;
    turn_symlinks_on(*c.repo, c.path);
    return c;
}

turn_symlinks_on :: (repo: *Git_Repository, path: string) {
    {
        config := open_config(repo.*, .LOCAL);
        defer close(*config);
        expect_equal(set_bool(config, "core.symlinks", true).code, Git_Error_Code.OK);
    }
    close(repo);
    reopen_error: Git_Error;
    repo.*, reopen_error = open_repository(path);
    expect(reopen_error.code == .OK, error_text(reopen_error));
}

exclude_path :: (path: string, pattern: string) {
    write_entire_file(tprint("%/.git/info/exclude", path), tprint("%\n", pattern));
}

ten_lines :: (last: string) -> string {
    b: String_Builder;
    b.allocator = temp;
    for 1..9 print_to_builder(*b, "line %\n", it);
    print_to_builder(*b, "%\n", last);
    return builder_to_string(*b,, temp);
}

// No link moved out of the way is left in .git.
expect_nothing_kept :: (t: *Test, path: string, loc := #caller_location) {
    for file_list(tprint("%/.git", path), follow_directory_symlinks = false,, temp) {
        expect(!contains(it, "jai-git2"), tprint("left behind: %", it), loc);
    }
}

// The branch has the file a.txt and upstream a link there, so the rebase itself puts the link on disk. libgit2's abort moves HEAD
// back before its reset, so it no longer knows there was a link, and wrote a.txt through it.
aborting_a_rebase_replaces_upstreams_link :: (t: *Test) {
    Target :: enum { OUTSIDE; DANGLING; INSIDE; }
    pin_temp_dir(t);
    for target_value: enum_values_as_s64(Target) for after_conflict: bool.[false, true] {
        target := cast(Target) target_value;
        c := tracked_links_case(t, tprint("abort-%-%", target, after_conflict));
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        dangling := tprint("%/created", c.outside);
        make_branch(t, c.repo, "up", c.tip);
        write_file(t, c.repo, "fresh.txt", "mine\n");
        mine := commit_all(t, c.repo, "Mine\n");
        switch_to(t, c.repo, "up");
        name := c.outside_file;
        if target == .DANGLING name = dangling;
        if target == .INSIDE name = "fresh.txt";
        replace_with_link(t, c, "a.txt", name);
        write_file(t, c.repo, "fresh.txt", "theirs\n");
        up := commit_all(t, c.repo, "A link\n");
        switch_to(t, c.repo, "main");

        rebase, error := start_rebase(c.repo, up);
        defer close(*rebase);
        expect(error.code == .OK, error_text(error));
        if after_conflict {
            _, _, next_error := next_operation(*rebase);
            expect(next_error.code == .OK, error_text(next_error));
            expect_equal(read_file(t, tprint("%/fresh.txt", c.path)).count > 12, true); // With conflict markers.
        }
        error = abort(*rebase);
        expect(error.code == .OK, error_text(error));
        expect_equal(read_file(t, tprint("%/a.txt", c.path)), "tracked\n");
        expect_equal(read_file(t, tprint("%/fresh.txt", c.path)), "mine\n");
        expect(head_id(c.repo) == mine);
        expect_outside_untouched(t, c);
        expect(!file_exists(dangling), "created through the dangling link");
        expect_clean(t, c.repo);
        expect_nothing_kept(t, c.path);
    }
} @test

// Where a stash's file meets a folder, libgit2 writes "<path>~<label>" beside it.
a_stash_cant_write_a_side_file_through_a_link :: (t: *Test) {
    pin_temp_dir(t);
    number := 0;
    for label: string.["x~Stashed changes", "x~Updated upstream", "x~Stashed changes_0"] for pop: bool.[false, true] for strategy: Git_Checkout_Strategy.[0, .FORCE, .ALLOW_CONFLICTS] {
        number += 1;
        c := tracked_links_case(t, tprint("stash-side-%", number));
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        write_file(t, c.repo, "x", "file\n");
        commit_all(t, c.repo, "X\n");
        write_file(t, c.repo, "x", "edited\n");
        _, error := stash_save(c.repo, ADA);
        expect(error.code == .OK, error_text(error));
        expect(file_delete(tprint("%/x", c.path)));
        write_file(t, c.repo, "x/inside", "in\n");
        commit_all(t, c.repo, "X is a folder\n");
        dangling := tprint("%/created", c.outside);
        expect(make_symlink(dangling, tprint("%1/%2", c.path, label)));
        options := Git_Stash_Apply_Options.{ checkout = .{ strategy = strategy } };
        if pop error = stash_pop(c.repo, 0, options);
        else error = stash_apply(c.repo, 0, options);
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect(contains(error.message, label), error.message);
        expect(!file_exists(dangling), "created through the dangling link");
        expect_outside_untouched(t, c);
        kept := 0;
        for stashes(c.repo) kept += 1;
        expect_equal(kept, 1);
    }
} @test

// HEAD renamed the stashed file, so libgit2 writes the stash's change at a name that's in none of the stash's commits.
a_stash_follows_a_rename_to_no_link :: (t: *Test) {
    pin_temp_dir(t);
    number := 0;
    for conflict: bool.[false, true] for pop: bool.[false, true] for strategy: Git_Checkout_Strategy.[0, .FORCE, .ALLOW_CONFLICTS] {
        number += 1;
        c := tracked_links_case(t, tprint("stash-rename-%", number));
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        write_file(t, c.repo, "before.txt", ten_lines("base"));
        commit_all(t, c.repo, "Before\n");
        write_file(t, c.repo, "before.txt", ten_lines("stashed"));
        _, error := stash_save(c.repo, ADA);
        expect(error.code == .OK, error_text(error));
        expect(file_delete(tprint("%/before.txt", c.path)));
        write_file(t, c.repo, "after.txt", ten_lines(ifx conflict then "head" else "base"));
        commit_all(t, c.repo, "After\n");
        replace_with_link(t, c, "after.txt", c.outside_file);
        options := Git_Stash_Apply_Options.{ checkout = .{ strategy = strategy } };
        if pop error = stash_pop(c.repo, 0, options);
        else error = stash_apply(c.repo, 0, options);
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect(contains(error.message, "symbolic link 'after.txt'"), error.message);
        expect_outside_untouched(t, c);
    }
} @test

// The library had d/f.txt and d/kept.txt, and the recorded commit has no d, and another a.txt. Removing d/f.txt went through
// a link at d and deleted the file outside.
updating_a_submodule_never_deletes_through_a_link :: (t: *Test) {
    pin_temp_dir(t);
    for nested: bool.[false, true] for strategy: Git_Checkout_Strategy.[0, .FORCE] {
        name := tprint("sub-remove-%-%", nested, cast(u32) strategy);
        folder := ifx nested then "d/e" else "d";
        repo, path, lib, first := submodule_with_commit(t, name);
        defer close(*repo);
        defer close(*lib);
        write_file(t, lib, tprint("%/f.txt", folder), "inner\n");
        with_folder := commit_all(t, lib, "With d\n");
        record_submodule(t, repo, with_folder);
        error := update_submodule(repo, "sub");
        expect(error.code == .OK, error_text(error));
        expect_equal(read_file(t, tprint("%1/sub/%2/f.txt", path, folder)), "inner\n");
        record_submodule(t, repo, first);

        outside := tprint("%/%-outside", temp_dir(t), name);
        make_directory_if_it_does_not_exist(outside, recursive = true);
        write_entire_file(tprint("%/f.txt", outside), OUTSIDE_TEXT);
        expect(delete_directory_tree(tprint("%1/sub/%2", path, folder)));
        if !make_symlink(outside, tprint("%1/sub/%2", path, folder), to_folder = true) skip(t, no_links(t));
        error = update_submodule(repo, "sub", .{ checkout = .{ strategy = strategy } });
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect_equal(read_file(t, tprint("%/f.txt", outside)), OUTSIDE_TEXT);
    }
} @test

// Makes the parent record `id` for "sub", in a commit and the index.
record_submodule :: (t: *Test, repo: Git_Repository, id: Git_Oid) {
    tree := lookup_tree(repo, resolve_revision(repo, "HEAD^{tree}"));
    defer close(*tree);
    builder := make_tree_builder(repo, tree);
    defer close(*builder);
    expect_equal(insert(*builder, "sub", id, .COMMIT).code, Git_Error_Code.OK);
    new_tree := write_tree(*builder);
    _, error := create_commit(repo, "HEAD", ADA, ADA, "Moves the submodule\n", new_tree, .[head_id(repo)]);
    expect_equal(error.code, Git_Error_Code.OK);
    changed := lookup_tree(repo, new_tree);
    defer close(*changed);
    index := open_index(repo);
    defer close(*index);
    expect_equal(read_tree(*index, changed).code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
}

// Cloning a submodule writes its ".git" file.
a_submodules_git_file_is_never_a_link :: (t: *Test) {
    pin_temp_dir(t);
    for dangling: bool.[true, false] {
        repo, path, lib, first := submodule_with_commit(t, tprint("sub-git-link-%", dangling));
        defer close(*repo);
        defer close(*lib);
        outside := tprint("%/sub-git-link-outside-%", temp_dir(t), dangling);
        if !dangling write_entire_file(outside, OUTSIDE_TEXT);
        if !make_symlink(outside, tprint("%/sub/.git", path)) skip(t, no_links(t));
        error := update_submodule(repo, "sub");
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect(contains(error.message, "symbolic link 'sub/.git'"), error.message);
        if dangling expect(!file_exists(outside), "created through the dangling link");
        else expect_equal(read_file(t, outside), OUTSIDE_TEXT);
        expect(!file_exists(tprint("%/.git/modules/sub", path)), "cloned before it was refused");
    }
} @test

// With no index file, libgit2 takes it that there was nothing here before, HEAD's links included.
with_no_index_a_link_is_still_seen :: (t: *Test) {
    Way :: enum { RESET; CHECKOUT_FORCED; CHECKOUT_IGNORED; FAST_FORWARD_IGNORED; }
    pin_temp_dir(t);
    for way_value: enum_values_as_s64(Way) {
        way := cast(Way) way_value;
        c := tracked_links_case(t, tprint("no-index-%", way));
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        replace_with_link(t, c, "a.txt", c.outside_file);
        with_link := commit_all(t, c.repo, "A link\n");
        expect(delete_link(tprint("%/a.txt", c.path)));
        write_file(t, c.repo, "a.txt", "a file again\n");
        with_file := commit_all(t, c.repo, "A file\n");
        expect_equal(reset(c.repo, with_link, .HARD).code, Git_Error_Code.OK);
        close(*c.repo);
        expect(file_delete(tprint("%/.git/index", c.path)));
        exclude_path(c.path, "a.txt");
        open_error: Git_Error;
        c.repo, open_error = open_repository(c.path);
        expect_equal(open_error.code, Git_Error_Code.OK);

        error: Git_Error;
        if way == {
            case .RESET; error = reset(c.repo, with_file, .HARD);
            case .CHECKOUT_FORCED; error = checkout_tree(c.repo, with_file, .{ strategy = .FORCE });
            case .CHECKOUT_IGNORED; error = checkout_tree(c.repo, with_file);
            case .FAST_FORWARD_IGNORED; error = fast_forward(c.repo, with_file);
        }
        expect_outside_untouched(t, c);
        if way == .RESET || way == .CHECKOUT_FORCED {
            expect(error.code == .OK, error_text(error));
            expect_equal(read_file(t, tprint("%/a.txt", c.path)), "a file again\n");
        } else {
            expect_equal(error.code, Git_Error_Code.CONFLICT);
            expect_equal(read_file(t, tprint("%/a.txt", c.path)), OUTSIDE_TEXT); // Still the link.
        }
        expect_nothing_kept(t, c.path);
    }
} @test

// ---- Links that the operation itself would make: nothing is on disk beforehand, so only the names give these away

// A branch brings a dangling link named as the side file its own conflict would get. The label is the commit's summary in a
// rebase, so whoever wrote the branch knows it. Links are made before conflicts are written.
a_branch_cant_bring_the_link_its_conflict_writes_through :: (t: *Test) {
    Way :: enum { REBASE; CHERRY_PICK; MERGE; REVERT; }
    pin_temp_dir(t);
    for way_value: enum_values_as_s64(Way) {
        way := cast(Way) way_value;
        c := tracked_links_case(t, tprint("own-side-link-%", way));
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        dangling := tprint("%/created", c.outside);
        write_file(t, c.repo, "x", "base\n");
        base := commit_all(t, c.repo, "X\n");
        make_branch(t, c.repo, "ours", base);
        add_links :: (path: string, target: string) {
            for string.["x~Theirs", "x~side", "x~HEAD", "x~refs"] expect(make_symlink(target, tprint("%1/%2", path, it)));
        }
        // For a revert, the commit that takes these away.
        write_file(t, c.repo, "x", "theirs\n");
        add_links(c.path, dangling);
        theirs := commit_all(t, c.repo, "Theirs");
        if way == .REVERT {
            for string.["x~Theirs", "x~side", "x~HEAD", "x~refs"] expect(delete_link(tprint("%1/%2", c.path, it)));
            write_file(t, c.repo, "x", "after\n");
            theirs = commit_all(t, c.repo, "Takes them away");
            expect(file_delete(tprint("%/x", c.path)));
            write_file(t, c.repo, "x/inside", "in\n");
            commit_all(t, c.repo, "X is a folder\n");
        } else {
            switch_to(t, c.repo, "ours");
            expect(file_delete(tprint("%/x", c.path)));
            write_file(t, c.repo, "x/inside", "in\n");
            commit_all(t, c.repo, "X is a folder\n");
        }
        error: Git_Error;
        if way == {
            case .REBASE;
                ours := head_id(c.repo);
                switch_to(t, c.repo, "main");
                rebase:, error = start_rebase(c.repo, ours);
                defer close(*rebase);
                expect(error.code == .OK, error_text(error));
                _, _, error = next_operation(*rebase);
            case .CHERRY_PICK; error = cherry_pick(c.repo, theirs);
            case .MERGE; error = merge(c.repo, theirs);
            case .REVERT; error = revert(c.repo, theirs);
        }
        expect(error.code == .CONFLICT, tprint("%: %", way, error_text(error)));
        expect(contains(error.message, "would make the symbolic link 'x~"), error.message);
        expect(!file_exists(dangling), "created through the dangling link");
        expect_outside_untouched(t, c);
    }
} @test

// The same from a stash, with the link staged, or new: new files are written by a checkout of their own, before the rest.
a_stash_cant_bring_the_link_it_writes_through :: (t: *Test) {
    pin_temp_dir(t);
    for staged: bool.[false, true] for same_path: bool.[false, true] {
        if staged && same_path continue; // All written together, with nothing to go through.
        c := tracked_links_case(t, tprint("stash-own-link-%-%", staged, same_path));
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        dangling := tprint("%/created", c.outside);
        write_file(t, c.repo, "x", "file\n");
        commit_all(t, c.repo, "X\n");
        write_file(t, c.repo, "x", "edited\n");
        link := ifx same_path then "later" else "x~Stashed changes";
        expect(make_symlink(dangling, tprint("%1/%2", c.path, link)));
        if staged {
            index := open_index(c.repo);
            defer close(*index);
            expect_equal(add_path(*index, link).code, Git_Error_Code.OK);
            expect_equal(write(*index).code, Git_Error_Code.OK);
        }
        _, error := stash_save(c.repo, ADA, .{ include_untracked = true });
        expect(error.code == .OK, error_text(error));
        if same_path {
            write_file(t, c.repo, "later", "a file\n");
            commit_all(t, c.repo, "Later\n");
            expect(file_delete(tprint("%/later", c.path)));
        } else {
            expect(file_delete(tprint("%/x", c.path)));
            write_file(t, c.repo, "x/inside", "in\n");
            commit_all(t, c.repo, "X is a folder\n");
        }
        for strategy: Git_Checkout_Strategy.[0, .FORCE] {
            error = stash_apply(c.repo, 0, .{ checkout = .{ strategy = strategy } });
            expect(error.code == .CONFLICT, error_text(error));
            expect(contains(error.message, tprint("would make the symbolic link '%'", link)), error.message);
            expect(!file_exists(dangling), "created through the dangling link");
            expect_outside_untouched(t, c);
        }
    }
} @test

// A tree can name "d" twice, as a link and as a folder with a submodule in it, and libgit2 makes submodules' folders last. No
// `git` command makes such a tree, but anyone can write one and have it cloned.
a_tree_with_a_link_and_a_folder_of_one_name_is_refused :: (t: *Test) {
    c := tracked_links_case(t, "twice-named");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    inner: String_Builder;
    inner.allocator = temp;
    raw_entry(*inner, "160000", "made", c.base);
    inner_tree, inner_error := write_object(c.repo, builder_to_string(*inner,, temp), .TREE);
    expect(inner_error.code == .OK, error_text(inner_error));
    link_blob := write_blob(c.repo, replace(c.outside_folder, "\\", "/",, temp));
    outer: String_Builder;
    outer.allocator = temp;
    raw_entry(*outer, "120000", "l", link_blob);
    raw_entry(*outer, "40000", "l", inner_tree);
    tree, tree_error := write_object(c.repo, builder_to_string(*outer,, temp), .TREE);
    expect(tree_error.code == .OK, error_text(tree_error));
    // And the same in a new folder, where nothing's on disk to look at.
    wrapper: String_Builder;
    wrapper.allocator = temp;
    raw_entry(*wrapper, "40000", "new", tree);
    wrapped_tree, wrapped_error := write_object(c.repo, builder_to_string(*wrapper,, temp), .TREE);
    expect(wrapped_error.code == .OK, error_text(wrapped_error));
    wrapped := checkout_tree(c.repo, wrapped_tree, .{ strategy = .FORCE });
    expect_equal(wrapped.code, Git_Error_Code.INVALID);
    expect(contains(wrapped.message, "'new/l' can't be checked out: its folder has it twice"), wrapped.message);
    text := tprint("tree %\nparent %\nauthor A <a@x> 1700000000 +0000\ncommitter A <a@x> 1700000000 +0000\n\nTwice\n", to_hex(tree), to_hex(c.tip));
    bad, bad_error := write_object(c.repo, text, .COMMIT);
    expect(bad_error.code == .OK, error_text(bad_error));

    for strategy: Git_Checkout_Strategy.[0, .FORCE] {
        error := checkout_tree(c.repo, bad, .{ strategy = strategy });
        expect_equal(error.code, Git_Error_Code.INVALID);
        expect(contains(error.message, "'l' can't be checked out: its folder has it twice"), error.message);
    }
    expect_equal(reset(c.repo, bad, .HARD).code, Git_Error_Code.INVALID);
    expect(!is_directory(tprint("%/made", c.outside_folder)), "made a folder outside");

    // A clone checks out by the same route. It's left there, as `git` leaves one it couldn't check out.
    expect_equal(reset(c.repo, bad, .SOFT).code, Git_Error_Code.OK);
    copy_path := tprint("%/twice-named-copy", temp_dir(t));
    copy, copy_error := clone(file_url(c.path), copy_path);
    close(*copy);
    expect_equal(copy_error.code, Git_Error_Code.INVALID);
    left, left_error := open_repository(copy_path);
    defer close(*left);
    expect_equal(left_error.code, Git_Error_Code.OK);
    expect(head_id(left) == bad);
    expect(!is_directory(tprint("%/made", c.outside_folder)), "the clone made a folder outside");
} @test

// A patch that makes a link, and a file below it.
a_patch_cant_make_a_link_and_go_through_it :: (t: *Test) {
    c := tracked_links_case(t, "patch-own-link");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    text := tprint("diff --git a/l b/l\nnew file mode 120000\n--- /dev/null\n+++ b/l\n@@ -0,0 +1 @@\n+%\n\\ No newline at end of file\ndiff --git a/l/new b/l/new\nnew file mode 100644\n--- /dev/null\n+++ b/l/new\n@@ -0,0 +1 @@\n+new\n", c.outside_folder);
    diff, parse_error := parse_patch(text);
    defer close(*diff);
    expect(parse_error.code == .OK, error_text(parse_error));
    for Git_Apply_Location.[.WORKDIR, .BOTH] expect_equal(apply(c.repo, diff, it).code, Git_Error_Code.CONFLICT);
    expect_outside_untouched(t, c);
} @test

// ---- The one way past: the module moves the link itself, and puts it back if it isn't replaced

a_link_goes_back_when_the_checkout_fails :: (t: *Test) {
    c := tracked_links_case(t, "put-back");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    replace_with_link(t, c, "a.txt", c.outside_file);
    replace_with_link(t, c, "fresh.txt", c.outside_folder, to_folder = true);
    with_links := commit_all(t, c.repo, "Links\n");
    expect(delete_link(tprint("%/a.txt", c.path)));
    expect(delete_link(tprint("%/fresh.txt", c.path)));
    write_file(t, c.repo, "a.txt", "file\n");
    write_file(t, c.repo, "fresh.txt", "file too\n");
    write_file(t, c.repo, "d/f.txt", "changed\n");
    with_files := commit_all(t, c.repo, "Files\n");
    expect_equal(reset(c.repo, with_links, .HARD).code, Git_Error_Code.OK);

    // Both links are clean, but a local change elsewhere stops the checkout: they're links again, and the status says so.
    write_file(t, c.repo, "d/f.txt", "local\n");
    expect_equal(checkout_tree(c.repo, with_files).code, Git_Error_Code.CONFLICT);
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), OUTSIDE_TEXT);
    expect_equal(read_file(t, tprint("%/fresh.txt/f.txt", c.path)), OUTSIDE_TEXT);
    for string.["a.txt", "fresh.txt"] {
        now, status_error := file_status(c.repo, it);
        expect(status_error.code == .OK && !now, tprint("% is %", it, now));
    }
    expect_nothing_kept(t, c.path);
    expect_outside_untouched(t, c);

    // Without it, both are replaced, and neither what they pointed to nor anything in it is gone.
    write_file(t, c.repo, "d/f.txt", "inner\n");
    error := checkout_tree(c.repo, with_files);
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), "file\n");
    expect_equal(read_file(t, tprint("%/fresh.txt", c.path)), "file too\n");
    expect_nothing_kept(t, c.path);
    expect_outside_untouched(t, c);
} @test

#if OS != .WINDOWS {

// A link in a folder that can't be written to can't be moved, so nothing may be written there.
a_link_that_cant_be_moved_stops_the_reset :: (t: *Test) {
    c := tracked_links_case(t, "cant-move");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    libc :: #system_library "libc";
    chmod :: (path: *u8, mode: u32) -> s32 #foreign libc;
    replace_with_link(t, c, "a.txt", c.outside_file);
    replace_with_link(t, c, "d/f.txt", c.outside_file);
    folder := tprint("%/d", c.path);
    expect(chmod(temp_c_string(folder), 0x16d) == 0); // 0555
    defer chmod(temp_c_string(folder), 0x1ed); // 0755
    if write_entire_file(tprint("%/probe", folder), "") skip(t, "this user can write to a read-only folder");
    // A dry run doesn't try.
    error := checkout_tree(c.repo, c.base, .{ strategy = .FORCE | .DRY_RUN });
    expect(error.code == .OK, error_text(error));
    error = reset(c.repo, c.base, .HARD);
    expect_equal(error.code, Git_Error_Code.ERROR);
    expect_equal(error.error_class, Git_Error_Class.OS);
    expect(contains(error.message, "couldn't move the symbolic link 'd/f.txt'"), error.message);
    expect_outside_untouched(t, c);
    expect(head_id(c.repo) == c.tip);
    // The one that could be moved is back.
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), OUTSIDE_TEXT);
    expect_nothing_kept(t, c.path);
} @test

}

// Inside a submodule too: the same checkout, so a clean link may become a file.
a_submodules_tracked_link_can_become_a_file :: (t: *Test) {
    repo, path, lib, first := submodule_with_commit(t, "sub-link-to-file");
    defer close(*repo);
    defer close(*lib);
    lib_path := tprint("%", workdir(lib));
    if !make_symlink("lib.txt", tprint("%l", lib_path)) skip(t, no_links(t));
    turn_symlinks_on(*lib, lib_path);
    with_link := commit_all(t, lib, "A link\n");
    expect(delete_link(tprint("%l", workdir(lib))));
    write_file(t, lib, "l", "a file\n");
    with_file := commit_all(t, lib, "A file\n");
    record_submodule(t, repo, with_link);
    expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.OK);
    inner := open_submodule(repo, "sub");
    inner_path := tprint("%", workdir(inner));
    turn_symlinks_on(*inner, inner_path);
    expect_equal(checkout_head(inner, .{ strategy = .FORCE }).code, Git_Error_Code.OK);
    close(*inner);
    record_submodule(t, repo, with_file);
    error := update_submodule(repo, "sub");
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/sub/l", path)), "a file\n");
    expect_equal(read_file(t, tprint("%/sub/lib.txt", path)), "library\n");
} @test

// A clone that stops halfway can be taken up again, and what's in the submodule's folder is kept. libgit2's own
// git_submodule_update would fail from then on, and empties the folder of that path in the process's working folder.
an_interrupted_submodule_clone_can_be_finished :: (t: *Test) {
    repo, path, lib, first := submodule_with_commit(t, "sub-interrupted");
    defer close(*repo);
    defer close(*lib);
    write_file(t, repo, "sub/mine.txt", "mine\n");
    options: Git_Submodule_Update_Options;
    on_progress(*options.callbacks, null, (user: *void, p: Git_Transfer_Progress) -> bool {
        return false;
    });
    expect_equal(update_submodule(repo, "sub", options).code, Git_Error_Code.USER);
    error := update_submodule(repo, "sub");
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/sub/lib.txt", path)), "library\n");
    expect_equal(read_file(t, tprint("%/sub/mine.txt", path)), "mine\n");
    inner := open_submodule(repo, "sub");
    defer close(*inner);
    expect(head_id(inner) == first);
    branch, branch_error := head_branch(inner);
    expect(branch_error.code == .OK && !branch, "HEAD should be detached");
} @test

// ---- Each guard looks at what its operation goes to

// `onto`, not `upstream`, is what a rebase checks out. Ignored files are overwritten without force.
starting_a_rebase_looks_at_where_it_goes :: (t: *Test) {
    c := tracked_links_case(t, "rebase-onto");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    make_branch(t, c.repo, "onto", c.tip);
    switch_to(t, c.repo, "onto");
    write_file(t, c.repo, "n.txt", "new\n");
    onto := commit_all(t, c.repo, "Onto\n");
    switch_to(t, c.repo, "main");
    write_file(t, c.repo, "m.txt", "m\n");
    commit_all(t, c.repo, "M\n");
    exclude_path(c.path, "n.txt");
    expect(make_symlink(c.outside_file, tprint("%/n.txt", c.path)));
    rebase, error := start_rebase(c.repo, c.tip, .{ onto = onto });
    defer close(*rebase);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect(contains(error.message, "symbolic link 'n.txt'"), error.message);
    expect_outside_untouched(t, c);
} @test

// The second step of a rebase, not the first again.
each_step_of_a_rebase_is_looked_at :: (t: *Test) {
    c := tracked_links_case(t, "rebase-steps");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    make_branch(t, c.repo, "up", c.tip);
    switch_to(t, c.repo, "up");
    write_file(t, c.repo, "u.txt", "u\n");
    up := commit_all(t, c.repo, "U\n");
    switch_to(t, c.repo, "main");
    for string.["one.txt", "two.txt", "three.txt"] {
        write_file(t, c.repo, it, "new\n");
        commit_all(t, c.repo, tprint("%\n", it));
    }
    rebase, error := start_rebase(c.repo, up);
    defer close(*rebase);
    expect(error.code == .OK, error_text(error));
    exclude_path(c.path, "t*.txt");
    _, more, first_error := next_operation(*rebase);
    expect(more && first_error.code == .OK, error_text(first_error));
    _, commit_error := commit_operation(*rebase, ADA);
    expect(commit_error.code == .OK, error_text(commit_error));
    expect(make_symlink(c.outside_file, tprint("%/two.txt", c.path)));
    _, _, error = next_operation(*rebase);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect(contains(error.message, "symbolic link 'two.txt'"), error.message);
    expect_outside_untouched(t, c);

    // And with the link gone, it goes on from there.
    expect(delete_link(tprint("%/two.txt", c.path)));
    steps := 0;
    for operations(*rebase) {
        steps += 1;
        _, commit_error = commit_operation(*rebase, ADA);
        expect(commit_error.code == .OK, error_text(commit_error));
    }
    expect_equal(rebase.error.code, Git_Error_Code.OK);
    expect_equal(steps, 2);
    expect_equal(finish(*rebase).code, Git_Error_Code.OK);
} @test

// Keeping the index, what's left is the index, so that's what's looked at, before there's a stash.
stashing_with_the_index_kept_looks_at_the_index :: (t: *Test) {
    c := tracked_links_case(t, "stash-keep");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    write_file(t, c.repo, "n.txt", "staged\n");
    index := open_index(c.repo);
    defer close(*index);
    expect_equal(add_path(*index, "n.txt").code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    replace_with_link(t, c, "n.txt", c.outside_file);
    write_file(t, c.repo, "a.txt", "edited\n");
    // With `paths`, nothing's moved out of the way, so it's refused.
    _, error := stash_save(c.repo, ADA, .{ keep_index = true, paths = .["a.txt"] });
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    for stashes(c.repo) expect(false, "a refused stash left a stash behind");
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), "edited\n");
    expect_outside_untouched(t, c);
    // Without, the link's replaced by what's staged.
    _, error = stash_save(c.repo, ADA, .{ keep_index = true });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/n.txt", c.path)), "staged\n");
    expect_outside_untouched(t, c);
} @test

// A file becoming a link's the other way about, so it's fine; a link becoming one is refused at the start, since a rebase wants a
// clean working tree and the link can't be moved. Going there first works.
a_rebase_onto_a_link_become_a_file_needs_a_checkout_first :: (t: *Test) {
    c := tracked_links_case(t, "rebase-type");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    replace_with_link(t, c, "a.txt", c.outside_file);
    with_link := commit_all(t, c.repo, "A link\n");
    make_branch(t, c.repo, "up", with_link);
    write_file(t, c.repo, "m.txt", "m\n");
    commit_all(t, c.repo, "M\n");
    switch_to(t, c.repo, "up");
    expect(delete_link(tprint("%/a.txt", c.path)));
    write_file(t, c.repo, "a.txt", "file\n");
    up := commit_all(t, c.repo, "A file\n");
    switch_to(t, c.repo, "main");
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), OUTSIDE_TEXT);

    rebase, error := start_rebase(c.repo, up);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect_equal(repository_state(c.repo), Git_Repository_State.NONE);
    close(*rebase);

    expect_equal(checkout_branch(c.repo, "up").code, Git_Error_Code.OK);
    rebase, error = start_rebase(c.repo, up, .{ branch = "main" });
    defer close(*rebase);
    expect(error.code == .OK, error_text(error));
    for operations(*rebase) {
        _, commit_error := commit_operation(*rebase, ADA);
        expect(commit_error.code == .OK, error_text(commit_error));
    }
    expect(rebase.error.code == .OK, error_text(rebase.error));
    expect_equal(finish(*rebase).code, Git_Error_Code.OK);
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), "file\n");
    expect_equal(read_file(t, tprint("%/m.txt", c.path)), "m\n");
    expect_outside_untouched(t, c);
} @test

// A side file goes beside its path, in a folder too, and its label can have a "/", such as a branch's.
side_files_are_looked_for_in_folders :: (t: *Test) {
    pin_temp_dir(t);
    for link, link_index: string.["d/x~HEAD", "d/x~feature/y"] {
        c := tracked_links_case(t, tprint("side-folders-%", link_index));
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        make_branch(t, c.repo, "side", c.tip);
        switch_to(t, c.repo, "side");
        write_file(t, c.repo, "d/x/inside", "in\n");
        side := commit_all(t, c.repo, "A folder\n");
        switch_to(t, c.repo, "main");
        write_file(t, c.repo, "d/x", "a file\n");
        commit_all(t, c.repo, "A file\n");
        dangling := tprint("%/created", c.outside);
        if link_index == 1 make_directory_if_it_does_not_exist(tprint("%/d/x~feature", c.path));
        expect(make_symlink(dangling, tprint("%1/%2", c.path, link)));
        error := merge(c.repo, side);
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect(contains(error.message, ifx link_index == 1 then "d/x~feature" else link), error.message);
        expect(!file_exists(dangling), "created through the dangling link");
    }
} @test

// What's staged counts, as this process holds it and as another has written it since.
the_index_is_looked_at_in_memory_and_on_disk :: (t: *Test) {
    pin_temp_dir(t);
    for by_another: bool.[false, true] {
        c := tracked_links_case(t, tprint("index-both-%", by_another));
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        index := open_index(c.repo);
        defer close(*index);
        expect(entry_count(index) > 0);
        if by_another {
            other := open_repository(c.path);
            defer close(*other);
            theirs := open_index(other);
            defer close(*theirs);
            expect_equal(add_data(*theirs, "s/f.txt", "staged\n").code, Git_Error_Code.OK);
            expect_equal(write(*theirs).code, Git_Error_Code.OK);
        } else {
            expect_equal(add_data(*index, "s/f.txt", "staged\n").code, Git_Error_Code.OK);
        }
        expect(make_symlink(c.outside_folder, tprint("%/s", c.path), to_folder = true));
        error := checkout_head(c.repo, .{ strategy = .FORCE | .NO_REFRESH });
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect(contains(error.message, "symbolic link 's'"), error.message);
        expect_outside_untouched(t, c);
    }
} @test

// With core.symlinks off, a link in the target is written as a file, so a link on disk is no safer there than anywhere.
with_symlinks_off_a_link_to_a_link_is_refused :: (t: *Test) {
    c := tracked_links_case(t, "link-to-link-off");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    replace_with_link(t, c, "a.txt", c.outside_file);
    first := commit_all(t, c.repo, "A link\n");
    expect(delete_link(tprint("%/a.txt", c.path)));
    expect(make_symlink("elsewhere", tprint("%/a.txt", c.path)));
    second := commit_all(t, c.repo, "Another\n");
    expect_equal(reset(c.repo, first, .HARD).code, Git_Error_Code.OK);
    {
        config := open_config(c.repo, .LOCAL);
        defer close(*config);
        expect_equal(set_bool(config, "core.symlinks", false).code, Git_Error_Code.OK);
    }
    close(*c.repo);
    open_error: Git_Error;
    c.repo, open_error = open_repository(c.path);
    expect_equal(open_error.code, Git_Error_Code.OK);
    expect_equal(checkout_tree(c.repo, second).code, Git_Error_Code.CONFLICT);
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), OUTSIDE_TEXT); // Still the link.
    error := reset(c.repo, second, .HARD);
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), "elsewhere");
    expect_outside_untouched(t, c);
} @test

// ---- Trees that `git` wouldn't make: anyone can write one and have it fetched

// A tree's entry as bytes, whatever its name. write_object checks nothing.
raw_entry :: (b: *String_Builder, mode: string, name: string, id: Git_Oid) {
    print_to_builder(b, "% %", mode, name);
    append(b, "\0");
    hex := to_hex(id);
    for 0..hex.count / 2 - 1 {
        digit :: (c: u8) -> u8 { return ifx c >= #char "a" then c - #char "a" + 10 else c - #char "0"; }
        append(b, digit(hex[it * 2]) * 16 + digit(hex[it * 2 + 1]));
    }
}

Raw_Entry :: struct {
    mode: string;
    name: string;
    id: Git_Oid;
}

raw_tree :: (repo: Git_Repository, entries: [] Raw_Entry) -> Git_Oid {
    b: String_Builder;
    b.allocator = temp;
    for entries raw_entry(*b, it.mode, it.name, it.id);
    id, error := write_object(repo, builder_to_string(*b,, temp), .TREE);
    expect(error.code == .OK, error_text(error));
    return id;
}

// A commit of any tree, on no branch. create_commit would check the tree.
raw_commit :: (repo: Git_Repository, tree: Git_Oid, parent: Git_Oid, message := "Raw\n") -> Git_Oid {
    text := tprint("tree %\nparent %\nauthor A <a@x> 1700000000 +0000\ncommitter A <a@x> 1700000000 +0000\n\n%", to_hex(tree), to_hex(parent), message);
    id, error := write_object(repo, text, .COMMIT);
    expect(error.code == .OK, error_text(error));
    return id;
}

// The whole way, with default options: a clone makes the link, and a later commit has an entry named "l/f.txt" beside it.
an_entry_with_a_slash_cant_reach_through_a_link :: (t: *Test) {
    c := tracked_links_case(t, "slash");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    evil := write_blob(c.repo, "evil\n");
    link := write_blob(c.repo, replace(c.outside_folder, "\\", "/",, temp));
    first := raw_commit(c.repo, raw_tree(c.repo, .[.{ "120000", "l", link }]), c.tip);
    second := raw_commit(c.repo, raw_tree(c.repo, .[.{ "120000", "l", link }, .{ "100644", "l/f.txt", evil }]), first);
    third := raw_commit(c.repo, raw_tree(c.repo, .[.{ "120000", "l", link }, .{ "100644", "l/new.txt", evil }]), first);
    expect_equal(reset(c.repo, first, .SOFT).code, Git_Error_Code.OK);
    copy_path := tprint("%/slash-copy", temp_dir(t));
    copy, error := clone(file_url(c.path), copy_path);
    defer close(*copy);
    expect(error.code == .OK, error_text(error));
    // Where core.symlinks is off, as on Windows by default, the clone has a file there. This puts the link it stands for.
    turn_symlinks_on(*copy, copy_path);
    expect(delete_link(tprint("%/l", copy_path)));
    expect(make_symlink(c.outside_folder, tprint("%/l", copy_path), to_folder = true));
    expect_equal(read_file(t, tprint("%/l/f.txt", copy_path)), OUTSIDE_TEXT); // Through the link.

    for string.["second", "third"] {
        target := ifx it_index == 0 then second else third;
        expect_equal(reset(c.repo, target, .SOFT).code, Git_Error_Code.OK);
        remote := lookup_remote(copy, "origin");
        error = fetch(*remote);
        close(*remote);
        expect(error.code == .OK, error_text(error));
        forced := Git_Checkout_Options.{ strategy = .FORCE };
        expect_bad_name :: (error: Git_Error, what: string, loc := #caller_location) {
            expect(error.code == .INVALID && contains(error.message, "it has a \"/\" in it"), tprint("%: %", what, error_text(error)), loc);
        }
        expect_bad_name(fast_forward(copy, target), "fast_forward");
        expect_bad_name(fast_forward(copy, target, forced), "fast_forward, forced");
        expect_bad_name(checkout_tree(copy, target), "checkout_tree");
        expect_bad_name(checkout_tree(copy, target, forced), "checkout_tree, forced");
        expect_bad_name(reset(copy, target, .HARD), "reset");
        rebase, rebase_error := start_rebase(copy, target);
        close(*rebase);
        expect_bad_name(rebase_error, "start_rebase");
        // libgit2 may refuse these itself, when it puts the name in an index.
        expect(merge(copy, target).code != .OK);
        expect(cherry_pick(copy, target).code != .OK);
        expect(revert(copy, target).code != .OK);
        expect_outside_untouched(t, c);
        expect(head_id(copy) == first);
    }
} @test

bad_names_are_refused_anywhere_in_a_tree :: (t: *Test) {
    pin_temp_dir(t);
    repo, path := new_repository(t, "names");
    defer close(*repo);
    write_file(t, repo, "a.txt", "a\n");
    base := commit_all(t, repo, "Base\n");
    blob := write_blob(repo, "x\n");
    inner := raw_tree(repo, .[.{ "100644", "x", blob }]);
    try_name :: (repo: Git_Repository, base: Git_Oid, mode: string, name: string, id: Git_Oid, deep: bool) -> Git_Error {
        tree := raw_tree(repo, .[.{ mode, name, id }]);
        if deep tree = raw_tree(repo, .[.{ "40000", "sub", raw_tree(repo, .[.{ "40000", "folder", tree }]) }]);
        return checkout_tree(repo, tree, .{ strategy = .FORCE | .DRY_RUN });
    }

    bad := string.[".", "..", "a/b", "/", "a/", "/a", "../a", ".git", ".GIT", ".gIt", ".git ", ".git.", ".git . .", ".git::$INDEX_ALLOCATION", ".git:x",
        "git~1", "GIT~1", "git~1.", "git~1:x", ".git\\x", "a\\.git", "a\\git~1\\b", ".g‌it", "‎.git‪", ".git﻿", ".⁪git"];
    for bad for deep: bool.[false, true] {
        error := try_name(repo, base, "100644", it, blob, deep);
        expect(error.code == .INVALID && contains(error.message, "can't be checked out"), tprint("'%' as a file: %", it, error_text(error)));
        error = try_name(repo, base, "40000", it, inner, deep);
        expect(error.code == .INVALID && contains(error.message, "can't be checked out"), tprint("'%' as a folder: %", it, error_text(error)));
    }
    // libgit2 can't read a tree with an empty name at all.
    for deep: bool.[false, true] expect(try_name(repo, base, "100644", "", blob, deep).code != .OK);
    // Only as a link.
    for string.[".gitmodules", ".GitModules", ".gitmodules .", ".gitmodules:x", "gitmod~1", "GITMOD~4", "gi7eba~1", "gi7eb~12", "g~123456", ".git‍modules"] {
        error := try_name(repo, base, "120000", it, blob, true);
        expect(error.code == .INVALID && contains(error.message, "can't be checked out"), tprint("'%' as a link: %", it, error_text(error)));
    }
    // Windows alone can't have these. A backslash in a name is a folder to it.
    for string.["a\\b", "..\\a", "a:b", "a*", "a?", "a\"b", "a<", "a>", "a|b", "a\tb", "a.", "a ", "...", "aux", "AUX.txt", "con .x", "nul", "prn.", "com1", "lpt9.c", "conin$", "com²"] {
        error := try_name(repo, base, "100644", it, blob, true);
        if OS == .WINDOWS expect(error.code == .INVALID && contains(error.message, "Windows"), tprint("'%': %", it, error_text(error)));
        else expect(error.code == .OK, tprint("'%': %", it, error_text(error)));
    }
    // And these are fine everywhere.
    for string.[".gitmodules", ".gitignore", ".gitattributes", ".github", ".gitx", "x.git", "git~2", "git~10", "gitmod~1", "gi7eba~1", "git", "..a", "a..b", "...a", "auxiliary", "com", "com10", "console", "é", "日本"] {
        error := try_name(repo, base, "100644", it, blob, true);
        expect(error.code == .OK, tprint("'%': %", it, error_text(error)));
    }
    for string.["gitmod~5", "gitmod~0", "gi7eba~0", "gi7ebb~1", "gi7eba~12", "gitmodules"] {
        error := try_name(repo, base, "120000", it, blob, true);
        expect(error.code == .OK, tprint("'%' as a link: %", it, error_text(error)));
    }
} @test

// What `git` wouldn't write, and libgit2 reads all the same.
broken_trees_are_refused :: (t: *Test) {
    repo, path := new_repository(t, "broken-trees");
    defer close(*repo);
    write_file(t, repo, "a.txt", "a\n");
    base := commit_all(t, repo, "Base\n");
    blob := write_blob(repo, "x\n");
    inner := raw_tree(repo, .[.{ "100644", "x", blob }]);
    Broken :: struct { tree: Git_Oid; why: string; }
    for Broken.[
        .{ raw_tree(repo, .[.{ "100644", "b", blob }, .{ "100644", "a", blob }]), "out of order" },
        .{ raw_tree(repo, .[.{ "40000", "a", inner }, .{ "100644", "a.b", blob }]), "out of order" },
        .{ raw_tree(repo, .[.{ "100644", "a", blob }, .{ "100644", "a", blob }]), "twice" },
        .{ raw_tree(repo, .[.{ "100644", "0", blob }, .{ "100644", "a", blob }, .{ "100644", "a-b", blob }, .{ "100644", "a.b", blob }, .{ "40000", "a", inner }]), "twice" },
        .{ raw_tree(repo, .[.{ "40000", "a", blob }]), "in name only" },
        .{ raw_tree(repo, .[.{ "0", "b", blob }]), "neither a file" },
        .{ raw_tree(repo, .[.{ "10644", "b", blob }]), "neither a file" },
    ] {
        error := checkout_tree(repo, it.tree, .{ strategy = .FORCE });
        expect(error.code == .INVALID && contains(error.message, it.why), tprint("%: %", it.why, error_text(error)));
        // Merging is refused before libgit2 reads them: it crashes on some.
        commit := raw_commit(repo, it.tree, base);
        for Git_Error.[merge(repo, commit), cherry_pick(repo, commit), revert(repo, commit)] {
            expect(it.code == .INVALID && contains(it.message, "can't be checked out"), error_text(it));
        }
        in_memory, memory_error := merge_commits(repo, base, commit);
        close(*in_memory);
        expect_equal(memory_error.code, Git_Error_Code.INVALID);
        // A fine commit after it, replayed, still starts from it.
        after := raw_commit(repo, raw_tree(repo, .[.{ "100644", "c", blob }]), commit);
        expect_equal(cherry_pick(repo, after).code, Git_Error_Code.INVALID);
        // Nor is it any better as what two fine commits come from.
        beside := raw_commit(repo, raw_tree(repo, .[.{ "100644", "e", blob }]), commit);
        in_memory, memory_error = merge_commits(repo, after, beside);
        close(*in_memory);
        expect_equal(memory_error.code, Git_Error_Code.INVALID);
    }
    good := raw_tree(repo, .[.{ "100644", "a.b", blob }, .{ "40000", "a", inner }, .{ "100644", "a0", blob }]);
    error := checkout_tree(repo, good, .{ strategy = .FORCE });
    expect(error.code == .OK, error_text(error));

    deep := inner;
    for 1..2100 deep = raw_tree(repo, .[.{ "40000", "d", deep }]);
    error = checkout_tree(repo, deep, .{ strategy = .FORCE | .DRY_RUN });
    expect(error.code == .INVALID && contains(error.message, "2048 deep"), error_text(error));
} @test

// Every guard reads names: from a stash's commits, the index and HEAD too. And there's a way back from such a HEAD.
bad_names_in_stashes_the_index_and_head :: (t: *Test) {
    repo, path := new_repository(t, "names-elsewhere");
    defer close(*repo);
    write_file(t, repo, "a.txt", "a\n");
    base := commit_all(t, repo, "Base\n");
    blob := write_blob(repo, "x\n");
    good := lookup_commit(repo, base);
    defer close(*good);
    good_tree := tree_id(good);
    bad_tree := raw_tree(repo, .[.{ "100644", "a.txt", blob }, .{ "100644", "b/c", blob }]);

    // A stash is a commit on refs/stash with a log, made here from a real one, with each of its trees in turn a bad one.
    write_file(t, repo, "a.txt", "edited\n");
    write_file(t, repo, "new.txt", "new\n");
    real, stash_error := stash_save(repo, ADA, .{ include_untracked = true });
    expect(stash_error.code == .OK, error_text(stash_error));
    log_path := tprint("%/.git/logs/refs/stash", path);
    for which: 0..3 {
        trees: [4] Git_Oid;
        stash := lookup_commit(repo, real);
        trees[0] = tree_id(stash);
        for 0..2 {
            parent := lookup_commit(repo, parent_id(stash, it));
            trees[it + 1] = tree_id(parent);
            close(*parent);
        }
        close(*stash);
        trees[which] = bad_tree;
        parents: [3] Git_Oid;
        parents[0] = raw_commit(repo, trees[1], base, "P0\n");
        parents[1] = raw_commit(repo, trees[2], base, "P1\n");
        parents[2] = raw_commit(repo, trees[3], base, "P2\n");
        text := tprint("tree %\nparent %\nparent %\nparent %\nauthor A <a@x> 1700000000 +0000\ncommitter A <a@x> 1700000000 +0000\n\nStash\n",
            to_hex(trees[0]), to_hex(parents[0]), to_hex(parents[1]), to_hex(parents[2]));
        made := write_object(repo, text, .COMMIT);
        write_entire_file(tprint("%/.git/refs/stash", path), tprint("%\n", to_hex(made)));
        write_entire_file(log_path, tprint("% % A <a@x> 1700000000 +0000\tmade\n", to_hex(real), to_hex(made)));
        for pop: bool.[false, true] {
            error: Git_Error;
            if pop error = stash_pop(repo);
            else error = stash_apply(repo);
            expect(error.code == .INVALID && contains(error.message, "'b/c' can't be checked out"), tprint("tree %: %", which, error_text(error)));
        }
        expect(!file_exists(tprint("%/new.txt", path)));
    }

    // HEAD. Everything that looks at the working tree refuses, and a reset of the index alone gets out of it.
    expect_equal(reset(repo, raw_commit(repo, bad_tree, base), .SOFT).code, Git_Error_Code.OK);
    expect_equal(checkout_tree(repo, good_tree).code, Git_Error_Code.INVALID);
    expect_equal(reset(repo, base, .HARD).code, Git_Error_Code.INVALID);
    expect_equal(reset(repo, base, .MIXED).code, Git_Error_Code.OK);
    expect_equal(reset(repo, base, .HARD).code, Git_Error_Code.OK);
} @test

// HEAD's paths count even where the index has lost them: libgit2 goes by HEAD for what to delete.
heads_folders_count_without_the_index :: (t: *Test) {
    c := tracked_links_case(t, "head-alone");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    without := raw_commit(c.repo, raw_tree(c.repo, .[.{ "100644", "a.txt", write_blob(c.repo, "tracked\n") }]), c.tip);
    index := open_index(c.repo);
    defer close(*index);
    expect_equal(remove_path(*index, "d/f.txt").code, Git_Error_Code.OK);
    expect_equal(write(*index).code, Git_Error_Code.OK);
    replace_with_link(t, c, "d", c.outside_folder, to_folder = true);
    for strategy: Git_Checkout_Strategy.[0, .FORCE] {
        error := checkout_tree(c.repo, without, .{ strategy = strategy });
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect(contains(error.message, "symbolic link 'd'"), error.message);
        expect_outside_untouched(t, c);
    }
} @test

// Where case doesn't count, "L" and "l" are one name.
with_ignorecase_a_link_and_a_folder_can_differ_by_case :: (t: *Test) {
    pin_temp_dir(t);
    for ignore_case: bool.[true, false] {
        c := tracked_links_case(t, tprint("case-names-%", ignore_case));
        defer close(*c.repo);
        if !c.links_work skip(t, no_links(t));
        {
            config := open_config(c.repo, .LOCAL);
            defer close(*config);
            expect_equal(set_bool(config, "core.ignorecase", ignore_case).code, Git_Error_Code.OK);
        }
        close(*c.repo);
        open_error: Git_Error;
        c.repo, open_error = open_repository(c.path);
        expect_equal(open_error.code, Git_Error_Code.OK);
        link := write_blob(c.repo, replace(c.outside_folder, "\\", "/",, temp));
        inner := raw_tree(c.repo, .[.{ "160000", "made", c.base }]);
        tree := raw_tree(c.repo, .[.{ "120000", "L", link }, .{ "40000", "l", inner }]);
        error := checkout_tree(c.repo, tree, .{ strategy = .FORCE | .DRY_RUN });
        if ignore_case expect(error.code == .CONFLICT && contains(error.message, "would make the symbolic link 'L'"), error_text(error));
        else expect(error.code == .OK, error_text(error));
    }
} @test

// ---- What a failure leaves

// A stash with a new file, and a change that's in the way of the rest of it.
a_stash_that_fails_has_restored_nothing :: (t: *Test) {
    pin_temp_dir(t);
    for pop: bool.[false, true] for reinstate: bool.[false, true] {
        repo, path := new_repository(t, tprint("stash-all-or-nothing-%-%", pop, reinstate));
        defer close(*repo);
        write_file(t, repo, "a.txt", "a\n");
        commit_all(t, repo, "Base\n");
        write_file(t, repo, "a.txt", "stashed\n");
        write_file(t, repo, "new.txt", "new\n");
        // Staged, so applying the stash stages it again: a dry run mustn't.
        write_file(t, repo, "staged.txt", "staged\n");
        index := open_index(repo);
        defer close(*index);
        expect_equal(add_path(*index, "staged.txt").code, Git_Error_Code.OK);
        expect_equal(write(*index).code, Git_Error_Code.OK);
        _, error := stash_save(repo, ADA, .{ include_untracked = true });
        expect(error.code == .OK, error_text(error));
        write_file(t, repo, "a.txt", "in the way\n");
        index_before := read_file(t, tprint("%/.git/index", path));
        options := Git_Stash_Apply_Options.{ reinstate_index = reinstate };
        if pop error = stash_pop(repo, 0, options);
        else error = stash_apply(repo, 0, options);
        expect_equal(error.code, Git_Error_Code.CONFLICT);
        expect(!file_exists(tprint("%/new.txt", path)), "the stash's new file was left behind");
        expect_equal(read_file(t, tprint("%/a.txt", path)), "in the way\n");
        expect(read_file(t, tprint("%/.git/index", path)) == index_before, "the index changed");

        // A dry run says what it would do, changes nothing and, popping, keeps the stash.
        write_file(t, repo, "a.txt", "a\n");
        options.checkout.strategy = .DRY_RUN;
        if pop error = stash_pop(repo, 0, options);
        else error = stash_apply(repo, 0, options);
        expect(error.code == .OK, error_text(error));
        expect(!file_exists(tprint("%/new.txt", path)));
        expect(read_file(t, tprint("%/.git/index", path)) == index_before, "a dry run wrote the index");
        expect_equal(read_file(t, tprint("%/a.txt", path)), "a\n");
        count := 0;
        for stashes(repo) count += 1;
        expect_equal(count, 1);

        // And now it works.
        options.checkout.strategy = 0;
        if pop error = stash_pop(repo, 0, options);
        else error = stash_apply(repo, 0, options);
        expect(error.code == .OK, error_text(error));
        expect_equal(read_file(t, tprint("%/new.txt", path)), "new\n");
        expect_equal(read_file(t, tprint("%/a.txt", path)), "stashed\n");
    }
} @test

// Another process has the index: said before any file changes, not after.
a_locked_index_is_seen_first :: (t: *Test) {
    repo, path := new_repository(t, "locked");
    defer close(*repo);
    write_file(t, repo, "a.txt", "one\n");
    one := commit_all(t, repo, "One\n");
    write_file(t, repo, "a.txt", "two\n");
    two := commit_all(t, repo, "Two\n");
    write_file(t, repo, "a.txt", "stashed\n");
    _, stash_error := stash_save(repo, ADA);
    expect_equal(stash_error.code, Git_Error_Code.OK);
    lock := tprint("%/.git/index.lock", path);
    expect(write_entire_file(lock, ""));
    forced := Git_Checkout_Options.{ strategy = .FORCE };
    for Git_Error.[reset(repo, one, .HARD), checkout_tree(repo, one, forced), checkout_tree(repo, one), fast_forward(repo, two, forced), stash_apply(repo), stash_pop(repo)] {
        expect_equal(it.code, Git_Error_Code.LOCKED);
        expect(contains(it.message, "index.lock"), it.message);
    }
    expect_equal(read_file(t, tprint("%/a.txt", path)), "two\n");
    expect(head_id(repo) == two);
    // A dry run writes nothing, so it needs no lock.
    expect_equal(checkout_tree(repo, one, .{ strategy = .DRY_RUN }).code, Git_Error_Code.OK);
    expect(file_delete(lock));
    expect_equal(reset(repo, one, .HARD).code, Git_Error_Code.OK);
} @test

// git_reset after a rebase's abort takes the rebase's own `paths`, so a link it might not write again is refused.
aborting_with_paths_moves_no_link :: (t: *Test) {
    c := tracked_links_case(t, "abort-paths");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    make_branch(t, c.repo, "up", c.tip);
    write_file(t, c.repo, "m.txt", "m\n");
    commit_all(t, c.repo, "M\n");
    switch_to(t, c.repo, "up");
    replace_with_link(t, c, "a.txt", c.outside_file);
    up := commit_all(t, c.repo, "A link\n");
    switch_to(t, c.repo, "main");
    rebase, error := start_rebase(c.repo, up);
    expect(error.code == .OK, error_text(error));
    close(*rebase);
    rebase, error = open_rebase(c.repo, .{ merge = .{ checkout = .{ paths = .["m.txt"] } } });
    defer close(*rebase);
    expect(error.code == .OK, error_text(error));
    error = abort(*rebase);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect(contains(error.message, "symbolic link 'a.txt'"), error.message);
    expect_equal(repository_state(c.repo), Git_Repository_State.REBASE_MERGE);
    expect_outside_untouched(t, c);
} @test

// With no index, nothing here is known to be tracked, so what the target doesn't have stays, as with `git`, though a link's moved.
with_no_index_other_files_stay :: (t: *Test) {
    c := tracked_links_case(t, "no-index-stays");
    defer close(*c.repo);
    if !c.links_work skip(t, no_links(t));
    replace_with_link(t, c, "a.txt", c.outside_file);
    close(*c.repo);
    expect(file_delete(tprint("%/.git/index", c.path)));
    open_error: Git_Error;
    c.repo, open_error = open_repository(c.path);
    expect_equal(open_error.code, Git_Error_Code.OK);
    error := reset(c.repo, c.base, .HARD); // The base has no fresh.txt.
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", c.path)), "tracked\n");
    expect_equal(read_file(t, tprint("%/fresh.txt", c.path)), "fresh\n");
    expect_outside_untouched(t, c);
} @test

// libgit2's git_submodule_update empties the folder of the submodule's path below the process's working folder when its clone
// fails. This runs in a folder of its own with such a path in it.
a_failed_submodule_clone_touches_nothing_else :: (t: *Test) {
    repo, path, lib, first := submodule_with_commit(t, "sub-elsewhere");
    defer close(*repo);
    defer close(*lib);
    elsewhere := tprint("%/elsewhere", temp_dir(t));
    make_directory_if_it_does_not_exist(tprint("%/sub/deep", elsewhere), recursive = true);
    write_entire_file(tprint("%/sub/kept.txt", elsewhere), OUTSIDE_TEXT);
    write_entire_file(tprint("%/sub/deep/kept.txt", elsewhere), OUTSIDE_TEXT);
    write_file(t, repo, "sub/mine.txt", "mine\n");
    good_url := file_url(tprint("%/sub-elsewhere-lib", temp_dir(t)));
    config := open_config(repo, .LOCAL);
    defer close(*config);
    expect_equal(set_string(config, "submodule.sub.url", file_url(tprint("%/nowhere", temp_dir(t)))).code, Git_Error_Code.OK);

    before := copy_string(get_working_directory(),, temp);
    expect(set_working_directory(elsewhere));
    error := update_submodule(repo, "sub");
    expect(set_working_directory(before));
    expect(error.code != .OK);
    expect_equal(read_file(t, tprint("%/sub/kept.txt", elsewhere)), OUTSIDE_TEXT);
    expect_equal(read_file(t, tprint("%/sub/deep/kept.txt", elsewhere)), OUTSIDE_TEXT);
    expect_equal(read_file(t, tprint("%/sub/mine.txt", path)), "mine\n");
    // Nothing of the failed clone is left, so with the right URL it's as if it had never been.
    expect(!file_exists(tprint("%/sub/.git", path)), "left a .git file");
    expect(!is_directory(tprint("%/.git/modules/sub", path)), "left a repository");
    expect_equal(set_string(config, "submodule.sub.url", good_url).code, Git_Error_Code.OK);
    error = update_submodule(repo, "sub");
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/sub/lib.txt", path)), "library\n");
    expect_equal(read_file(t, tprint("%/sub/mine.txt", path)), "mine\n");
} @test

// After `git submodule deinit`, which empties the folder and keeps the repository in .git/modules, by the submodule's name
// where `git` cloned it.
a_submodule_comes_back_after_deinit :: (t: *Test) {
    pin_temp_dir(t);
    for renamed: bool.[false, true] {
        repo, path, lib, first := submodule_with_commit(t, tprint("sub-deinit-%", renamed));
        defer close(*repo);
        defer close(*lib);
        expect_equal(update_submodule(repo, "sub").code, Git_Error_Code.OK);
        deinit :: (t: *Test, repo: Git_Repository, path: string, name: string) {
            for string.["sub/lib.txt", "sub/.git"] expect(file_delete(tprint("%1/%2", path, it)));
            config := open_config(repo, .LOCAL);
            defer close(*config);
            remove_entry(config, "submodule.sub.url");
            inner, error := open_config_file(tprint("%1/.git/modules/%2/config", path, name));
            defer close(*inner);
            expect_equal(error.code, Git_Error_Code.OK);
            remove_entry(inner, "core.worktree");
        }
        deinit(t, repo, path, "sub");
        kept := "sub";
        if renamed {
            kept = "by-name";
            expect(file_move(tprint("%/.git/modules/sub", path), tprint("%/.git/modules/by-name", path)));
            modules := replace(read_file(t, tprint("%/.gitmodules", path)), "\"sub\"", "\"by-name\"",, temp);
            write_file(t, repo, ".gitmodules", modules);
        }
        // With the library gone, only the repository that was kept can do it.
        expect(file_move(tprint("%", slice(workdir(lib), 0, workdir(lib).count - 1)), tprint("%/lib-away-%", temp_dir(t), renamed)));
        // A checkout that fails leaves the folder as it was, so the next one puts every file back.
        lock := tprint("%1/.git/modules/%2/index.lock", path, kept);
        expect(write_entire_file(lock, ""));
        error := update_submodule(repo, kept);
        expect_equal(error.code, Git_Error_Code.LOCKED);
        expect(!file_exists(tprint("%/sub/.git", path)), "still connected");
        expect(file_delete(lock));
        error = update_submodule(repo, kept);
        expect(error.code == .OK, error_text(error));
        expect_equal(read_file(t, tprint("%/sub/lib.txt", path)), "library\n");
        if kept == "by-name" expect(!is_directory(tprint("%/.git/modules/sub", path)), "cloned again");
        inner, inner_error := open_submodule(repo, kept);
        defer close(*inner);
        expect(inner_error.code == .OK, error_text(inner_error));
        expect(head_id(inner) == first);
        expect_equal(read_file(t, tprint("%/sub/.git", path)), tprint("gitdir: ../.git/modules/%\n", kept));
        if have_git() {
            output, ok := run_git(t, tprint("%/sub", path), "status", "--porcelain");
            expect(ok && !output, output);
        }
    }
} @test

// Something else where the submodule's repository goes: said so, and left alone.
what_isnt_the_submodules_repository_is_left_alone :: (t: *Test) {
    pin_temp_dir(t);
    for other: bool.[false, true] {
        repo, path, lib, first := submodule_with_commit(t, tprint("sub-taken-%", other));
        defer close(*repo);
        defer close(*lib);
        place := tprint("%/.git/modules/sub", path);
        if other {
            // Another working tree's.
            taken, error := init_repository(place, .{ bare = true });
            expect(error.code == .OK, error_text(error));
            config := open_config(taken, .LOCAL);
            expect_equal(set_string(config, "core.worktree", "../../../another").code, Git_Error_Code.OK);
            close(*config);
            close(*taken);
        } else {
            make_directory_if_it_does_not_exist(place, recursive = true);
            write_entire_file(tprint("%/config", place), "[core]\n\tsshCommand = /bin/false\n");
        }
        before := read_file(t, tprint("%/config", place));
        error := update_submodule(repo, "sub");
        expect_equal(error.code, Git_Error_Code.EXISTS);
        expect(contains(error.message, "isn't a repository for this submodule"), error.message);
        expect_equal(read_file(t, tprint("%/config", place)), before);
        expect(!file_exists(tprint("%/sub/.git", path)));
    }
} @test

// A folder becomes a file, and it holds something of the user's. Without force, libgit2 finds out only after changing a.txt.
a_folder_becoming_a_file_is_refused_before_anything_changes :: (t: *Test) {
    Way :: enum { CHECKOUT_TREE; CHECKOUT_BRANCH; FAST_FORWARD; START_REBASE; }
    pin_temp_dir(t);
    for way_value: enum_values_as_s64(Way) for ignored: bool.[false, true] {
        way := cast(Way) way_value;
        repo, path := new_repository(t, tprint("folder-to-file-%-%", way, ignored));
        defer close(*repo);
        write_file(t, repo, "a.txt", "one\n");
        write_file(t, repo, "d/f.txt", "inner\n");
        one := commit_all(t, repo, "One\n");
        make_branch(t, repo, "two", one);
        switch_to(t, repo, "two");
        expect(delete_directory_tree(tprint("%/d", path)));
        write_file(t, repo, "a.txt", "two\n");
        write_file(t, repo, "d", "a file\n");
        two := commit_all(t, repo, "Two\n");
        switch_to(t, repo, "main");
        write_file(t, repo, "d/mine.txt", "mine\n");
        if ignored exclude_path(path, "mine.txt");
        attempt :: (repo: Git_Repository, way: Way, two: Git_Oid) -> Git_Error {
            error: Git_Error;
            if way == {
                case .CHECKOUT_TREE; error = checkout_tree(repo, two);
                case .CHECKOUT_BRANCH; error = checkout_branch(repo, "two");
                case .FAST_FORWARD; error = fast_forward(repo, two);
                case .START_REBASE;
                    rebase: Git_Rebase;
                    rebase, error = start_rebase(repo, two);
                    close(*rebase);
            }
            return error;
        }
        error := attempt(repo, way, two);
        expect(error.code == .CONFLICT && contains(error.message, "d/mine.txt"), tprint("%: %", way, error_text(error)));
        expect_equal(read_file(t, tprint("%/a.txt", path)), "one\n");
        expect_equal(read_file(t, tprint("%/d/f.txt", path)), "inner\n");
        expect_equal(read_file(t, tprint("%/d/mine.txt", path)), "mine\n");
        expect(head_id(repo) == one);
        // With it out of the way, it's an ordinary change.
        expect(file_delete(tprint("%/d/mine.txt", path)));
        error = attempt(repo, way, two);
        expect(error.code == .OK, tprint("%: %", way, error_text(error)));
        expect_equal(read_file(t, tprint("%/d", path)), "a file\n");
    }
} @test

// Names in an index and in a patch. libgit2 won't have ".git" itself in an index, nor, on macOS, what's taken for it there.
bad_names_in_an_index_or_a_patch_are_refused :: (t: *Test) {
    repo, path := new_repository(t, "index-names");
    defer close(*repo);
    write_file(t, repo, "a.txt", "a\n");
    base := commit_all(t, repo, "Base\n");
    index := open_index(repo);
    defer close(*index);
    error := add_data(*index, ".g\u200cit/hidden", "x\n");
    if OS != .MACOS expect(error.code == .OK, error_text(error));
    if error.code == .OK {
        expect_equal(write(*index).code, Git_Error_Code.OK);
        error = checkout_tree(repo, base, .{ strategy = .FORCE });
        expect(error.code == .INVALID && contains(error.message, "/hidden' can't be checked out"), error_text(error));
    }

    text := "diff --git a/.git/new b/.git/new\nnew file mode 100644\n--- /dev/null\n+++ b/.git/new\n@@ -0,0 +1 @@\n+x\n";
    diff, parse_error := parse_patch(text);
    defer close(*diff);
    expect(parse_error.code == .OK, error_text(parse_error));
    error = apply(repo, diff, .WORKDIR);
    expect(error.code == .INVALID && contains(error.message, "'.git/new' can't be checked out"), error_text(error));
    expect(!file_exists(tprint("%/.git/new", path)));
} @test

// Two commits that each merge the same two have both as bases, and libgit2 merges those first, from what they come from.
a_broken_tree_below_two_merge_bases_is_refused :: (t: *Test) {
    repo, path := new_repository(t, "criss-cross");
    defer close(*repo);
    write_file(t, repo, "a.txt", "a\n");
    base := commit_all(t, repo, "Base\n");
    blob := write_blob(repo, "x\n");
    for broken: bool.[true, false] {
        root := raw_commit(repo, raw_tree(repo, .[.{ ifx broken then "0" else "100644", "r", blob }]), base);
        one := raw_commit(repo, raw_tree(repo, .[.{ "100644", "one", blob }]), root);
        two := raw_commit(repo, raw_tree(repo, .[.{ "100644", "two", blob }]), root);
        both := raw_tree(repo, .[.{ "100644", "one", blob }, .{ "100644", "two", blob }]);
        merged: [2] Git_Oid;
        for 0..1 {
            first := ifx it == 0 then one else two;
            second := ifx it == 0 then two else one;
            text := tprint("tree %\nparent %\nparent %\nauthor A <a@x> 1700000000 +0000\ncommitter A <a@x> 1700000000 +0000\n\nMerge %\n", to_hex(both), to_hex(first), to_hex(second), it);
            merged[it] = write_object(repo, text, .COMMIT);
        }
        index, error := merge_commits(repo, merged[0], merged[1]);
        close(*index);
        if broken expect(error.code == .INVALID && contains(error.message, "'r' can't be checked out"), error_text(error));
        else expect(error.code == .OK, error_text(error));
    }
} @test

// A submodule's name comes from .gitmodules. One that some system would take for ".git" isn't used to find its repository.
a_submodules_bad_name_finds_no_repository :: (t: *Test) {
    repo, path, lib, first := submodule_with_commit(t, "sub-bad-name");
    defer close(*repo);
    defer close(*lib);
    name := ".g‌it";
    kept, kept_error := init_repository(tprint("%1/.git/modules/%2", path, name), .{ bare = true });
    close(*kept);
    expect(kept_error.code == .OK, error_text(kept_error));
    write_file(t, repo, ".gitmodules", replace(read_file(t, tprint("%/.gitmodules", path)), "\"sub\"", tprint("\"%\"", name),, temp));
    error := update_submodule(repo, name);
    if OS == .MACOS && error.code != .OK {
        // libgit2 itself won't have the name there.
        expect(!file_exists(tprint("%/sub/.git", path)));
        return;
    }
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/sub/lib.txt", path)), "library\n");
    expect(contains(read_file(t, tprint("%/sub/.git", path)), ".git/modules/sub"), "used the repository by the bad name");
} @test

// A ".git" that's there already is the user's: one that leads nowhere, an empty file, or a repository with no commits.
a_failed_submodule_update_keeps_what_was_there :: (t: *Test) {
    pin_temp_dir(t);
    for old: string.["gitdir: ../.git/modules/was-here\n", "", "a repository"] {
        repo, path, lib, first := submodule_with_commit(t, tprint("sub-old-git-%", it_index));
        defer close(*repo);
        defer close(*lib);
        config := open_config(repo, .LOCAL);
        defer close(*config);
        expect_equal(set_string(config, "submodule.sub.url", file_url(tprint("%/nowhere", temp_dir(t)))).code, Git_Error_Code.OK);
        if it_index == 2 {
            own, own_error := init_repository(tprint("%/sub", path));
            close(*own);
            expect(own_error.code == .OK, error_text(own_error));
            kept := read_file(t, tprint("%/sub/.git/config", path));
            expect(update_submodule(repo, "sub").code != .OK);
            expect_equal(read_file(t, tprint("%/sub/.git/config", path)), kept);
        } else {
            expect(write_entire_file(tprint("%/sub/.git", path), old));
            expect(update_submodule(repo, "sub").code != .OK);
            expect(file_exists(tprint("%/sub/.git", path)), "deleted it");
            expect_equal(read_file(t, tprint("%/sub/.git", path)), old);
        }
        expect(!is_directory(tprint("%/.git/modules/sub", path)), "left a repository");
    }
} @test

// With the repository's folder elsewhere, opening that alone gives another working tree, or none.
a_stash_is_rehearsed_in_the_right_working_tree :: (t: *Test) {
    repo, path := new_repository(t, "git-dir-elsewhere");
    write_file(t, repo, "a.txt", "a\n");
    commit_all(t, repo, "Base\n");
    write_file(t, repo, "a.txt", "stashed\n");
    write_file(t, repo, "new.txt", "new\n");
    _, error := stash_save(repo, ADA, .{ include_untracked = true });
    expect(error.code == .OK, error_text(error));
    close(*repo);
    make_directory_if_it_does_not_exist(tprint("%/holder", temp_dir(t)));
    expect(file_move(tprint("%/.git", path), tprint("%/holder/.git", temp_dir(t))));
    expect(write_entire_file(tprint("%/.git", path), "gitdir: ../holder/.git\n"));
    repo, error = open_repository(path);
    defer close(*repo);
    expect(error.code == .OK, error_text(error));
    expect(contains(workdir(repo), "git-dir-elsewhere"), workdir(repo));
    write_file(t, repo, "a.txt", "in the way\n");
    expect_equal(stash_pop(repo).code, Git_Error_Code.CONFLICT);
    expect(!file_exists(tprint("%/new.txt", path)), "the stash's new file was left behind");
    write_file(t, repo, "a.txt", "a\n");
    error = stash_pop(repo);
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", path)), "stashed\n");
    expect_equal(read_file(t, tprint("%/new.txt", path)), "new\n");
} @test
