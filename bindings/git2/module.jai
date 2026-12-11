// libgit2: Git as a library. Create, open and clone repositories; read and write commits, trees, blobs and tags; walk
// history; manage references and branches; stage files, see their status and diff them; check out; merge, rebase and
// stash; blame; read and write configuration; and fetch and push over the local file system, `file://` URLs, HTTPS and
// SSH, which runs the system's `ssh` program.
//
// ```jai
// // Git names every object by a hash of its type, size and content, so these are the same everywhere.
// id, error := hash_object("hello\n");
// assert(error.code == .OK);
// assert(to_hex(id) == "ce013625030ba8dba906f756967f9e9ca394464a");
//
// empty_tree, ok := parse_oid("4b825dc642cb6eb9a060e54bf8d69288fbee4904");
// assert(ok && hash_object("", .TREE) == empty_tree);
// ```
//
// ```jai,no_run
// repo, error := init_repository("notes", .{ initial_branch = "main" });
// defer close(*repo);
// if error.code != .OK {
//     print("%\n", error_text(error));
//     return;
// }
//
// blob:, error = write_blob(repo, "Buy milk\n");
// builder:, error = make_tree_builder(repo);
// defer close(*builder);
// insert(*builder, "todo.txt", blob, .BLOB);
// tree:, error = write_tree(*builder);
// me := Git_Signature.{ name = "Ada", email = "ada@example.com", time = 1700000000 };
// commit:, error = create_commit(repo, "HEAD", me, me, "First note\n", tree);
// print("committed %\n", to_hex(commit));
// ```
//
// libgit2 is set up on first use, once, safely from any thread; there is nothing to call first. On Linux, HTTPS
// certificates are checked against the system's CA bundle, found at that point: see [git2_certificate_location].
//
// Memory: libgit2 allocates repositories, objects and everything else it makes with `malloc`, not `context.allocator`,
// and [close] frees them. Strings and slices this module returns say where they come from: borrowed from an object
// (valid until it's closed), in temporary storage (errors, [to_hex]), or from `context.allocator` (the caller frees).
//
// Errors are values: a [Git_Error] with libgit2's code and class, and its message in temporary storage.
//
// Callbacks (credentials and progress, in [Git_Remote_Callbacks]) run on the calling thread, during the call that
// takes them, in the caller's context.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "git2/c";`, which is the module this one
// uses, so `repo.handle` passes straight to it. Its names are libgit2's own: `C.git_repository_open`.

#import "Basic";
#import "Atomics";
#import "Math";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// ---- Errors -------------------------------------------------------------------------------------------------------

// What went wrong: libgit2's error codes, which are what to branch on. `.OK` means no error. A few are the usual ones:
// `.NOT_FOUND` (no such object, reference, path or repository), `.EXISTS`, `.AMBIGUOUS` (a short ID matching several
// objects), `.UNBORN_BRANCH` (HEAD names a branch with no commits yet), `.NON_FAST_FORWARD`, `.CONFLICT`, `.AUTH`,
// `.CERTIFICATE` (the server's TLS certificate didn't check out), `.USER` (a callback of yours stopped the call),
// `.MISMATCH` (an object's content doesn't match its ID) and `.INVALID`. `.ERROR` is everything else; the class and the
// message say more.
Git_Error_Code :: enum s32 {
    OK :: 0;
    ERROR :: -1;
    NOT_FOUND :: -3;
    EXISTS :: -4;
    AMBIGUOUS :: -5;
    BUFFER_TOO_SMALL :: -6;
    USER :: -7;
    BARE_REPO :: -8;
    UNBORN_BRANCH :: -9;
    UNMERGED :: -10;
    NON_FAST_FORWARD :: -11;
    INVALID_SPEC :: -12;
    CONFLICT :: -13;
    LOCKED :: -14;
    MODIFIED :: -15;
    AUTH :: -16;
    CERTIFICATE :: -17;
    APPLIED :: -18;
    PEEL :: -19;
    EOF :: -20;
    INVALID :: -21;
    UNCOMMITTED :: -22;
    DIRECTORY :: -23;
    MERGE_CONFLICT :: -24;
    PASSTHROUGH :: -30;
    ITER_OVER :: -31;
    RETRY :: -32;
    MISMATCH :: -33;
    INDEX_DIRTY :: -34;
    APPLY_FAIL :: -35;
    OWNER :: -36;
    TIMEOUT :: -37;
    UNCHANGED :: -38;
    NOT_SUPPORTED :: -39;
    READ_ONLY :: -40;
}

// Which part of libgit2 reported the error, as libgit2 classifies it: `.REPOSITORY` for a path that isn't a
// repository, `.ODB` for the object database, `.ZLIB` for damaged compressed data, `.SSL` and `.HTTP` for HTTPS,
// `.NET` for connections, `.CALLBACK` for a callback's failure, and so on. `.NONE` when there's no error.
Git_Error_Class :: enum s32 {
    NONE;
    NO_MEMORY;
    OS;
    INVALID;
    REFERENCE;
    ZLIB;
    REPOSITORY;
    CONFIG;
    REGEX;
    ODB;
    INDEX;
    OBJECT;
    NET;
    TAG;
    TREE;
    INDEXER;
    SSL;
    SUBMODULE;
    THREAD;
    STASH;
    CHECKOUT;
    FETCHHEAD;
    MERGE;
    SSH;
    FILTER;
    REVERT;
    CALLBACK;
    CHERRYPICK;
    DESCRIBE;
    REBASE;
    FILESYSTEM;
    PATCH;
    WORKTREE;
    SHA;
    HTTP;
    INTERNAL;
    GRAFTS;
}

// An error from this module. `code` is `.OK` on success. `message` names the procedure and gives libgit2's reason, in
// temporary storage. Errors never need freeing.
Git_Error :: struct {
    code: Git_Error_Code;
    error_class: Git_Error_Class;
    message: string;
}

// The error as one line, in temporary storage: "no error", or "NOT_FOUND (REPOSITORY): git2.open_repository: ...".
//
// ```jai
// assert(error_text(Git_Error.{}) == "no error");
// _, ok := parse_oid("not hex");
// assert(!ok);
// ```
error_text :: (error: Git_Error) -> string {
    if error.code == .OK return "no error";
    return tprint("% (%): %", error.code, error.error_class, error.message);
} @UseResult

// ---- The library --------------------------------------------------------------------------------------------------

// The libgit2 version linked, such as "1.9.7", in temporary storage.
git2_version :: () -> string {
    major, minor, patch: s32;
    C.git_libgit2_version(*major, *minor, *patch);
    return tprint("%.%.%", major, minor, patch);
} @UseResult

// What libgit2 uses for SSH in this build: "exec", which runs the system's `ssh` program. Static: don't free it.
git2_ssh_backend :: () -> string {
    ensure_initialized();
    return to_string(C.git_libgit2_feature_backend(.SSH));
} @UseResult

// What libgit2 uses for HTTPS in this build: "mbedtls" on Linux, "securetransport" on macOS, "winhttp" on Windows.
// Static: don't free it.
git2_https_backend :: () -> string {
    ensure_initialized();
    return to_string(C.git_libgit2_feature_backend(.HTTPS));
} @UseResult

// Where HTTPS certificates are checked from on Linux: the CA bundle found when libgit2 was set up, or what
// [git2_set_certificate_locations] gave since. "" if none was found, in which case every HTTPS connection fails its
// certificate check, and always "" on macOS and Windows, which use the system's own trust store. Static: don't free it.
//
// The bundle is the first of these that exists: the file named by the SSL_CERT_FILE environment variable, then
// /etc/ssl/certs/ca-certificates.crt (Debian, Ubuntu, Arch), /etc/pki/tls/certs/ca-bundle.crt (Fedora, RHEL),
// /etc/ssl/ca-bundle.pem (openSUSE), /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem, /etc/ssl/cert.pem (Alpine);
// failing those, the folder named by SSL_CERT_DIR, then /etc/ssl/certs.
git2_certificate_location :: () -> string {
    ensure_initialized();
    return certificate_location;
} @UseResult

// Linux only: checks HTTPS certificates against `file`, a PEM bundle, and/or the certificates in `folder`, instead of
// the system's. Applies to the whole process. On failure, such as for a file that isn't there, the certificates used
// before stay in use. Fails on macOS and Windows, whose TLS libraries use the system's trust.
git2_set_certificate_locations :: (file := "", folder := "") -> Git_Error {
    ensure_initialized();
    if !file && !folder return invalid("git2_set_certificate_locations", "give a file, a folder or both");
    code := C.git2_jai_set_ssl_cert_locations(c_string_or_null(file), c_string_or_null(folder));
    if code < 0 {
        error := make_error(code, "git2_set_certificate_locations");
        // libgit2 has dropped the certificates it had by now, so put the earlier ones back.
        if certificate_location {
            previous := temp_c_string(certificate_location);
            if certificate_is_folder C.git2_jai_set_ssl_cert_locations(null, previous);
            else C.git2_jai_set_ssl_cert_locations(previous, null);
        }
        return error;
    }
    remember_certificate_location(ifx file then file else folder, is_folder = !file);
    return .{};
}

// The levels Git's configuration comes from, lowest priority first: a value at a higher level wins. The first four
// are the user's and the system's, which [git2_set_config_search_path] moves; see [open_config] for reading and
// writing them.
Git_Config_Level :: enum s32 {
    PROGRAMDATA :: 1; // Windows only: %PROGRAMDATA%\Git\config
    SYSTEM :: 2; // /etc/gitconfig
    XDG :: 3; // ~/.config/git/config
    GLOBAL :: 4; // ~/.gitconfig
    LOCAL :: 5; // The repository's own: .git/config
    WORKTREE :: 6; // A linked worktree's own: .git/worktrees/<name>/config.worktree
    APP :: 7; // The program's own, the highest: a file given to [add_config_file] at this level.
}

// Makes libgit2 look for the configuration of `level` (`.PROGRAMDATA` to `.GLOBAL`) in the folder `path` instead, for
// the whole process; "" restores the default. Pointing every level at an empty folder keeps a program's results
// independent of the user's settings, such as init.defaultBranch or core.autocrlf.
git2_set_config_search_path :: (level: Git_Config_Level, path: string) -> Git_Error {
    ensure_initialized();
    code := C.git2_jai_set_search_path(cast(s32) level, c_string_or_null(path));
    if code < 0 return make_error(code, "git2_set_config_search_path");
    return .{};
}

// Limits how long network operations wait, for the whole process: `connect_ms` to connect, `io_ms` for each read or
// write. 0 means no limit, the default.
git2_set_timeouts :: (connect_ms: int, io_ms: int) -> Git_Error {
    ensure_initialized();
    if connect_ms < 0 || connect_ms > S32_MAX || io_ms < 0 || io_ms > S32_MAX return invalid("git2_set_timeouts", "timeouts are 0 to 2^31-1 milliseconds");
    code := C.git2_jai_set_server_timeouts(cast(s32) connect_ms, cast(s32) io_ms);
    if code < 0 return make_error(code, "git2_set_timeouts");
    return .{};
}

// ---- Object IDs ---------------------------------------------------------------------------------------------------

// An object ID: the SHA-1 of an object's type, size and content. Print it with [to_hex]; the zero value is the null ID.
// Compare with `==`.
Git_Oid :: struct {
    bytes: [20] u8;
}

operator == :: (a: Git_Oid, b: Git_Oid) -> bool {
    return memcmp(a.bytes.data, b.bytes.data, 20) == 0;
}

// The ID as 40 lower-case hex digits, or its first `length` of them, in temporary storage.
//
// ```jai
// id, ok := parse_oid("CE013625030BA8DBA906F756967F9E9CA394464A");
// assert(ok);
// assert(to_hex(id) == "ce013625030ba8dba906f756967f9e9ca394464a");
// assert(to_hex(id, 7) == "ce01362");
// ```
to_hex :: (id: Git_Oid, length := 40) -> string {
    DIGITS :: "0123456789abcdef";
    count := clamp(length, 0, 40);
    text := talloc_string(count);
    for 0..count - 1 {
        byte := id.bytes[it / 2];
        text[it] = DIGITS[ifx it % 2 == 0 then byte >> 4 else byte & 0xf];
    }
    return text;
} @UseResult

// Reads 40 hex digits, in either case, into an ID. False for anything else, including a shortened ID.
parse_oid :: (hex: string) -> Git_Oid, ok: bool {
    if hex.count != 40 return .{}, false;
    id: Git_Oid;
    for 0..39 {
        c := hex[it];
        v: u8;
        if c >= #char "0" && c <= #char "9" v = c - #char "0";
        else if c >= #char "a" && c <= #char "f" v = c - #char "a" + 10;
        else if c >= #char "A" && c <= #char "F" v = c - #char "A" + 10;
        else return .{}, false;
        if it % 2 == 0 id.bytes[it / 2] = v << 4;
        else id.bytes[it / 2] |= v;
    }
    return id, true;
} @UseResult

// True for the null ID, all zeros, which stands for "no object".
is_zero :: (id: Git_Oid) -> bool {
    for id.bytes if it return false;
    return true;
} @UseResult

// The kinds of object. `.ANY` matches any in a lookup, and `.INVALID` is what a failed one reports.
Git_Object_Type :: enum s32 {
    ANY :: -2;
    INVALID :: -1;
    COMMIT :: 1;
    TREE :: 2;
    BLOB :: 3;
    TAG :: 4;
    OFS_DELTA :: 6;
    REF_DELTA :: 7;
}

// The ID `data` would have as an object of `type` (a blob unless said otherwise), without writing anything, as
// `git hash-object` gives. Fails only for a type that can't be stored, such as `.ANY`.
//
// ```jai
// id, error := hash_object("hello\n");
// assert(error.code == .OK && to_hex(id) == "ce013625030ba8dba906f756967f9e9ca394464a");
// ```
hash_object :: (data: string, type := Git_Object_Type.BLOB) -> Git_Oid, Git_Error {
    ensure_initialized();
    id: Git_Oid;
    code := C.git_odb_hash(c_oid(*id), data.data, cast(u64) data.count, cast(C.git_object_t) type);
    if code < 0 return .{}, make_error(code, "hash_object");
    return id, .{};
}

hash_object :: (data: [] u8, type := Git_Object_Type.BLOB) -> Git_Oid, Git_Error {
    result, error := hash_object(cast(string) data, type);
    return result, error;
}

// ---- Repositories -------------------------------------------------------------------------------------------------

// An open repository. Release it with [close]. A repository may be used from one thread at a time; open it once per
// thread to work on it from several.
Git_Repository :: struct {
    handle: *C.git_repository;
}

// Opens the repository at `path`: a working tree's top folder, its `.git` folder, or a bare repository. With
// `search_parents`, a folder inside a working tree works too, as it does for `git`. Fails with `.NOT_FOUND`, class
// `.REPOSITORY`, where there's no repository.
//
// ```jai,no_run
// repo, error := open_repository(".", search_parents = true);
// defer close(*repo);
// if error.code == .OK print("%\n", workdir(repo));
// ```
open_repository :: (path: string, search_parents := false) -> Git_Repository, Git_Error {
    ensure_initialized();
    repo: Git_Repository;
    flags: u32 = ifx search_parents then 0 else cast(u32) C.git_repository_open_flag_t.NO_SEARCH;
    code := C.git_repository_open_ext(*repo.handle, temp_c_string(path), flags, null);
    if code < 0 return .{}, make_error(code, "open_repository");
    return repo, .{};
} @Opens

// How to make a repository with [init_repository].
Git_Init_Options :: struct {
    bare := false; // No working tree: `path` itself is the repository, as a server keeps it.
    initial_branch := ""; // What HEAD names at first, such as "main". "" takes init.defaultBranch from the user's configuration, else "master".
    origin_url := ""; // If set, adds a remote called "origin" with this URL.
    description := ""; // The description file's text, if set.
}

// Creates a repository at `path`, making the folder and its parents as needed. Running it on an existing repository
// is safe, as `git init` is: it reopens it.
init_repository :: (path: string, options := Git_Init_Options.{}) -> Git_Repository, Git_Error {
    ensure_initialized();
    opts: C.git_repository_init_options;
    C.git_repository_init_options_init(*opts, C.GIT_REPOSITORY_INIT_OPTIONS_VERSION);
    opts.flags = cast(u32) C.git_repository_init_flag_t.MKPATH;
    if options.bare opts.flags |= cast(u32) C.git_repository_init_flag_t.BARE;
    opts.initial_head = c_string_or_null(options.initial_branch);
    opts.origin_url = c_string_or_null(options.origin_url);
    opts.description = c_string_or_null(options.description);
    repo: Git_Repository;
    code := C.git_repository_init_ext(*repo.handle, temp_c_string(tidy_path(path)), *opts);
    if code < 0 return .{}, make_error(code, "init_repository");
    return repo, .{};
} @Opens

// Frees the repository and zeroes it. Safe twice, and on a zero or failed value. Objects and other handles from it
// must be closed first.
close :: (repo: *Git_Repository) {
    if repo.handle C.git_repository_free(repo.handle);
    repo.* = .{};
}

// The working tree's folder, ending in "/", or "" for a bare repository. Borrowed from the repository until it's closed.
workdir :: (repo: Git_Repository) -> string {
    if !repo.handle return "";
    return to_string(C.git_repository_workdir(repo.handle));
} @UseResult

// The repository's own folder (the `.git` folder, or a bare repository's), ending in "/". Borrowed from the repository
// until it's closed; "" for a zero value.
git_dir :: (repo: Git_Repository) -> string {
    if !repo.handle return "";
    return to_string(C.git_repository_path(repo.handle));
} @UseResult

// True for a repository with no working tree.
is_bare :: (repo: Git_Repository) -> bool {
    return repo.handle && C.git_repository_is_bare(repo.handle) == 1;
} @UseResult

// True while HEAD names a branch with no commits, as in a new repository.
is_head_unborn :: (repo: Git_Repository) -> bool {
    return repo.handle && C.git_repository_head_unborn(repo.handle) == 1;
} @UseResult

// The commit HEAD points to. Fails with `.UNBORN_BRANCH` before the first commit.
head_id :: (repo: Git_Repository) -> Git_Oid, Git_Error {
    if !repo.handle return .{}, not_open("head_id", "Git_Repository");
    ref: *C.git_reference;
    code := C.git_repository_head(*ref, repo.handle);
    if code < 0 return .{}, make_error(code, "head_id");
    defer C.git_reference_free(ref);
    return from_c(C.git_reference_target(ref)), .{};
}

// The full name of the branch HEAD is on, such as "refs/heads/main", even before its first commit, in temporary
// storage. "" with no error when HEAD is detached, pointing straight at a commit.
head_branch :: (repo: Git_Repository) -> string, Git_Error {
    if !repo.handle return "", not_open("head_branch", "Git_Repository");
    ref: *C.git_reference;
    code := C.git_reference_lookup(*ref, repo.handle, "HEAD");
    if code < 0 return "", make_error(code, "head_branch");
    defer C.git_reference_free(ref);
    target := C.git_reference_symbolic_target(ref);
    if !target return "", .{};
    return copy_temporary_string(to_string(target)), .{};
}

// Points HEAD at the branch or other reference `name`, such as "refs/heads/main", which needn't exist yet. Leaves the
// working tree and index as they are: see [checkout_branch] to switch.
set_head :: (repo: Git_Repository, name: string) -> Git_Error {
    if !repo.handle return not_open("set_head", "Git_Repository");
    code := C.git_repository_set_head(repo.handle, temp_c_string(name));
    if code < 0 return make_error(code, "set_head");
    return .{};
}

