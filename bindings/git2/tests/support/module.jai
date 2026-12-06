// Helpers the test files share, imported with `#import,dir "support"`: an independent SHA-1, Git's object
// encodings written out by hand, and repositories in the test's temporary folder that don't read the user's
// configuration.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Math";
#import "Extensions/Testing";
#import "git2";

// SHA-1 (FIPS 180-4), written here so object IDs are checked against something other than libgit2. Checked against
// the standard's own test vectors in objects.jai. Lower-case hex, in temporary storage.
sha1_hex :: (data: string) -> string {
    rol :: (x: u32, n: u32) -> u32 {
        return (x << n) | (x >> (32 - n));
    }
    h := u32.[0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0];
    padded_count := ((data.count + 8) / 64 + 1) * 64;
    message := NewArray(padded_count, u8,, temp);
    memcpy(message.data, data.data, data.count);
    message[data.count] = 0x80;
    bits := cast(u64) data.count * 8;
    for k: 0..7 message[padded_count - 1 - k] = cast,no_check(u8) (bits >> cast(u64) (k * 8));
    w: [80] u32;
    block := 0;
    while block < padded_count {
        p := message.data + block;
        for i: 0..15 w[i] = ((cast(u32) p[i * 4]) << 24) | ((cast(u32) p[i * 4 + 1]) << 16) | ((cast(u32) p[i * 4 + 2]) << 8) | cast(u32) p[i * 4 + 3];
        for i: 16..79 w[i] = rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        a, b, c, d, e := h[0], h[1], h[2], h[3], h[4];
        for i: 0..79 {
            f, k: u32;
            if i < 20 {
                f = (b & c) | ((~b) & d);
                k = 0x5A827999;
            } else if i < 40 {
                f = b ^ c ^ d;
                k = 0x6ED9EBA1;
            } else if i < 60 {
                f = (b & c) | (b & d) | (c & d);
                k = 0x8F1BBCDC;
            } else {
                f = b ^ c ^ d;
                k = 0xCA62C1D6;
            }
            temp_value := rol(a, 5) + f + e + k + w[i];
            e = d;
            d = c;
            c = rol(b, 30);
            b = a;
            a = temp_value;
        }
        h[0] += a;
        h[1] += b;
        h[2] += c;
        h[3] += d;
        h[4] += e;
        block += 64;
    }
    builder: String_Builder;
    builder.allocator = temp;
    for h print_to_builder(*builder, "%", formatInt(it, base = 16, minimum_digits = 8));
    return to_lower_copy(builder_to_string(*builder,, temp),, temp);
}

// The ID Git gives an object: SHA-1 over "<type> <size>\0<content>".
git_object_hex :: (type: string, content: string) -> string {
    return sha1_hex(tprint("% %\0%", type, content.count, content));
}

// A tree object's content, from (mode, name, hex ID) triples already in Git's order.
tree_content :: (entries: ..[3] string) -> string {
    builder: String_Builder;
    builder.allocator = temp;
    for entries {
        id, ok := parse_oid(it[2]);
        assert(ok);
        print_to_builder(*builder, "% %\0", it[0], it[1]);
        append(*builder, id.bytes.data, 20);
    }
    return builder_to_string(*builder,, temp);
}

// How Git writes a signature in a commit or tag: "Name <email> 1700000000 +0130".
signature_line :: (sig: Git_Signature) -> string {
    sign := ifx sig.offset_minutes < 0 then "-" else "+";
    minutes := abs(sig.offset_minutes);
    zone := tprint("%1%2%3", sign, formatInt(minutes / 60, minimum_digits = 2), formatInt(minutes % 60, minimum_digits = 2));
    return tprint("% <%> % %", sig.name, sig.email, sig.time, zone);
}

ADA :: Git_Signature.{ name = "Ada Lovelace", email = "ada@example.com", time = 1700000000, offset_minutes = 0 };
GRACE :: Git_Signature.{ name = "Grace Hopper", email = "grace@example.com", time = 1700003600, offset_minutes = -300 };

// Makes libgit2 ignore the user's and system's git configuration (init.defaultBranch, core.autocrlf, ...), by pointing
// every level at an empty folder. Process-wide, so done once.
isolated := false;

isolate_config :: (t: *Test) {
    if isolated return;
    folder := tprint("%/empty-config", temp_dir(t));
    make_directory_if_it_does_not_exist(folder, recursive = true);
    for Git_Config_Level.[.PROGRAMDATA, .SYSTEM, .XDG, .GLOBAL] {
        error := git2_set_config_search_path(it, folder);
        if error.code != .OK fail(t, error_text(error));
    }
    isolated = true;
}

// A new repository at `<temp>/<name>`, with HEAD on "main".
new_repository :: (t: *Test, name: string, bare := false) -> Git_Repository, path: string {
    isolate_config(t);
    path := tprint("%/%", temp_dir(t), name);
    repo, error := init_repository(path, .{ bare = bare, initial_branch = "main" });
    if error.code != .OK fail(t, error_text(error));
    return repo, path;
}

// A commit with one file, by blob and tree builder rather than the index, on `update_ref`.
commit_file :: (t: *Test, repo: Git_Repository, name: string, content: string, message: string, parents: [] Git_Oid = .[], update_ref := "", sig := ADA) -> Git_Oid {
    blob, error := write_blob(repo, content);
    if error.code != .OK fail(t, error_text(error));
    builder: Git_Tree_Builder;
    builder, error = make_tree_builder(repo);
    defer close(*builder);
    error = insert(*builder, name, blob, .BLOB);
    if error.code != .OK fail(t, error_text(error));
    tree: Git_Oid;
    tree, error = write_tree(*builder);
    if error.code != .OK fail(t, error_text(error));
    commit: Git_Oid;
    commit, error = create_commit(repo, update_ref, sig, sig, message, tree, parents);
    if error.code != .OK fail(t, error_text(error));
    return commit;
}

// Writes `content` to `<workdir>/<path>`.
write_file :: (t: *Test, repo: Git_Repository, path: string, content: string) {
    full := tprint("%0%", workdir(repo), path);
    make_directory_if_it_does_not_exist(path_strip_filename(full), recursive = true);
    if !write_entire_file(full, content) fail(t, tprint("couldn't write %", full));
}

// Stages everything in the working tree and commits it on HEAD, as `git add -A && git commit` would.
commit_all :: (t: *Test, repo: Git_Repository, message: string, sig := ADA) -> Git_Oid {
    index, error := open_index(repo);
    defer close(*index);
    error = add_all(*index);
    if error.code != .OK fail(t, error_text(error));
    tree: Git_Oid;
    tree, error = write_tree(*index);
    if error.code != .OK fail(t, error_text(error));
    error = write(*index);
    if error.code != .OK fail(t, error_text(error));
    parents: [..] Git_Oid;
    parents.allocator = temp;
    head, head_error := head_id(repo);
    if head_error.code == .OK array_add(*parents, head);
    commit: Git_Oid;
    commit, error = create_commit(repo, "HEAD", sig, sig, message, tree, parents);
    if error.code != .OK fail(t, error_text(error));
    return commit;
}

// A `file://` URL for a local folder, on any platform: file:///home/x, file:///C:/x.
file_url :: (path: string) -> string {
    forward := replace(path, "\\", "/",, temp);
    if begins_with(forward, "/") return tprint("file://%", forward);
    return tprint("file:///%", forward);
}

// The file's bytes, or "" (and a failure) if it can't be read. In temporary storage.
read_file :: (t: *Test, path: string) -> string {
    text, ok := read_entire_file(path,, temp);
    if !ok fail(t, tprint("couldn't read %", path));
    return text;
}
