// The wrapper's own promises: zero values and a second close, errors from zero values rather than crashes, the
// library's build, and the platform's HTTPS setup.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";
#scope_file
C :: #import "git2/c";
#scope_export

library_is_the_pinned_version :: (t: *Test) {
    expect_equal(git2_version(), "1.9.7");
    major, minor, patch: s32;
    C.git_libgit2_version(*major, *minor, *patch);
    expect(major == 1 && minor == 9 && patch == 7);
    features := C.git_libgit2_features();
    expect((features & cast(s32) C.git_feature_t.HTTPS) != 0, "built without HTTPS");
    expect((features & cast(s32) C.git_feature_t.THREADS) != 0, "built without threads");
    expect((features & cast(s32) C.git_feature_t.SSH) != 0, "built without SSH");
    expect_equal(git2_ssh_backend(), "exec");
    expect((features & cast(s32) C.git_feature_t.SHA256) == 0, "built with the SHA-256 object format");
} @test

https_uses_the_platform_s_tls :: (t: *Test) {
    #if OS == .LINUX {
        expect_equal(git2_https_backend(), "mbedtls");
        // One of the usual bundles is on every system CI and this binding were tried on.
        location := git2_certificate_location();
        expect(location != "", "no CA certificates found");
        error := git2_set_certificate_locations(location);
        expect_equal(error.code, Git_Error_Code.OK);
        expect_equal(git2_certificate_location(), location);
        error = git2_set_certificate_locations("/no/such/bundle.pem");
        expect(error.code != .OK && error.error_class == .SSL, error_text(error));
        // A failed change leaves the earlier one in place.
        expect_equal(git2_certificate_location(), location);
    } else #if OS == .MACOS {
        expect_equal(git2_https_backend(), "securetransport");
        expect_equal(git2_certificate_location(), "");
        expect(git2_set_certificate_locations("/etc/ssl/cert.pem").code != .OK, "SecureTransport took a certificate file");
    } else #if OS == .WINDOWS {
        expect_equal(git2_https_backend(), "winhttp");
        expect_equal(git2_certificate_location(), "");
        expect(git2_set_certificate_locations("C:/cert.pem").code != .OK, "WinHTTP took a certificate file");
    }
    expect_equal(git2_set_certificate_locations().code, Git_Error_Code.INVALID);
    expect_equal(git2_set_timeouts(-1, 0).code, Git_Error_Code.INVALID);
    expect_equal(git2_set_timeouts(0, 0).code, Git_Error_Code.OK);
} @test

// The first use of the library looks for a bundle, so the variable is set before it. Each test has its own process.
#if OS == .LINUX {
    Bundle_Files :: #import "File";
    Bundle_Utilities :: #import "File_Utilities";
    bundle_libc :: #system_library "libc";
    bundle_setenv :: (name: *u8, value: *u8, overwrite: s32) -> s32 #foreign bundle_libc "setenv";

    ssl_cert_file_names_the_bundle :: (t: *Test) {
        SYSTEM :: "/etc/ssl/certs/ca-certificates.crt";
        if !Bundle_Utilities.file_exists(SYSTEM) skip(t, "no system bundle to copy");
        pin_temp_dir(t);
        mine := tprint("%/bundle.pem", temp_dir(t));
        text, ok := Bundle_Files.read_entire_file(SYSTEM,, temp);
        require(ok && Bundle_Files.write_entire_file(mine, text));
        bundle_setenv("SSL_CERT_FILE".data, temp_c_string(mine), 1);
        expect_equal(git2_certificate_location(), mine);
    } @test

    ssl_cert_file_that_is_missing_is_passed_over :: (t: *Test) {
        bundle_setenv("SSL_CERT_FILE".data, "/no/such/bundle.pem".data, 1);
        location := git2_certificate_location();
        expect(location != "" && location != "/no/such/bundle.pem", location);
    } @test
}

errors_read_as_text :: (t: *Test) {
    expect_equal(error_text(.{}), "no error");
    error := Git_Error.{ .NOT_FOUND, .REPOSITORY, "git2.open_repository: could not find repository" };
    expect_equal(error_text(error), "NOT_FOUND (REPOSITORY): git2.open_repository: could not find repository");
    // The codes are libgit2's own.
    expect_equal(cast(s32) Git_Error_Code.NOT_FOUND, cast(s32) C.git_error_code.ENOTFOUND);
    expect_equal(cast(s32) Git_Error_Code.READ_ONLY, cast(s32) C.git_error_code.EREADONLY);
    expect_equal(cast(s32) Git_Error_Code.ITER_OVER, cast(s32) C.git_error_code.ITEROVER);
    expect_equal(cast(s32) Git_Error_Class.GRAFTS, cast(s32) C.git_error_t.GRAFTS);
    expect_equal(cast(s32) Git_Error_Class.ODB, cast(s32) C.git_error_t.ODB);
    expect_equal(cast(u32) Git_Checkout_Strategy.DRY_RUN, cast(u32) C.git_checkout_strategy_t.DRY_RUN);
    expect_equal(cast(u32) Git_Status.CONFLICTED, cast(u32) C.git_status_t.CONFLICTED);
    expect_equal(cast(u32) Git_File_Mode.BLOB_EXECUTABLE, cast(u32) C.git_filemode_t.BLOB_EXECUTABLE);
    expect_equal(size_of(Git_Oid), size_of(C.git_oid));
} @test

