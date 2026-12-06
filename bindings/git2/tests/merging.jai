// Merging, fast-forwarding, rebasing and stashing, in repositories made here through the working tree. Merged
// files, trees and commits are checked against bytes and IDs worked out by hand, and, where `git` is installed,
// against what `git merge-tree`, `git merge`, `git ls-files -u` and `git stash list` give for the same history.
#import "Basic";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

// The history every merge test starts from: a base commit, then "topic" changing one line of list.txt and "main"
// changing another, or the same one when `conflict`. HEAD is on main at the end. Every commit has a fixed author and
// time, so the IDs are the same in every repository this makes.
Diverged :: struct {
    repo: Git_Repository;
    path: string;
    base: Git_Oid;
    ours: Git_Oid; // main
    theirs: Git_Oid; // topic
}

BASE_LIST :: "a\nb\nc\nd\ne\nf\ng\n";
TOPIC_LIST :: "a\nB from topic\nc\nd\ne\nf\ng\n";
MAIN_LIST :: "a\nb\nc\nd\ne\nF from main\ng\n";
MAIN_CONFLICTING_LIST :: "a\nB from main\nc\nd\ne\nf\ng\n";

diverged_history :: (t: *Test, name: string, conflict := false) -> Diverged {
    d: Diverged;
    d.repo, d.path = new_repository(t, name);
    write_file(t, d.repo, "list.txt", BASE_LIST);
    write_file(t, d.repo, "other.txt", "x\n");
    d.base = commit_all(t, d.repo, "Base\n");
    make_branch(t, d.repo, "topic", d.base);
    switch_to(t, d.repo, "topic");
    write_file(t, d.repo, "list.txt", TOPIC_LIST);
    d.theirs = commit_all(t, d.repo, "Topic\n", sig = GRACE);
    switch_to(t, d.repo, "main");
    write_file(t, d.repo, "list.txt", ifx conflict then MAIN_CONFLICTING_LIST else MAIN_LIST);
    d.ours = commit_all(t, d.repo, "Main\n");
    return d;
}

// The tree of list.txt and other.txt with these contents, worked out by hand.
list_tree_hex :: (list: string) -> string {
    return git_object_hex("tree", tree_content(
        .["100644", "list.txt", git_object_hex("blob", list)],
        .["100644", "other.txt", git_object_hex("blob", "x\n")]));
}

clean_merge_into_the_working_tree :: (t: *Test) {
    d := diverged_history(t, "clean");
    defer close(*d.repo);
    repo := d.repo;

    analysis, preference, error := merge_analysis(repo, "topic");
    expect(error.code == .OK, error_text(error));
    expect_equal(analysis, Git_Merge_Analysis.NORMAL);
    expect_equal(preference, Git_Merge_Preference.NONE);
    analysis, preference, error = merge_analysis(repo, d.base);
    expect_equal(analysis, Git_Merge_Analysis.UP_TO_DATE);
    analysis, preference, error = merge_analysis(repo, d.ours);
    expect_equal(analysis, Git_Merge_Analysis.UP_TO_DATE);

    expect_equal(repository_state(repo), Git_Repository_State.NONE);
    error = merge(repo, "topic");
    expect(error.code == .OK, error_text(error));

    // Both lines changed, nothing committed, and the merge recorded as `git merge --no-commit` records it.
    merged := "a\nB from topic\nc\nd\ne\nF from main\ng\n";
    expect_equal(read_file(t, tprint("%/list.txt", d.path)), merged);
    expect_equal(repository_state(repo), Git_Repository_State.MERGE);
    expect_equal(read_file(t, tprint("%/.git/MERGE_HEAD", d.path)), tprint("%\n", to_hex(d.theirs)));
    msg: string;
    msg, error = merge_message(repo);
    expect_equal(msg, "Merge branch 'topic'\n");
    head, _ := head_id(repo);
    expect(head == d.ours, "merge moved HEAD");

    index: Git_Index;
    index, error = open_index(repo);
    defer close(*index);
    expect(!has_conflicts(index));
    for conflicts(index) fail(t, tprint("unexpected conflict in %", it.path));
    tree: Git_Oid;
    tree, error = write_tree(*index);
    expect_equal(to_hex(tree), list_tree_hex(merged));

    // Committing with both parents and cleaning up ends it.
    commit: Git_Oid;
    commit, error = create_commit(repo, "HEAD", ADA, ADA, msg, tree, .[d.ours, d.theirs]);
    expect(error.code == .OK, error_text(error));
    error = cleanup_state(repo);
    expect(error.code == .OK, error_text(error));
    expect_equal(repository_state(repo), Git_Repository_State.NONE);
    expect(!file_exists(tprint("%/.git/MERGE_HEAD", d.path)));
    _, error = merge_message(repo);
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    expected_commit := tprint("tree %\nparent %\nparent %\nauthor %\ncommitter %\n\nMerge branch 'topic'\n",
        to_hex(tree), to_hex(d.ours), to_hex(d.theirs), signature_line(ADA), signature_line(ADA));
    expect_equal(to_hex(commit), git_object_hex("commit", expected_commit));

    // Merged in memory, the same two commits give the same tree, with nothing else touched.
    memory: Git_Index;
    memory, error = merge_commits(repo, d.ours, d.theirs);
    defer close(*memory);
    expect(error.code == .OK, error_text(error));
    expect(!has_conflicts(memory));
    memory_tree: Git_Oid;
    memory_tree, error = write_tree(*memory, repo);
    expect(error.code == .OK, error_text(error));
    expect(memory_tree == tree);

    // Now topic is in main's history.
    analysis, preference, error = merge_analysis(repo, d.theirs);
    expect_equal(analysis, Git_Merge_Analysis.UP_TO_DATE);
} @test

