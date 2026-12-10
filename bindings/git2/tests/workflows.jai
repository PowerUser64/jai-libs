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
    if !have_git() skip(t, "git isn't installed: nothing to compare with");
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

    if have_git() {
        counts := run_git(t, work_path, "rev-list", "--left-right", "--count", "HEAD...origin/main");
        expect_equal(counts, "2\t1\n");
    }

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
    if have_git() for cases {
        _, ok := run_git(t, path, "check-ignore", "--no-index", "-q", it.path, expect_exit = ifx it.ignored then cast(s32) 0 else 1);
        expect(ok, tprint("git disagrees about %", it.path));
    }
    // add_path takes an ignored file, unlike `git add`, as its doc warns.
    write_file(t, repo, "x.log", "l\n");
    index := open_index(repo);
    defer close(*index);
    expect_equal(add_path(*index, "x.log").code, Git_Error_Code.OK);
    zero: Git_Repository;
    _, closed := is_ignored(zero, "a");
    expect_equal(closed.code, Git_Error_Code.INVALID);
} @test

// ---- Commits

default_signature_reads_the_configuration :: (t: *Test) {
    repo, path := new_repository(t, "default-sig");
    defer close(*repo);
    _, _, unset := default_signature(repo);
    expect(unset.code == .NOT_FOUND, tprint("%", error_text(unset)));
    config := open_config(repo, .LOCAL);
    defer close(*config);
    expect_equal(set_string(config, "user.name", "Config Name").code, Git_Error_Code.OK);
    expect_equal(set_string(config, "user.email", "config@example.com").code, Git_Error_Code.OK);
    author, committer, error := default_signature(repo);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(author.name, "Config Name");
    expect_equal(committer.email, "config@example.com");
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
    zero: Git_Revwalk;
    expect_equal(push_glob(*zero, "refs/*").code, Git_Error_Code.INVALID);
    expect_equal(first_parent_only(*zero).code, Git_Error_Code.INVALID);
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

    if have_git() {
        output := run_git(t, path, "submodule", "status");
        expect(contains(output, to_hex(lib_commit)) && contains(output, "vendor/lib"), tprint("got %", output));
    }
    _, missing := lookup_submodule(repo, "nope");
    expect_equal(missing.code, Git_Error_Code.NOT_FOUND);
    expect_equal(update_submodule(repo, "nope").code, Git_Error_Code.NOT_FOUND);
    zero: Git_Repository;
    zero_error: Git_Error;
    for submodules(zero, *zero_error) expect(false, "a zero repository has no submodules");
    expect_equal(zero_error.code, Git_Error_Code.INVALID);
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
