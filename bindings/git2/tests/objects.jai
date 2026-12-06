// Objects: IDs checked against SHA-1 computed here and against values from the `git` program, commits with fixed
// signatures and time zones, trees, blobs, tags, packs written and read back, and damaged objects detected.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Extensions/Testing";
#import "git2";
#import,dir "support";

// FIPS 180-4's examples, so the SHA-1 the other checks rely on is itself right.
sha1_matches_the_standard :: (t: *Test) {
    expect_equal(sha1_hex("abc"), "a9993e364706816aba3e25717850c26c9cd0d89d");
    expect_equal(sha1_hex(""), "da39a3ee5e6b4b0d3255bfef95601890afd80709");
    expect_equal(sha1_hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"), "84983e441c3bd26ebaae4aa1f95129e5e54670f1");
} @test

// `printf 'hello\n' | git hash-object --stdin` gives ce013625030ba8dba906f756967f9e9ca394464a;
// `git hash-object -t tree /dev/null` gives 4b825dc642cb6eb9a060e54bf8d69288fbee4904;
// `git hash-object /dev/null` gives e69de29bb2d1d6434b8b29ae775ad8c2e48c5391.
hashes_match_git :: (t: *Test) {
    hello, error := hash_object("hello\n");
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(to_hex(hello), "ce013625030ba8dba906f756967f9e9ca394464a");
    expect_equal(to_hex(hello), git_object_hex("blob", "hello\n"));

    empty_tree:, error = hash_object("", .TREE);
    expect_equal(to_hex(empty_tree), "4b825dc642cb6eb9a060e54bf8d69288fbee4904");
    empty_blob:, error = hash_object(cast([] u8) "");
    expect_equal(to_hex(empty_blob), "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391");

    // Bytes that aren't text, with zeros in them.
    binary: [256] u8;
    for *binary it.* = cast(u8) it_index;
    id:, error = hash_object(binary);
    expect_equal(to_hex(id), git_object_hex("blob", cast(string) binary));

    _, error = hash_object("x", .ANY);
    expect(error.code != .OK, "hashing as .ANY should fail");
} @test

oids_parse_and_print :: (t: *Test) {
    hex := "0123456789abcdef0123456789abcdef01234567";
    id, ok := parse_oid(hex);
    expect(ok);
    expect_equal(id.bytes[0], 0x01);
    expect_equal(id.bytes[19], 0x67);
    expect_equal(to_hex(id), hex);
    expect_equal(to_hex(id, 7), "0123456");
    expect_equal(to_hex(id, 0), "");
    expect_equal(to_hex(id, 99), hex);
    upper, upper_ok := parse_oid(to_upper_copy(hex,, temp));
    expect(upper_ok && upper == id);

    for string.["", "0123", "0123456789abcdef0123456789abcdef0123456", "0123456789abcdef0123456789abcdef012345678",
                "g123456789abcdef0123456789abcdef01234567", " 123456789abcdef0123456789abcdef01234567"] {
        _, bad := parse_oid(it);
        expect(!bad, tprint("\"%\" parsed", it));
    }
    zero: Git_Oid;
    expect(is_zero(zero));
    expect(!is_zero(id));
    expect_equal(to_hex(zero), "0000000000000000000000000000000000000000");
} @test

blobs_round_trip :: (t: *Test) {
    repo := new_repository(t, "blobs");
    defer close(*repo);
    binary: [300] u8;
    for *binary it.* = cast,no_check(u8) (it_index * 7);
    id, error := write_blob(repo, binary);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(to_hex(id), git_object_hex("blob", cast(string) binary));

    blob: Git_Blob;
    blob, error = lookup_blob(repo, id);
    defer close(*blob);
    expect_equal(error.code, Git_Error_Code.OK);
    expect(content(blob) == cast(string) binary);
    expect(is_binary(blob));
    expect(object_id(blob) == id);

    text_id:, error = write_blob(repo, "just text\n");
    text: Git_Blob;
    text, error = lookup_blob(repo, text_id);
    defer close(*text);
    expect_equal(content(text), "just text\n");
    expect(!is_binary(text));

    data, type, read_error := read_object(repo, text_id);
    defer array_free(data);
    expect_equal(read_error.code, Git_Error_Code.OK);
    expect_equal(type, Git_Object_Type.BLOB);
    expect_equal(cast(string) data, "just text\n");

    missing, missing_ok := parse_oid("1111111111111111111111111111111111111111");
    _, error = lookup_blob(repo, missing);
    expect_equal(error.code, Git_Error_Code.NOT_FOUND);
    expect_equal(error.error_class, Git_Error_Class.ODB);
} @test

// A commit's bytes, written out by hand: its ID is checked against SHA-1 of them, and its fields read back.
commits_hash_as_git_writes_them :: (t: *Test) {
    repo := new_repository(t, "commits");
    defer close(*repo);
    blob_hex := "ce013625030ba8dba906f756967f9e9ca394464a";
    tree_hex := git_object_hex("tree", tree_content(.["100644", "hello.txt", blob_hex]));

    first := commit_file(t, repo, "hello.txt", "hello\n", "First\n\nWith a body.\n", update_ref = "HEAD");
    first_text := tprint("tree %\nauthor %\ncommitter %\n\nFirst\n\nWith a body.\n", tree_hex, signature_line(ADA), signature_line(ADA));
    expect_equal(to_hex(first), git_object_hex("commit", first_text));
    // `git commit-tree` with GIT_AUTHOR_DATE="1700000000 +0000" and the same names gives this too.
    expect_equal(signature_line(ADA), "Ada Lovelace <ada@example.com> 1700000000 +0000");

    // A second commit by someone at -0500, with the first as parent.
    second := commit_file(t, repo, "hello.txt", "hello\n", "Second\n", parents = .[first], update_ref = "HEAD", sig = GRACE);
    second_text := tprint("tree %\nparent %\nauthor %\ncommitter %\n\nSecond\n", tree_hex, to_hex(first), signature_line(GRACE), signature_line(GRACE));
    expect_equal(signature_line(GRACE), "Grace Hopper <grace@example.com> 1700003600 -0500");
    expect_equal(to_hex(second), git_object_hex("commit", second_text));

    commit, error := lookup_commit(repo, second);
    defer close(*commit);
    expect_equal(error.code, Git_Error_Code.OK);
    expect(object_id(commit) == second);
    expect_equal(message(commit), "Second\n");
    expect_equal(summary(commit), "Second");
    expect_equal(author(commit).name, "Grace Hopper");
    expect_equal(author(commit).email, "grace@example.com");
    expect_equal(author(commit).time, 1700003600);
    expect_equal(author(commit).offset_minutes, -300);
    expect_equal(committer(commit).name, "Grace Hopper");
    expect_equal(to_hex(tree_id(commit)), tree_hex);
    expect_equal(parent_count(commit), 1);
    expect(parent_id(commit, 0) == first);
    expect(is_zero(parent_id(commit, 1)));
    expect(is_zero(parent_id(commit, -1)));

    head, head_error := head_id(repo);
    expect(head_error.code == .OK && head == second);

    // A tree isn't a commit.
    tree_oid, _ := parse_oid(tree_hex);
    _, error = lookup_commit(repo, tree_oid);
    expect(error.code != .OK, "a tree looked up as a commit");

    // update_ref must point at the first parent: a commit can't be lost to a race.
    _, error = create_commit(repo, "HEAD", ADA, ADA, "stale\n", tree_oid, .[first]);
    expect(error.code != .OK, "a commit whose parent isn't HEAD's moved HEAD");
    now, now_error := signature_now("Now", "now@example.com");
    expect(now_error.code == .OK && now.time > 1700000000 && now.name == "Now");
} @test

trees_list_their_entries :: (t: *Test) {
    repo := new_repository(t, "trees");
    defer close(*repo);
    a, _ := write_blob(repo, "a\n");
    b, _ := write_blob(repo, "#!/bin/sh\n");

    inner: Git_Tree_Builder;
    error: Git_Error;
    inner, error = make_tree_builder(repo);
    defer close(*inner);
    expect_equal(insert(*inner, "deep.txt", a, .BLOB).code, Git_Error_Code.OK);
    sub:, error = write_tree(*inner);

    outer: Git_Tree_Builder;
    outer, error = make_tree_builder(repo);
    defer close(*outer);
    insert(*outer, "zeta.txt", a, .BLOB);
    insert(*outer, "run.sh", b, .BLOB_EXECUTABLE);
    insert(*outer, "src", sub, .TREE);
    insert(*outer, "gone", a, .BLOB);
    expect_equal(entry_count(outer), 4);
    expect_equal(remove_entry(*outer, "gone").code, Git_Error_Code.OK);
    not_there := remove_entry(*outer, "gone");
    expect(not_there.code != .OK && not_there.error_class == .TREE, error_text(not_there));
    expect(insert(*outer, "a/b", a, .BLOB).code != .OK, "a name with a slash was taken");
    top:, error = write_tree(*outer);
    expect_equal(error.code, Git_Error_Code.OK);

    // Git sorts entries by name, folders as if they ended in "/".
    expected := tree_content(.["100755", "run.sh", to_hex(b)], .["40000", "src", to_hex(sub)], .["100644", "zeta.txt", to_hex(a)]);
    expect_equal(to_hex(top), git_object_hex("tree", expected));
    expect_equal(to_hex(sub), git_object_hex("tree", tree_content(.["100644", "deep.txt", to_hex(a)])));

    tree: Git_Tree;
    tree, error = lookup_tree(repo, top);
    defer close(*tree);
    expect_equal(entry_count(tree), 3);
    names: [..] string;
    names.allocator = temp;
    for entries(tree) {
        array_add(*names, it.name);
        if it.name == "src" expect(it.type == .TREE && it.mode == .TREE && it.id == sub);
        if it.name == "run.sh" expect(it.type == .BLOB && it.mode == .BLOB_EXECUTABLE && it.id == b);
        expect_equal(it_index, names.count - 1);
    }
    expect_equal(names.count, 3);
    if names.count == 3 expect(names[0] == "run.sh" && names[1] == "src" && names[2] == "zeta.txt");

    found, ok := find_entry(tree, "zeta.txt");
    expect(ok && found.id == a && found.mode == .BLOB);
    _, ok = find_entry(tree, "src/deep.txt");
    expect(!ok, "find_entry looked below the tree");
    deep, deep_error := entry_by_path(tree, "src/deep.txt");
    expect(deep_error.code == .OK && deep.name == "deep.txt" && deep.id == a);
    _, deep_error = entry_by_path(tree, "src/nope.txt");
    expect_equal(deep_error.code, Git_Error_Code.NOT_FOUND);
} @test

// `git tag -a v1.0 -m "Release\n"` writes an object like this one.
tags_point_at_commits :: (t: *Test) {
    repo := new_repository(t, "tags");
    defer close(*repo);
    commit := commit_file(t, repo, "f", "x\n", "Tagged\n", update_ref = "HEAD");

    tag_id, error := create_tag(repo, "v1.0", commit, GRACE, "Release 1.0\n");
    expect_equal(error.code, Git_Error_Code.OK);
    tag_text := tprint("object %\ntype commit\ntag v1.0\ntagger %\n\nRelease 1.0\n", to_hex(commit), signature_line(GRACE));
    expect_equal(to_hex(tag_id), git_object_hex("tag", tag_text));

    tag: Git_Tag;
    tag, error = lookup_tag(repo, tag_id);
    defer close(*tag);
    expect_equal(name(tag), "v1.0");
    expect_equal(message(tag), "Release 1.0\n");
    target_id, target_type := target(tag);
    expect(target_id == commit && target_type == .COMMIT);
    tagger_sig, has_tagger := tagger(tag);
    expect(has_tagger && tagger_sig.name == "Grace Hopper" && tagger_sig.offset_minutes == -300);
    expect(object_id(tag) == tag_id);

    ref:, error = reference_id(repo, "refs/tags/v1.0");
    expect(error.code == .OK && ref == tag_id);
    peeled:, error = resolve_revision(repo, "v1.0^{commit}");
    expect(error.code == .OK && peeled == commit);

    _, error = create_tag(repo, "v1.0", commit, GRACE, "again\n");
    expect_equal(error.code, Git_Error_Code.EXISTS);
    _, error = create_tag(repo, "v1.0", commit, GRACE, "again\n", force = true);
    expect_equal(error.code, Git_Error_Code.OK);

    expect_equal(create_lightweight_tag(repo, "light", commit).code, Git_Error_Code.OK);
    light:, error = reference_id(repo, "refs/tags/light");
    expect(error.code == .OK && light == commit);
    expect_equal(create_lightweight_tag(repo, "light", commit).code, Git_Error_Code.EXISTS);
} @test

// A pack of a whole history, written by the pack builder, then read by another repository.
packs_are_written_and_read_back :: (t: *Test) {
    repo := new_repository(t, "packed");
    defer close(*repo);
    one := commit_file(t, repo, "f.txt", "one\n", "One\n", update_ref = "HEAD");
    two := commit_file(t, repo, "f.txt", "two\n", "Two\n", parents = .[one], update_ref = "HEAD");

    pb, error := make_pack_builder(repo);
    defer close(*pb);
    expect_equal(insert_history(*pb, two).code, Git_Error_Code.OK);
    // Two commits, two trees and two blobs.
    expect_equal(object_count(pb), 6);
    folder := tprint("%/packs", temp_dir(t));
    make_directory_if_it_does_not_exist(folder);
    name: string;
    name, error = write_pack(*pb, folder);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(name.count, 40);
    pack := tprint("%/pack-%.pack", folder, name);
    index := tprint("%/pack-%.idx", folder, name);
    expect(file_exists(pack) && file_exists(index), "no pack or index written");

    // A pack starts "PACK", version 2, then the object count, all big-endian.
    bytes := read_file(t, pack);
    if bytes.count > 12 {
        expect_equal(slice(bytes, 0, 4), "PACK");
        expect_equal(cast(u8) bytes[7], 2);
        expect_equal(cast(u8) bytes[11], 6);
    }

    // Leaving out the first commit's history leaves the second commit, its tree and its blob.
    partial: Git_Pack_Builder;
    partial, error = make_pack_builder(repo);
    defer close(*partial);
    expect_equal(insert_history(*partial, two, hide = one).code, Git_Error_Code.OK);
    expect_equal(object_count(partial), 3);
    single: Git_Pack_Builder;
    single, error = make_pack_builder(repo);
    defer close(*single);
    expect_equal(insert_commit(*single, one).code, Git_Error_Code.OK);
    expect_equal(object_count(single), 3);

    other, other_path := new_repository(t, "unpacked", bare = true);
    defer close(*other);
    pack_dir := tprint("%/objects/pack", other_path);
    expect(copy_file(pack, tprint("%/pack-%.pack", pack_dir, name)) && copy_file(index, tprint("%/pack-%.idx", pack_dir, name)));
    commit: Git_Commit;
    commit, error = lookup_commit(other, two);
    defer close(*commit);
    expect_equal(error.code, Git_Error_Code.OK);
    expect_equal(message(commit), "Two\n");
    expect(parent_id(commit, 0) == one);
    tree: Git_Tree;
    tree, error = lookup_tree(other, tree_id(commit));
    defer close(*tree);
    entry, found := find_entry(tree, "f.txt");
    blob: Git_Blob;
    blob, error = lookup_blob(other, entry.id);
    defer close(*blob);
    expect(found && content(blob) == "two\n");
} @test

// A loose object is a zlib stream at objects/xx/yyyy. Content that hashes to another ID is refused with MISMATCH, and
// broken compression with libgit2's "failed to inflate loose object", of class ODB.
damaged_objects_are_detected :: (t: *Test) {
    repo, path := new_repository(t, "damaged");
    hello, _ := write_blob(repo, "hello\n");
    world, _ := write_blob(repo, "world\n");
    close(*repo);

    hello_hex := to_hex(hello);
    world_hex := to_hex(world);
    hello_file := tprint("%/.git/objects/%/%", path, slice(hello_hex, 0, 2), slice(hello_hex, 2, 38));
    world_file := tprint("%/.git/objects/%/%", path, slice(world_hex, 0, 2), slice(world_hex, 2, 38));
    world_bytes := read_file(t, world_file);
    set_writable(hello_file);
    expect(write_entire_file(hello_file, world_bytes), "couldn't replace the object");

    error: Git_Error;
    repo, error = open_repository(path);
    data, type, read_error := read_object(repo, hello);
    array_free(data);
    expect_equal(read_error.code, Git_Error_Code.MISMATCH);
    blob: Git_Blob;
    blob, error = lookup_blob(repo, hello);
    close(*blob);
    expect_equal(error.code, Git_Error_Code.MISMATCH);
    close(*repo);

    // Not a zlib stream at all.
    set_writable(world_file);
    expect(write_entire_file(world_file, "this is not zlib data, just text\n"));
    repo, error = open_repository(path);
    defer close(*repo);
    data, type, read_error = read_object(repo, world);
    array_free(data);
    expect(read_error.code != .OK, "a damaged object was read");
    expect_equal(read_error.error_class, Git_Error_Class.ODB);
    expect(contains(read_error.message, "inflate"), read_error.message);
} @test

// Loose objects are written read-only, as git does.
set_writable :: (path: string) {
    #if OS == .WINDOWS {
        wide, ok := Windows_Utf8.utf8_to_wide(path,, temp);
        if ok SetFileAttributesW(wide, FILE_ATTRIBUTE_NORMAL);
    } else {
        P :: #import "POSIX";
        P.chmod(temp_c_string(path), 0x1a4); // 0644
    }
}

#scope_file
#if OS == .WINDOWS {
    Windows_Utf8 :: #import "Windows_Utf8";

    kernel32 :: #system_library "kernel32";
    SetFileAttributesW :: (name: *u16, attributes: u32) -> s32 #foreign kernel32;
    FILE_ATTRIBUTE_NORMAL :: 0x80;
}