conflicted_merge_and_its_resolution :: (t: *Test) {
    d := diverged_history(t, "conflict", conflict = true);
    defer close(*d.repo);
    repo := d.repo;

    error := merge(repo, "topic");
    expect(error.code == .OK, error_text(error));
    expect_equal(repository_state(repo), Git_Repository_State.MERGE);
    // The file holds both sides, between `git`'s markers, labelled with HEAD and the branch.
    expect_equal(read_file(t, tprint("%/list.txt", d.path)),
        "a\n<<<<<<< HEAD\nB from main\n=======\nB from topic\n>>>>>>> topic\nc\nd\ne\nf\ng\n");

    index: Git_Index;
    index, error = open_index(repo);
    defer close(*index);
    expect(has_conflicts(index));
    count := 0;
    list_error: Git_Error;
    for conflicts(index, *list_error) {
        count += 1;
        expect_equal(it.path, "list.txt");
        expect(it.ancestor.id == blob_id(BASE_LIST), to_hex(it.ancestor.id));
        expect(it.ours.id == blob_id(MAIN_CONFLICTING_LIST), to_hex(it.ours.id));
        expect(it.theirs.id == blob_id(TOPIC_LIST), to_hex(it.theirs.id));
        expect_equal(it.ancestor.stage, 1);
        expect_equal(it.ours.stage, 2);
        expect_equal(it.theirs.stage, 3);
        expect_equal(it.ours.mode, Git_File_Mode.BLOB);
    }
    expect_equal(count, 1);
    expect_equal(list_error.code, Git_Error_Code.OK);
    _, error = write_tree(*index);
    expect_equal(error.code, Git_Error_Code.UNMERGED);
    expect_equal(file_status(repo, "list.txt"), Git_Status.CONFLICTED);

    // Resolved by hand and staged, it commits.
    resolved := "a\nB from both\nc\nd\ne\nf\ng\n";
    write_file(t, repo, "list.txt", resolved);
    error = add_path(*index, "list.txt");
    expect(error.code == .OK, error_text(error));
    expect(!has_conflicts(index));
    tree: Git_Oid;
    tree, error = write_tree(*index);
    expect_equal(to_hex(tree), list_tree_hex(resolved));
    error = write(*index);
    msg: string;
    msg, error = merge_message(repo);
    expect(begins_with(msg, "Merge branch 'topic'\n"), msg);
    expect(contains(msg, "list.txt"), msg);
    _, error = create_commit(repo, "HEAD", ADA, ADA, msg, tree, .[d.ours, d.theirs]);
    expect(error.code == .OK, error_text(error));
    expect(cleanup_state(repo).code == .OK);
    expect_equal(repository_state(repo), Git_Repository_State.NONE);

    // With the ancestor's lines too, asked for or as the repository's configuration says; and plain when asked for,
    // whatever the configuration says. libgit2 labels the ancestor with its commit's summary.
    DIFF3_TEXT :: "a\n<<<<<<< HEAD\nB from main\n||||||| Base\nb\n=======\nB from topic\n>>>>>>> topic\nc\nd\ne\nf\ng\n";
    PLAIN_TEXT :: "a\n<<<<<<< HEAD\nB from main\n=======\nB from topic\n>>>>>>> topic\nc\nd\ne\nf\ng\n";
    styles := diverged_history(t, "conflict-styles", conflict = true);
    defer close(*styles.repo);
    styled_path := tprint("%/list.txt", styles.path);
    expect(merge(styles.repo, "topic", .{ conflict_style = .DIFF3 }).code == .OK);
    expect_equal(read_file(t, styled_path), DIFF3_TEXT);
    reset_merge(t, styles.repo);
    config, config_error := open_config(styles.repo);
    defer close(*config);
    expect(config_error.code == .OK, error_text(config_error));
    expect(set_string(config, "merge.conflictStyle", "diff3").code == .OK);
    expect(merge(styles.repo, "topic").code == .OK);
    expect_equal(read_file(t, styled_path), DIFF3_TEXT);
    reset_merge(t, styles.repo);
    expect(merge(styles.repo, "topic", .{ conflict_style = .MERGE }).code == .OK);
    expect_equal(read_file(t, styled_path), PLAIN_TEXT);

    // In memory, the conflict is the same three sides.
    memory: Git_Index;
    memory, error = merge_commits(repo, d.ours, d.theirs);
    defer close(*memory);
    count = 0;
    for conflicts(memory) {
        count += 1;
        expect(it.theirs.id == blob_id(TOPIC_LIST));
    }
    expect_equal(count, 1);
    _, error = write_tree(*memory, repo);
    expect_equal(error.code, Git_Error_Code.UNMERGED);

    // Favouring a side settles the conflict the merge's way.
    favoured: Git_Index;
    favoured, error = merge_commits(repo, d.ours, d.theirs, .{ favor = .THEIRS });
    defer close(*favoured);
    expect(!has_conflicts(favoured));
    favoured_tree: Git_Oid;
    favoured_tree, error = write_tree(*favoured, repo);
    expect_equal(to_hex(favoured_tree), list_tree_hex(TOPIC_LIST));
} @test

