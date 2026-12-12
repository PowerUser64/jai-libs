// Helpers the test files share, imported with `#import,dir "support"`: an independent SHA-1, Git's object
// encodings written out by hand, and repositories in the test's temporary folder that don't read the user's
// configuration.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Math";
#import "Extensions/Testing";
#import "Process";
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

// Jacket's test runner makes the test's folder name in temporary storage and then resets it, so the name lasts only
// until the test's first temporary allocation overwrites it. This copies it out first; call it before anything else.
pinned: *Test;

pin_temp_dir :: (t: *Test) {
    root := t;
    while root.parent root = root.parent;
    if pinned == root return;
    pinned = root;
    root.temp_dir = copy_string(root.temp_dir);
    cleanup(t, (data: *void) {
        free(data);
    }, root.temp_dir.data);
}

// Makes libgit2 ignore the user's and system's git configuration (init.defaultBranch, core.autocrlf, ...), by pointing
// every level at an empty folder. Process-wide, so done once.
isolated := false;

isolate_config :: (t: *Test) {
    pin_temp_dir(t);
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
    // Only ever inside the test's own folder, which is absolute: a damaged name mustn't put a repository anywhere else.
    top := temp_dir(t);
    absolute := (top.count > 0 && top[0] == #char "/") || (top.count > 2 && top[1] == #char ":" && (top[2] == #char "\\" || top[2] == #char "/"));
    if !absolute {
        fail(t, tprint("the test's folder isn't an absolute path: '%'", top));
        return .{}, "";
    }
    path := tprint("%/%", top, name);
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
    // A repository that failed to open has no working tree: without this, `path` would land in the current folder.
    top := workdir(repo);
    if !top {
        fail(t, tprint("no working tree to write % in", path));
        return;
    }
    full := tprint("%0%", top, path);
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

// The `git` program, for tests that compare with it. They skip, saying so, when it isn't on the PATH.
#if OS == .WINDOWS { GIT_PROGRAM :: "git.exe"; } else { GIT_PROGRAM :: "git"; }
git_checked := false;
git_present := false;

// The reason for `skip(t, no_git(t))`, where `git` isn't installed. On CI, which is meant to have it, a comparison that
// can't run is a failure, not a skip: `CI` is set on every CI service this repository uses.
no_git :: (t: *Test) -> string {
    if environment_value("CI") fail(t, "git isn't installed on CI, so this comparison can't run");
    return "git isn't installed: nothing to compare with";
}

// Sets or, given "", clears a variable. Tests run one at a time in a process.
set_environment_value :: (name: string, value: string) {
    #if OS == .WINDOWS {
        kernel32 :: #system_library "kernel32";
        SetEnvironmentVariableA :: (name: *u8, value: *u8) -> s32 #foreign kernel32;
        SetEnvironmentVariableA(temp_c_string(name), ifx value then temp_c_string(value) else null);
    } else {
        libc :: #system_library "libc";
        setenv :: (name: *u8, value: *u8, overwrite: s32) -> s32 #foreign libc;
        unsetenv :: (name: *u8) -> s32 #foreign libc;
        if value setenv(temp_c_string(name), temp_c_string(value), 1);
        else unsetenv(temp_c_string(name));
    }
}

// The reason for `skip(t, no_links(t))`, where this user can't make symbolic links. CI can, so it's a failure there: the
// tests that need them are the ones saying nothing writes through them.
no_links :: (t: *Test) -> string {
    if environment_value("CI") fail(t, "this CI machine won't make symbolic links, so these checks can't run");
    return "this system won't make symbolic links for this user";
}

environment_value :: (name: string) -> string {
    #if OS == .WINDOWS {
        kernel32 :: #system_library "kernel32";
        GetEnvironmentVariableA :: (name: *u8, buffer: *u8, size: u32) -> u32 #foreign kernel32;
        buffer := NewArray(1024, u8,, temp);
        count := GetEnvironmentVariableA(temp_c_string(name), buffer.data, 1024);
        if count == 0 || count >= 1024 return "";
        result: string;
        result.data = buffer.data;
        result.count = count;
        return result;
    } else {
        libc :: #system_library "libc";
        getenv :: (name: *u8) -> *u8 #foreign libc;
        return to_string(getenv(temp_c_string(name)));
    }
}

// When the file was last written, as the file system has it.
file_time :: (t: *Test, path: string) -> Apollo_Time {
    time, ok := file_modtime(path);
    if !ok fail(t, tprint("couldn't read the time of %", path));
    return time;
}