zero_values_fail_clearly_and_close_twice :: (t: *Test) {
    repo: Git_Repository;
    _, error := head_id(repo);
    expect_equal(error.code, Git_Error_Code.INVALID);
    expect(contains(error.message, "isn't open"), error.message);
    _, error = lookup_commit(repo, .{});
    expect_equal(error.code, Git_Error_Code.INVALID);
    _, error = write_blob(repo, "x");
    expect_equal(error.code, Git_Error_Code.INVALID);
    _, error = clone("", "");
    expect(error.code != .OK);
    expect_equal(workdir(repo), "");
    expect(!is_bare(repo) && !is_head_unborn(repo));
    changed, status_error := status(repo);
    expect(status_error.code == .INVALID && changed.count == 0);
    free_status(*changed);
    free_status(*changed);
    error_seen: Git_Error;
    count := 0;
    for references(repo, error = *error_seen) count += 1;
    expect(count == 0 && error_seen.code == .INVALID);
    for branches(repo, error = *error_seen) count += 1;
    expect(count == 0 && error_seen.code == .INVALID);
    close(*repo);
    close(*repo);

    commit: Git_Commit;
    expect(message(commit) == "" && summary(commit) == "" && parent_count(commit) == 0 && is_zero(object_id(commit)));
    expect(author(commit).name == "" && is_zero(tree_id(commit)));
    close(*commit);
    close(*commit);

    tree: Git_Tree;
    expect_equal(entry_count(tree), 0);
    for entries(tree) count += 1;
    expect_equal(count, 0);
    _, found := find_entry(tree, "x");
    expect(!found);
    _, error = entry_by_path(tree, "x");
    expect_equal(error.code, Git_Error_Code.INVALID);
    close(*tree);
    close(*tree);

    blob: Git_Blob;
    expect(content(blob) == "" && !is_binary(blob));
    close(*blob);
    close(*blob);

    tag: Git_Tag;
    expect(name(tag) == "" && message(tag) == "");
    _, has_tagger := tagger(tag);
    expect(!has_tagger);
    close(*tag);
    close(*tag);

    builder: Git_Tree_Builder;
    expect_equal(insert(*builder, "x", .{}, .BLOB).code, Git_Error_Code.INVALID);
    _, error = write_tree(*builder);
    expect_equal(error.code, Git_Error_Code.INVALID);
    close(*builder);
    close(*builder);

    walk: Git_Revwalk;
    expect_equal(push(*walk, .{}).code, Git_Error_Code.INVALID);
    for commits(*walk) count += 1;
    expect(count == 0 && walk.error.code == .INVALID);
    close(*walk);
    close(*walk);

    index: Git_Index;
    expect_equal(add_path(*index, "x").code, Git_Error_Code.INVALID);
    expect_equal(write(*index).code, Git_Error_Code.INVALID);
    expect_equal(entry_count(index), 0);
    for entries(index) count += 1;
    expect_equal(count, 0);
    close(*index);
    close(*index);

    diff: Git_Diff;
    expect_equal(delta_count(diff), 0);
    for deltas(diff) count += 1;
    text, text_error := patch_text(diff);
    expect(count == 0 && text == "" && text_error.code == .INVALID);
    close(*diff);
    close(*diff);

    remote: Git_Remote;
    expect(name(remote) == "" && url(remote) == "");
    expect_equal(fetch(*remote).code, Git_Error_Code.INVALID);
    expect_equal(push(*remote, .["x"]).code, Git_Error_Code.INVALID);
    close(*remote);
    close(*remote);

    pb: Git_Pack_Builder;
    expect_equal(insert_history(*pb, .{}).code, Git_Error_Code.INVALID);
    expect_equal(object_count(pb), 0);
    close(*pb);
    close(*pb);
} @test

// Every handle opened for real closes, and a second close is harmless.
real_handles_close_twice :: (t: *Test) {
    repo := new_repository(t, "twice");
    commit_id := commit_file(t, repo, "f", "x\n", "X\n", update_ref = "HEAD");
    commit, _ := lookup_commit(repo, commit_id);
    tree, _ := lookup_tree(repo, tree_id(commit));
    entry, _ := find_entry(tree, "f");
    blob, _ := lookup_blob(repo, entry.id);
    index, _ := open_index(repo);
    walk, _ := open_revwalk(repo);
    diff, _ := diff_trees(repo, .{}, tree);
    builder, _ := make_tree_builder(repo);
    pb, _ := make_pack_builder(repo);
    remote, _ := create_remote(repo, "r", "https://example.com/x.git");
    expect(commit.handle && tree.handle && blob.handle && index.handle && walk.handle && diff.handle && builder.handle && pb.handle && remote.handle);
    expect_equal(url(remote), "https://example.com/x.git");
    for 1..2 {
        close(*remote);
        close(*pb);
        close(*builder);
        close(*diff);
        close(*walk);
        close(*index);
        close(*blob);
        close(*tree);
        close(*commit);
    }
    expect(!commit.handle && !tree.handle && !blob.handle && !index.handle && !walk.handle && !diff.handle && !builder.handle && !pb.handle && !remote.handle);
    close(*repo);
    close(*repo);
    expect(repo.handle == null);
} @test

// The one constant of the raw module that differs between systems, and names that are members of an enum in C.
#if OS == .WINDOWS #assert C.GIT_PATH_LIST_SEPARATOR == 59; else #assert C.GIT_PATH_LIST_SEPARATOR == 58;

raw_object_types_need_no_cast :: (t: *Test) {
    expect_equal(to_string(C.git_object_type2string(C.GIT_OBJ_COMMIT)), "commit");
    expect_equal(to_string(C.git_object_type2string(C.GIT_OBJ_TREE)), "tree");
} @test