// Gives a merge up, as `git merge --abort` does.
reset_merge :: (t: *Test, repo: Git_Repository) {
    error := checkout_head(repo, .{ strategy = .FORCE });
    if error.code != .OK fail(t, error_text(error));
    error = cleanup_state(repo);
    if error.code != .OK fail(t, error_text(error));
}

merges_that_fail_change_nothing :: (t: *Test) {
    d := diverged_history(t, "refused", conflict = true);
    defer close(*d.repo);
    repo := d.repo;
    list_path := tprint("%/list.txt", d.path);

    // Asked to fail on a conflict, it does, and leaves everything as it was.
    error := merge(repo, "topic", .{ fail_on_conflict = true });
    expect_equal(error.code, Git_Error_Code.MERGE_CONFLICT);
    expect_equal(error.error_class, Git_Error_Class.MERGE);
    expect_equal(repository_state(repo), Git_Repository_State.NONE);
    expect_equal(read_file(t, list_path), MAIN_CONFLICTING_LIST);
    memory, memory_error := merge_commits(repo, d.ours, d.theirs, .{ fail_on_conflict = true });
    defer close(*memory);
    expect_equal(memory_error.code, Git_Error_Code.MERGE_CONFLICT);
    expect(memory.handle == null);

    // An edit the merge would overwrite stops it.
    write_file(t, repo, "list.txt", "my own edit\n");
    error = merge(repo, "topic");
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect_equal(read_file(t, list_path), "my own edit\n");
    expect_equal(repository_state(repo), Git_Repository_State.NONE);

    // Things that aren't there.
    error = merge(repo, "no-such-branch");
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    expect(begins_with(error.message, "git2.merge: "), error.message);
    _, _, error = merge_analysis(repo, "no-such-branch");
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    missing, _ := parse_oid("1111111111111111111111111111111111111111");
    error = merge(repo, missing);
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    _, error = merge_commits(repo, d.ours, missing);
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
} @test

fast_forwards :: (t: *Test) {
    repo, path := new_repository(t, "ff");
    defer close(*repo);
    write_file(t, repo, "f.txt", "1\n");
    base := commit_all(t, repo, "One\n");
    make_branch(t, repo, "topic", base);
    switch_to(t, repo, "topic");
    write_file(t, repo, "f.txt", "two\n");
    write_file(t, repo, "new.txt", "new\n");
    ahead := commit_all(t, repo, "Two\n");
    switch_to(t, repo, "main");
    expect_equal(read_file(t, tprint("%/f.txt", path)), "1\n");

    analysis, _, error := merge_analysis(repo, "topic");
    expect_equal(analysis, Git_Merge_Analysis.NORMAL | .FASTFORWARD);

    error = fast_forward(repo, ahead);
    expect(error.code == .OK, error_text(error));
    head, _ := head_id(repo);
    expect(head == ahead);
    branch, _ := head_branch(repo);
    expect_equal(branch, "refs/heads/main");
    main_id, _ := reference_id(repo, "refs/heads/main");
    expect(main_id == ahead);
    expect_equal(read_file(t, tprint("%/f.txt", path)), "two\n");
    expect_equal(read_file(t, tprint("%/new.txt", path)), "new\n");
    changed, status_error := status(repo);
    defer free_status(*changed);
    expect(status_error.code == .OK, error_text(status_error));
    expect_equal(changed.count, 0);
    // To where it is already: nothing to do, and no error.
    expect_equal(fast_forward(repo, ahead).code, Git_Error_Code.OK);

    // Not onto a commit that has diverged, nor back.
    write_file(t, repo, "f.txt", "three\n");
    diverged := commit_file(t, repo, "f.txt", "elsewhere\n", "Elsewhere\n", parents = .[base]);
    error = fast_forward(repo, diverged);
    expect_equal(error.code, Git_Error_Code.NON_FAST_FORWARD);
    expect_equal(error.error_class, Git_Error_Class.MERGE);
    error = fast_forward(repo, base);
    expect_equal(error.code, Git_Error_Code.NON_FAST_FORWARD);
    head, _ = head_id(repo);
    expect(head == ahead);

    // A fast-forward that would overwrite a local edit is refused, leaving the branch.
    beyond := commit_file(t, repo, "f.txt", "4\n", "Four\n", parents = .[ahead]);
    error = fast_forward(repo, beyond);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    head, _ = head_id(repo);
    expect(head == ahead);
    expect_equal(read_file(t, tprint("%/f.txt", path)), "three\n");

    // With HEAD unborn, the branch is made where the commit is.
    fresh, fresh_path := new_repository(t, "ff-unborn");
    defer close(*fresh);
    first := commit_file(t, fresh, "hello.txt", "hello\n", "Hello\n");
    analysis, _, error = merge_analysis(fresh, first);
    expect_equal(analysis, Git_Merge_Analysis.FASTFORWARD | .UNBORN);
    error = fast_forward(fresh, first);
    expect(error.code == .OK, error_text(error));
    fresh_head, _ := head_id(fresh);
    expect(fresh_head == first);
    expect_equal(read_file(t, tprint("%/hello.txt", fresh_path)), "hello\n");
} @test

