// Cloning, fetching and pushing between repositories in the test's folder, over `file://` URLs and plain paths. No
// network: HTTPS is checked by examples/clone_https.jai, which CI runs on every platform.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

clone_and_fetch_over_file_urls :: (t: *Test) {
    origin, origin_path := new_repository(t, "origin");
    defer close(*origin);
    write_file(t, origin, "README", "first\n");
    first := commit_all(t, origin, "First\n");
    expect_equal(create_branch(origin, "side", first).code, Git_Error_Code.OK);
    tag_id, tag_error := create_tag(origin, "v1", first, ADA, "One\n");
    expect_equal(tag_error.code, Git_Error_Code.OK);

    Progress :: struct {
        calls: int;
        last: Git_Transfer_Progress;
    }
    progress: Progress;
    options: Git_Clone_Options;
    on_progress(*options.callbacks, *progress, (p: *Progress, transfer: Git_Transfer_Progress) -> bool {
        p.calls += 1;
        p.last = transfer;
        return true;
    });
    copy_path := tprint("%/copy", temp_dir(t));
    copy, error := clone(file_url(origin_path), copy_path, options);
    defer close(*copy);
    expect_equal(error.code, Git_Error_Code.OK);
    head: Git_Oid;
    head, error = head_id(copy);
    expect(error.code == .OK && head == first);
    branch, _ := head_branch(copy);
    expect_equal(branch, "refs/heads/main");
    expect_equal(read_file(t, tprint("%/README", copy_path)), "first\n");
    // Three objects (commit, tree, blob) and the tag; progress reports them all at the end.
    expect(progress.calls > 0, "the progress callback never ran");
    expect_equal(progress.last.total_objects, 4);
    expect_equal(progress.last.indexed_objects, 4);
    expect(progress.last.received_bytes > 0);
    side:, error = reference_id(copy, "refs/remotes/origin/side");
    expect(error.code == .OK && side == first);
    tag:, error = reference_id(copy, "refs/tags/v1");
    expect(error.code == .OK && tag == tag_id);

    remote: Git_Remote;
    remote, error = lookup_remote(copy, "origin");
    defer close(*remote);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(name(remote), "origin");
    expect_equal(url(remote), file_url(origin_path));

    // New work upstream arrives with a fetch.
    write_file(t, origin, "README", "second\n");
    second := commit_all(t, origin, "Second\n");
    expect_equal(fetch(*remote).code, Git_Error_Code.OK);
    tracking:, error = reference_id(copy, "refs/remotes/origin/main");
    expect(error.code == .OK && tracking == second);
    fetched, fetched_error := lookup_commit(copy, second);
    defer close(*fetched);
    expect(fetched_error.code == .OK && message(fetched) == "Second\n");
    // The local branch stays where it was.
    head, error = head_id(copy);
    expect(head == first);

    // Pruning removes a remote-tracking branch whose branch is gone.
    expect_equal(delete_branch(origin, "side").code, Git_Error_Code.OK);
    expect_equal(fetch(*remote, options = .{ prune = true }).code, Git_Error_Code.OK);
    _, error = reference_id(copy, "refs/remotes/origin/side");
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);

    // A plain path works as a URL too, and a bare clone has no working tree.
    bare, bare_error := clone(origin_path, tprint("%/bare.git", temp_dir(t)), .{ bare = true });
    defer close(*bare);
    expect(bare_error.code == .OK && is_bare(bare));
    bare_head, _ := head_id(bare);
    expect(bare_head == second);

    // A clone of one branch checks that one out.
    expect_equal(create_branch(origin, "old", first).code, Git_Error_Code.OK);
    old, old_error := clone(file_url(origin_path), tprint("%/old", temp_dir(t)), .{ branch = "old" });
    defer close(*old);
    expect_equal(old_error.code, Git_Error_Code.OK);
    old_branch, _ := head_branch(old);
    expect_equal(old_branch, "refs/heads/old");
    expect_equal(read_file(t, tprint("%/old/README", temp_dir(t))), "first\n");

    // Cloning into a folder that isn't empty fails, and so does a URL with nothing there.
    _, error = clone(file_url(origin_path), copy_path);
    expect_equal(error.code, Git_Error_Code.EXISTS);
    nowhere, nowhere_error := clone(file_url(tprint("%/nothing-here", temp_dir(t))), tprint("%/nowhere", temp_dir(t)));
    close(*nowhere);
    expect(nowhere_error.code != .OK, "cloned from a missing repository");
} @test