// Points HEAD straight at the commit `id`, detached from any branch.
set_head_detached :: (repo: Git_Repository, id: Git_Oid) -> Git_Error {
    if !repo.handle return not_open("set_head_detached", "Git_Repository");
    code := C.git_repository_set_head_detached(repo.handle, c_oid(*id));
    if code < 0 return make_error(code, "set_head_detached");
    return .{};
}

// ---- Reading objects ----------------------------------------------------------------------------------------------
//
// Commits, trees, blobs and tags are handles to objects libgit2 has read and keeps in a cache. Text and data they
// return are borrowed from them, valid until they're closed. Close them before their repository.

// A person and a moment, as in a commit's author and committer or a tag's tagger.
Git_Signature :: struct {
    name: string;
    email: string;
    time: s64; // Seconds since 1970-01-01 00:00 UTC.
    offset_minutes: s32; // The time zone, as minutes east of UTC: 60 for +0100, -300 for -0500.
}

// A signature for `name` and `email` with the current time and this computer's time zone. The strings stay the
// caller's.
signature_now :: (name: string, email: string) -> Git_Signature, Git_Error {
    ensure_initialized();
    sig: *C.git_signature;
    code := C.git_signature_now(*sig, temp_c_string(name), temp_c_string(email));
    if code < 0 return .{}, make_error(code, "signature_now");
    defer C.git_signature_free(sig);
    return .{ name = name, email = email, time = sig.when.time, offset_minutes = sig.when.offset }, .{};
}

// A commit. Release it with [close].
Git_Commit :: struct {
    handle: *C.git_commit;
}

// Reads the commit `id`. Fails with `.NOT_FOUND` if there's no object with that ID, and `.INVALID` if it isn't a commit.
lookup_commit :: (repo: Git_Repository, id: Git_Oid) -> Git_Commit, Git_Error {
    if !repo.handle return .{}, not_open("lookup_commit", "Git_Repository");
    commit: Git_Commit;
    code := C.git_commit_lookup(*commit.handle, repo.handle, c_oid(*id));
    if code < 0 return .{}, make_error(code, "lookup_commit");
    return commit, .{};
} @Opens

// Frees the commit and zeroes it. Safe twice, and on a zero or failed value.
close :: (commit: *Git_Commit) {
    if commit.handle C.git_commit_free(commit.handle);
    commit.* = .{};
}

// The commit's ID. The null ID for a zero value.
object_id :: (commit: Git_Commit) -> Git_Oid {
    if !commit.handle return .{};
    return from_c(C.git_commit_id(commit.handle));
} @UseResult

// The whole message, usually ending in a newline. Borrowed from the commit.
message :: (commit: Git_Commit) -> string {
    if !commit.handle return "";
    return to_string(C.git_commit_message(commit.handle));
} @UseResult

// The message's first paragraph, joined into one line. Borrowed from the commit.
summary :: (commit: Git_Commit) -> string {
    if !commit.handle return "";
    return to_string(C.git_commit_summary(commit.handle));
} @UseResult

// Who wrote the change, and when. The strings are borrowed from the commit.
author :: (commit: Git_Commit) -> Git_Signature {
    if !commit.handle return .{};
    return from_c(C.git_commit_author(commit.handle));
} @UseResult

// Who made the commit, and when. The strings are borrowed from the commit.
committer :: (commit: Git_Commit) -> Git_Signature {
    if !commit.handle return .{};
    return from_c(C.git_commit_committer(commit.handle));
} @UseResult

// The ID of the commit's tree: its files.
tree_id :: (commit: Git_Commit) -> Git_Oid {
    if !commit.handle return .{};
    return from_c(C.git_commit_tree_id(commit.handle));
} @UseResult

// How many parents the commit has: 0 for a first commit, 2 or more for a merge.
parent_count :: (commit: Git_Commit) -> int {
    if !commit.handle return 0;
    return C.git_commit_parentcount(commit.handle);
} @UseResult

// The ID of parent `index`, from 0. The null ID past the last.
parent_id :: (commit: Git_Commit, index: int) -> Git_Oid {
    if !commit.handle || index < 0 || index >= parent_count(commit) return .{};
    return from_c(C.git_commit_parent_id(commit.handle, cast(u32) index));
} @UseResult

// A tree: a folder's listing, naming blobs (files) and other trees (folders). Release it with [close].
Git_Tree :: struct {
    handle: *C.git_tree;
}

// Reads the tree `id`. A commit's ID won't do: use [tree_id] on the commit first.
lookup_tree :: (repo: Git_Repository, id: Git_Oid) -> Git_Tree, Git_Error {
    if !repo.handle return .{}, not_open("lookup_tree", "Git_Repository");
    tree: Git_Tree;
    code := C.git_tree_lookup(*tree.handle, repo.handle, c_oid(*id));
    if code < 0 return .{}, make_error(code, "lookup_tree");
    return tree, .{};
} @Opens

// Frees the tree and zeroes it. Safe twice, and on a zero or failed value.
close :: (tree: *Git_Tree) {
    if tree.handle C.git_tree_free(tree.handle);
    tree.* = .{};
}

// The tree's ID.
object_id :: (tree: Git_Tree) -> Git_Oid {
    if !tree.handle return .{};
    return from_c(C.git_tree_id(tree.handle));
} @UseResult

// How a tree records an entry: an ordinary or executable file, a symbolic link, a folder, or a submodule's commit.
Git_File_Mode :: enum u32 {
    UNREADABLE :: 0;
    TREE :: 0x4000; // 040000 in octal, as Git writes it
    BLOB :: 0x81A4; // 100644
    BLOB_EXECUTABLE :: 0x81ED; // 100755
    LINK :: 0xA000; // 120000
    COMMIT :: 0xE000; // 160000
}

// One entry of a tree. `name` is borrowed from the tree, or in temporary storage where [entry_by_path] says so.
Git_Tree_Entry :: struct {
    name: string;
    id: Git_Oid;
    type: Git_Object_Type;
    mode: Git_File_Mode;
}

// How many entries the tree has.
entry_count :: (tree: Git_Tree) -> int {
    if !tree.handle return 0;
    return cast(int) C.git_tree_entrycount(tree.handle);
} @UseResult

// The entries of a tree, for `for`, sorted by name as Git stores them. See [entries].
Git_Tree_Entries :: struct {
    tree: Git_Tree;
}

// Goes through a tree's entries: `for entry: entries(tree)`. Each `it` is a [Git_Tree_Entry] whose name is borrowed
// from the tree. Not recursive: an entry of type `.TREE` is a folder to look up with [lookup_tree].
entries :: (tree: Git_Tree) -> Git_Tree_Entries {
    return .{ tree };
}