// `git merge-tree --write-tree` (git 2.38 and later) merges the same commits without a working tree; its tree, and
// for a conflict the three sides it lists, should be what libgit2 gives.
merges_match_git_merge_tree :: (t: *Test) {
    isolate_config(t);
    if !have_git() skip(t, "git isn't installed: nothing to compare with");
    version, _ := run_git(t, "", "version");
    if !git_at_least(version, 2, 38) skip(t, tprint("% has no `git merge-tree --write-tree`, which came in 2.38", trim(version)));

    clean := diverged_history(t, "git-clean");
    defer close(*clean.repo);
    output, ok := run_git(t, clean.path, "merge-tree", "--write-tree", to_hex(clean.ours), to_hex(clean.theirs));
    memory, error := merge_commits(clean.repo, clean.ours, clean.theirs);
    defer close(*memory);
    tree: Git_Oid;
    tree, error = write_tree(*memory, clean.repo);
    expect_equal(trim(output), to_hex(tree));

    conflict := diverged_history(t, "git-conflict", conflict = true);
    defer close(*conflict.repo);
    // Exit 1 for a conflict. After the tree's ID, a line per side: "<mode> <id> <stage>\t<path>".
    output, ok = run_git(t, conflict.path, "merge-tree", "--write-tree", to_hex(conflict.ours), to_hex(conflict.theirs), expect_exit = 1);
    lines := split(output, "\n",, temp);
    sides: [..] string;
    sides.allocator = temp;
    for lines if it_index > 0 && contains(it, "\t") array_add(*sides, it);
    conflicted, conflicted_error := merge_commits(conflict.repo, conflict.ours, conflict.theirs);
    defer close(*conflicted);
    expect(conflicted_error.code == .OK, error_text(conflicted_error));
    ours_text: [..] string;
    ours_text.allocator = temp;
    for conflicts(conflicted) {
        for side: Git_Index_Entry.[it.ancestor, it.ours, it.theirs] {
            if is_zero(side.id) continue;
            array_add(*ours_text, tprint("% % %\t%", formatInt(cast(u32) side.mode, base = 8), to_hex(side.id), side.stage, it.path));
        }
    }
    expect_equal(join(..sides, "\n",, temp), join(..ours_text, "\n",, temp));
    expect_equal(sides.count, 3);
} @test

// `git merge` in an identical repository writes the same conflicted file and the same three index entries.
conflicts_match_git_merge :: (t: *Test) {
    isolate_config(t);
    if !have_git() skip(t, "git isn't installed: nothing to compare with");
    ours := diverged_history(t, "libgit2-side", conflict = true);
    defer close(*ours.repo);
    theirs := diverged_history(t, "git-side", conflict = true);
    defer close(*theirs.repo);
    expect(ours.theirs == theirs.theirs && ours.ours == theirs.ours, "the two histories differ");

    error := merge(ours.repo, "topic");
    expect(error.code == .OK, error_text(error));
    run_git(t, theirs.path, "merge", "--no-commit", "topic", expect_exit = 1);

    expect_equal(read_file(t, tprint("%/list.txt", ours.path)), read_file(t, tprint("%/list.txt", theirs.path)));
    unmerged, _ := run_git(t, ours.path, "ls-files", "-u");
    git_unmerged, _ := run_git(t, theirs.path, "ls-files", "-u");
    expect_equal(unmerged, git_unmerged);
    expect_equal(count_lines(unmerged), 3);
    expect_equal(read_file(t, tprint("%/.git/MERGE_HEAD", ours.path)), read_file(t, tprint("%/.git/MERGE_HEAD", theirs.path)));
} @test

// Rebasing topic's two commits onto main gives the commits worked out here: the same changes, authors and messages,
// on new parents, with the rebaser as committer.
REBASER :: Git_Signature.{ name = "Rebase Bot", email = "bot@example.com", time = 1700100000, offset_minutes = 60 };