// Makes it the time the file was last written. With it, two changes to a file can have one time on any file system, as they
// have by chance where its clock is coarse.
// With `of_link`, a symbolic link's own time, which can't be set so on Windows.
set_file_time :: (t: *Test, path: string, time: Apollo_Time, of_link := false) {
    // Only ever in the test's own folder, whatever went wrong before.
    top := temp_dir(t);
    if top.count < 4 || !begins_with(path, top) {
        fail(t, tprint("'%' isn't in the test's folder", path));
        return;
    }
    since_1970 := to_nanoseconds(time - APOLLO_TIME_FOR_JAN_1_1970);
    ok := false;
    #if OS == .WINDOWS {
        kernel32 :: #system_library "kernel32";
        CreateFileA :: (path: *u8, access: u32, share: u32, security: *void, disposition: u32, flags: u32, template: *void) -> *void #foreign kernel32;
        SetFileTime :: (file: *void, created: *u64, accessed: *u64, written: *u64) -> s32 #foreign kernel32;
        CloseHandle :: (file: *void) -> s32 #foreign kernel32;
        // FILE_WRITE_ATTRIBUTES, every kind of sharing, OPEN_EXISTING.
        file := CreateFileA(temp_c_string(path), 0x100, 7, null, 3, 0, null);
        if (cast(s64) file) != -1 {
            written := cast(u64) (since_1970 / 100 + 116444736000000000); // Since 1601.
            ok = SetFileTime(file, null, null, *written) != 0;
            CloseHandle(file);
        }
    } else {
        libc :: #system_library "libc";
        Time :: struct { seconds: s64; nanoseconds: s64; }
        utimensat :: (folder: s32, path: *u8, times: *Time, flags: s32) -> s32 #foreign libc;
        // AT_FDCWD and AT_SYMLINK_NOFOLLOW.
        #if OS == .MACOS { HERE :: cast(s32) -2; NOT_FOLLOWED :: cast(s32) 0x20; } else { HERE :: cast(s32) -100; NOT_FOLLOWED :: cast(s32) 0x100; }
        time_value := Time.{ since_1970 / 1_000_000_000, since_1970 % 1_000_000_000 };
        times := Time.[time_value, time_value];
        ok = utimensat(HERE, temp_c_string(path), times.data, ifx of_link then NOT_FOLLOWED else cast(s32) 0) == 0;
    }
    if !ok fail(t, tprint("couldn't set the time of %", path));
}

// Makes a symbolic link at `path` to `target`. False where this system won't, as a Windows without the privilege.
make_symlink :: (target: string, path: string, to_folder := false) -> bool {
    #if OS == .WINDOWS {
        kernel32 :: #system_library "kernel32";
        CreateSymbolicLinkA :: (path: *u8, target: *u8, flags: u32) -> u8 #foreign kernel32;
        flags: u32 = 2; // SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE
        if to_folder flags |= 1;
        return CreateSymbolicLinkA(temp_c_string(path), temp_c_string(target), flags) != 0;
    } else {
        libc :: #system_library "libc";
        symlink :: (target: *u8, path: *u8) -> s32 #foreign libc;
        return symlink(temp_c_string(target), temp_c_string(path)) == 0;
    }
}

have_git :: () -> bool {
    if git_checked return git_present;
    git_checked = true;
    result, output, errors, timed_out := run_command(GIT_PROGRAM, "--version", capture_and_return_output = true, timeout_ms = 60000);
    free_output(output, errors);
    git_present = !timed_out && result.type == .EXITED && result.exit_code == 0;
    return git_present;
}

// run_command's strings, empty ones too, are allocations.
free_output :: (output: string, errors: string) {
    free(output);
    free(errors);
}

// Runs `git` in `folder` with the settings that would change its output pinned, whatever the user's or system's
// configuration says, and returns what it printed, in temporary storage. Fails the test if it exits with anything
// but `expect_exit`.
run_git :: (t: *Test, folder: string, args: ..string, expect_exit: s32 = 0) -> string, ok: bool {
    all: [..] string;
    all.allocator = temp;
    array_add(*all, GIT_PROGRAM, "-c", "core.autocrlf=false", "-c", "core.quotepath=false", "-c", "safe.directory=*",
        "-c", "merge.conflictStyle=merge", "-c", "user.name=Test", "-c", "user.email=test@example.com",
        "-c", "advice.detachedHead=false", "-c", "color.ui=false");
    array_add(*all, ..args);
    // Not into temporary storage: what run_command makes there doesn't survive it.
    result, output, errors, timed_out := run_command(..all, working_directory = folder, capture_and_return_output = true, timeout_ms = 120000);
    defer free_output(output, errors);
    if timed_out || result.type != .EXITED || result.exit_code != expect_exit {
        fail(t, tprint("git % gave % (exit %): %", join(..args, " ",, temp), result.type, result.exit_code, errors));
        return copy_string(output,, temp), false;
    }
    return copy_string(output,, temp), true;
}

// A local branch at `id`.
make_branch :: (t: *Test, repo: Git_Repository, name: string, id: Git_Oid) {
    error := create_branch(repo, name, id);
    if error.code != .OK fail(t, error_text(error));
}

// Switches to the branch `name`, as `git switch` does.
switch_to :: (t: *Test, repo: Git_Repository, name: string) {
    error := checkout_branch(repo, name);
    if error.code != .OK fail(t, error_text(error));
}

// The ID `git hash-object` gives `content`, worked out here, as a Git_Oid.
blob_id :: (content: string) -> Git_Oid {
    id, ok := parse_oid(git_object_hex("blob", content));
    assert(ok);
    return id;
}