for_expansion :: (list: Git_Tree_Entries, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.entries: this goes forward, by value";
    it_index := -1;
    it: Git_Tree_Entry;
    count := entry_count(list.tree);
    while it_index + 1 < count {
        it_index += 1;
        it = from_c_entry(C.git_tree_entry_byindex(list.tree.handle, cast(u64) it_index));
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// The entry called `name` directly in this tree (not a path: see [entry_by_path]). Its name is borrowed from the tree.
find_entry :: (tree: Git_Tree, name: string) -> Git_Tree_Entry, found: bool {
    if !tree.handle return .{}, false;
    entry := C.git_tree_entry_byname(tree.handle, temp_c_string(name));
    if !entry return .{}, false;
    return from_c_entry(entry), true;
}

// The entry at `path`, such as "src/main.c", looking through the folders below this tree. Its name is in temporary
// storage. Fails with `.NOT_FOUND` when there's nothing there.
entry_by_path :: (tree: Git_Tree, path: string) -> Git_Tree_Entry, Git_Error {
    if !tree.handle return .{}, not_open("entry_by_path", "Git_Tree");
    entry: *C.git_tree_entry;
    code := C.git_tree_entry_bypath(*entry, tree.handle, temp_c_string(path));
    if code < 0 return .{}, make_error(code, "entry_by_path");
    defer C.git_tree_entry_free(entry);
    result := from_c_entry(entry);
    result.name = copy_temporary_string(result.name);
    return result, .{};
}

// A blob: a file's content. Release it with [close].
Git_Blob :: struct {
    handle: *C.git_blob;
}

// Reads the blob `id`.
lookup_blob :: (repo: Git_Repository, id: Git_Oid) -> Git_Blob, Git_Error {
    if !repo.handle return .{}, not_open("lookup_blob", "Git_Repository");
    blob: Git_Blob;
    code := C.git_blob_lookup(*blob.handle, repo.handle, c_oid(*id));
    if code < 0 return .{}, make_error(code, "lookup_blob");
    return blob, .{};
} @Opens

// Frees the blob and zeroes it. Safe twice, and on a zero or failed value.
close :: (blob: *Git_Blob) {
    if blob.handle C.git_blob_free(blob.handle);
    blob.* = .{};
}

// The blob's ID.
object_id :: (blob: Git_Blob) -> Git_Oid {
    if !blob.handle return .{};
    return from_c(C.git_blob_id(blob.handle));
} @UseResult

// The blob's bytes, exactly as stored. Borrowed from the blob.
content :: (blob: Git_Blob) -> string {
    if !blob.handle return "";
    result: string;
    result.data = C.git_blob_rawcontent(blob.handle);
    result.count = cast(int) C.git_blob_rawsize(blob.handle);
    return result;
} @UseResult

// Git's guess at whether the blob is binary rather than text: true if its first 8000 bytes hold a zero byte, as `git`
// decides.
is_binary :: (blob: Git_Blob) -> bool {
    return blob.handle && C.git_blob_is_binary(blob.handle) == 1;
} @UseResult

// An annotated tag: a named, signed pointer to an object, usually a commit. Lightweight tags are only references,
// with no object. Release it with [close].
Git_Tag :: struct {
    handle: *C.git_tag;
}

// Reads the tag object `id`. For a tag's name, look up its reference first: `reference_id(repo, "refs/tags/v1.0")`.
lookup_tag :: (repo: Git_Repository, id: Git_Oid) -> Git_Tag, Git_Error {
    if !repo.handle return .{}, not_open("lookup_tag", "Git_Repository");
    tag: Git_Tag;
    code := C.git_tag_lookup(*tag.handle, repo.handle, c_oid(*id));
    if code < 0 return .{}, make_error(code, "lookup_tag");
    return tag, .{};
} @Opens

// Frees the tag and zeroes it. Safe twice, and on a zero or failed value.
close :: (tag: *Git_Tag) {
    if tag.handle C.git_tag_free(tag.handle);
    tag.* = .{};
}

// The tag object's ID.
object_id :: (tag: Git_Tag) -> Git_Oid {
    if !tag.handle return .{};
    return from_c(C.git_tag_id(tag.handle));
} @UseResult

// The tag's name, such as "v1.0". Borrowed from the tag.
name :: (tag: Git_Tag) -> string {
    if !tag.handle return "";
    return to_string(C.git_tag_name(tag.handle));
} @UseResult

// The tag's message. Borrowed from the tag.
message :: (tag: Git_Tag) -> string {
    if !tag.handle return "";
    return to_string(C.git_tag_message(tag.handle));
} @UseResult

// The ID of the object the tag points to, and that object's type.
target :: (tag: Git_Tag) -> Git_Oid, Git_Object_Type {
    if !tag.handle return .{}, .INVALID;
    return from_c(C.git_tag_target_id(tag.handle)), cast(Git_Object_Type) C.git_tag_target_type(tag.handle);
}

// Who made the tag and when, with strings borrowed from the tag; `found` is false for the rare tag without one.
tagger :: (tag: Git_Tag) -> Git_Signature, found: bool {
    if !tag.handle return .{}, false;
    sig := C.git_tag_tagger(tag.handle);
    if !sig return .{}, false;
    return from_c(sig), true;
}

// Reads any object's raw content and type, as `git cat-file` shows it, into memory from `context.allocator`. The
// content is checked against the ID as it's read, so damage shows as an error: `.MISMATCH` for content that hashes to
// something else, class `.ODB` for a loose object whose compression is broken.
read_object :: (repo: Git_Repository, id: Git_Oid) -> [] u8, Git_Object_Type, Git_Error {
    if !repo.handle return .[], .INVALID, not_open("read_object", "Git_Repository");
    odb: *C.git_odb;
    code := C.git_repository_odb(*odb, repo.handle);
    if code < 0 return .[], .INVALID, make_error(code, "read_object");
    defer C.git_odb_free(odb);
    object: *C.git_odb_object;
    code = C.git_odb_read(*object, odb, c_oid(*id));
    if code < 0 return .[], .INVALID, make_error(code, "read_object");
    defer C.git_odb_object_free(object);
    size := cast(int) C.git_odb_object_size(object);
    data := NewArray(size, u8, false);
    memcpy(data.data, C.git_odb_object_data(object), size);
    return data, cast(Git_Object_Type) C.git_odb_object_type(object), .{};
}

// ---- Writing objects ----------------------------------------------------------------------------------------------

// Stores `data` as a blob and returns its ID, which is [hash_object]'s for the same bytes. Storing what's already
// there is fine.
write_blob :: (repo: Git_Repository, data: string) -> Git_Oid, Git_Error {
    if !repo.handle return .{}, not_open("write_blob", "Git_Repository");
    id: Git_Oid;
    code := C.git_blob_create_from_buffer(c_oid(*id), repo.handle, data.data, cast(u64) data.count);
    if code < 0 return .{}, make_error(code, "write_blob");
    return id, .{};
}

write_blob :: (repo: Git_Repository, data: [] u8) -> Git_Oid, Git_Error {
    result, error := write_blob(repo, cast(string) data);
    return result, error;
}

// Stores `data` as-is as an object of `type`, with no check that a commit, tree or tag is well formed (libgit2 checks
// those it writes itself). For tests and tools that need an exact object.
write_object :: (repo: Git_Repository, data: string, type: Git_Object_Type) -> Git_Oid, Git_Error {
    if !repo.handle return .{}, not_open("write_object", "Git_Repository");
    odb: *C.git_odb;
    code := C.git_repository_odb(*odb, repo.handle);
    if code < 0 return .{}, make_error(code, "write_object");
    defer C.git_odb_free(odb);
    id: Git_Oid;
    code = C.git_odb_write(c_oid(*id), odb, data.data, cast(u64) data.count, cast(C.git_object_t) type);
    if code < 0 return .{}, make_error(code, "write_object");
    return id, .{};
}

// Builds a tree one entry at a time: [make_tree_builder], [insert] and [remove_entry], then [write_tree]. Release it with
// [close].
Git_Tree_Builder :: struct {
    handle: *C.git_treebuilder;
}

// Starts a tree, empty or as a copy of `base`'s entries.
make_tree_builder :: (repo: Git_Repository, base := Git_Tree.{}) -> Git_Tree_Builder, Git_Error {
    if !repo.handle return .{}, not_open("make_tree_builder", "Git_Repository");
    builder: Git_Tree_Builder;
    code := C.git_treebuilder_new(*builder.handle, repo.handle, base.handle);
    if code < 0 return .{}, make_error(code, "make_tree_builder");
    return builder, .{};
} @Opens

// Frees the builder and zeroes it. Safe twice, and on a zero or failed value.
close :: (builder: *Git_Tree_Builder) {
    if builder.handle C.git_treebuilder_free(builder.handle);
    builder.* = .{};
}

// Adds or replaces the entry `name`: a plain name, with no "/". The object `id` must exist unless the repository
// is set not to check.
insert :: (builder: *Git_Tree_Builder, name: string, id: Git_Oid, mode: Git_File_Mode) -> Git_Error {
    if !builder.handle return not_open("insert", "Git_Tree_Builder");
    code := C.git_treebuilder_insert(null, builder.handle, temp_c_string(name), c_oid(*id), cast(C.git_filemode_t) mode);
    if code < 0 return make_error(code, "insert");
    return .{};
}

// Removes the entry `name`. Fails, with class `.TREE`, if there's none.
remove_entry :: (builder: *Git_Tree_Builder, name: string) -> Git_Error {
    if !builder.handle return not_open("remove_entry", "Git_Tree_Builder");
    code := C.git_treebuilder_remove(builder.handle, temp_c_string(name));
    if code < 0 return make_error(code, "remove_entry");
    return .{};
}

// How many entries the builder holds.
entry_count :: (builder: Git_Tree_Builder) -> int {
    if !builder.handle return 0;
    return cast(int) C.git_treebuilder_entrycount(builder.handle);
} @UseResult

// Stores the tree built so far and returns its ID. The builder can go on being used.
write_tree :: (builder: *Git_Tree_Builder) -> Git_Oid, Git_Error {
    if !builder.handle return .{}, not_open("write_tree", "Git_Tree_Builder");
    id: Git_Oid;
    code := C.git_treebuilder_write(c_oid(*id), builder.handle);
    if code < 0 return .{}, make_error(code, "write_tree");
    return id, .{};
}

// Makes a commit of the tree `tree` with the given `parents` (none for a first commit), and returns its ID. With
// `update_ref`, such as "HEAD" or "refs/heads/main", that reference moves to the new commit; it must then point to
// the first parent already, or not exist yet, so a commit can't be lost to a race. "" updates nothing.
create_commit :: (repo: Git_Repository, update_ref: string, author: Git_Signature, committer: Git_Signature, message: string, tree: Git_Oid, parents: [] Git_Oid = .[]) -> Git_Oid, Git_Error {
    if !repo.handle return .{}, not_open("create_commit", "Git_Repository");
    tree_object: *C.git_tree;
    code := C.git_tree_lookup(*tree_object, repo.handle, c_oid(*tree));
    if code < 0 return .{}, make_error(code, "create_commit");
    defer C.git_tree_free(tree_object);

    parent_objects := NewArray(parents.count, *C.git_commit,, temp);
    defer for parent_objects if it C.git_commit_free(it);
    for parents {
        code = C.git_commit_lookup(*parent_objects[it_index], repo.handle, c_oid(*it));
        if code < 0 return .{}, make_error(code, "create_commit");
    }

    author_c, author_error := to_c(author, "create_commit");
    if author_error.code != .OK return .{}, author_error;
    defer C.git_signature_free(author_c);
    committer_c, committer_error := to_c(committer, "create_commit");
    if committer_error.code != .OK return .{}, committer_error;
    defer C.git_signature_free(committer_c);

    id: Git_Oid;
    code = C.git_commit_create(c_oid(*id), repo.handle, c_string_or_null(update_ref), author_c, committer_c, null,
        temp_c_string(message), tree_object, cast(u64) parent_objects.count, parent_objects.data);
    if code < 0 return .{}, make_error(code, "create_commit");
    return id, .{};
}

// Makes an annotated tag called `name` on the object `target`, usually a commit, and the reference
// "refs/tags/<name>" to it. Returns the tag object's ID. Fails with `.EXISTS` if the tag exists, unless `force`.
create_tag :: (repo: Git_Repository, name: string, target: Git_Oid, tagger: Git_Signature, message: string, force := false) -> Git_Oid, Git_Error {
    if !repo.handle return .{}, not_open("create_tag", "Git_Repository");
    object: *C.git_object;
    code := C.git_object_lookup(*object, repo.handle, c_oid(*target), .ANY);
    if code < 0 return .{}, make_error(code, "create_tag");
    defer C.git_object_free(object);
    sig, sig_error := to_c(tagger, "create_tag");
    if sig_error.code != .OK return .{}, sig_error;
    defer C.git_signature_free(sig);
    id: Git_Oid;
    code = C.git_tag_create(c_oid(*id), repo.handle, temp_c_string(name), object, sig, temp_c_string(message), xx force);
    if code < 0 return .{}, make_error(code, "create_tag");
    return id, .{};
}

// Makes the reference "refs/tags/<name>" pointing straight at `target`, with no tag object. Fails with `.EXISTS` if
// the tag exists, unless `force`.
create_lightweight_tag :: (repo: Git_Repository, name: string, target: Git_Oid, force := false) -> Git_Error {
    if !repo.handle return not_open("create_lightweight_tag", "Git_Repository");
    object: *C.git_object;
    code := C.git_object_lookup(*object, repo.handle, c_oid(*target), .ANY);
    if code < 0 return make_error(code, "create_lightweight_tag");
    defer C.git_object_free(object);
    id: Git_Oid;
    code = C.git_tag_create_lightweight(c_oid(*id), repo.handle, temp_c_string(name), object, xx force);
    if code < 0 return make_error(code, "create_lightweight_tag");
    return .{};
}

// ---- References and branches --------------------------------------------------------------------------------------

// The object a reference such as "HEAD", "refs/heads/main" or "refs/tags/v1.0" points to, following symbolic
// references. For a tag's name this is the tag object, if it's annotated: use [resolve_revision] with "v1.0^{commit}"
// for the commit.
reference_id :: (repo: Git_Repository, name: string) -> Git_Oid, Git_Error {
    if !repo.handle return .{}, not_open("reference_id", "Git_Repository");
    id: Git_Oid;
    code := C.git_reference_name_to_id(c_oid(*id), repo.handle, temp_c_string(name));
    if code < 0 return .{}, make_error(code, "reference_id");
    return id, .{};
}

// The object a revision expression names, as `git rev-parse` reads it: "HEAD", "main~2", "v1.0^{commit}",
// "HEAD:src/main.c", a full or shortened ID.
resolve_revision :: (repo: Git_Repository, spec: string) -> Git_Oid, Git_Error {
    if !repo.handle return .{}, not_open("resolve_revision", "Git_Repository");
    object: *C.git_object;
    code := C.git_revparse_single(*object, repo.handle, temp_c_string(spec));
    if code < 0 return .{}, make_error(code, "resolve_revision");
    defer C.git_object_free(object);
    return from_c(C.git_object_id(object)), .{};
}

// Makes or moves the reference `name`, such as "refs/heads/topic", to point at `id`. Fails with `.EXISTS` if it
// exists, unless `force`.
create_reference :: (repo: Git_Repository, name: string, id: Git_Oid, force := false) -> Git_Error {
    if !repo.handle return not_open("create_reference", "Git_Repository");
    ref: *C.git_reference;
    code := C.git_reference_create(*ref, repo.handle, temp_c_string(name), c_oid(*id), xx force, null);
    if code < 0 return make_error(code, "create_reference");
    C.git_reference_free(ref);
    return .{};
}

// Deletes the reference `name`, such as "refs/tags/v1.0". Fails with `.NOT_FOUND` if there's none.
delete_reference :: (repo: Git_Repository, name: string) -> Git_Error {
    if !repo.handle return not_open("delete_reference", "Git_Repository");
    ref: *C.git_reference;
    code := C.git_reference_lookup(*ref, repo.handle, temp_c_string(name));
    if code < 0 return make_error(code, "delete_reference");
    defer C.git_reference_free(ref);
    code = C.git_reference_delete(ref);
    if code < 0 return make_error(code, "delete_reference");
    return .{};
}

// One reference, as [references] gives it. Strings are borrowed for one turn of the loop.
Git_Reference_Info :: struct {
    name: string; // The full name, such as "refs/heads/main".
    shorthand: string; // The name people use, such as "main" or "origin/main".
    target: Git_Oid; // What it points to; the null ID for a symbolic reference.
    symbolic_target: string; // The reference a symbolic reference names, such as "refs/remotes/origin/main"; else "".
}

// The references of a repository, for `for`. See [references].
Git_References :: struct {
    repo: Git_Repository;
    glob: string;
    error: *Git_Error;
}

// Goes through the repository's references, or those matching `glob` (such as "refs/tags/*"), in no particular order:
// `for ref: references(repo)`. Each `it` is a [Git_Reference_Info] whose strings last for that turn of the loop. A
// failure ends the loop early and, if `error` is given, is stored there; it's cleared when the loop starts.
references :: (repo: Git_Repository, glob := "", error: *Git_Error = null) -> Git_References {
    return .{ repo, glob, error };
}

for_expansion :: (list: Git_References, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.references: this goes forward, by value";
    it_index := -1;
    it: Git_Reference_Info;
    if list.error list.error.* = .{};
    iterator: *C.git_reference_iterator;
    code: s32;
    if !list.repo.handle {
        if list.error list.error.* = not_open("references", "Git_Repository");
    } else {
        if list.glob code = C.git_reference_iterator_glob_new(*iterator, list.repo.handle, temp_c_string(list.glob));
        else code = C.git_reference_iterator_new(*iterator, list.repo.handle);
        if code < 0 && list.error list.error.* = make_error(code, "references");
    }
    if iterator {
        defer C.git_reference_iterator_free(iterator);
        while true {
            ref: *C.git_reference;
            code = C.git_reference_next(*ref, iterator);
            if code == GIT_ITEROVER break;
            if code < 0 {
                if list.error list.error.* = make_error(code, "references");
                break;
            }
            defer C.git_reference_free(ref);
            it_index += 1;
            it = reference_info(ref);
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
        }
    }
}

// Local branches, remote-tracking branches, or both.
Git_Branch_Type :: enum u32 {
    LOCAL :: 1;
    REMOTE :: 2;
    ALL :: 3;
}

// One branch, as [branches] gives it. Strings are borrowed for one turn of the loop.
Git_Branch_Info :: struct {
    name: string; // "main", or "origin/main" for a remote-tracking branch.
    reference: string; // The full name: "refs/heads/main", "refs/remotes/origin/main".
    target: Git_Oid; // The commit it's on; the null ID for a symbolic one such as "origin/HEAD".
    type: Git_Branch_Type;
    is_head: bool; // True for the branch HEAD is on.
}

// The branches of a repository, for `for`. See [branches].
Git_Branches :: struct {
    repo: Git_Repository;
    type: Git_Branch_Type;
    error: *Git_Error;
}

// Goes through the local branches, or those of `type`: `for b: branches(repo)`. Each `it` is a [Git_Branch_Info]
// whose strings last for that turn of the loop. A failure ends the loop early and, if `error` is given, is stored
// there; it's cleared when the loop starts.
branches :: (repo: Git_Repository, type := Git_Branch_Type.LOCAL, error: *Git_Error = null) -> Git_Branches {
    return .{ repo, type, error };
}

for_expansion :: (list: Git_Branches, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.branches: this goes forward, by value";
    it_index := -1;
    it: Git_Branch_Info;
    if list.error list.error.* = .{};
    iterator: *C.git_branch_iterator;
    if !list.repo.handle {
        if list.error list.error.* = not_open("branches", "Git_Repository");
    } else {
        code := C.git_branch_iterator_new(*iterator, list.repo.handle, cast(C.git_branch_t) list.type);
        if code < 0 && list.error list.error.* = make_error(code, "branches");
    }
    if iterator {
        defer C.git_branch_iterator_free(iterator);
        while true {
            ref: *C.git_reference;
            type: C.git_branch_t;
            code := C.git_branch_next(*ref, *type, iterator);
            if code == GIT_ITEROVER break;
            if code < 0 {
                if list.error list.error.* = make_error(code, "branches");
                break;
            }
            defer C.git_reference_free(ref);
            it_index += 1;
            short: *u8;
            C.git_branch_name(*short, ref);
            info := reference_info(ref);
            it = .{ name = to_string(short), reference = info.name, target = info.target, type = cast(Git_Branch_Type) type,
                is_head = C.git_branch_is_head(ref) == 1 };
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
        }
    }
}

// Makes the local branch `name` (such as "topic", not "refs/heads/topic") at the commit `target`. Fails with
// `.EXISTS` if there's one, unless `force`, which moves it, though never the branch HEAD is on.
create_branch :: (repo: Git_Repository, name: string, target: Git_Oid, force := false) -> Git_Error {
    if !repo.handle return not_open("create_branch", "Git_Repository");
    commit: *C.git_commit;
    code := C.git_commit_lookup(*commit, repo.handle, c_oid(*target));
    if code < 0 return make_error(code, "create_branch");
    defer C.git_commit_free(commit);
    ref: *C.git_reference;
    code = C.git_branch_create(*ref, repo.handle, temp_c_string(name), commit, xx force);
    if code < 0 return make_error(code, "create_branch");
    C.git_reference_free(ref);
    return .{};
}

// Deletes the local branch `name`. Fails for the branch HEAD is on.
delete_branch :: (repo: Git_Repository, name: string) -> Git_Error {
    if !repo.handle return not_open("delete_branch", "Git_Repository");
    ref: *C.git_reference;
    code := C.git_branch_lookup(*ref, repo.handle, temp_c_string(name), .LOCAL);
    if code < 0 return make_error(code, "delete_branch");
    defer C.git_reference_free(ref);
    code = C.git_branch_delete(ref);
    if code < 0 return make_error(code, "delete_branch");
    return .{};
}

// The best common ancestor of two commits, where their histories meet, as `git merge-base` finds it. Fails with
// `.NOT_FOUND` if they share no history.
merge_base :: (repo: Git_Repository, a: Git_Oid, b: Git_Oid) -> Git_Oid, Git_Error {
    if !repo.handle return .{}, not_open("merge_base", "Git_Repository");
    base: Git_Oid;
    code := C.git_merge_base(c_oid(*base), repo.handle, c_oid(*a), c_oid(*b));
    if code < 0 return .{}, make_error(code, "merge_base");
    return base, .{};
}

// True if `commit` has `ancestor` in its history. A commit isn't its own descendant.
is_descendant :: (repo: Git_Repository, commit: Git_Oid, ancestor: Git_Oid) -> bool, Git_Error {
    if !repo.handle return false, not_open("is_descendant", "Git_Repository");
    code := C.git_graph_descendant_of(repo.handle, c_oid(*commit), c_oid(*ancestor));
    if code < 0 return false, make_error(code, "is_descendant");
    return code == 1, .{};
}

// ---- History ------------------------------------------------------------------------------------------------------

// The order [commits] gives. With none, the order is newest first by walking, which libgit2 leaves unspecified for
// merges; `.TOPOLOGICAL` puts every commit before its parents, `.TIME` sorts by commit time, newest first, and
// `.REVERSE` turns either around.
Git_Sort :: enum_flags u32 {
    TOPOLOGICAL :: 1;
    TIME :: 2;
    REVERSE :: 4;
}

// A walk through history, as `git log` makes: [open_revwalk], [push] where to start and [hide] what to leave out, then
// `for id: commits(*walk)`. Release it with [close]. `error` holds what stopped the last loop early, if anything.
Git_Revwalk :: struct {
    handle: *C.git_revwalk;
    error: Git_Error;
}

// Starts a walk in `repo`, in the order `sort`.
open_revwalk :: (repo: Git_Repository, sort := Git_Sort.TOPOLOGICAL | .TIME) -> Git_Revwalk, Git_Error {
    if !repo.handle return .{}, not_open("open_revwalk", "Git_Repository");
    walk: Git_Revwalk;
    code := C.git_revwalk_new(*walk.handle, repo.handle);
    if code < 0 return .{}, make_error(code, "open_revwalk");
    code = C.git_revwalk_sorting(walk.handle, cast(u32) sort);
    if code < 0 {
        error := make_error(code, "open_revwalk");
        close(*walk);
        return .{}, error;
    }
    return walk, .{};
} @Opens

// Frees the walk and zeroes it. Safe twice, and on a zero or failed value.
close :: (walk: *Git_Revwalk) {
    if walk.handle C.git_revwalk_free(walk.handle);
    walk.* = .{};
}

// Adds the commit `id` and its history to the walk.
push :: (walk: *Git_Revwalk, id: Git_Oid) -> Git_Error {
    if !walk.handle return not_open("push", "Git_Revwalk");
    code := C.git_revwalk_push(walk.handle, c_oid(*id));
    if code < 0 return make_error(code, "push");
    return .{};
}

// Adds the commit HEAD is on, and its history, to the walk.
push_head :: (walk: *Git_Revwalk) -> Git_Error {
    if !walk.handle return not_open("push_head", "Git_Revwalk");
    code := C.git_revwalk_push_head(walk.handle);
    if code < 0 return make_error(code, "push_head");
    return .{};
}

// Leaves the commit `id` and its history out of the walk, as `git log main ^topic` does.
hide :: (walk: *Git_Revwalk, id: Git_Oid) -> Git_Error {
    if !walk.handle return not_open("hide", "Git_Revwalk");
    code := C.git_revwalk_hide(walk.handle, c_oid(*id));
    if code < 0 return make_error(code, "hide");
    return .{};
}

// A walk's commits, for `for`. See [commits].
Git_Revwalk_Commits :: struct {
    walk: *Git_Revwalk;
}

// Goes through the walk's commits: `for id: commits(*walk)`, each `it` a commit's [Git_Oid]. Walking empties the
// walk: [push] again to go through once more. A failure ends the loop early and is stored in `walk.error`, which is
// cleared when the loop starts.
commits :: (walk: *Git_Revwalk) -> Git_Revwalk_Commits {
    return .{ walk };
}

for_expansion :: (list: Git_Revwalk_Commits, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.commits: this goes forward, by value";
    it_index := -1;
    it: Git_Oid;
    walk := list.walk;
    walk.error = .{};
    if !walk.handle walk.error = not_open("commits", "Git_Revwalk");
    else while true {
        code := C.git_revwalk_next(c_oid(*it), walk.handle);
        if code == GIT_ITEROVER break;
        if code < 0 {
            walk.error = make_error(code, "commits");
            break;
        }
        it_index += 1;
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// ---- The index (staging area) -------------------------------------------------------------------------------------

// A repository's index: what the next commit will hold. Changes stay in memory until [write]. Release it with [close].
Git_Index :: struct {
    handle: *C.git_index;
}

// The repository's index, as on disk now. A bare repository has one too, though nothing checks it out.
open_index :: (repo: Git_Repository) -> Git_Index, Git_Error {
    if !repo.handle return .{}, not_open("open_index", "Git_Repository");
    index: Git_Index;
    code := C.git_repository_index(*index.handle, repo.handle);
    if code < 0 return .{}, make_error(code, "open_index");
    return index, .{};
} @Opens

// Frees the index and zeroes it, dropping changes not written. Safe twice, and on a zero or failed value.
close :: (index: *Git_Index) {
    if index.handle C.git_index_free(index.handle);
    index.* = .{};
}

// Stages the working tree's file at `path`, relative to the top of the working tree with "/" between folders, as
// `git add` does: its content becomes a blob. Fails in a bare repository.
add_path :: (index: *Git_Index, path: string) -> Git_Error {
    if !index.handle return not_open("add_path", "Git_Index");
    code := C.git_index_add_bypath(index.handle, temp_c_string(path));
    if code < 0 return make_error(code, "add_path");
    return .{};
}

// Stages every file in the working tree matching the patterns in `paths` (all of them, by default), as `git add`
// does: new and changed files, leaving out ignored ones. Files that were deleted stay staged; see [remove_path].
add_all :: (index: *Git_Index, paths: [] string = .[]) -> Git_Error {
    if !index.handle return not_open("add_all", "Git_Index");
    strings := to_c(paths);
    code := C.git_index_add_all(index.handle, *strings, 0, null, null);
    if code < 0 return make_error(code, "add_all");
    return .{};
}

// Stages `data` as the file at `path`, with no file in the working tree needed: how to build a commit in a bare
// repository.
add_data :: (index: *Git_Index, path: string, data: string, mode := Git_File_Mode.BLOB) -> Git_Error {
    if !index.handle return not_open("add_data", "Git_Index");
    entry: C.git_index_entry;
    entry.path = temp_c_string(path);
    entry.mode = cast(u32) mode;
    code := C.git_index_add_from_buffer(index.handle, *entry, data.data, cast(u64) data.count);
    if code < 0 return make_error(code, "add_data");
    return .{};
}

// Unstages the file at `path`, as `git rm --cached` does. Fails if it isn't there.
remove_path :: (index: *Git_Index, path: string) -> Git_Error {
    if !index.handle return not_open("remove_path", "Git_Index");
    code := C.git_index_remove_bypath(index.handle, temp_c_string(path));
    if code < 0 return make_error(code, "remove_path");
    return .{};
}

// Replaces what's staged with the tree `tree`'s files, as `git read-tree` does.
read_tree :: (index: *Git_Index, tree: Git_Tree) -> Git_Error {
    if !index.handle return not_open("read_tree", "Git_Index");
    if !tree.handle return not_open("read_tree", "Git_Tree");
    code := C.git_index_read_tree(index.handle, tree.handle);
    if code < 0 return make_error(code, "read_tree");
    return .{};
}

// Saves the index to disk, so `git` and later opens see it.
write :: (index: *Git_Index) -> Git_Error {
    if !index.handle return not_open("write", "Git_Index");
    code := C.git_index_write(index.handle);
    if code < 0 return make_error(code, "write");
    return .{};
}

// Stores what's staged as trees and returns the top tree's ID, ready for [create_commit]. Fails with `.UNMERGED` while
// the index holds conflicts.
write_tree :: (index: *Git_Index) -> Git_Oid, Git_Error {
    if !index.handle return .{}, not_open("write_tree", "Git_Index");
    id: Git_Oid;
    code := C.git_index_write_tree(c_oid(*id), index.handle);
    if code < 0 return .{}, make_error(code, "write_tree");
    return id, .{};
}

// How many entries the index holds.
entry_count :: (index: Git_Index) -> int {
    if !index.handle return 0;
    return cast(int) C.git_index_entrycount(index.handle);
} @UseResult

// True while the index holds conflicts from a merge.
has_conflicts :: (index: Git_Index) -> bool {
    return index.handle && C.git_index_has_conflicts(index.handle) == 1;
} @UseResult

// One staged file. `path` is borrowed from the index until it changes or is closed.
Git_Index_Entry :: struct {
    path: string;
    id: Git_Oid;
    mode: Git_File_Mode;
    file_size: int; // As the working tree's file was when staged, cut to 32 bits as Git stores it. 0 for [add_data].
    stage: int; // 0, or 1 to 3 for the sides of a conflict.
}

// The entries of an index, for `for`. See [entries].
Git_Index_Entries :: struct {
    index: Git_Index;
}

// Goes through the index's entries, sorted by path: `for entry: entries(index)`. Each `it` is a [Git_Index_Entry].
// Don't change the index inside the loop.
entries :: (index: Git_Index) -> Git_Index_Entries {
    return .{ index };
}

for_expansion :: (list: Git_Index_Entries, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.entries: this goes forward, by value";
    it_index := -1;
    it: Git_Index_Entry;
    count := entry_count(list.index);
    while it_index + 1 < count {
        it_index += 1;
        e := C.git_index_get_byindex(list.index.handle, cast(u64) it_index);
        if !e continue;
        it = .{ path = to_string(e.path), id = from_c(*e.id), mode = cast(Git_File_Mode) e.mode, file_size = e.file_size,
            stage = (e.flags & C.GIT_INDEX_ENTRY_STAGEMASK) >> C.GIT_INDEX_ENTRY_STAGESHIFT };
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// ---- Status -------------------------------------------------------------------------------------------------------

// A file's status, as `git status` reports it. `INDEX_*` compare the index with HEAD (what's staged), `WT_*` the
// working tree with the index (what isn't). No flags means the file is unchanged.
Git_Status :: enum_flags u32 {
    INDEX_NEW :: 0x1;
    INDEX_MODIFIED :: 0x2;
    INDEX_DELETED :: 0x4;
    INDEX_RENAMED :: 0x8;
    INDEX_TYPECHANGE :: 0x10;
    WT_NEW :: 0x80;
    WT_MODIFIED :: 0x100;
    WT_DELETED :: 0x200;
    WT_TYPECHANGE :: 0x400;
    WT_RENAMED :: 0x800;
    WT_UNREADABLE :: 0x1000;
    IGNORED :: 0x4000;
    CONFLICTED :: 0x8000;
}

// The status of one file, at `path` relative to the top of the working tree. Fails with `.NOT_FOUND` for a path Git
// knows nothing of, and `.AMBIGUOUS` for a folder.
file_status :: (repo: Git_Repository, path: string) -> Git_Status, Git_Error {
    if !repo.handle return cast(Git_Status) 0, not_open("file_status", "Git_Repository");
    flags: u32;
    code := C.git_status_file(*flags, repo.handle, temp_c_string(path));
    if code < 0 return cast(Git_Status) 0, make_error(code, "file_status");
    return cast(Git_Status) flags, .{};
}

// What [status] includes.
Git_Status_Options :: struct {
    include_untracked := true; // New files, not staged.
    recurse_untracked := true; // List the files inside a new folder, not only the folder.
    include_ignored := false;
    find_renames := false; // Pair deleted and new files with similar content as renames.
}

// One changed file, as [status] gives it. `path` comes from `context.allocator`, freed by [free_status].
Git_Status_Entry :: struct {
    path: string;
    status: Git_Status;
}

// The files that differ between HEAD, the index and the working tree, as `git status` lists them, sorted by path.
// Unchanged files aren't listed. The list and its paths come from `context.allocator`: release them with [free_status].
status :: (repo: Git_Repository, options := Git_Status_Options.{}) -> [..] Git_Status_Entry, Git_Error {
    result: [..] Git_Status_Entry;
    if !repo.handle return result, not_open("status", "Git_Repository");
    opts: C.git_status_options;
    C.git_status_options_init(*opts, C.GIT_STATUS_OPTIONS_VERSION);
    flags: u32;
    if options.include_untracked flags |= cast(u32) C.git_status_opt_t.INCLUDE_UNTRACKED;
    if options.recurse_untracked flags |= cast(u32) C.git_status_opt_t.RECURSE_UNTRACKED_DIRS;
    if options.include_ignored flags |= cast(u32) C.git_status_opt_t.INCLUDE_IGNORED;
    if options.find_renames flags |= cast(u32) C.git_status_opt_t.RENAMES_HEAD_TO_INDEX | cast(u32) C.git_status_opt_t.RENAMES_INDEX_TO_WORKDIR;
    opts.flags = flags;
    list: *C.git_status_list;
    code := C.git_status_list_new(*list, repo.handle, *opts);
    if code < 0 return result, make_error(code, "status");
    defer C.git_status_list_free(list);
    count := cast(int) C.git_status_list_entrycount(list);
    array_reserve(*result, count);
    for i: 0..count - 1 {
        e := C.git_status_byindex(list, cast(u64) i);
        delta := ifx e.index_to_workdir then e.index_to_workdir else e.head_to_index;
        path := "";
        if delta path = to_string(ifx delta.new_file.path then delta.new_file.path else delta.old_file.path);
        array_add(*result, .{ copy_string(path), cast(Git_Status) e.status });
    }
    return result, .{};
}

// Frees what [status] returned, under the allocator the list was made with, and empties it. Safe twice.
free_status :: (entries: *[..] Git_Status_Entry) {
    if entries.allocator.proc {
        push_allocator(entries.allocator);
        for entries.* free(it.path);
        array_free(entries.*);
    }
    empty: [..] Git_Status_Entry;
    entries.* = empty;
}

// ---- Diffs --------------------------------------------------------------------------------------------------------

// A set of differences between two trees, or a tree, the index and the working tree. Go through the files with
// [deltas], get the text of a patch with [patch_text]. Release it with [close].
Git_Diff :: struct {
    handle: *C.git_diff;
}

// What a diff compares and how it shows it.
Git_Diff_Options :: struct {
    context_lines := 3;
    interhunk_lines := 0; // Join hunks this many lines apart or closer.
    paths: [] string; // Only these paths or patterns; all, if empty.
    include_untracked := false; // With the working tree: show new files that aren't staged.
    show_untracked_content := false; // Show the content of those, as added lines.
    ignore_whitespace := false;
    reverse := false; // Swap the two sides.
    find_renames := false; // Pair deleted and added files with similar content as renames.
    old_prefix := "a/";
    new_prefix := "b/";
}

// The differences between two trees, as `git diff <old> <new>` shows them. A zero [Git_Tree] stands for an empty one,
// so every file shows as added or deleted.
diff_trees :: (repo: Git_Repository, old: Git_Tree, new: Git_Tree, options := Git_Diff_Options.{}) -> Git_Diff, Git_Error {
    if !repo.handle return .{}, not_open("diff_trees", "Git_Repository");
    opts := to_c(options);
    diff: Git_Diff;
    code := C.git_diff_tree_to_tree(*diff.handle, repo.handle, old.handle, new.handle, *opts);
    result, error := finish_diff(*diff, code, options, "diff_trees");
    return result, error;
} @Opens

// The differences between a tree, usually HEAD's, and the working tree, counting staged changes, as `git diff HEAD`
// shows them.
diff_tree_to_workdir :: (repo: Git_Repository, old: Git_Tree, options := Git_Diff_Options.{}) -> Git_Diff, Git_Error {
    if !repo.handle return .{}, not_open("diff_tree_to_workdir", "Git_Repository");
    opts := to_c(options);
    diff: Git_Diff;
    code := C.git_diff_tree_to_workdir_with_index(*diff.handle, repo.handle, old.handle, *opts);
    result, error := finish_diff(*diff, code, options, "diff_tree_to_workdir");
    return result, error;
} @Opens

// What's changed in the working tree and not staged, as `git diff` shows it.
diff_index_to_workdir :: (repo: Git_Repository, options := Git_Diff_Options.{}) -> Git_Diff, Git_Error {
    if !repo.handle return .{}, not_open("diff_index_to_workdir", "Git_Repository");
    opts := to_c(options);
    diff: Git_Diff;
    code := C.git_diff_index_to_workdir(*diff.handle, repo.handle, null, *opts);
    result, error := finish_diff(*diff, code, options, "diff_index_to_workdir");
    return result, error;
} @Opens

// What's staged, against a tree, usually HEAD's, as `git diff --cached` shows it.
diff_tree_to_index :: (repo: Git_Repository, old: Git_Tree, options := Git_Diff_Options.{}) -> Git_Diff, Git_Error {
    if !repo.handle return .{}, not_open("diff_tree_to_index", "Git_Repository");
    opts := to_c(options);
    diff: Git_Diff;
    code := C.git_diff_tree_to_index(*diff.handle, repo.handle, old.handle, null, *opts);
    result, error := finish_diff(*diff, code, options, "diff_tree_to_index");
    return result, error;
} @Opens

// Frees the diff and zeroes it. Safe twice, and on a zero or failed value.
close :: (diff: *Git_Diff) {
    if diff.handle C.git_diff_free(diff.handle);
    diff.* = .{};
}

// What happened to a file between the two sides of a diff.
Git_Delta_Status :: enum u32 {
    UNMODIFIED;
    ADDED;
    DELETED;
    MODIFIED;
    RENAMED;
    COPIED;
    IGNORED;
    UNTRACKED;
    TYPECHANGE;
    UNREADABLE;
    CONFLICTED;
}

// One file's change in a diff. Paths are borrowed from the diff until it's closed. An ID is the null ID where that
// side has no file, and also for a working-tree file whose ID wasn't worked out.
Git_Diff_Delta :: struct {
    status: Git_Delta_Status;
    old_path: string;
    new_path: string;
    old_id: Git_Oid;
    new_id: Git_Oid;
    old_mode: Git_File_Mode;
    new_mode: Git_File_Mode;
    similarity: int; // 0 to 100, for renames and copies.
    is_binary: bool;
}

// How many files a diff changes.
delta_count :: (diff: Git_Diff) -> int {
    if !diff.handle return 0;
    return cast(int) C.git_diff_num_deltas(diff.handle);
} @UseResult

// The files of a diff, for `for`. See [deltas].
Git_Diff_Deltas :: struct {
    diff: Git_Diff;
}

// Goes through the files a diff changes, sorted by path: `for delta: deltas(diff)`. Each `it` is a [Git_Diff_Delta].
deltas :: (diff: Git_Diff) -> Git_Diff_Deltas {
    return .{ diff };
}

for_expansion :: (list: Git_Diff_Deltas, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.deltas: this goes forward, by value";
    it_index := -1;
    it: Git_Diff_Delta;
    count := delta_count(list.diff);
    while it_index + 1 < count {
        it_index += 1;
        d := C.git_diff_get_delta(list.diff.handle, cast(u64) it_index);
        if !d continue;
        it = .{
            status = cast(Git_Delta_Status) d.status,
            old_path = to_string(d.old_file.path),
            new_path = to_string(d.new_file.path),
            old_id = from_c(*d.old_file.id),
            new_id = from_c(*d.new_file.id),
            old_mode = cast(Git_File_Mode) d.old_file.mode,
            new_mode = cast(Git_File_Mode) d.new_file.mode,
            similarity = d.similarity,
            is_binary = (d.flags & cast(u32) C.git_diff_flag_t.BINARY) != 0,
        };
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// The diff as a patch, the text `git diff` prints, from `context.allocator`. Binary files show as "Binary files
// differ".
patch_text :: (diff: Git_Diff) -> string, Git_Error {
    if !diff.handle return "", not_open("patch_text", "Git_Diff");
    buf: C.git_buf;
    code := C.git_diff_to_buf(*buf, diff.handle, .PATCH);
    if code < 0 return "", make_error(code, "patch_text");
    defer C.git_buf_dispose(*buf);
    text: string;
    text.data = buf.ptr;
    text.count = cast(int) buf.size;
    return copy_string(text), .{};
}

// What `git diff --shortstat` counts.
Git_Diff_Stats :: struct {
    files_changed: int;
    insertions: int;
    deletions: int;
}

// Counts the changed files and lines.
diff_stats :: (diff: Git_Diff) -> Git_Diff_Stats, Git_Error {
    if !diff.handle return .{}, not_open("diff_stats", "Git_Diff");
    stats: *C.git_diff_stats;
    code := C.git_diff_get_stats(*stats, diff.handle);
    if code < 0 return .{}, make_error(code, "diff_stats");
    defer C.git_diff_stats_free(stats);
    return .{ cast(int) C.git_diff_stats_files_changed(stats), cast(int) C.git_diff_stats_insertions(stats),
        cast(int) C.git_diff_stats_deletions(stats) }, .{};
}

// ---- Checkout -----------------------------------------------------------------------------------------------------

// How checkout treats the working tree. With no flags, it's safe: it updates files that match the index and refuses
// to overwrite changes, failing with `.CONFLICT`. `.FORCE` overwrites whatever is there, as `git checkout -f` does.
Git_Checkout_Strategy :: enum_flags u32 {
    FORCE :: 0x2;
    RECREATE_MISSING :: 0x4;
    ALLOW_CONFLICTS :: 0x10;
    REMOVE_UNTRACKED :: 0x20;
    REMOVE_IGNORED :: 0x40;
    UPDATE_ONLY :: 0x80;
    DONT_UPDATE_INDEX :: 0x100;
    NO_REFRESH :: 0x200;
    SKIP_UNMERGED :: 0x400;
    DONT_OVERWRITE_IGNORED :: 0x80000;
    DONT_REMOVE_EXISTING :: 0x400000;
    DRY_RUN :: 0x1000000;
}

// What a checkout does.
Git_Checkout_Options :: struct {
    strategy: Git_Checkout_Strategy;
    paths: [] string; // Only these paths or patterns; all, if empty.
}

// Makes the working tree and index match HEAD, as `git checkout -- .` does with `.FORCE`.
checkout_head :: (repo: Git_Repository, options := Git_Checkout_Options.{}) -> Git_Error {
    if !repo.handle return not_open("checkout_head", "Git_Repository");
    opts := to_c(options);
    code := C.git_checkout_head(repo.handle, *opts);
    if code < 0 return make_error(code, "checkout_head");
    return .{};
}

// Makes the working tree and index match the commit or tree `id`, leaving HEAD where it is: see [checkout_branch].
checkout_tree :: (repo: Git_Repository, id: Git_Oid, options := Git_Checkout_Options.{}) -> Git_Error {
    if !repo.handle return not_open("checkout_tree", "Git_Repository");
    return checkout_object(repo, id, options, "checkout_tree");
}

// Switches to the local branch `name`, as `git switch` does: checks out its commit, then points HEAD at it.
checkout_branch :: (repo: Git_Repository, name: string, options := Git_Checkout_Options.{}) -> Git_Error {
    if !repo.handle return not_open("checkout_branch", "Git_Repository");
    reference := tprint("refs/heads/%", name);
    id, error := reference_id(repo, reference);
    if error.code != .OK return error;
    error = checkout_tree(repo, id, options);
    if error.code != .OK return error;
    return set_head(repo, reference);
}

// ---- Remotes, fetching, pushing and cloning -----------------------------------------------------------------------

// How far a download has got, as [on_progress] reports it.
Git_Transfer_Progress :: struct {
    total_objects: int;
    indexed_objects: int;
    received_objects: int;
    local_objects: int; // Objects already here that a thin pack left out.
    total_deltas: int;
    indexed_deltas: int;
    received_bytes: int;
}

// The kinds of credential a server accepts, as [Git_Credential_Request] reports them.
Git_Credential_Types :: enum_flags u32 {
    USER_PASS_PLAINTEXT :: 0x1;
    SSH_KEY :: 0x2;
    SSH_CUSTOM :: 0x4;
    DEFAULT :: 0x8; // The system's own: NTLM or Negotiate on Windows.
    SSH_INTERACTIVE :: 0x10;
    USERNAME :: 0x20;
    SSH_MEMORY :: 0x40;
}

// What a server asked for, passed to the callback given to [on_credentials]. Strings last for the call.
Git_Credential_Request :: struct {
    url: string;
    username_from_url: string; // The user named in the URL, as in https://me@example.com/x.git, or "".
    allowed: Git_Credential_Types;
    attempt: int; // 1 the first time; more when the server refused what was given before.
}

// What kind of answer a [Git_Credential] is. There's none for SSH, whose logins are `ssh`'s own business.
Git_Credential_Kind :: enum u8 {
    NONE; // Give up: the call fails with `.AUTH` or libgit2's own reason.
    USER_PASS; // A user name and password, or a token as the password (HTTPS).
    DEFAULT; // The current user's own login, for NTLM and Negotiate (Windows).
}

// An answer to a [Git_Credential_Request]. The strings stay the caller's and are copied when used.
Git_Credential :: struct {
    kind: Git_Credential_Kind;
    username: string;
    password: string;
}

// A user name and password. For an access token, most hosts take the token as the password with any user name
// (GitHub), or a set one (GitLab's "oauth2"); see the host's documentation.
user_pass_credential :: (username: string, password: string) -> Git_Credential {
    return .{ .USER_PASS, username, password };
} @UseResult

// Callbacks for fetching, pushing and cloning. Set them with [on_progress] and [on_credentials]; a zero value has
// none. They run on the calling thread, during the call, in the caller's context. With no credentials callback, a
// server asking for a login makes the call fail.
Git_Remote_Callbacks :: struct {
    progress_proc: *void;
    progress_user: *void;
    progress_call: (proc: *void, user: *void, progress: Git_Transfer_Progress) -> bool;
    credentials_proc: *void;
    credentials_user: *void;
    credentials_call: (proc: *void, user: *void, request: Git_Credential_Request) -> Git_Credential;
}

// Calls `callback` with `user` as objects arrive during a fetch or clone. Returning false cancels it, which then
// fails with `.USER`. Replaces any earlier one.
//
// ```jai,no_run
// options: Git_Clone_Options;
// on_progress(*options.callbacks, null, (user: *void, p: Git_Transfer_Progress) -> bool {
//     print("\r% of % objects", p.received_objects, p.total_objects);
//     return true;
// });
// ```
on_progress :: (callbacks: *Git_Remote_Callbacks, user: *$T, callback: (user: *T, progress: Git_Transfer_Progress) -> bool) {
    callbacks.progress_proc = cast(*void) callback;
    callbacks.progress_user = user;
    callbacks.progress_call = (proc: *void, user: *void, progress: Git_Transfer_Progress) -> bool {
        f := cast(type_of(callback)) proc;
        return f(cast(*T) user, progress);
    };
}

// Calls `callback` with `user` when a server asks for a login; it returns a [Git_Credential], or one of kind `.NONE` to
// give up. When the server refuses an answer, the callback is asked again with `attempt` one higher, so give up after
// a try or two. Replaces any earlier one. It's never called for SSH: `ssh` finds its own keys and agent.
//
// ```jai,no_run
// options: Git_Clone_Options;
// token := "...";
// on_credentials(*options.callbacks, *token, (token: *string, request: Git_Credential_Request) -> Git_Credential {
//     if request.attempt > 1 || !(request.allowed & .USER_PASS_PLAINTEXT) return .{};
//     return user_pass_credential("x-access-token", token.*);
// });
// ```
on_credentials :: (callbacks: *Git_Remote_Callbacks, user: *$T, callback: (user: *T, request: Git_Credential_Request) -> Git_Credential) {
    callbacks.credentials_proc = cast(*void) callback;
    callbacks.credentials_user = user;
    callbacks.credentials_call = (proc: *void, user: *void, request: Git_Credential_Request) -> Git_Credential {
        f := cast(type_of(callback)) proc;
        return f(cast(*T) user, request);
    };
}

// A remote: a named URL to fetch from and push to, such as "origin". Release it with [close].
Git_Remote :: struct {
    handle: *C.git_remote;
}

// Adds the remote `name` with `url` to the repository's configuration, with the usual fetch refspec
// ("+refs/heads/*:refs/remotes/<name>/*"). Fails with `.EXISTS` if there's one by that name.
create_remote :: (repo: Git_Repository, name: string, url: string) -> Git_Remote, Git_Error {
    if !repo.handle return .{}, not_open("create_remote", "Git_Repository");
    ensure_initialized();
    remote: Git_Remote;
    code := C.git_remote_create(*remote.handle, repo.handle, temp_c_string(name), temp_c_string(url));
    if code < 0 return .{}, make_error(code, "create_remote");
    return remote, .{};
} @Opens

// The remote `name` from the repository's configuration. Fails with `.NOT_FOUND` if there's none.
lookup_remote :: (repo: Git_Repository, name: string) -> Git_Remote, Git_Error {
    if !repo.handle return .{}, not_open("lookup_remote", "Git_Repository");
    remote: Git_Remote;
    code := C.git_remote_lookup(*remote.handle, repo.handle, temp_c_string(name));
    if code < 0 return .{}, make_error(code, "lookup_remote");
    return remote, .{};
} @Opens

// Frees the remote and zeroes it, disconnecting if need be. Safe twice, and on a zero or failed value.
close :: (remote: *Git_Remote) {
    if remote.handle C.git_remote_free(remote.handle);
    remote.* = .{};
}

// The remote's name, such as "origin". Borrowed from the remote.
name :: (remote: Git_Remote) -> string {
    if !remote.handle return "";
    return to_string(C.git_remote_name(remote.handle));
} @UseResult

// The remote's URL. Borrowed from the remote.
url :: (remote: Git_Remote) -> string {
    if !remote.handle return "";
    return to_string(C.git_remote_url(remote.handle));
} @UseResult

// How a fetch goes.
Git_Fetch_Options :: struct {
    callbacks: Git_Remote_Callbacks;
    prune := false; // Delete remote-tracking branches whose branch is gone from the remote.
    depth := 0; // Fetch only this many commits of history; 0 for all.
}

// Downloads what the remote has that this repository doesn't, and updates the remote-tracking branches, as
// `git fetch` does. `refspecs` say what to fetch, such as "+refs/heads/main:refs/remotes/origin/main"; by default, the
// remote's configured ones. Over SSH, a `core.sshCommand` in the repository's own configuration is refused: see the
// README's "SSH".
fetch :: (remote: *Git_Remote, refspecs: [] string = .[], options := Git_Fetch_Options.{}) -> Git_Error {
    if !remote.handle return not_open("fetch", "Git_Remote");
    callbacks := options.callbacks;
    state := Callback_State.{ callbacks = *callbacks, caller = *context };
    opts: C.git_fetch_options;
    C.git_fetch_options_init(*opts, C.GIT_FETCH_OPTIONS_VERSION);
    set_c_callbacks(*opts.callbacks, *state);
    opts.prune = ifx options.prune then C.git_fetch_prune_t.PRUNE else C.git_fetch_prune_t.NO_PRUNE;
    opts.depth = cast(s32) clamp(options.depth, 0, S32_MAX);
    strings := to_c(refspecs);
    address := to_string(C.git_remote_url(remote.handle));
    refused := refuse_repository_ssh_command(remote.handle, address, "fetch");
    if refused.code != .OK return refused;
    code := C.git_remote_fetch(remote.handle, *strings, *opts, null);
    if code < 0 return ssh_error(callback_error(code, *state, "fetch"), address);
    return .{};
}

// How a push goes. Progress isn't reported for pushes.
Git_Push_Options :: struct {
    callbacks: Git_Remote_Callbacks;
}

// Uploads commits and moves the remote's references, as `git push` does. Each of `refspecs` is like
// "refs/heads/main:refs/heads/main", with a leading "+" to force, or ":refs/heads/topic" to delete. Fails if any is
// refused: with `.NON_FAST_FORWARD` when libgit2 finds beforehand that it would lose the remote's commits, and with
// `.ERROR` and the server's reason when the server refuses it. Over SSH, a `core.sshCommand` in the repository's own
// configuration is refused: see the README's "SSH".
push :: (remote: *Git_Remote, refspecs: [] string, options := Git_Push_Options.{}) -> Git_Error {
    if !remote.handle return not_open("push", "Git_Remote");
    callbacks := options.callbacks;
    state := Callback_State.{ callbacks = *callbacks, caller = *context };
    opts: C.git_push_options;
    C.git_push_options_init(*opts, C.GIT_PUSH_OPTIONS_VERSION);
    set_c_callbacks(*opts.callbacks, *state);
    opts.callbacks.push_update_reference = push_update_reference_thunk;
    strings := to_c(refspecs);
    address := to_string(C.git_remote_pushurl(remote.handle));
    if !address address = to_string(C.git_remote_url(remote.handle));
    refused := refuse_repository_ssh_command(remote.handle, address, "push");
    if refused.code != .OK return refused;
    code := C.git_remote_push(remote.handle, *strings, *opts);
    if code < 0 return ssh_error(callback_error(code, *state, "push"), address);
    if state.rejected {
        return .{ .ERROR, .REFERENCE, tprint("git2.push: the remote refused %: %", state.rejected_ref, state.rejected_reason) };
    }
    return .{};
}

// How a clone goes.
Git_Clone_Options :: struct {
    callbacks: Git_Remote_Callbacks;
    bare := false; // No working tree.
    branch := ""; // The branch to check out; "" for the remote's default.
    checkout := true; // False to leave the working tree empty.
    depth := 0; // Fetch only this many commits of history; 0 for all.
}

// Copies the repository at `url` into a new folder `path`, with its branches as remote-tracking branches of "origin",
// and checks out its default branch, as `git clone` does. `url` is an HTTPS URL, a `file://` URL, a local path or an SSH
// address (`ssh://git@host/path` or `git@host:path`), which needs the `ssh` program: see the README's "SSH". Fails if
// `path` exists and isn't empty.
//
// ```jai,no_run
// repo, error := clone("https://github.com/libgit2/TestGitRepository", "TestGitRepository");
// defer close(*repo);
// if error.code != .OK print("%\n", error_text(error));
// ```
clone :: (url: string, path: string, options := Git_Clone_Options.{}) -> Git_Repository, Git_Error {
    ensure_initialized();
    callbacks := options.callbacks;
    state := Callback_State.{ callbacks = *callbacks, caller = *context };
    opts: C.git_clone_options;
    C.git_clone_options_init(*opts, C.GIT_CLONE_OPTIONS_VERSION);
    set_c_callbacks(*opts.fetch_opts.callbacks, *state);
    opts.fetch_opts.depth = cast(s32) clamp(options.depth, 0, S32_MAX);
    opts.bare = xx options.bare;
    opts.checkout_branch = c_string_or_null(options.branch);
    opts.checkout_opts.checkout_strategy = ifx options.checkout then cast(u32) C.git_checkout_strategy_t.SAFE else cast(u32) C.git_checkout_strategy_t.NONE;
    repo: Git_Repository;
    code := C.git_clone(*repo.handle, temp_c_string(url), temp_c_string(tidy_path(path)), *opts);
    if code < 0 return .{}, ssh_error(callback_error(code, *state, "clone"), url);
    return repo, .{};
} @Opens

// ---- Packs --------------------------------------------------------------------------------------------------------

// Builds a pack file, the compressed bundle Git sends over the network and keeps objects in: [make_pack_builder],
// [insert_history] and friends, then [write_pack]. Release it with [close].
Git_Pack_Builder :: struct {
    handle: *C.git_packbuilder;
    repo: *C.git_repository;
}

// Starts a pack of objects from `repo`.
make_pack_builder :: (repo: Git_Repository) -> Git_Pack_Builder, Git_Error {
    if !repo.handle return .{}, not_open("make_pack_builder", "Git_Repository");
    pb: Git_Pack_Builder;
    code := C.git_packbuilder_new(*pb.handle, repo.handle);
    if code < 0 return .{}, make_error(code, "make_pack_builder");
    pb.repo = repo.handle;
    return pb, .{};
} @Opens

// Frees the builder and zeroes it. Safe twice, and on a zero or failed value.
close :: (pb: *Git_Pack_Builder) {
    if pb.handle C.git_packbuilder_free(pb.handle);
    pb.* = .{};
}

// Adds the commit `id` with its tree and everything in it, but not its parents.
insert_commit :: (pb: *Git_Pack_Builder, id: Git_Oid) -> Git_Error {
    if !pb.handle return not_open("insert_commit", "Git_Pack_Builder");
    code := C.git_packbuilder_insert_commit(pb.handle, c_oid(*id));
    if code < 0 return make_error(code, "insert_commit");
    return .{};
}

// Adds the object `id` and, for a commit, tree or tag, what it points to (a commit's tree and files, not its parents).
insert_object :: (pb: *Git_Pack_Builder, id: Git_Oid) -> Git_Error {
    if !pb.handle return not_open("insert_object", "Git_Pack_Builder");
    code := C.git_packbuilder_insert_recur(pb.handle, c_oid(*id), null);
    if code < 0 return make_error(code, "insert_object");
    return .{};
}

// Adds the commit `id` and its whole history, with every tree and file: what a clone of it needs. With `hide`, leaves
// out that commit and its history, as a fetch would that already has it.
insert_history :: (pb: *Git_Pack_Builder, id: Git_Oid, hide := Git_Oid.{}) -> Git_Error {
    if !pb.handle return not_open("insert_history", "Git_Pack_Builder");
    walk: *C.git_revwalk;
    code := C.git_revwalk_new(*walk, pb.repo);
    if code < 0 return make_error(code, "insert_history");
    defer C.git_revwalk_free(walk);
    code = C.git_revwalk_push(walk, c_oid(*id));
    if code >= 0 && !is_zero(hide) code = C.git_revwalk_hide(walk, c_oid(*hide));
    if code >= 0 code = C.git_packbuilder_insert_walk(pb.handle, walk);
    if code < 0 return make_error(code, "insert_history");
    return .{};
}

// How many objects the pack will hold.
object_count :: (pb: Git_Pack_Builder) -> int {
    if !pb.handle return 0;
    return cast(int) C.git_packbuilder_object_count(pb.handle);
} @UseResult

// Writes the pack and its index into the folder `folder`, which must exist, as `pack-<checksum>.pack` and `.idx`.
// Returns the checksum, in hex in temporary storage. Put the two files in a repository's `objects/pack` folder and
// it can read the objects.
write_pack :: (pb: *Git_Pack_Builder, folder: string) -> name: string, Git_Error {
    if !pb.handle return "", not_open("write_pack", "Git_Pack_Builder");
    code := C.git_packbuilder_write(pb.handle, temp_c_string(folder), 0, null, null);
    if code < 0 return "", make_error(code, "write_pack");
    return to_hex(from_c(C.git_packbuilder_hash(pb.handle))), .{};
}

// ---- Merging ------------------------------------------------------------------------------------------------------
//
// `git merge` in steps: [merge_analysis] says whether a merge is needed, [fast_forward] moves the branch when it
// isn't, and [merge] merges into the index and working tree, leaving conflicts in the index ([conflicts]) and the
// repository in the `.MERGE` state. Commit the result with [create_commit], giving HEAD and the merged commit as
// parents and [merge_message] as the message, then [cleanup_state].

// What merging a commit into HEAD would take, as [merge_analysis] finds it. More than one can be set: a commit HEAD
// can fast-forward to can also be merged with a merge commit (`.NORMAL | .FASTFORWARD`).
Git_Merge_Analysis :: enum_flags u32 {
    NORMAL :: 1; // The histories have diverged, or a merge commit is possible: [merge] does it.
    UP_TO_DATE :: 2; // HEAD has the commit in its history already: nothing to do.
    FASTFORWARD :: 4; // HEAD's commit is in the other's history, so HEAD's branch can move there: [fast_forward].
    UNBORN :: 8; // HEAD has no commit yet, so [fast_forward] makes its branch at the commit.
}

// What the repository's `merge.ff` setting asks for, as [merge_analysis] reports it.
Git_Merge_Preference :: enum u32 {
    NONE :: 0; // No setting: fast-forward when possible.
    NO_FASTFORWARD :: 1; // `merge.ff = false`: always make a merge commit.
    FASTFORWARD_ONLY :: 2; // `merge.ff = only`: fast-forward or nothing.
}

// Whose lines win where both sides changed the same part of a file. `.NORMAL` records a conflict.
Git_Merge_Favor :: enum u32 {
    NORMAL :: 0;
    OURS :: 1;
    THEIRS :: 2;
    UNION :: 3; // Both sides' lines, ours first.
}

// How a conflict is written into the working tree's file. `.CONFIGURED` follows the repository's
// `merge.conflictStyle`, as `git` does, and is `.MERGE` without one. `.MERGE` gives both sides between `<<<<<<<`,
// `=======` and `>>>>>>>`; `.DIFF3` adds the ancestor's lines after `|||||||`; `.ZDIFF3` does that with the lines
// both sides share moved out of the conflict.
Git_Conflict_Style :: enum u32 {
    CONFIGURED;
    MERGE;
    DIFF3;
    ZDIFF3;
}

// How [merge], [merge_commits] and [start_rebase] merge.
Git_Merge_Options :: struct {
    find_renames := true; // Follow files one side renamed, as `git` does.
    fail_on_conflict := false; // Stop with `.MERGE_CONFLICT` at the first conflict, changing nothing, instead of recording it.
    favor := Git_Merge_Favor.NORMAL;
    conflict_style := Git_Conflict_Style.CONFIGURED;
    ignore_whitespace := false; // Changes in whitespace alone don't conflict.
    checkout: Git_Checkout_Options; // How the working tree is updated. Safe by default: local changes in the way make it fail with `.CONFLICT`.
}

// What merging the commit `their` into HEAD would take, and what the repository's configuration prefers. Fails with
// `.NOT_FOUND` if there's no such commit.
merge_analysis :: (repo: Git_Repository, their: Git_Oid) -> Git_Merge_Analysis, Git_Merge_Preference, Git_Error {
    NONE :: cast(Git_Merge_Analysis) 0;
    if !repo.handle return NONE, .NONE, not_open("merge_analysis", "Git_Repository");
    head: *C.git_annotated_commit;
    code := C.git_annotated_commit_lookup(*head, repo.handle, c_oid(*their));
    if code < 0 return NONE, .NONE, make_error(code, "merge_analysis");
    defer C.git_annotated_commit_free(head);
    analysis: C.git_merge_analysis_t;
    preference: C.git_merge_preference_t;
    code = C.git_merge_analysis(*analysis, *preference, repo.handle, *head, 1);
    if code < 0 return NONE, .NONE, make_error(code, "merge_analysis");
    return cast(Git_Merge_Analysis) analysis, cast(Git_Merge_Preference) preference, .{};
}

// What merging the branch `name` (such as "topic" or "origin/main") into HEAD would take. Fails with `.NOT_FOUND` if
// there's no such branch.
merge_analysis :: (repo: Git_Repository, name: string) -> Git_Merge_Analysis, Git_Merge_Preference, Git_Error {
    id, error := branch_commit(repo, name, "merge_analysis");
    if error.code != .OK return cast(Git_Merge_Analysis) 0, .NONE, error;
    result, preference, the_error := merge_analysis(repo, id);
    return result, preference, the_error;
}

// Merges the commit `their` into HEAD, as `git merge --no-commit` does: the merged files go into the index and
// working tree, a conflict is left in the index as its three sides (see [conflicts]) and in the file with conflict
// markers, and the repository is left in the `.MERGE` state with MERGE_HEAD and MERGE_MSG written. Nothing is
// committed. Fails with `.CONFLICT` and changes nothing when local changes are in the way.
merge :: (repo: Git_Repository, their: Git_Oid, options := Git_Merge_Options.{}) -> Git_Error {
    if !repo.handle return not_open("merge", "Git_Repository");
    head: *C.git_annotated_commit;
    code := C.git_annotated_commit_lookup(*head, repo.handle, c_oid(*their));
    if code < 0 return make_error(code, "merge");
    defer C.git_annotated_commit_free(head);
    return merge_annotated(repo, head, options);
}

// Merges the branch `name`, such as "topic" or "origin/main", into HEAD, as `git merge --no-commit topic` does: as
// [merge] does for a commit, with the branch's name in MERGE_MSG and the conflict markers. Fails with `.NOT_FOUND` if
// there's no such branch.
merge :: (repo: Git_Repository, name: string, options := Git_Merge_Options.{}) -> Git_Error {
    if !repo.handle return not_open("merge", "Git_Repository");
    ref: *C.git_reference;
    code := C.git_reference_dwim(*ref, repo.handle, temp_c_string(name));
    if code < 0 return make_error(code, "merge");
    defer C.git_reference_free(ref);
    head: *C.git_annotated_commit;
    code = C.git_annotated_commit_from_ref(*head, repo.handle, ref);
    if code < 0 return make_error(code, "merge");
    defer C.git_annotated_commit_free(head);
    return merge_annotated(repo, head, options);
}

// Merges the commits `ours` and `theirs` in memory, touching neither the working tree nor HEAD, as
// `git merge-tree --write-tree` does, and returns the result as an index that belongs to no repository. Conflicts are
// in it, for [conflicts]; without them, `write_tree(*index, repo)` stores the merged tree. Release it with [close].
merge_commits :: (repo: Git_Repository, ours: Git_Oid, theirs: Git_Oid, options := Git_Merge_Options.{}) -> Git_Index, Git_Error {
    if !repo.handle return .{}, not_open("merge_commits", "Git_Repository");
    our_commit, their_commit: *C.git_commit;
    code := C.git_commit_lookup(*our_commit, repo.handle, c_oid(*ours));
    if code < 0 return .{}, make_error(code, "merge_commits");
    defer C.git_commit_free(our_commit);
    code = C.git_commit_lookup(*their_commit, repo.handle, c_oid(*theirs));
    if code < 0 return .{}, make_error(code, "merge_commits");
    defer C.git_commit_free(their_commit);
    opts := to_c(options);
    index: Git_Index;
    code = C.git_merge_commits(*index.handle, repo.handle, our_commit, their_commit, *opts);
    if code < 0 return .{}, make_error(code, "merge_commits");
    return index, .{};
} @Opens

// Stores what's staged in an index that belongs to no repository, such as [merge_commits] gives, as trees in `repo`,
// and returns the top tree's ID. Fails with `.UNMERGED` while the index holds conflicts.
write_tree :: (index: *Git_Index, repo: Git_Repository) -> Git_Oid, Git_Error {
    if !index.handle return .{}, not_open("write_tree", "Git_Index");
    if !repo.handle return .{}, not_open("write_tree", "Git_Repository");
    id: Git_Oid;
    code := C.git_index_write_tree_to(c_oid(*id), index.handle, repo.handle);
    if code < 0 return .{}, make_error(code, "write_tree");
    return id, .{};
}

// Moves HEAD's branch to the commit `target` and checks it out, as `git merge --ff-only` does; with HEAD detached,
// HEAD moves. With HEAD unborn, its branch is made at `target`. Fails with `.NON_FAST_FORWARD`, class `.MERGE`, when
// HEAD's commit isn't in `target`'s history, and with `.CONFLICT` when local changes are in the way, leaving the
// branch where it was in both cases.
fast_forward :: (repo: Git_Repository, target: Git_Oid, options := Git_Checkout_Options.{}) -> Git_Error {
    if !repo.handle return not_open("fast_forward", "Git_Repository");
    branch, error := head_branch(repo);
    if error.code != .OK return error;
    head: Git_Oid;
    head, error = head_id(repo);
    unborn := error.code == .UNBORN_BRANCH;
    if error.code != .OK && !unborn return error;
    if !unborn && head != target {
        descends: bool;
        descends, error = is_descendant(repo, target, head);
        if error.code != .OK return error;
        if !descends return .{ .NON_FAST_FORWARD, .MERGE, tprint("git2.fast_forward: HEAD's commit % isn't in %'s history", to_hex(head, 7), to_hex(target, 7)) };
    }
    error = checkout_object(repo, target, options, "fast_forward");
    if error.code != .OK return error;
    if !branch return set_head_detached(repo, target);
    ref: *C.git_reference;
    message := temp_c_string(tprint("fast-forward to %", to_hex(target)));
    code: s32;
    if unborn code = C.git_reference_create(*ref, repo.handle, temp_c_string(branch), c_oid(*target), 0, message);
    else code = C.git_reference_create_matching(*ref, repo.handle, temp_c_string(branch), c_oid(*target), 1, c_oid(*head), message);
    if code < 0 return make_error(code, "fast_forward");
    C.git_reference_free(ref);
    return .{};
}

// One conflicted file, as [conflicts] gives it: its three sides as the index holds them. A side the file is missing
// from (added on both sides, so with no ancestor; or deleted on one) is a zero [Git_Index_Entry], with the null ID.
// Paths are borrowed from the index until it changes or is closed.
Git_Conflict :: struct {
    path: string;
    ancestor: Git_Index_Entry; // Stage 1: the common ancestor's version.
    ours: Git_Index_Entry; // Stage 2: HEAD's.
    theirs: Git_Index_Entry; // Stage 3: the merged commit's.
}

// The conflicts in an index, for `for`. See [conflicts].
Git_Conflicts :: struct {
    index: Git_Index;
    error: *Git_Error;
}

// Goes through the conflicted files of an index, sorted by path: `for c: conflicts(index)`. Each `it` is a
// [Git_Conflict]. Resolve one by staging the file ([add_path], which drops its three sides) or [remove_path]; don't
// change the index inside the loop. A failure ends the loop early and, if `error` is given, is stored there; it's
// cleared when the loop starts.
conflicts :: (index: Git_Index, error: *Git_Error = null) -> Git_Conflicts {
    return .{ index, error };
}

for_expansion :: (list: Git_Conflicts, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.conflicts: this goes forward, by value";
    it_index := -1;
    it: Git_Conflict;
    if list.error list.error.* = .{};
    iterator: *C.git_index_conflict_iterator;
    if !list.index.handle {
        if list.error list.error.* = not_open("conflicts", "Git_Index");
    } else {
        code := C.git_index_conflict_iterator_new(*iterator, list.index.handle);
        if code < 0 && list.error list.error.* = make_error(code, "conflicts");
    }
    if iterator {
        defer C.git_index_conflict_iterator_free(iterator);
        while true {
            ancestor, ours, theirs: *C.git_index_entry;
            code := C.git_index_conflict_next(*ancestor, *ours, *theirs, iterator);
            if code == GIT_ITEROVER break;
            if code < 0 {
                if list.error list.error.* = make_error(code, "conflicts");
                break;
            }
            it_index += 1;
            it = .{ ancestor = from_c(ancestor), ours = from_c(ours), theirs = from_c(theirs) };
            named := ifx ours then ours else ifx theirs then theirs else ancestor;
            if named it.path = to_string(named.path);
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
        }
    }
}

// What a repository is in the middle of, as `git status` says: a merge, a rebase, a cherry-pick and so on. `.NONE`
// for nothing, and for a zero value.
Git_Repository_State :: enum u32 {
    NONE;
    MERGE;
    REVERT;
    REVERT_SEQUENCE;
    CHERRYPICK;
    CHERRYPICK_SEQUENCE;
    BISECT;
    REBASE;
    REBASE_INTERACTIVE;
    REBASE_MERGE;
    APPLY_MAILBOX;
    APPLY_MAILBOX_OR_REBASE;
}

// What the repository is in the middle of.
repository_state :: (repo: Git_Repository) -> Git_Repository_State {
    if !repo.handle return .NONE;
    state := C.git_repository_state(repo.handle);
    if state < 0 return .NONE;
    return cast(Git_Repository_State) state;
} @UseResult

// The message [merge] (or a revert or cherry-pick) prepared for the commit, from MERGE_MSG, such as
// "Merge branch 'topic'\n", in temporary storage. Fails with `.NOT_FOUND` when there's none.
merge_message :: (repo: Git_Repository) -> string, Git_Error {
    if !repo.handle return "", not_open("merge_message", "Git_Repository");
    buf: C.git_buf;
    code := C.git_repository_message(*buf, repo.handle);
    if code < 0 return "", make_error(code, "merge_message");
    defer C.git_buf_dispose(*buf);
    return copy_temporary_string(from_c(buf)), .{};
}

// Ends a merge, revert or cherry-pick, deleting MERGE_HEAD, MERGE_MSG and the like so the state is `.NONE`: after
// committing the result, or, with [checkout_head] and `.FORCE` first, to give it up as `git merge --abort` does. The
// index and working tree are left alone.
cleanup_state :: (repo: Git_Repository) -> Git_Error {
    if !repo.handle return not_open("cleanup_state", "Git_Repository");
    code := C.git_repository_state_cleanup(repo.handle);
    if code < 0 return make_error(code, "cleanup_state");
    return .{};
}

// ---- Rebasing -----------------------------------------------------------------------------------------------------

// A rebase in progress, as `git rebase` does it: [start_rebase], then for each operation, [commit_operation] (after
// resolving any conflicts it left in the index), then [finish] or [abort]. Release it with [close], which doesn't
// end the rebase: [open_rebase] picks it up again. `error` holds what stopped the last [operations] loop, if anything.
Git_Rebase :: struct {
    handle: *C.git_rebase;
    error: Git_Error;
}

// How [start_rebase] goes.
Git_Rebase_Options :: struct {
    branch := ""; // The branch to rebase, such as "topic"; "" for HEAD's. It's moved to the result by [finish].
    onto: Git_Oid; // Where to replay the commits; the null ID for `upstream` itself, as `git rebase upstream` does.
    merge: Git_Merge_Options; // How each commit is applied, and how the working tree is updated.
}

// Starts rebasing the commits of a branch that aren't in `upstream`'s history onto `upstream`, or onto `options.onto`
// as `git rebase --onto` does: checks out where they go, detaching HEAD, and plans one operation per commit, oldest
// first. Nothing is replayed yet: see [operations]. The repository is in the `.REBASE_MERGE` state until [finish] or
// [abort]. Fails, with class `.REBASE`, when the working tree or index has changes, and while a rebase is in progress
// already.
start_rebase :: (repo: Git_Repository, upstream: Git_Oid, options := Git_Rebase_Options.{}) -> Git_Rebase, Git_Error {
    if !repo.handle return .{}, not_open("start_rebase", "Git_Repository");
    branch, upstream_commit, onto: *C.git_annotated_commit;
    defer {
        if branch C.git_annotated_commit_free(branch);
        if upstream_commit C.git_annotated_commit_free(upstream_commit);
        if onto C.git_annotated_commit_free(onto);
    }
    code: s32;
    if options.branch {
        ref: *C.git_reference;
        code = C.git_reference_dwim(*ref, repo.handle, temp_c_string(options.branch));
        if code < 0 return .{}, make_error(code, "start_rebase");
        defer C.git_reference_free(ref);
        code = C.git_annotated_commit_from_ref(*branch, repo.handle, ref);
        if code < 0 return .{}, make_error(code, "start_rebase");
    }
    code = C.git_annotated_commit_lookup(*upstream_commit, repo.handle, c_oid(*upstream));
    if code < 0 return .{}, make_error(code, "start_rebase");
    if !is_zero(options.onto) {
        code = C.git_annotated_commit_lookup(*onto, repo.handle, c_oid(*options.onto));
        if code < 0 return .{}, make_error(code, "start_rebase");
    }
    opts := to_c(options);
    rebase: Git_Rebase;
    code = C.git_rebase_init(*rebase.handle, repo.handle, branch, upstream_commit, onto, *opts);
    if code < 0 return .{}, make_error(code, "start_rebase");
    return rebase, .{};
} @Opens

// Picks up the rebase in progress in `repo`, as `git rebase --continue` would. Fails with `.NOT_FOUND` when there's
// none.
open_rebase :: (repo: Git_Repository, options := Git_Rebase_Options.{}) -> Git_Rebase, Git_Error {
    if !repo.handle return .{}, not_open("open_rebase", "Git_Repository");
    opts := to_c(options);
    rebase: Git_Rebase;
    code := C.git_rebase_open(*rebase.handle, repo.handle, *opts);
    if code < 0 return .{}, make_error(code, "open_rebase");
    return rebase, .{};
} @Opens

// Frees the rebase and zeroes it, leaving the rebase itself in progress. Safe twice, and on a zero or failed value.
close :: (rebase: *Git_Rebase) {
    if rebase.handle C.git_rebase_free(rebase.handle);
    rebase.* = .{};
}

// What a rebase does with a commit. [start_rebase] plans only `.PICK`s.
Git_Rebase_Operation_Type :: enum u32 {
    PICK;
    REWORD;
    EDIT;
    SQUASH;
    FIXUP;
    EXEC;
}

// One step of a rebase: the commit `id` to replay.
Git_Rebase_Operation :: struct {
    type: Git_Rebase_Operation_Type;
    id: Git_Oid;
}

// How many operations the rebase has, done or not.
operation_count :: (rebase: Git_Rebase) -> int {
    if !rebase.handle return 0;
    return cast(int) C.git_rebase_operation_entrycount(rebase.handle);
} @UseResult

// The operation `index`, from 0, and true; false past the last.
operation :: (rebase: Git_Rebase, index: int) -> Git_Rebase_Operation, found: bool {
    if !rebase.handle || index < 0 || index >= operation_count(rebase) return .{}, false;
    op := C.git_rebase_operation_byindex(rebase.handle, cast(u64) index);
    if !op return .{}, false;
    return .{ cast(Git_Rebase_Operation_Type) op.type, from_c(*op.id) }, true;
}

// The commit the rebased branch was on before the rebase.
original_head_id :: (rebase: Git_Rebase) -> Git_Oid {
    if !rebase.handle return .{};
    return from_c(C.git_rebase_orig_head_id(rebase.handle));
} @UseResult

// The commit the rebase replays onto.
onto_id :: (rebase: Git_Rebase) -> Git_Oid {
    if !rebase.handle return .{};
    return from_c(C.git_rebase_onto_id(rebase.handle));
} @UseResult

// Applies the next operation's commit to the index and working tree, and returns it; `more` is false, with no error,
// when every operation is done. A conflict isn't a failure: it's left in the index ([conflicts]) and the files, to
// resolve and stage before [commit_operation].
next_operation :: (rebase: *Git_Rebase) -> Git_Rebase_Operation, more: bool, Git_Error {
    if !rebase.handle return .{}, false, not_open("next_operation", "Git_Rebase");
    op: *C.git_rebase_operation;
    code := C.git_rebase_next(*op, rebase.handle);
    if code == GIT_ITEROVER return .{}, false, .{};
    if code < 0 return .{}, false, make_error(code, "next_operation");
    return .{ cast(Git_Rebase_Operation_Type) op.type, from_c(*op.id) }, true, .{};
}

// A rebase's operations, for `for`. See [operations].
Git_Rebase_Operations :: struct {
    rebase: *Git_Rebase;
}

// Applies the rebase's remaining operations one at a time: `for op: operations(*rebase)`, with [next_operation]
// before each turn of the loop, so the body sees each applied and calls [commit_operation]. A failure ends the loop
// early and is stored in `rebase.error`, which is cleared when the loop starts.
operations :: (rebase: *Git_Rebase) -> Git_Rebase_Operations {
    return .{ rebase };
}

for_expansion :: (list: Git_Rebase_Operations, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.operations: this goes forward, by value";
    it_index := -1;
    it: Git_Rebase_Operation;
    rebase := list.rebase;
    rebase.error = .{};
    while true {
        more: bool;
        error: Git_Error;
        it, more, error = next_operation(rebase);
        if error.code != .OK rebase.error = error;
        if !more break;
        it_index += 1;
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// Commits what the current operation applied, as staged in the index, and returns the new commit's ID. The author
// and message stay the original commit's unless given. Fails with `.UNMERGED` while the index holds conflicts, and
// with `.APPLIED` when the commit would change nothing, because its change is already there: then skip it and go on.
commit_operation :: (rebase: *Git_Rebase, committer: Git_Signature, author := Git_Signature.{}, message := "") -> Git_Oid, Git_Error {
    if !rebase.handle return .{}, not_open("commit_operation", "Git_Rebase");
    committer_c, error := to_c(committer, "commit_operation");
    if error.code != .OK return .{}, error;
    defer C.git_signature_free(committer_c);
    author_c: *C.git_signature;
    if author.name || author.email {
        author_c, error = to_c(author, "commit_operation");
        if error.code != .OK return .{}, error;
    }
    defer if author_c C.git_signature_free(author_c);
    id: Git_Oid;
    code := C.git_rebase_commit(c_oid(*id), rebase.handle, author_c, committer_c, null, c_string_or_null(message));
    if code < 0 return .{}, make_error(code, "commit_operation");
    return id, .{};
}

// Ends the rebase once every operation is done: moves the rebased branch to the last commit, points HEAD back at it,
// and leaves the `.REBASE_MERGE` state.
finish :: (rebase: *Git_Rebase) -> Git_Error {
    if !rebase.handle return not_open("finish", "Git_Rebase");
    code := C.git_rebase_finish(rebase.handle, null);
    if code < 0 return make_error(code, "finish");
    return .{};
}

// Gives the rebase up, as `git rebase --abort` does: the branch, HEAD, index and working tree go back to how they
// were before [start_rebase]. Commits made so far stay in the object database, unreferenced.
abort :: (rebase: *Git_Rebase) -> Git_Error {
    if !rebase.handle return not_open("abort", "Git_Rebase");
    code := C.git_rebase_abort(rebase.handle);
    if code < 0 return make_error(code, "abort");
    return .{};
}

// ---- Stashing -----------------------------------------------------------------------------------------------------

// What [stash_save] puts away. By default, as `git stash` does: staged and unstaged changes to tracked files.
Git_Stash_Options :: struct {
    message := ""; // Recorded as "On <branch>: <message>"; "" gives `git`'s "WIP on <branch>: <commit> <summary>".
    keep_index := false; // Leave what's staged in place, in the index and the working tree.
    include_untracked := false; // Stash new files too, and remove them.
    include_ignored := false; // Stash ignored files too, and remove them.
    paths: [] string; // Only changes to these files, as `git stash push -- <paths>`: exact paths, not patterns. All, if empty.
}

// Puts the working tree's and index's changes away as a stash, as `git stash push` does, leaving both as HEAD has
// them, and returns the stash commit's ID. The new stash is index 0, and older ones move up one. Fails with
// `.NOT_FOUND` when there's nothing to stash (or, with `paths`, nothing in one of them), and with `.UNBORN_BRANCH`
// before the first commit. `paths` can't be combined with `include_untracked` or `include_ignored`: libgit2 1.9.7
// would stash every new file.
stash_save :: (repo: Git_Repository, stasher: Git_Signature, options := Git_Stash_Options.{}) -> Git_Oid, Git_Error {
    if !repo.handle return .{}, not_open("stash_save", "Git_Repository");
    has_paths := options.paths.count > 0;
    if has_paths && (options.include_untracked || options.include_ignored) {
        return .{}, invalid("stash_save", "paths can't be combined with include_untracked or include_ignored");
    }
    sig, error := to_c(stasher, "stash_save");
    if error.code != .OK return .{}, error;
    defer C.git_signature_free(sig);
    opts: C.git_stash_save_options;
    C.git_stash_save_options_init(*opts, C.GIT_STASH_SAVE_OPTIONS_VERSION);
    if options.keep_index opts.flags |= cast(u32) C.git_stash_flags.KEEP_INDEX;
    if options.include_untracked opts.flags |= cast(u32) C.git_stash_flags.INCLUDE_UNTRACKED;
    if options.include_ignored opts.flags |= cast(u32) C.git_stash_flags.INCLUDE_IGNORED;
    opts.stasher = sig;
    opts.message = c_string_or_null(options.message);
    opts.paths = to_c(options.paths);
    // After a stash limited to paths, libgit2 1.9.7 still resets every file to HEAD, losing changes to the others. So
    // it's told to reset nothing, and those paths alone are reset here, as `git stash push -- <paths>` does.
    if has_paths opts.flags |= cast(u32) C.git_stash_flags.KEEP_ALL;
    id: Git_Oid;
    code := C.git_stash_save_with_opts(c_oid(*id), repo.handle, *opts);
    if code < 0 return .{}, make_error(code, "stash_save");
    if has_paths {
        reset_to: Git_Oid;
        if options.keep_index {
            // The stash's second parent is the index as it was.
            stash: *C.git_commit;
            code = C.git_commit_lookup(*stash, repo.handle, c_oid(*id));
            if code < 0 return id, make_error(code, "stash_save");
            defer C.git_commit_free(stash);
            reset_to = from_c(C.git_commit_parent_id(stash, 1));
        } else {
            reset_to, error = head_id(repo);
            if error.code != .OK return id, error;
        }
        error = checkout_object(repo, reset_to, .{ strategy = .FORCE, paths = options.paths }, "stash_save");
        if error.code != .OK return id, error;
    }
    return id, .{};
}

// How [stash_apply] and [stash_pop] restore a stash.
Git_Stash_Apply_Options :: struct {
    reinstate_index := false; // Restore what was staged as staged, as `git stash apply --index` does; else it's all left unstaged.
    checkout: Git_Checkout_Options; // Safe by default: changes in the way make it fail with `.CONFLICT`, changing nothing.
}

// Restores the stash `index` (0 is the newest) to the working tree, keeping it in the list, as `git stash apply`
// does. Its changes are merged with the files as they are now: changes to the same lines are left as conflicts in
// the index and the files, as a [merge] leaves them. Fails, changing nothing, with `.NOT_FOUND` if there's no such
// stash, `.UNCOMMITTED` while the index has staged changes, and `.CONFLICT` when unstaged changes are in the way or,
// with `reinstate_index`, what was staged can't be.
stash_apply :: (repo: Git_Repository, index := 0, options := Git_Stash_Apply_Options.{}) -> Git_Error {
    if !repo.handle return not_open("stash_apply", "Git_Repository");
    if index < 0 return .{ .NOT_FOUND, .STASH, tprint("git2.stash_apply: no stash at index %", index) };
    opts := to_c(options);
    code := C.git_stash_apply(repo.handle, cast(u64) index, *opts);
    if code < 0 return make_error(code, "stash_apply");
    return .{};
}

// Restores the stash `index` (0 is the newest), as [stash_apply] does, and then drops it, as `git stash pop` does.
// When applying fails, the stash is kept.
stash_pop :: (repo: Git_Repository, index := 0, options := Git_Stash_Apply_Options.{}) -> Git_Error {
    if !repo.handle return not_open("stash_pop", "Git_Repository");
    if index < 0 return .{ .NOT_FOUND, .STASH, tprint("git2.stash_pop: no stash at index %", index) };
    opts := to_c(options);
    code := C.git_stash_pop(repo.handle, cast(u64) index, *opts);
    if code < 0 return make_error(code, "stash_pop");
    return .{};
}

// Deletes the stash `index` (0 is the newest) without applying it, as `git stash drop` does; newer ones keep their
// index and older ones move down one. Fails with `.NOT_FOUND` if there's no such stash.
stash_drop :: (repo: Git_Repository, index := 0) -> Git_Error {
    if !repo.handle return not_open("stash_drop", "Git_Repository");
    if index < 0 return .{ .NOT_FOUND, .STASH, tprint("git2.stash_drop: no stash at index %", index) };
    code := C.git_stash_drop(repo.handle, cast(u64) index);
    if code < 0 return make_error(code, "stash_drop");
    return .{};
}

// One stash, as [stashes] gives it. `message` is borrowed for the loop.
Git_Stash_Entry :: struct {
    index: int; // 0 for the newest, as in `stash@{0}`.
    message: string; // Such as "On main: wip" or "WIP on main: 3daf9bc Say hello".
    id: Git_Oid; // The stash's commit.
}

// The stashes of a repository, for `for`. See [stashes].
Git_Stashes :: struct {
    repo: Git_Repository;
    error: *Git_Error;
}

// Goes through the repository's stashes, newest first, as `git stash list` does: `for s: stashes(repo)`. Each `it` is
// a [Git_Stash_Entry] whose message lasts until the loop ends. With no stashes, the loop doesn't run. A failure ends
// the loop early and, if `error` is given, is stored there; it's cleared when the loop starts.
stashes :: (repo: Git_Repository, error: *Git_Error = null) -> Git_Stashes {
    return .{ repo, error };
}

for_expansion :: (list: Git_Stashes, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.stashes: this goes forward, by value";
    it_index := -1;
    it: Git_Stash_Entry;
    if list.error list.error.* = .{};
    // libgit2's git_stash_foreach reads this same log; reading it directly lets the loop body run here.
    reflog: *C.git_reflog;
    if !list.repo.handle {
        if list.error list.error.* = not_open("stashes", "Git_Repository");
    } else {
        code := C.git_reflog_read(*reflog, list.repo.handle, "refs/stash");
        if code < 0 && list.error list.error.* = make_error(code, "stashes");
    }
    if reflog {
        defer C.git_reflog_free(reflog);
        count := cast(int) C.git_reflog_entrycount(reflog);
        while it_index + 1 < count {
            it_index += 1;
            entry := C.git_reflog_entry_byindex(reflog, cast(u64) it_index);
            if !entry continue;
            it = .{ it_index, to_string(C.git_reflog_entry_message(entry)), from_c(C.git_reflog_entry_id_new(entry)) };
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
        }
    }
}

// ---- Blame --------------------------------------------------------------------------------------------------------

// What [blame_file] looks at.
Git_Blame_Options :: struct {
    newest_commit: Git_Oid; // Blame the file as of this commit; the null ID for HEAD.
    oldest_commit: Git_Oid; // Look no further back: older lines are put down to this commit, marked `is_boundary`.
    first_line := 0; // Only lines first_line to last_line, counting from 1; 0 for the file's first and last.
    last_line := 0;
    first_parent := false; // Follow only the first parent of merges, as `git blame --first-parent` does.
    ignore_whitespace := false; // Changes in whitespace alone don't count.
    use_mailmap := false; // Give names and emails as the repository's .mailmap maps them.
}

// Who last changed each line of a file, as `git blame` shows it, in hunks: runs of lines from one commit. Release it
// with [close].
Git_Blame :: struct {
    handle: *C.git_blame;
}

// Finds which commit last changed each line of the file at `path`, relative to the top of the working tree with "/",
// as committed (the working tree's copy isn't read: see [blame_text]). Fails with `.NOT_FOUND` for a path that isn't
// in the newest commit.
blame_file :: (repo: Git_Repository, path: string, options := Git_Blame_Options.{}) -> Git_Blame, Git_Error {
    if !repo.handle return .{}, not_open("blame_file", "Git_Repository");
    opts: C.git_blame_options;
    C.git_blame_options_init(*opts, C.GIT_BLAME_OPTIONS_VERSION);
    opts.newest_commit = c_oid(*options.newest_commit).*;
    opts.oldest_commit = c_oid(*options.oldest_commit).*;
    if options.first_line < 0 || options.last_line < 0 || (options.last_line && options.first_line > options.last_line) {
        return .{}, invalid("blame_file", tprint("lines % to % aren't a range", options.first_line, options.last_line));
    }
    opts.min_line = cast(u64) options.first_line;
    opts.max_line = cast(u64) options.last_line;
    if options.first_parent opts.flags |= cast(u32) C.git_blame_flag_t.FIRST_PARENT;
    if options.ignore_whitespace opts.flags |= cast(u32) C.git_blame_flag_t.IGNORE_WHITESPACE;
    if options.use_mailmap opts.flags |= cast(u32) C.git_blame_flag_t.USE_MAILMAP;
    blame: Git_Blame;
    code := C.git_blame_file(*blame.handle, repo.handle, temp_c_string(path), *opts);
    if code < 0 return .{}, make_error(code, "blame_file");
    return blame, .{};
} @Opens

// Blames `text`, an edited version of the file `base` blamed, as an editor would before saving: lines it shares with
// the file keep their commits, and new or changed lines get the null ID. Release it with [close].
blame_text :: (base: Git_Blame, text: string) -> Git_Blame, Git_Error {
    if !base.handle return .{}, not_open("blame_text", "Git_Blame");
    blame: Git_Blame;
    code := C.git_blame_buffer(*blame.handle, base.handle, text.data, cast(u64) text.count);
    if code < 0 return .{}, make_error(code, "blame_text");
    return blame, .{};
} @Opens

// Frees the blame and zeroes it. Safe twice, and on a zero or failed value.
close :: (blame: *Git_Blame) {
    if blame.handle C.git_blame_free(blame.handle);
    blame.* = .{};
}

// A run of lines last changed by one commit. Strings are borrowed from the blame until it's closed. For lines
// [blame_text] found uncommitted, the IDs are null and the signatures zero.
Git_Blame_Hunk :: struct {
    start_line: int; // The first line, counting from 1.
    line_count: int;
    commit_id: Git_Oid; // The commit that last changed these lines.
    author: Git_Signature; // That commit's author.
    committer: Git_Signature;
    original_path: string; // The file's path in that commit, which differs if it was renamed since.
    original_start_line: int; // Where the lines started in that commit's version of the file.
    is_boundary: bool; // True for lines put down to `oldest_commit` or to a first commit, which `git blame` marks with "^".
}

// How many hunks the blame has.
hunk_count :: (blame: Git_Blame) -> int {
    if !blame.handle return 0;
    return cast(int) C.git_blame_hunkcount(blame.handle);
} @UseResult

// The hunks of a blame, for `for`. See [hunks].
Git_Blame_Hunks :: struct {
    blame: Git_Blame;
}

// Goes through a blame's hunks from the top of the file: `for h: hunks(blame)`. Each `it` is a [Git_Blame_Hunk].
hunks :: (blame: Git_Blame) -> Git_Blame_Hunks {
    return .{ blame };
}

for_expansion :: (list: Git_Blame_Hunks, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.hunks: this goes forward, by value";
    it_index := -1;
    it: Git_Blame_Hunk;
    count := hunk_count(list.blame);
    while it_index + 1 < count {
        it_index += 1;
        hunk := C.git_blame_hunk_byindex(list.blame.handle, cast(u64) it_index);
        if !hunk continue;
        it = from_c(hunk);
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// The hunk holding line `line`, counting from 1, and true; false past the end.
hunk_for_line :: (blame: Git_Blame, line: int) -> Git_Blame_Hunk, found: bool {
    if !blame.handle || line < 1 return .{}, false;
    hunk := C.git_blame_hunk_byline(blame.handle, cast(u64) line);
    if !hunk return .{}, false;
    return from_c(hunk), true;
}

// ---- Configuration ------------------------------------------------------------------------------------------------

// Git's configuration, as `git config` reads and writes it: one file, or several levels on top of each other where
// the highest level with a value wins. Release it with [close].
Git_Config :: struct {
    handle: *C.git_config;
}

// The configuration `repo` uses: its own `.git/config` over the user's and the system's (see [Git_Config_Level]).
// Reading gives the value from the highest level that has one; writing goes to `.LOCAL`, the repository's own.
open_config :: (repo: Git_Repository) -> Git_Config, Git_Error {
    if !repo.handle return .{}, not_open("open_config", "Git_Repository");
    config: Git_Config;
    code := C.git_repository_config(*config.handle, repo.handle);
    if code < 0 return .{}, make_error(code, "open_config");
    return config, .{};
} @Opens

// Only the level `level` of the configuration `repo` uses, such as `.LOCAL` or `.GLOBAL`, for reading and writing that
// file alone, as `git config --local` or `--global` does. A user level whose file doesn't exist yet opens, and the first
// write makes it. Fails with `.NOT_FOUND` for a level the repository doesn't read, such as `.WORKTREE` outside a linked
// worktree with its own configuration.
open_config :: (repo: Git_Repository, level: Git_Config_Level) -> Git_Config, Git_Error {
    if !repo.handle return .{}, not_open("open_config", "Git_Repository");
    all: *C.git_config;
    code := C.git_repository_config(*all, repo.handle);
    if code < 0 return .{}, make_error(code, "open_config");
    defer C.git_config_free(all);
    result, error := open_level(all, level, "open_config");
    return result, error;
} @Opens

// Only the level `level` of `config`. Fails with `.NOT_FOUND` when it has no file at that level.
open_config :: (config: Git_Config, level: Git_Config_Level) -> Git_Config, Git_Error {
    if !config.handle return .{}, not_open("open_config", "Git_Config");
    result, error := open_level(config.handle, level, "open_config");
    return result, error;
} @Opens

// The configuration file at `path` on its own, as `git config --file` uses it. A missing file reads as empty and is
// made by the first write.
open_config_file :: (path: string) -> Git_Config, Git_Error {
    ensure_initialized();
    config: Git_Config;
    code := C.git_config_open_ondisk(*config.handle, temp_c_string(path));
    if code < 0 return .{}, make_error(code, "open_config_file");
    return config, .{};
} @Opens

// An empty configuration, to build from files with [add_config_file].
make_config :: () -> Git_Config, Git_Error {
    ensure_initialized();
    config: Git_Config;
    code := C.git_config_new(*config.handle);
    if code < 0 return .{}, make_error(code, "make_config");
    return config, .{};
} @Opens

// Adds the file at `path` to `config` as the level `level`; a missing file reads as empty and is made by the first
// write to that level. Fails with `.EXISTS` if the level has a file already, unless `force`, which replaces it.
add_config_file :: (config: *Git_Config, path: string, level: Git_Config_Level, force := false) -> Git_Error {
    if !config.handle return not_open("add_config_file", "Git_Config");
    code := C.git_config_add_file_ondisk(config.handle, temp_c_string(path), cast(C.git_config_level_t) level, null, xx force);
    if code < 0 return make_error(code, "add_config_file");
    return .{};
}

// Frees the configuration and zeroes it. Everything written is on disk already. Safe twice, and on a zero or failed
// value.
close :: (config: *Git_Config) {
    if config.handle C.git_config_free(config.handle);
    config.* = .{};
}

// The value of `name`, such as "user.name" or "remote.origin.url", in temporary storage. Fails with `.NOT_FOUND` when
// it isn't set. For a name set more than once, the last value at the highest level wins.
get_string :: (config: Git_Config, name: string) -> string, Git_Error {
    if !config.handle return "", not_open("get_string", "Git_Config");
    buf: C.git_buf;
    code := C.git_config_get_string_buf(*buf, config.handle, temp_c_string(name));
    if code < 0 return "", make_error(code, "get_string");
    defer C.git_buf_dispose(*buf);
    return copy_temporary_string(from_c(buf)), .{};
}

// The value of `name` as a whole number, read as `git config --type=int` does: "10", "-3", "8k" (8192), "2m", "1g".
// Fails with `.NOT_FOUND` when it isn't set, and with class `.CONFIG` for a value that isn't a number.
get_int :: (config: Git_Config, name: string) -> int, Git_Error {
    if !config.handle return 0, not_open("get_int", "Git_Config");
    value: s64;
    code := C.git_config_get_int64(*value, config.handle, temp_c_string(name));
    if code < 0 return 0, make_error(code, "get_int");
    return value, .{};
}

// The value of `name` as true or false, read as `git config --type=bool` does: "true", "yes", "on", a name with no value
// and any number but 0 are true; "false", "no", "off", "0" and "" are false. Fails with `.NOT_FOUND` when it isn't set,
// and with class `.CONFIG` for anything else.
get_bool :: (config: Git_Config, name: string) -> bool, Git_Error {
    if !config.handle return false, not_open("get_bool", "Git_Config");
    value: s32;
    code := C.git_config_get_bool(*value, config.handle, temp_c_string(name));
    if code < 0 return false, make_error(code, "get_bool");
    return value != 0, .{};
}

// The value of `name` as a path, read as `git config --type=path` does: a leading "~/" becomes the home folder. In
// temporary storage. Fails with `.NOT_FOUND` when it isn't set.
get_path :: (config: Git_Config, name: string) -> string, Git_Error {
    if !config.handle return "", not_open("get_path", "Git_Config");
    buf: C.git_buf;
    code := C.git_config_get_path(*buf, config.handle, temp_c_string(name));
    if code < 0 return "", make_error(code, "get_path");
    defer C.git_buf_dispose(*buf);
    return copy_temporary_string(from_c(buf)), .{};
}

// Sets `name` to `value` and writes the file, replacing the value there. On a configuration of several levels it
// writes the highest file level: a repository's own for [open_config]. Fails, with class `.CONFIG`, for a name
// without a section, such as "name" alone, and for one set more than once: see [add_value].
set_string :: (config: Git_Config, name: string, value: string) -> Git_Error {
    if !config.handle return not_open("set_string", "Git_Config");
    code := C.git_config_set_string(config.handle, temp_c_string(name), temp_c_string(value));
    if code < 0 return make_error(code, "set_string");
    return .{};
}

// Sets `name` to the whole number `value`, as [set_string] does.
set_int :: (config: Git_Config, name: string, value: int) -> Git_Error {
    if !config.handle return not_open("set_int", "Git_Config");
    code := C.git_config_set_int64(config.handle, temp_c_string(name), value);
    if code < 0 return make_error(code, "set_int");
    return .{};
}

// Sets `name` to "true" or "false", as [set_string] does.
set_bool :: (config: Git_Config, name: string, value: bool) -> Git_Error {
    if !config.handle return not_open("set_bool", "Git_Config");
    code := C.git_config_set_bool(config.handle, temp_c_string(name), xx value);
    if code < 0 return make_error(code, "set_bool");
    return .{};
}

// Adds one more value for `name`, keeping those it has, as `git config --add` does: how a remote gets a second fetch
// refspec.
add_value :: (config: Git_Config, name: string, value: string) -> Git_Error {
    if !config.handle return not_open("add_value", "Git_Config");
    // A pattern that matches no value, so none is replaced.
    code := C.git_config_set_multivar(config.handle, temp_c_string(name), "$^", temp_c_string(value));
    if code < 0 return make_error(code, "add_value");
    return .{};
}

// Removes `name` from the file, as `git config --unset` does. Fails with `.NOT_FOUND` when it isn't set there, and with
// class `.CONFIG` for a name set more than once.
remove_entry :: (config: Git_Config, name: string) -> Git_Error {
    if !config.handle return not_open("remove_entry", "Git_Config");
    code := C.git_config_delete_entry(config.handle, temp_c_string(name));
    if code < 0 return make_error(code, "remove_entry");
    return .{};
}

// One setting, as [entries] gives it. Strings are borrowed for one turn of the loop.
Git_Config_Entry :: struct {
    name: string; // As Git keys it: section and key in lower case, such as "user.name" or "remote.origin.url".
    value: string; // As written; "" for a name with no value.
    level: Git_Config_Level; // Which level's file it's from.
}

// The settings of a configuration, for `for`. See [entries].
Git_Config_Entries :: struct {
    config: Git_Config;
    pattern: string;
    error: *Git_Error;
}

// Goes through the settings in `config`, every level's, lowest level first and in each file's order, as
// `git config --list --show-scope` lists them: `for e: entries(config)`. With `pattern`, a regular expression, only
// names matching it ("^remote\\.origin\\."). A name set more than once, or at several levels, comes once per value.
// Each `it` is a [Git_Config_Entry] whose strings last for that turn of the loop. A failure ends the loop early and,
// if `error` is given, is stored there; it's cleared when the loop starts.
entries :: (config: Git_Config, pattern := "", error: *Git_Error = null) -> Git_Config_Entries {
    return .{ config, pattern, error };
}

for_expansion :: (list: Git_Config_Entries, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.entries: this goes forward, by value";
    it_index := -1;
    it: Git_Config_Entry;
    if list.error list.error.* = .{};
    iterator: *C.git_config_iterator;
    if !list.config.handle {
        if list.error list.error.* = not_open("entries", "Git_Config");
    } else {
        code: s32;
        if list.pattern code = C.git_config_iterator_glob_new(*iterator, list.config.handle, temp_c_string(list.pattern));
        else code = C.git_config_iterator_new(*iterator, list.config.handle);
        if code < 0 && list.error list.error.* = make_error(code, "entries");
    }
    if iterator {
        defer C.git_config_iterator_free(iterator);
        while true {
            entry: *C.git_config_entry;
            code := C.git_config_next(*entry, iterator);
            if code == GIT_ITEROVER break;
            if code < 0 {
                if list.error list.error.* = make_error(code, "entries");
                break;
            }
            it_index += 1;
            it = .{ to_string(entry.name), to_string(entry.value), cast(Git_Config_Level) entry.level };
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
        }
    }
}

// ---- Private ------------------------------------------------------------------------------------------------------

#scope_module

GIT_ITEROVER :: cast(s32) Git_Error_Code.ITER_OVER;

init_state: s32; // 0 not yet, 1 starting, 2 ready
certificate_buffer: [4096] u8;
certificate_location: string;
certificate_is_folder: bool;

// libgit2's global setup, done once on first use from any thread. It's never undone: the memory is reclaimed when
// the process ends.
ensure_initialized :: () {
    if atomic_read(*init_state) == 2 return;
    swapped := compare_and_swap(*init_state, 0, 1);
    if !swapped {
        while atomic_read(*init_state) != 2 {}
        return;
    }
    code := C.git2_jai_init();
    if code < 0 {
        e := C.git_error_last();
        reason := ifx e && e.message then to_string(e.message) else "no reason given";
        assert(false, "git2: libgit2 failed to start: %", reason);
    }
    #if OS == .LINUX find_ca_certificates();
    atomic_write(*init_state, 2);
}

Ssh_String :: #import "String";
// Whether libgit2 takes the variable as set, asked the way it asks (git__getenv in its util.c). On Windows the C runtime's
// copy of the environment can differ from the process's, and an empty value counts as unset there: asked for the size,
// Windows says 1 for an empty value (its terminating zero), and libgit2 then reads no characters and moves on to
// core.sshCommand. Elsewhere getenv's empty string counts as set, and libgit2 then runs plain `ssh`.
#if OS == .WINDOWS {
    Ssh_Files :: #import "File_Utilities";
    ssh_kernel32 :: #system_library "kernel32";
    GetEnvironmentVariableA :: (name: *u8, buffer: *u8, size: u32) -> u32 #foreign ssh_kernel32;
    ssh_variable_is_set :: (name: string) -> bool { return GetEnvironmentVariableA(temp_c_string(name), null, 0) > 1; }
} else {
    git2_libc :: #system_library "libc";
    git2_getenv :: (name: *u8) -> *u8 #foreign git2_libc "getenv";
    ssh_variable_is_set :: (name: string) -> bool { return git2_getenv(temp_c_string(name)) != null; }
}

#if OS == .LINUX {
    Files :: #import "File_Utilities";

    CA_FILES :: string.[
        "/etc/ssl/certs/ca-certificates.crt",
        "/etc/pki/tls/certs/ca-bundle.crt",
        "/etc/ssl/ca-bundle.pem",
        "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem",
        "/etc/ssl/cert.pem",
    ];

    // The variable's value in temporary storage, or "" when it isn't set.
    environment_value :: (name: string) -> string {
        value := git2_getenv(temp_c_string(name));
        if !value return "";
        return copy_string(to_string(value),, temp);
    }

    // mbedTLS has no idea where the system keeps its certificates, so libgit2 is told, as OpenSSL would be.
    find_ca_certificates :: () {
        file := environment_value("SSL_CERT_FILE");
        if !file || !Files.file_exists(file) {
            file = "";
            for CA_FILES if Files.file_exists(it) {
                file = it;
                break;
            }
        }
        if file {
            if C.git2_jai_set_ssl_cert_locations(temp_c_string(file), null) == 0 remember_certificate_location(file, is_folder = false);
            return;
        }
        folder := environment_value("SSL_CERT_DIR");
        if !folder || !Files.is_directory(folder) folder = "/etc/ssl/certs";
        if Files.is_directory(folder) && C.git2_jai_set_ssl_cert_locations(null, temp_c_string(folder)) == 0 {
            remember_certificate_location(folder, is_folder = true);
        }
    }
}

remember_certificate_location :: (path: string, is_folder: bool) {
    certificate_is_folder = is_folder;
    count := min(path.count, certificate_buffer.count);
    memcpy(certificate_buffer.data, path.data, count);
    certificate_location = .{ count, certificate_buffer.data };
}

make_error :: (code: s32, what: string) -> Git_Error {
    e := C.git_error_last();
    klass: s32;
    reason := "";
    if e {
        klass = e.klass;
        if e.message reason = to_string(e.message);
    }
    // With nothing recorded, libgit2's message is a static "no error", which would mislead.
    if !reason || klass == 0 reason = "libgit2 gave no reason";
    return .{ cast(Git_Error_Code) code, cast(Git_Error_Class) klass, tprint("git2.%: %", what, reason) };
}

not_open :: (what: string, type: string) -> Git_Error {
    return .{ .INVALID, .INVALID, tprint("git2.%: this % isn't open", what, type) };
}

invalid :: (what: string, reason: string) -> Git_Error {
    return .{ .INVALID, .INVALID, tprint("git2.%: %", what, reason) };
}

c_oid :: (id: *Git_Oid) -> *C.git_oid #expand {
    return cast(*C.git_oid) id;
}

from_c :: (id: *C.git_oid) -> Git_Oid {
    result: Git_Oid;
    if id memcpy(result.bytes.data, id, 20);
    return result;
}

from_c :: (sig: *C.git_signature) -> Git_Signature {
    if !sig return .{};
    return .{ to_string(sig.name), to_string(sig.email), sig.when.time, sig.when.offset };
}

to_c :: (sig: Git_Signature, what: string) -> *C.git_signature, Git_Error {
    out: *C.git_signature;
    code := C.git_signature_new(*out, temp_c_string(sig.name), temp_c_string(sig.email), sig.time, sig.offset_minutes);
    if code < 0 return null, make_error(code, what);
    return out, .{};
}

from_c_entry :: (entry: *C.git_tree_entry) -> Git_Tree_Entry {
    return .{ to_string(C.git_tree_entry_name(entry)), from_c(C.git_tree_entry_id(entry)),
        cast(Git_Object_Type) C.git_tree_entry_type(entry), cast(Git_File_Mode) C.git_tree_entry_filemode(entry) };
}

reference_info :: (ref: *C.git_reference) -> Git_Reference_Info {
    info: Git_Reference_Info;
    info.name = to_string(C.git_reference_name(ref));
    info.shorthand = to_string(C.git_reference_shorthand(ref));
    if C.git_reference_type(ref) == .DIRECT info.target = from_c(C.git_reference_target(ref));
    else info.symbolic_target = to_string(C.git_reference_symbolic_target(ref));
    return info;
}

// `path` with repeated separators made single, as in "/tmp//x" from joining "/tmp/" and "x": libgit2 makes the folders
// of such a path one at a time and takes the empty part for the root, failing with "Read-only file system". A leading
// pair stays, for Windows network paths. In temporary storage.
tidy_path :: (path: string) -> string {
    result := copy_string(path,, temp);
    is_separator :: (c: u8) -> bool {
        return c == #char "/" || c == #char "\\";
    }
    count := 0;
    for i: 0..result.count - 1 {
        if i >= 2 && is_separator(result[i]) && count > 0 && is_separator(result[count - 1]) continue;
        result[count] = result[i];
        count += 1;
    }
    result.count = count;
    return result;
}

c_string_or_null :: (s: string) -> *u8 {
    if !s return null;
    return temp_c_string(s);
}

// A git_strarray of C strings in temporary storage.
to_c :: (strings: [] string) -> C.git_strarray {
    result: C.git_strarray;
    if !strings.count return result;
    pointers := NewArray(strings.count, *u8,, temp);
    for strings pointers[it_index] = temp_c_string(it);
    result.strings = pointers.data;
    result.count = cast(u64) strings.count;
    return result;
}

copy_temporary_string :: (s: string) -> string {
    return copy_string(s,, temp);
}

to_c :: (options: Git_Diff_Options) -> C.git_diff_options {
    opts: C.git_diff_options;
    C.git_diff_options_init(*opts, C.GIT_DIFF_OPTIONS_VERSION);
    opts.context_lines = cast(u32) clamp(options.context_lines, 0, S32_MAX);
    opts.interhunk_lines = cast(u32) clamp(options.interhunk_lines, 0, S32_MAX);
    opts.pathspec = to_c(options.paths);
    flags: u32;
    if options.include_untracked flags |= cast(u32) C.git_diff_option_t.INCLUDE_UNTRACKED | cast(u32) C.git_diff_option_t.RECURSE_UNTRACKED_DIRS;
    if options.show_untracked_content flags |= cast(u32) C.git_diff_option_t.INCLUDE_UNTRACKED | cast(u32) C.git_diff_option_t.RECURSE_UNTRACKED_DIRS | cast(u32) C.git_diff_option_t.SHOW_UNTRACKED_CONTENT;
    if options.ignore_whitespace flags |= cast(u32) C.git_diff_option_t.IGNORE_WHITESPACE;
    if options.reverse flags |= cast(u32) C.git_diff_option_t.REVERSE;
    opts.flags = flags;
    opts.old_prefix = temp_c_string(options.old_prefix);
    opts.new_prefix = temp_c_string(options.new_prefix);
    return opts;
}

finish_diff :: (diff: *Git_Diff, code: s32, options: Git_Diff_Options, what: string) -> Git_Diff, Git_Error {
    if code < 0 return .{}, make_error(code, what);
    if options.find_renames {
        code = C.git_diff_find_similar(diff.handle, null);
        if code < 0 {
            error := make_error(code, what);
            close(diff);
            return .{}, error;
        }
    }
    return diff.*, .{};
}

to_c :: (options: Git_Checkout_Options) -> C.git_checkout_options {
    opts: C.git_checkout_options;
    C.git_checkout_options_init(*opts, C.GIT_CHECKOUT_OPTIONS_VERSION);
    opts.checkout_strategy = cast(u32) options.strategy;
    opts.paths = to_c(options.paths);
    return opts;
}

// What the C callbacks need: the Jai callbacks, the caller's context, and what happened.
Callback_State :: struct {
    callbacks: *Git_Remote_Callbacks;
    caller: *#Context;
    attempts: int;
    cancelled: bool;
    rejected: bool;
    rejected_ref: string;
    rejected_reason: string;
}

set_c_callbacks :: (c: *C.git_remote_callbacks, state: *Callback_State) {
    c.payload = state;
    if state.callbacks.progress_call c.transfer_progress = progress_thunk;
    if state.callbacks.credentials_call c.credentials = credentials_thunk;
}

// A failure, or the progress callback's cancellation, as an error.
// Whether libgit2 would take `url` to its SSH transport, by transport_find_fn's rules in libgit2's transport.c: the
// prefixes, ignoring case, and then anything else with a colon, except that Windows first takes a folder that exists.
is_ssh_url :: (url: string) -> bool {
    for string.["ssh://", "ssh+git://", "git+ssh://"] if Ssh_String.begins_with_nocase(url, it) return true;
    for string.["http://", "https://", "git://", "file://"] if Ssh_String.begins_with_nocase(url, it) return false;
    if !Ssh_String.contains(url, ":") return false;
    #if OS == .WINDOWS {
        is_folder, exists := Ssh_Files.is_directory(url);
        if exists && is_folder return false;
    }
    return true;
}

// libgit2 runs what `core.sshCommand` names, and the repository's own files can say that (the README's "SSH" shows how
// that runs a script of the repository's), so a folder from someone else could run code just by being fetched. libgit2's
// one other source, the environment, wins over configuration, so with one of those set this is never read.
refuse_repository_ssh_command :: (remote: *C.git_remote, url: string, what: string) -> Git_Error {
    if !is_ssh_url(url) return .{};
    if ssh_variable_is_set("GIT_SSH_COMMAND") || ssh_variable_is_set("GIT_SSH") return .{};
    repo := C.git_remote_owner(remote);
    if !repo return .{};
    config: *C.git_config;
    if C.git_repository_config_snapshot(*config, repo) < 0 return .{};
    defer C.git_config_free(config);
    entry: *C.git_config_entry;
    if C.git_config_get_entry(*entry, config, "core.sshCommand") < 0 return .{};
    defer C.git_config_entry_free(entry);
    if (entry.level != .LEVEL_LOCAL && entry.level != .LEVEL_WORKTREE) || !entry.value || !entry.value[0] return .{};
    return .{ .INVALID, .SSH, tprint("git2.%: refusing to run \"%\": the repository's own configuration says core.sshCommand, which would let a repository's files run a program. If you trust it, set GIT_SSH_COMMAND or GIT_SSH in the environment, or core.sshCommand in your global configuration, and remove this one", what, to_string(entry.value)) };
}

// libgit2's reasons for a failed `ssh` say little: this adds where to look.
ssh_error :: (error: Git_Error, url: string) -> Git_Error {
    if error.code == .USER || !is_ssh_url(url) return error;
    result := error;
    if error.error_class == .SSH || Ssh_String.contains(error.message, "libgit2 gave no reason") {
        // On Windows, libgit2 records no reason for not finding the program.
        result.error_class = .SSH;
        if ssh_variable_is_set("GIT_SSH_COMMAND") || ssh_variable_is_set("GIT_SSH") {
            result.message = tprint("%: couldn't run the `ssh` program that GIT_SSH_COMMAND or GIT_SSH names (GIT_SSH_COMMAND wins). Check that it exists; on Windows it must be one program's name, with no arguments", error.message);
        } else {
            result.message = tprint("%: SSH remotes need the `ssh` program (OpenSSH) on the PATH, or GIT_SSH_COMMAND or GIT_SSH naming one. A core.sshCommand must be one program's name, with no arguments", error.message);
        }
    } else if error.code == .EOF {
        result.message = tprint("%: `ssh` ended before the server answered. Its own reason (an unknown host key, a refused login, no such repository) went to this program's standard error", error.message);
    }
    return result;
}

callback_error :: (code: s32, state: *Callback_State, what: string) -> Git_Error {
    if state.cancelled return .{ .USER, .CALLBACK, tprint("git2.%: cancelled by the progress callback", what) };
    return make_error(code, what);
}

progress_thunk :: (stats: *C.git_indexer_progress, payload: *void) -> s32 #c_call {
    state := cast(*Callback_State) payload;
    keep_going := true;
    push_context state.caller.* {
        p := Git_Transfer_Progress.{
            total_objects = stats.total_objects, indexed_objects = stats.indexed_objects,
            received_objects = stats.received_objects, local_objects = stats.local_objects,
            total_deltas = stats.total_deltas, indexed_deltas = stats.indexed_deltas,
            received_bytes = cast(int) stats.received_bytes,
        };
        cb := state.callbacks;
        keep_going = cb.progress_call(cb.progress_proc, cb.progress_user, p);
        if !keep_going state.cancelled = true;
    }
    return ifx keep_going then 0 else cast(s32) Git_Error_Code.USER;
}

credentials_thunk :: (out: **C.git_credential, url: *u8, username_from_url: *u8, allowed_types: u32, payload: *void) -> s32 #c_call {
    state := cast(*Callback_State) payload;
    result: s32 = cast(s32) Git_Error_Code.PASSTHROUGH;
    push_context state.caller.* {
        state.attempts += 1;
        request := Git_Credential_Request.{ to_string(url), to_string(username_from_url), cast(Git_Credential_Types) allowed_types, state.attempts };
        cb := state.callbacks;
        answer := cb.credentials_call(cb.credentials_proc, cb.credentials_user, request);
        if answer.kind == .USER_PASS {
            result = C.git_credential_userpass_plaintext_new(out, temp_c_string(answer.username), temp_c_string(answer.password));
        } else if answer.kind == .DEFAULT {
            result = C.git_credential_default_new(out);
        }
    }
    return result;
}

// libgit2 reports a remote's refusal of one reference here, not in push's result.
push_update_reference_thunk :: (refname: *u8, status: *u8, payload: *void) -> s32 #c_call {
    state := cast(*Callback_State) payload;
    if status && !state.rejected {
        push_context state.caller.* {
            state.rejected = true;
            state.rejected_ref = copy_temporary_string(to_string(refname));
            state.rejected_reason = copy_temporary_string(to_string(status));
        }
    }
    return 0;
}

// The commit the branch or reference `name` (as `git` takes it: "topic", "origin/main", "refs/heads/topic") is on.
branch_commit :: (repo: Git_Repository, name: string, what: string) -> Git_Oid, Git_Error {
    if !repo.handle return .{}, not_open(what, "Git_Repository");
    ref: *C.git_reference;
    code := C.git_reference_dwim(*ref, repo.handle, temp_c_string(name));
    if code < 0 return .{}, make_error(code, what);
    defer C.git_reference_free(ref);
    resolved: *C.git_reference;
    code = C.git_reference_resolve(*resolved, ref);
    if code < 0 return .{}, make_error(code, what);
    defer C.git_reference_free(resolved);
    return from_c(C.git_reference_target(resolved)), .{};
}

merge_annotated :: (repo: Git_Repository, head: *C.git_annotated_commit, options: Git_Merge_Options) -> Git_Error {
    opts := to_c(options);
    checkout := to_c_checkout(options);
    heads := head;
    code := C.git_merge(repo.handle, *heads, 1, *opts, *checkout);
    if code < 0 return make_error(code, "merge");
    return .{};
}

to_c :: (options: Git_Merge_Options) -> C.git_merge_options {
    opts: C.git_merge_options;
    C.git_merge_options_init(*opts, C.GIT_MERGE_OPTIONS_VERSION);
    flags: u32;
    if options.find_renames flags |= cast(u32) C.git_merge_flag_t.FIND_RENAMES;
    if options.fail_on_conflict flags |= cast(u32) C.git_merge_flag_t.FAIL_ON_CONFLICT;
    opts.flags = flags;
    opts.file_favor = cast(C.git_merge_file_favor_t) options.favor;
    file_flags: u32;
    if options.conflict_style == .MERGE file_flags |= cast(u32) C.git_merge_file_flag_t.STYLE_MERGE;
    if options.conflict_style == .DIFF3 file_flags |= cast(u32) C.git_merge_file_flag_t.STYLE_DIFF3;
    if options.conflict_style == .ZDIFF3 file_flags |= cast(u32) C.git_merge_file_flag_t.STYLE_ZDIFF3;
    if options.ignore_whitespace file_flags |= cast(u32) C.git_merge_file_flag_t.IGNORE_WHITESPACE;
    opts.file_flags = file_flags;
    return opts;
}

// The checkout half of a merge's options: checkout writes the conflicted files, so it needs the conflict style too.
to_c_checkout :: (options: Git_Merge_Options) -> C.git_checkout_options {
    opts := to_c(options.checkout);
    if options.conflict_style == .MERGE opts.checkout_strategy |= cast(u32) C.git_checkout_strategy_t.CONFLICT_STYLE_MERGE;
    if options.conflict_style == .DIFF3 opts.checkout_strategy |= cast(u32) C.git_checkout_strategy_t.CONFLICT_STYLE_DIFF3;
    if options.conflict_style == .ZDIFF3 opts.checkout_strategy |= cast(u32) C.git_checkout_strategy_t.CONFLICT_STYLE_ZDIFF3;
    return opts;
}

to_c :: (options: Git_Rebase_Options) -> C.git_rebase_options {
    opts: C.git_rebase_options;
    C.git_rebase_options_init(*opts, C.GIT_REBASE_OPTIONS_VERSION);
    opts.merge_options = to_c(options.merge);
    opts.checkout_options = to_c_checkout(options.merge);
    return opts;
}

to_c :: (options: Git_Stash_Apply_Options) -> C.git_stash_apply_options {
    opts: C.git_stash_apply_options;
    C.git_stash_apply_options_init(*opts, C.GIT_STASH_APPLY_OPTIONS_VERSION);
    if options.reinstate_index opts.flags |= cast(u32) C.git_stash_apply_flags.REINSTATE_INDEX;
    opts.checkout_options = to_c(options.checkout);
    return opts;
}

// An index entry as a value, or a zero one for null.
from_c :: (e: *C.git_index_entry) -> Git_Index_Entry {
    if !e return .{};
    return .{ path = to_string(e.path), id = from_c(*e.id), mode = cast(Git_File_Mode) e.mode, file_size = e.file_size,
        stage = (e.flags & C.GIT_INDEX_ENTRY_STAGEMASK) >> C.GIT_INDEX_ENTRY_STAGESHIFT };
}

// A view of a git_buf's bytes, which go when it's disposed.
from_c :: (buf: C.git_buf) -> string {
    text: string;
    text.data = buf.ptr;
    text.count = cast(int) buf.size;
    return text;
}

from_c :: (hunk: *C.git_blame_hunk) -> Git_Blame_Hunk {
    return .{
        start_line = cast(int) hunk.final_start_line_number,
        line_count = cast(int) hunk.lines_in_hunk,
        commit_id = from_c(*hunk.final_commit_id),
        author = from_c(hunk.final_signature),
        committer = from_c(hunk.final_committer),
        original_path = to_string(hunk.orig_path),
        original_start_line = cast(int) hunk.orig_start_line_number,
        is_boundary = hunk.boundary != 0,
    };
}

open_level :: (parent: *C.git_config, level: Git_Config_Level, what: string) -> Git_Config, Git_Error {
    config: Git_Config;
    code := C.git_config_open_level(*config.handle, parent, cast(C.git_config_level_t) level);
    if code < 0 return .{}, make_error(code, what);
    return config, .{};
}

checkout_object :: (repo: Git_Repository, id: Git_Oid, options: Git_Checkout_Options, what: string) -> Git_Error {
    object: *C.git_object;
    code := C.git_object_lookup(*object, repo.handle, c_oid(*id), .ANY);
    if code < 0 return make_error(code, what);
    defer C.git_object_free(object);
    opts := to_c(options);
    code = C.git_checkout_tree(repo.handle, object, *opts);
    if code < 0 return make_error(code, what);
    return .{};
}