rebase_replays_commits :: (t: *Test) {
    repo, path := new_repository(t, "rebase");
    defer close(*repo);
    write_file(t, repo, "f.txt", "1\n2\n3\n");
    base := commit_all(t, repo, "Base\n");
    make_branch(t, repo, "topic", base);
    write_file(t, repo, "m.txt", "m\n");
    main_tip := commit_all(t, repo, "Main\n");
    switch_to(t, repo, "topic");
    write_file(t, repo, "f.txt", "one\n2\n3\n");
    t1 := commit_all(t, repo, "First topic change\n", sig = GRACE);
    write_file(t, repo, "t.txt", "t\n");
    t2 := commit_all(t, repo, "Second topic change\n", sig = GRACE);

    rebase, error := start_rebase(repo, main_tip);
    defer close(*rebase);
    expect(error.code == .OK, error_text(error));
    expect_equal(repository_state(repo), Git_Repository_State.REBASE_MERGE);
    expect_equal(operation_count(rebase), 2);
    op, found := operation(rebase, 0);
    expect(found && op.id == t1 && op.type == .PICK);
    op, found = operation(rebase, 1);
    expect(found && op.id == t2);
    _, found = operation(rebase, 2);
    expect(!found);
    expect(original_head_id(rebase) == t2);
    expect(onto_id(rebase) == main_tip);

    made: [..] Git_Oid;
    made.allocator = temp;
    for operations(*rebase) {
        expect(it.id == (ifx it_index == 0 then t1 else t2));
        // The second with a new author and message, the first as it was.
        id: Git_Oid;
        if it_index == 0 id, error = commit_operation(*rebase, REBASER);
        else id, error = commit_operation(*rebase, REBASER, author = ADA, message = "Second, reworded\n");
        expect(error.code == .OK, error_text(error));
        array_add(*made, id);
    }
    expect(rebase.error.code == .OK, error_text(rebase.error));
    expect_equal(made.count, 2);
    error = finish(*rebase);
    expect(error.code == .OK, error_text(error));
    expect_equal(repository_state(repo), Git_Repository_State.NONE);

    blob :: (s: string) -> string {
        return git_object_hex("blob", s);
    }
    tree1 := git_object_hex("tree", tree_content(.["100644", "f.txt", blob("one\n2\n3\n")], .["100644", "m.txt", blob("m\n")]));
    tree2 := git_object_hex("tree", tree_content(.["100644", "f.txt", blob("one\n2\n3\n")], .["100644", "m.txt", blob("m\n")], .["100644", "t.txt", blob("t\n")]));
    commit1 := git_object_hex("commit", tprint("tree %\nparent %\nauthor %\ncommitter %\n\nFirst topic change\n", tree1, to_hex(main_tip), signature_line(GRACE), signature_line(REBASER)));
    commit2 := git_object_hex("commit", tprint("tree %\nparent %\nauthor %\ncommitter %\n\nSecond, reworded\n", tree2, commit1, signature_line(ADA), signature_line(REBASER)));
    if made.count == 2 {
        expect_equal(to_hex(made[0]), commit1);
        expect_equal(to_hex(made[1]), commit2);
    }
    topic, _ := reference_id(repo, "refs/heads/topic");
    expect_equal(to_hex(topic), commit2);
    branch, _ := head_branch(repo);
    expect_equal(branch, "refs/heads/topic");
    expect_equal(read_file(t, tprint("%/m.txt", path)), "m\n");
    expect_equal(read_file(t, tprint("%/f.txt", path)), "one\n2\n3\n");

    // A new message and author for one commit, onto a commit given apart from the upstream.
    switch_to(t, repo, "main");
    again: Git_Rebase;
    again, error = start_rebase(repo, base, .{ branch = "topic", onto = main_tip });
    defer close(*again);
    // topic is on main_tip already, so with --onto main_tip both its commits replay onto main_tip once more.
    expect_equal(operation_count(again), 3);
    next, more, next_error := next_operation(*again);
    expect(more && next_error.code == .OK && next.id == main_tip, error_text(next_error));
    // Its change is there already: nothing to commit.
    _, error = commit_operation(*again, REBASER);
    expect_equal(error.code, Git_Error_Code.APPLIED);
    expect(abort(*again).code == .OK);
    topic_after, _ := reference_id(repo, "refs/heads/topic");
    expect(topic_after == topic);
    // Back on the branch that was being rebased, as `git rebase --abort` leaves it.
    branch, _ = head_branch(repo);
    expect_equal(branch, "refs/heads/topic");
    head_after, _ := head_id(repo);
    expect(head_after == topic);
} @test