progress_can_cancel_a_clone :: (t: *Test) {
    origin, origin_path := new_repository(t, "cancel-origin");
    defer close(*origin);
    write_file(t, origin, "f", "x\n");
    commit_all(t, origin, "X\n");
    options: Git_Clone_Options;
    calls := 0;
    on_progress(*options.callbacks, *calls, (calls: *int, transfer: Git_Transfer_Progress) -> bool {
        calls.* += 1;
        return false;
    });
    repo, error := clone(file_url(origin_path), tprint("%/cancelled", temp_dir(t)), options);
    defer close(*repo);
    expect_equal(error.code, Git_Error_Code.USER);
    expect_equal(error.error_class, Git_Error_Class.CALLBACK);
    expect_equal(calls, 1);
    expect(repo.handle == null);
} @test

// The server is opened only to look, between pushes, as a separate process would be: on Windows, a push that writes a
// pack with the same name as one this process has open fails (libgit2 then reports no reason).
push_updates_another_repository :: (t: *Test) {
    server, server_path := new_repository(t, "server.git", bare = true);
    close(*server);
    work := new_repository(t, "work");
    defer close(*work);
    write_file(t, work, "a.txt", "a\n");
    first := commit_all(t, work, "First\n");

    remote, error := create_remote(work, "server", file_url(server_path));
    defer close(*remote);
    expect_equal(error.code, Git_Error_Code.OK);
    _, error = create_remote(work, "server", file_url(server_path));
    expect_equal(error.code, Git_Error_Code.EXISTS);

    expect_pushed(t, *remote, .["refs/heads/main:refs/heads/main"]);
    pushed, push_error := server_reference(server_path, "refs/heads/main");
    expect(push_error.code == .OK && pushed == first);

    write_file(t, work, "a.txt", "b\n");
    second := commit_all(t, work, "Second\n");
    expect_pushed(t, *remote, .["refs/heads/main:refs/heads/main"]);
    pushed, push_error = server_reference(server_path, "refs/heads/main");
    expect(pushed == second);

    // A push that would lose the server's commits is refused, unless forced.
    other := commit_file(t, work, "c.txt", "c\n", "Elsewhere\n", parents = .[first]);
    expect_equal(create_branch(work, "rewrite", other).code, Git_Error_Code.OK);
    error = push(*remote, .["refs/heads/rewrite:refs/heads/main"]);
    expect_equal(error.code, Git_Error_Code.NON_FAST_FORWARD);
    pushed, _ = server_reference(server_path, "refs/heads/main");
    expect(pushed == second);
    expect_pushed(t, *remote, .["+refs/heads/rewrite:refs/heads/main"]);
    pushed, _ = server_reference(server_path, "refs/heads/main");
    expect(pushed == other);

    // A new branch, then deleting it: an empty source.
    expect_pushed(t, *remote, .["refs/heads/main:refs/heads/gone"]);
    pushed, push_error = server_reference(server_path, "refs/heads/gone");
    expect(push_error.code == .OK && pushed == second); // the local main
    expect_pushed(t, *remote, .[":refs/heads/gone"]);
    _, push_error = server_reference(server_path, "refs/heads/gone");
    expect_equal(push_error.code, Git_Error_Code.NOT_FOUND);

    // The pushed commits are all there.
    server, error = open_repository(server_path);
    defer close(*server);
    for Git_Oid.[first, second, other] {
        commit, lookup_error := lookup_commit(server, it);
        close(*commit);
        expect_equal(lookup_error.code, Git_Error_Code.OK);
    }
} @test

// Where `name` points in the repository at `path`, opened just for this.
server_reference :: (path: string, name: string) -> Git_Oid, Git_Error {
    repo, error := open_repository(path);
    defer close(*repo);
    if error.code != .OK return .{}, error;
    return reference_id(repo, name);
}

// SSH isn't built in: such URLs fail at once, before any connection, with libgit2's own reason.
ssh_urls_are_refused :: (t: *Test) {
    isolate_config(t);
    for string.["ssh://git@example.com/x.git", "git@example.com:x.git"] {
        repo, error := clone(it, tprint("%/ssh-%", temp_dir(t), it_index));
        close(*repo);
        expect_equal(error.code, Git_Error_Code.ERROR);
        expect_equal(error.error_class, Git_Error_Class.NET);
        expect(contains(error.message, "unsupported URL protocol"), error.message);
    }
} @test

expect_pushed :: (t: *Test, remote: *Git_Remote, refspecs: [] string, loc := #caller_location) {
    error := push(remote, refspecs);
    if error.code != .OK fail(t, tprint("pushing %: %", refspecs, error_text(error)), loc);
}