rebase_conflicts_and_abort :: (t: *Test) {
    repo, path := new_repository(t, "rebase-conflict");
    defer close(*repo);
    write_file(t, repo, "f.txt", "1\n2\n3\n");
    base := commit_all(t, repo, "Base\n");
    make_branch(t, repo, "topic", base);
    write_file(t, repo, "f.txt", "main\n2\n3\n");
    main_tip := commit_all(t, repo, "Main\n");
    switch_to(t, repo, "topic");
    write_file(t, repo, "f.txt", "topic\n2\n3\n");
    topic_tip := commit_all(t, repo, "Topic\n");

    // Not with local changes.
    write_file(t, repo, "f.txt", "uncommitted\n");
    rebase, error := start_rebase(repo, main_tip);
    expect(error.code == .ERROR && error.error_class == .REBASE, error_text(error));
    close(*rebase);
    expect_equal(repository_state(repo), Git_Repository_State.NONE);
    expect(checkout_head(repo, .{ strategy = .FORCE }).code == .OK);

    rebase, error = start_rebase(repo, main_tip);
    defer close(*rebase);
    expect(error.code == .OK, error_text(error));
    // A second one can't start while it's in progress.
    second, second_error := start_rebase(repo, main_tip);
    defer close(*second);
    expect(second_error.code == .ERROR && second_error.error_class == .REBASE, error_text(second_error));

    op, more, next_error := next_operation(*rebase);
    expect(more && next_error.code == .OK && op.id == topic_tip, error_text(next_error));
    // libgit2 labels the sides with the commit replayed onto and the summary of the one being replayed.
    expect_equal(read_file(t, tprint("%/f.txt", path)), tprint("<<<<<<< %\nmain\n=======\ntopic\n>>>>>>> Topic\n2\n3\n", to_hex(main_tip)));
    index, index_error := open_index(repo);
    defer close(*index);
    expect(index_error.code == .OK, error_text(index_error));
    count := 0;
    for conflicts(index) {
        count += 1;
        expect_equal(it.path, "f.txt");
        expect(it.ancestor.id == blob_id("1\n2\n3\n"));
        expect(it.ours.id == blob_id("main\n2\n3\n"));
        expect(it.theirs.id == blob_id("topic\n2\n3\n"));
    }
    expect_equal(count, 1);
    _, error = commit_operation(*rebase, REBASER);
    expect_equal(error.code, Git_Error_Code.UNMERGED);

    // Closed and opened again, as another program would, it's still there to abort.
    close(*rebase);
    rebase, error = open_rebase(repo);
    expect(error.code == .OK, error_text(error));
    expect_equal(operation_count(rebase), 1);
    error = abort(*rebase);
    expect(error.code == .OK, error_text(error));
    expect_equal(repository_state(repo), Git_Repository_State.NONE);
    head, _ := head_id(repo);
    expect(head == topic_tip);
    branch, _ := head_branch(repo);
    expect_equal(branch, "refs/heads/topic");
    expect_equal(read_file(t, tprint("%/f.txt", path)), "topic\n2\n3\n");

    none, none_error := open_rebase(repo);
    defer close(*none);
    expect_equal(none_error.code, Git_Error_Code.NOT_FOUND);
    missing, _ := parse_oid("1111111111111111111111111111111111111111");
    _, error = start_rebase(repo, missing);
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    _, error = start_rebase(repo, main_tip, .{ branch = "no-such-branch" });
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
} @test

STASHER :: Git_Signature.{ name = "Ada Lovelace", email = "ada@example.com", time = 1700200000, offset_minutes = 0 };

// Bytes that a text conversion would change: CR LF, a zero byte, no newline at the end.
BINARY_EDIT :: "two\r\nwith a \0 byte";

stash_saves_and_restores_exact_bytes :: (t: *Test) {
    repo, path := new_repository(t, "stash");
    defer close(*repo);
    write_file(t, repo, "a.txt", "one\n");
    write_file(t, repo, "b.txt", "bee\n");
    head := commit_all(t, repo, "Start\n");

    // Nothing to stash yet.
    _, error := stash_save(repo, STASHER);
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);

    // An unstaged edit, a staged one, and a new file.
    write_file(t, repo, "a.txt", BINARY_EDIT);
    write_file(t, repo, "b.txt", "BEE\n");
    index, index_error := open_index(repo);
    defer close(*index);
    expect(index_error.code == .OK, error_text(index_error));
    expect(add_path(*index, "b.txt").code == .OK);
    expect(write(*index).code == .OK);
    write_file(t, repo, "c.txt", "new\n");

    id: Git_Oid;
    id, error = stash_save(repo, STASHER, .{ message = "wip", include_untracked = true });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", path)), "one\n");
    expect_equal(read_file(t, tprint("%/b.txt", path)), "bee\n");
    expect(!file_exists(tprint("%/c.txt", path)), "the new file stayed");
    clean, _ := status(repo);
    defer free_status(*clean);
    expect_equal(clean.count, 0);

    // The stash is a commit of the working tree with HEAD, the index and the new files as parents, as `git` makes it.
    stash_commit, lookup_error := lookup_commit(repo, id);
    defer close(*stash_commit);
    expect(lookup_error.code == .OK, error_text(lookup_error));
    expect_equal(parent_count(stash_commit), 3);
    expect(parent_id(stash_commit, 0) == head);
    expect_equal(to_hex(tree_id(stash_commit)), git_object_hex("tree", tree_content(
        .["100644", "a.txt", git_object_hex("blob", BINARY_EDIT)], .["100644", "b.txt", git_object_hex("blob", "BEE\n")])));
    expect_equal(message(stash_commit), "On main: wip\n");

    // A second, with git's own message.
    write_file(t, repo, "a.txt", "three\n");
    second: Git_Oid;
    second, error = stash_save(repo, STASHER);
    expect(error.code == .OK, error_text(error));
    listed: [..] Git_Stash_Entry;
    listed.allocator = temp;
    list_error: Git_Error;
    for stashes(repo, *list_error) {
        expect_equal(it.index, it_index);
        array_add(*listed, .{ it.index, copy_string(it.message,, temp), it.id });
    }
    expect_equal(list_error.code, Git_Error_Code.OK);
    expect_equal(listed.count, 2);
    if listed.count == 2 {
        expect_equal(listed[0].message, tprint("WIP on main: % Start", to_hex(head, 7)));
        expect(listed[0].id == second);
        expect_equal(listed[1].message, "On main: wip");
        expect(listed[1].id == id);
    }
    expect_equal(read_file(t, tprint("%/a.txt", path)), "one\n");

    // The older one back, with what was staged staged again: the exact bytes.
    error = stash_apply(repo, 1, .{ reinstate_index = true });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", path)), BINARY_EDIT);
    expect_equal(read_file(t, tprint("%/b.txt", path)), "BEE\n");
    expect_equal(read_file(t, tprint("%/c.txt", path)), "new\n");
    expect_equal(file_status(repo, "a.txt"), Git_Status.WT_MODIFIED);
    expect_equal(file_status(repo, "b.txt"), Git_Status.INDEX_MODIFIED);
    expect_equal(file_status(repo, "c.txt"), Git_Status.WT_NEW);
    expect_equal(stash_count(repo), 2);

    // Not over staged changes, nor over an unstaged edit to a file it changes; the stash is kept.
    error = stash_pop(repo, 0);
    expect_equal(error.code, Git_Error_Code.UNCOMMITTED);
    expect_equal(stash_count(repo), 2);
    expect_equal(read_file(t, tprint("%/a.txt", path)), BINARY_EDIT);
    expect(checkout_head(repo, .{ strategy = .FORCE | .REMOVE_UNTRACKED }).code == .OK);
    write_file(t, repo, "a.txt", "local\n");
    error = stash_pop(repo, 0);
    expect_equal(error.code, Git_Error_Code.CONFLICT);
    expect_equal(stash_count(repo), 2);
    expect_equal(read_file(t, tprint("%/a.txt", path)), "local\n");

    expect(checkout_head(repo, .{ strategy = .FORCE }).code == .OK);
    error = stash_pop(repo, 0);
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", path)), "three\n");
    expect_equal(stash_count(repo), 1);
    for stashes(repo) expect(it.id == id);

    expect_equal(stash_drop(repo, 0).code, Git_Error_Code.OK);
    expect_equal(stash_count(repo), 0);
    expect_equal(stash_drop(repo, 0).code, Git_Error_Code.NOT_FOUND);
    expect_equal(stash_apply(repo, 0).code, Git_Error_Code.NOT_FOUND);
    expect_equal(stash_apply(repo, -1).code, Git_Error_Code.NOT_FOUND);
    expect_equal(stash_pop(repo, 7).code, Git_Error_Code.NOT_FOUND);

    // Before the first commit there's nothing to stash against.
    fresh := new_repository(t, "stash-unborn");
    defer close(*fresh);
    write_file(t, fresh, "x.txt", "x\n");
    _, error = stash_save(fresh, STASHER, .{ include_untracked = true });
    expect_equal(error.code, Git_Error_Code.UNBORN_BRANCH);
} @test

stash_count :: (repo: Git_Repository) -> int {
    count := 0;
    for stashes(repo) count += 1;
    return count;
}

stash_paths_and_kept_index :: (t: *Test) {
    repo, path := new_repository(t, "stash-paths");
    defer close(*repo);
    write_file(t, repo, "a.txt", "a\n");
    write_file(t, repo, "b.txt", "b\n");
    commit_all(t, repo, "Start\n");

    // Only one path.
    write_file(t, repo, "a.txt", "a edited\n");
    write_file(t, repo, "b.txt", "b edited\n");
    _, error := stash_save(repo, STASHER, .{ paths = .["a.txt"] });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", path)), "a\n");
    expect_equal(read_file(t, tprint("%/b.txt", path)), "b edited\n");
    expect_equal(file_status(repo, "b.txt"), Git_Status.WT_MODIFIED);
    expect(stash_pop(repo).code == .OK);
    expect_equal(read_file(t, tprint("%/a.txt", path)), "a edited\n");
    expect_equal(read_file(t, tprint("%/b.txt", path)), "b edited\n");
    _, error = stash_save(repo, STASHER, .{ paths = .["a.txt"], include_untracked = true });
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect(checkout_head(repo, .{ strategy = .FORCE }).code == .OK);
    _, error = stash_save(repo, STASHER, .{ paths = .["a.txt"] });
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);

    // Keeping the index leaves what's staged in place, in the index and the file.
    write_file(t, repo, "a.txt", "a edited\n");
    write_file(t, repo, "b.txt", "b edited\n");
    index, _ := open_index(repo);
    defer close(*index);
    expect(add_path(*index, "a.txt").code == .OK);
    expect(write(*index).code == .OK);
    _, error = stash_save(repo, STASHER, .{ keep_index = true });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", path)), "a edited\n");
    expect_equal(read_file(t, tprint("%/b.txt", path)), "b\n");
    expect_equal(file_status(repo, "a.txt"), Git_Status.INDEX_MODIFIED);
    expect_equal(file_status(repo, "b.txt"), cast(Git_Status) 0);

    // Both: a.txt staged and edited again, b.txt edited; only a.txt's unstaged edit goes.
    write_file(t, repo, "a.txt", "a edited twice\n");
    write_file(t, repo, "b.txt", "b edited\n");
    expect_equal(file_status(repo, "a.txt"), Git_Status.INDEX_MODIFIED | .WT_MODIFIED);
    _, error = stash_save(repo, STASHER, .{ paths = .["a.txt"], keep_index = true });
    expect(error.code == .OK, error_text(error));
    expect_equal(read_file(t, tprint("%/a.txt", path)), "a edited\n");
    expect_equal(read_file(t, tprint("%/b.txt", path)), "b edited\n");
    expect_equal(file_status(repo, "a.txt"), Git_Status.INDEX_MODIFIED);
    expect_equal(stash_count(repo), 2);
} @test

// `git stash list` and `git rev-parse` see the stashes made here as their own.
stashes_match_git :: (t: *Test) {
    isolate_config(t);
    if !have_git() skip(t, "git isn't installed: nothing to compare with");
    repo, path := new_repository(t, "stash-git");
    defer close(*repo);
    write_file(t, repo, "a.txt", "one\n");
    commit_all(t, repo, "Start\n");
    // Each edit changes the file's size. On CI's linux-arm64 runner, an edit to the same size made within the same
    // timestamp tick as the commit before it once went unstashed: the stash held "one\n" (Git's "racy" case, which
    // libgit2 is meant to catch by hashing; not reproduced elsewhere).
    write_file(t, repo, "a.txt", "second\n");
    first, error := stash_save(repo, STASHER, .{ message = "first" });
    expect(error.code == .OK, error_text(error));
    write_file(t, repo, "a.txt", "the third\n");
    second: Git_Oid;
    second, error = stash_save(repo, STASHER, .{ message = "second" });
    expect(error.code == .OK, error_text(error));
    output, _ := run_git(t, path, "stash", "list");
    expect_equal(output, "stash@{0}: On main: second\nstash@{1}: On main: first\n");
    ids, _ := run_git(t, path, "rev-parse", "stash@{0}", "stash@{1}");
    expect_equal(ids, tprint("%\n%\n", to_hex(second), to_hex(first)));
    shown, _ := run_git(t, path, "show", "stash@{1}:a.txt");
    expect_equal(shown, "second\n");
    // And `git stash pop` takes one back out.
    run_git(t, path, "stash", "pop");
    expect_equal(read_file(t, tprint("%/a.txt", path)), "the third\n");
    expect_equal(stash_count(repo), 1);
    for stashes(repo) expect(it.id == first);
} @test

// Rebases, blames, configurations: zero values fail clearly, and close is safe twice.
zero_values_fail_clearly :: (t: *Test) {
    rebase: Git_Rebase;
    _, _, error := next_operation(*rebase);
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect_equal(finish(*rebase).code, Git_Error_Code.INVALID);
    expect_equal(abort(*rebase).code, Git_Error_Code.INVALID);
    _, error = commit_operation(*rebase, ADA);
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect_equal(operation_count(rebase), 0);
    for operations(*rebase) fail(t, "a zero rebase had operations");
    expect_equal(rebase.error.code, Git_Error_Code.INVALID);
    close(*rebase);
    close(*rebase);

    repo: Git_Repository;
    expect_equal(merge(repo, "topic").code, Git_Error_Code.INVALID);
    expect_equal(fast_forward(repo, .{}).code, Git_Error_Code.INVALID);
    expect_equal(repository_state(repo), Git_Repository_State.NONE);
    expect_equal(stash_drop(repo).code, Git_Error_Code.INVALID);
    list_error: Git_Error;
    for stashes(repo, *list_error) fail(t, "a zero repository had stashes");
    expect_equal(list_error.code, Git_Error_Code.INVALID);
    index: Git_Index;
    for conflicts(index, *list_error) fail(t, "a zero index had conflicts");
    expect_equal(list_error.code, Git_Error_Code.INVALID);
} @test

git_at_least :: (version_text: string, major: int, minor: int) -> bool {
    // "git version 2.39.5 (Apple Git-154)", "git version 2.47.1.windows.1"
    found, _, after := split_from_left(trim(version_text), "git version ");
    if !found return false;
    parts := split(after, ".",, temp);
    if parts.count < 2 return false;
    got_major, ok1 := parse_int(*parts[0]);
    got_minor, ok2 := parse_int(*parts[1]);
    if !ok1 || !ok2 return false;
    return got_major > major || (got_major == major && got_minor >= minor);
}

count_lines :: (s: string) -> int {
    count := 0;
    for s if it == #char "\n" count += 1;
    return count;
}
