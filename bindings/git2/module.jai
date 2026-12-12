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
#load "raw.jai";
#import "File";
#import "File_Utilities";
#import "Hash_Table";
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
    flags: u32 = ifx search_parents then cast(u32) 0 else cast(u32) C.git_repository_open_flag_t.NO_SEARCH;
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

// Who `git commit` would say is committing, now: the author and committer from `GIT_AUTHOR_NAME`, `GIT_COMMITTER_EMAIL`
// and their kin in the environment, else `user.name` and `user.email` in the repository's configuration. Strings in
// temporary storage. Fails with `.NOT_FOUND` where no name is set.
default_signature :: (repo: Git_Repository) -> author: Git_Signature, committer: Git_Signature, Git_Error {
    if !repo.handle return .{}, .{}, not_open("default_signature", "Git_Repository");
    author_c, committer_c: *C.git_signature;
    code := C.git_signature_default_from_env(*author_c, *committer_c, repo.handle);
    if code < 0 return .{}, .{}, make_error(code, "default_signature");
    defer C.git_signature_free(author_c);
    defer C.git_signature_free(committer_c);
    a, c := from_c(author_c), from_c(committer_c);
    a.name, a.email = copy_temporary_string(a.name), copy_temporary_string(a.email);
    c.name, c.email = copy_temporary_string(c.name), copy_temporary_string(c.email);
    return a, c, .{};
}

// Tidies a message as `git commit` does before storing it: strips trailing whitespace and extra blank lines, ends it
// with a newline, and with `strip_comments` drops lines starting with `comment_char`. Pass [merge_message] through it
// with `strip_comments`, or its "#Conflicts:" lines go into the commit. In temporary storage.
clean_message :: (message: string, strip_comments := false, comment_char := #char "#") -> string, Git_Error {
    ensure_initialized();
    buf: C.git_buf;
    code := C.git_message_prettify(*buf, temp_c_string(message), xx strip_comments, cast(u8) comment_char);
    if code < 0 return "", make_error(code, "clean_message");
    defer C.git_buf_dispose(*buf);
    return copy_temporary_string(from_c(buf)), .{};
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

// The message after its subject and the blank lines below it, as `git log --format=%b` shows it, without whitespace at
// the very end: "" for a one-line message. The subject runs to the first blank line, and a line of only spaces or a
// CR counts as blank. The first line's indent is kept. Borrowed from the commit.
//
// libgit2's `git_commit_body` isn't used here: it wants exactly "\n\n" after the subject, and strips that indent.
body :: (commit: Git_Commit) -> string {
    if !commit.handle return "";
    text := to_string(C.git_commit_message(commit.handle));
    is_space :: (c: u8) -> bool {
        return c == #char " " || c == #char "\t" || c == #char "\n" || c == #char "\r" || c == 11 || c == 12;
    }
    // The line at `at`: where the next one starts, and whether it's blank.
    next_line :: (text: string, at: int) -> next: int, blank: bool {
        i := at;
        blank := true;
        while i < text.count && text[i] != #char "\n" {
            if !is_space(text[i]) blank = false;
            i += 1;
        }
        return ifx i < text.count then i + 1 else i, blank;
    }
    at := 0;
    // Blank lines before the subject, then the subject, then blank lines.
    while at < text.count {
        next, blank := next_line(text, at);
        if !blank break;
        at = next;
    }
    while at < text.count {
        next, blank := next_line(text, at);
        if blank break;
        at = next;
    }
    while at < text.count {
        next, blank := next_line(text, at);
        if !blank break;
        at = next;
    }
    end := text.count;
    while end > at && is_space(text[end - 1]) end -= 1;
    result: string;
    result.data = text.data + at;
    result.count = end - at;
    return result;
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

// The commit `id` comes down to: itself for a commit, what it points to for an annotated tag, following tags of tags.
// A reference's or a branch's `target` for a tag is the tag's own ID, so this is how to compare a tag with a commit.
// Fails with `.NOT_FOUND` for a tree or blob, or a tag of one, and for no such object.
peel_to_commit :: (repo: Git_Repository, id: Git_Oid) -> Git_Oid, Git_Error {
    if !repo.handle return .{}, not_open("peel_to_commit", "Git_Repository");
    object: *C.git_object;
    code := C.git_object_lookup(*object, repo.handle, c_oid(*id), .ANY);
    if code < 0 return .{}, make_error(code, "peel_to_commit");
    defer C.git_object_free(object);
    peeled: *C.git_object;
    code = C.git_object_peel(*peeled, object, .COMMIT);
    if code < 0 {
        if code == cast(s32) Git_Error_Code.INVALID_SPEC || code == cast(s32) Git_Error_Code.PEEL code = cast(s32) Git_Error_Code.NOT_FOUND;
        return .{}, make_error(code, "peel_to_commit");
    }
    defer C.git_object_free(peeled);
    return from_c(C.git_object_id(peeled)), .{};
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

// Makes the local branch `name` (such as "topic") at the commit `target`, or the commit a tag `target` points to.
// Fails with `.EXISTS` if there's one, unless `force`, which moves it, though never the branch HEAD is on. A name
// starting "refs/" is refused with `.INVALID`: `git` and libgit2 would make "refs/heads/refs/heads/topic".
create_branch :: (repo: Git_Repository, name: string, target: Git_Oid, force := false) -> Git_Error {
    if !repo.handle return not_open("create_branch", "Git_Repository");
    if has_prefix(name, "refs/") return invalid("create_branch", tprint("'%' is a reference's full name: give the branch's name alone", name));
    commit_id, peel_error := peel_to_commit(repo, target);
    if peel_error.code != .OK {
        peel_error.message = tprint("git2.create_branch: %", peel_error.message);
        return peel_error;
    }
    commit: *C.git_commit;
    code := C.git_commit_lookup(*commit, repo.handle, c_oid(*commit_id));
    if code < 0 return make_error(code, "create_branch");
    defer C.git_commit_free(commit);
    ref: *C.git_reference;
    code = C.git_branch_create(*ref, repo.handle, temp_c_string(name), commit, xx force);
    if code < 0 return make_error(code, "create_branch");
    C.git_reference_free(ref);
    return .{};
}

// Deletes the local branch `name`, given either way. Fails for the branch HEAD is on.
delete_branch :: (repo: Git_Repository, name: string) -> Git_Error {
    if !repo.handle return not_open("delete_branch", "Git_Repository");
    ref: *C.git_reference;
    code := C.git_branch_lookup(*ref, repo.handle, temp_c_string(local_branch_name(name)), .LOCAL);
    if code < 0 return make_error(code, "delete_branch");
    defer C.git_reference_free(ref);
    code = C.git_branch_delete(ref);
    if code < 0 return make_error(code, "delete_branch");
    return .{};
}

// Renames the local branch `name`, given as "topic" or "refs/heads/topic", to `new_name`, moving its configuration
// (upstream and such) with it, and HEAD if it's on it. Fails with `.EXISTS` if `new_name` exists, unless `force`, and
// even with `force` if `new_name` is checked out here or in a linked worktree, as `git branch -M` refuses: libgit2 would
// move that branch under its working tree. Names `git` wouldn't take, such as "HEAD" and "-x", fail with `.INVALID`.
rename_branch :: (repo: Git_Repository, name: string, new_name: string, force := false) -> Git_Error {
    if !repo.handle return not_open("rename_branch", "Git_Repository");
    if has_prefix(new_name, "refs/") return invalid("rename_branch", tprint("'%' is a reference's full name: give the branch's name alone", new_name));
    valid: s32;
    if C.git_branch_name_is_valid(*valid, temp_c_string(new_name)) < 0 || !valid {
        return invalid("rename_branch", tprint("'%' isn't a valid branch name", new_name));
    }
    existing: *C.git_reference;
    if C.git_branch_lookup(*existing, repo.handle, temp_c_string(new_name), .LOCAL) == 0 {
        defer C.git_reference_free(existing);
        if local_branch_name(name) != new_name && C.git_branch_is_checked_out(existing) == 1 {
            return .{ .EXISTS, .REFERENCE, tprint("git2.rename_branch: can't replace '%': it's checked out", new_name) };
        }
    }
    ref: *C.git_reference;
    code := C.git_branch_lookup(*ref, repo.handle, temp_c_string(local_branch_name(name)), .LOCAL);
    if code < 0 return make_error(code, "rename_branch");
    defer C.git_reference_free(ref);
    moved: *C.git_reference;
    code = C.git_branch_move(*moved, ref, temp_c_string(new_name), xx force);
    if code < 0 return make_error(code, "rename_branch");
    C.git_reference_free(moved);
    return .{};
}

// The remote-tracking branch the local branch `name` follows (given as "main" or "refs/heads/main", so [head_branch]'s
// answer works): its full name, such as "refs/remotes/origin/main", in temporary storage, and the commit it's on. Fails
// with `.NOT_FOUND` if there's none set, or it's gone.
//
// ```jai,no_run
// repo := open_repository(".", search_parents = true);
// defer close(*repo);
// upstream, target, error := branch_upstream(repo, head_branch(repo));
// if error.code == .OK {
//     ahead, behind := ahead_behind(repo, head_id(repo), target);
//     print("% +% -%\n", upstream, ahead, behind);
// }
// ```
branch_upstream :: (repo: Git_Repository, name: string) -> upstream: string, target: Git_Oid, Git_Error {
    if !repo.handle return "", .{}, not_open("branch_upstream", "Git_Repository");
    ref: *C.git_reference;
    code := C.git_branch_lookup(*ref, repo.handle, temp_c_string(local_branch_name(name)), .LOCAL);
    if code < 0 return "", .{}, make_error(code, "branch_upstream");
    defer C.git_reference_free(ref);
    upstream: *C.git_reference;
    code = C.git_branch_upstream(*upstream, ref);
    if code < 0 return "", .{}, make_error(code, "branch_upstream");
    defer C.git_reference_free(upstream);
    info := reference_info(upstream);
    return copy_temporary_string(info.name), info.target, .{};
}

// Makes the local branch `name` follow `upstream`, a remote-tracking branch given as "origin/main", as
// `git branch --set-upstream-to` does. An empty `upstream` stops it following anything. Fails with `.NOT_FOUND` if
// either isn't there.
set_branch_upstream :: (repo: Git_Repository, name: string, upstream: string) -> Git_Error {
    if !repo.handle return not_open("set_branch_upstream", "Git_Repository");
    ref: *C.git_reference;
    code := C.git_branch_lookup(*ref, repo.handle, temp_c_string(local_branch_name(name)), .LOCAL);
    if code < 0 return make_error(code, "set_branch_upstream");
    defer C.git_reference_free(ref);
    code = C.git_branch_set_upstream(ref, c_string_or_null(upstream));
    if code < 0 return make_error(code, "set_branch_upstream");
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

// How many commits `local` has that `upstream` doesn't, and the other way round: the ⇡2 ⇣1 of a prompt, as
// `git rev-list --left-right --count local...upstream` counts them. Either may be a tag, which comes down to its commit.
ahead_behind :: (repo: Git_Repository, local: Git_Oid, upstream: Git_Oid) -> ahead: int, behind: int, Git_Error {
    if !repo.handle return 0, 0, not_open("ahead_behind", "Git_Repository");
    // libgit2 counts a tag's ID as a commit it can't find, giving 0 and 0 with no error.
    local_commit, local_error := peel_to_commit(repo, local);
    if local_error.code != .OK return 0, 0, local_error;
    upstream_commit, upstream_error := peel_to_commit(repo, upstream);
    if upstream_error.code != .OK return 0, 0, upstream_error;
    ahead, behind: u64;
    code := C.git_graph_ahead_behind(*ahead, *behind, repo.handle, c_oid(*local_commit), c_oid(*upstream_commit));
    if code < 0 return 0, 0, make_error(code, "ahead_behind");
    return cast(int) ahead, cast(int) behind, .{};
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

// Adds every reference whose name matches `glob` and their histories to the walk, as `git log --glob` does: "refs/heads"
// or "refs/heads/*" for all local branches, "refs/*" for `git log --all`. References that don't come down to a commit,
// such as a tag of a blob, are left out, and annotated tags are followed.
push_glob :: (walk: *Git_Revwalk, glob: string) -> Git_Error {
    if !walk.handle return not_open("push_glob", "Git_Revwalk");
    code := C.git_revwalk_push_glob(walk.handle, temp_c_string(glob));
    if code < 0 return make_error(code, "push_glob");
    return .{};
}

// Leaves the histories of every reference matching `glob` out of the walk, as `git log --not --glob` does.
hide_glob :: (walk: *Git_Revwalk, glob: string) -> Git_Error {
    if !walk.handle return not_open("hide_glob", "Git_Revwalk");
    code := C.git_revwalk_hide_glob(walk.handle, temp_c_string(glob));
    if code < 0 return make_error(code, "hide_glob");
    return .{};
}

// Adds a two-dot range to the walk, as `git log main..topic` does: what `topic` has that `main` doesn't. A range of
// three dots fails with `.INVALID_SPEC`.
push_range :: (walk: *Git_Revwalk, range: string) -> Git_Error {
    if !walk.handle return not_open("push_range", "Git_Revwalk");
    code := C.git_revwalk_push_range(walk.handle, temp_c_string(range));
    if code < 0 return make_error(code, "push_range");
    return .{};
}

// Follows only each commit's first parent from here on, as `git log --first-parent` does. Call it before walking.
first_parent_only :: (walk: *Git_Revwalk) -> Git_Error {
    if !walk.handle return not_open("first_parent_only", "Git_Revwalk");
    code := C.git_revwalk_simplify_first_parent(walk.handle);
    if code < 0 return make_error(code, "first_parent_only");
    return .{};
}

// A walk's commits, for `for`. See [commits].
Git_Revwalk_Commits :: struct {
    walk: *Git_Revwalk;
}

// Goes through the walk's commits: `for id: commits(*walk)`, each `it` a commit's [Git_Oid]. Walking empties the
// walk: [push] again to go through once more. A failure ends the loop early and is stored in `walk.error`, which is
// cleared when the loop starts.
//
// libgit2 can't limit a walk to a path. To come close to `git log -- <path>`, keep a commit where the path differs from
// every parent, or from nothing at a root, as below. `git log` also follows only a merge's unchanged parent, so it leaves
// out side branches that merge discarded: for `Makefile` in git/git this finds 3,549 commits where `git log` lists 3,301.
//
// ```jai,no_run
// path_id :: (repo: Git_Repository, commit: Git_Commit, path: string) -> Git_Oid {
//     tree := lookup_tree(repo, tree_id(commit));
//     defer close(*tree);
//     entry := entry_by_path(tree, path);  // A null ID where it's not there.
//     return entry.id;
// }
// repo := open_repository(".");
// defer close(*repo);
// walk := open_revwalk(repo);
// defer close(*walk);
// push_head(*walk);
// for id: commits(*walk) {
//     commit := lookup_commit(repo, id);
//     defer close(*commit);
//     here := path_id(repo, commit, "Makefile");
//     changed := !is_zero(here) || parent_count(commit) > 0;
//     for i: 0..parent_count(commit) - 1 {
//         parent := lookup_commit(repo, parent_id(commit, i));
//         defer close(*parent);
//         if path_id(repo, parent, "Makefile") == here changed = false;
//     }
//     if changed print("%\n", to_hex(id));
//     reset_temporary_storage();
// }
// ```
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

// Stages the working tree's file at `path`, relative to the top of the working tree with "/" between folders: its
// content becomes a blob. Fails with `.NOT_FOUND` if the file is gone (stage a deletion with [remove_path]) and in a
// bare repository. Unlike `git add`, it stages an ignored file too: ask [is_ignored] first to refuse those.
add_path :: (index: *Git_Index, path: string) -> Git_Error {
    if !index.handle return not_open("add_path", "Git_Index");
    code := C.git_index_add_bypath(index.handle, temp_c_string(path));
    if code < 0 return make_error(code, "add_path");
    check_again_if_recent(C.git_index_get_bypath(index.handle, temp_c_string(path), 0), recent_since());
    return .{};
}

// Stages every file in the working tree matching the patterns in `paths` (all of them, by default), as `git add -A`
// does: new and changed files, leaving out ignored ones, and removing files deleted from the working tree.
add_all :: (index: *Git_Index, paths: [] string = .[]) -> Git_Error {
    if !index.handle return not_open("add_all", "Git_Index");
    strings := to_c(paths);
    code := C.git_index_add_all(index.handle, *strings, 0, null, null);
    if code < 0 return make_error(code, "add_all");
    since := recent_since();
    for i: 0..cast(int) C.git_index_entrycount(index.handle) - 1 check_again_if_recent(C.git_index_get_byindex(index.handle, cast(u64) i), since);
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

// Takes the file at `path` out of the index, as `git rm --cached` does, which stages its deletion. Nothing happens,
// and it succeeds, if it isn't there. To unstage a change and keep the file tracked, see [unstage].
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
    look_at_recent_files(index.handle);
    code := C.git_index_read_tree(index.handle, tree.handle);
    if code < 0 return make_error(code, "read_tree");
    return .{};
}

// Loads the index again from disk, for a program that keeps a repository open while something else (`git`, another
// process) may change it. Every [Git_Index] of a repository is one object, which libgit2 doesn't reload by itself: a
// stale one shows the wrong entries, and makes [start_rebase] see changes that aren't there. It loads only if the file
// changed, unless `force`; either way, changes not yet [write]ten are lost when it loads.
read :: (index: *Git_Index, force := false) -> Git_Error {
    if !index.handle return not_open("read", "Git_Index");
    code := C.git_index_read(index.handle, xx force);
    if code < 0 return make_error(code, "read");
    return .{};
}

// Saves the index to disk, so `git` and later opens see it. A file edited since [add_path] or [add_all] shows as modified.
write :: (index: *Git_Index) -> Git_Error {
    if !index.handle return not_open("write", "Git_Index");
    look_at_recent_files(index.handle);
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

// Whether `.gitignore` and its kin ignore `path`, relative to the top of the working tree, which needn't exist, as
// `git check-ignore --no-index` answers: a nested `.gitignore` beats its parents, then `.git/info/exclude`, then
// `core.excludesFile`, the last matching line of a file wins, and nothing can be re-included under an ignored folder. A
// folder's rules need its trailing "/" here ("build/") if it doesn't exist. A file already tracked can still match: this
// looks at the rules alone. A bare repository has no rules of this kind.
//
// This reads the rules itself: libgit2's `git_ignore_path_is_ignored` lets the parent's rule win over a nested one, and
// it has no way to ask about one level. A link isn't followed: a link to a folder isn't a folder, and rules beyond it aren't read.
is_ignored :: (repo: Git_Repository, path: string) -> bool, Git_Error {
    if !repo.handle return false, not_open("is_ignored", "Git_Repository");
    if is_bare(repo) return false, .{};
    ignored, error := rules_ignore(repo, path);
    return ignored, error;
}

// What [status] includes.
Git_Status_Options :: struct {
    include_untracked := true; // New files, not staged.
    recurse_untracked := true; // List the files inside a new folder, not only the folder.
    include_ignored := false;
    find_renames := false; // Pair deleted and new files with similar content as renames.
    paths: [] string; // Only these paths or patterns, as `git status -- <paths>`; all, if empty.
}

// One changed file, as [status] gives it. Paths come from `context.allocator`, freed by [free_status].
Git_Status_Entry :: struct {
    path: string;
    status: Git_Status;
    old_path: string; // Where a renamed file (`.INDEX_RENAMED`, `.WT_RENAMED`) was; "" for any other.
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
    if options.find_renames flags |= (cast(u32) C.git_status_opt_t.RENAMES_HEAD_TO_INDEX) | (cast(u32) C.git_status_opt_t.RENAMES_INDEX_TO_WORKDIR);
    opts.flags = flags;
    opts.pathspec = to_c(options.paths);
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
        status_flags := cast(Git_Status) e.status;
        old_path := "";
        if status_flags & .INDEX_RENAMED && e.head_to_index old_path = copy_string(to_string(e.head_to_index.old_file.path));
        else if status_flags & .WT_RENAMED && e.index_to_workdir old_path = copy_string(to_string(e.index_to_workdir.old_file.path));
        array_add(*result, .{ copy_string(path), status_flags, old_path });
    }
    return result, .{};
}

// Frees what [status] returned, under the allocator the list was made with, and empties it. Safe twice.
free_status :: (entries: *[..] Git_Status_Entry) {
    if entries.allocator.proc {
        push_allocator(entries.allocator);
        for entries.* {
            free(it.path);
            if it.old_path free(it.old_path);
        }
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

// Whether a file in a diff is binary. libgit2 finds out by reading the file, which a diff alone doesn't do, so it's
// `.UNKNOWN` until something has read it: [open_patch] (which [is_binary] on the patch then answers), [patch_text],
// [diff_stats] or `find_renames`, for the files those looked at.
Git_Binary_State :: enum u8 {
    UNKNOWN;
    TEXT;
    BINARY;
}

// One file's change in a diff. Paths are borrowed from the diff until it's closed. An ID is the null ID where that
// side has no file, and also for a working-tree file whose ID wasn't worked out. A mode is `.UNREADABLE`, libgit2's 0,
// where that side has no file.
Git_Diff_Delta :: struct {
    status: Git_Delta_Status;
    old_path: string;
    new_path: string;
    old_id: Git_Oid;
    new_id: Git_Oid;
    old_mode: Git_File_Mode;
    new_mode: Git_File_Mode;
    similarity: int; // 0 to 100, for renames and copies.
    binary: Git_Binary_State;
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
        it = from_c(d);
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

// ---- One file's changes, hunk by hunk ------------------------------------------------------------------------------

// One file's changes in a diff, in hunks and lines: what a program showing or staging parts of a change needs, without
// parsing [patch_text]. From [open_patch] or [diff_text]. Release it with [close].
Git_Patch :: struct {
    handle: *C.git_patch;
}

// Reads the file at `index` in the diff, 0 up to [delta_count], and works out its changes. The patch doesn't need the
// diff kept open. A binary file gives a patch with no hunks (see [is_binary]), and so does an unchanged one.
//
// ```jai,no_run
// repo := open_repository(".");
// defer close(*repo);
// diff := diff_index_to_workdir(repo);
// defer close(*diff);
// for 0..delta_count(diff) - 1 {
//     patch := open_patch(diff, it);
//     defer close(*patch);
//     print("%\n", delta(patch).new_path);
//     for hunk: hunks(patch) {
//         print("%", hunk.header);
//         for line: lines(patch, it_index) { origin := cast(u8) line.origin; print("%1%2", to_string(*origin, 1), line.content); }
//     }
// }
// ```
open_patch :: (diff: Git_Diff, index: int) -> Git_Patch, Git_Error {
    if !diff.handle return .{}, not_open("open_patch", "Git_Diff");
    if index < 0 || index >= delta_count(diff) return .{}, invalid("open_patch", tprint("no file % in a diff of %", index, delta_count(diff)));
    patch: Git_Patch;
    code := C.git_patch_from_diff(*patch.handle, diff.handle, cast(u64) index);
    if code < 0 return .{}, make_error(code, "open_patch");
    return patch, .{};
} @Opens

// The changes from the text `old` to the text `new`, with no repository: what `git diff --no-index` shows. The paths
// only name the two sides in [patch_text]. Both texts are borrowed until the patch is closed.
//
// ```jai
// patch, error := diff_text("one\ntwo\n", "one\n2\n");
// defer close(*patch);
// assert(error.code == .OK);
// for hunks(patch) assert(it.old_start == 1 && it.old_lines == 2 && it.new_lines == 2);
// ```
diff_text :: (old: string, new: string, old_path := "", new_path := "", options := Git_Diff_Options.{}) -> Git_Patch, Git_Error {
    ensure_initialized();
    opts := to_c(options);
    patch: Git_Patch;
    code := C.git_patch_from_buffers(*patch.handle, old.data, cast(u64) old.count, c_string_or_null(old_path),
        new.data, cast(u64) new.count, c_string_or_null(new_path), *opts);
    if code < 0 return .{}, make_error(code, "diff_text");
    return patch, .{};
} @Opens

// Frees the patch and zeroes it. Safe twice, and on a zero or failed value.
close :: (patch: *Git_Patch) {
    if patch.handle C.git_patch_free(patch.handle);
    patch.* = .{};
}

// Which file the patch is about. Its paths are borrowed from the patch.
delta :: (patch: Git_Patch) -> Git_Diff_Delta {
    if !patch.handle return .{};
    d := C.git_patch_get_delta(patch.handle);
    if !d return .{};
    return from_c(d);
} @UseResult

// Whether the file is binary, as `git diff` decides: a zero byte near the start, or `.gitattributes`.
is_binary :: (patch: Git_Patch) -> bool {
    return delta(patch).binary == .BINARY;
} @UseResult

// How many lines the patch adds and deletes, as `git diff --numstat` counts them.
line_stats :: (patch: Git_Patch) -> insertions: int, deletions: int {
    if !patch.handle return 0, 0;
    context_lines, added, deleted: u64;
    C.git_patch_line_stats(*context_lines, *added, *deleted, patch.handle);
    return cast(int) added, cast(int) deleted;
}

// The patch as text, as [patch_text] gives a whole diff, from `context.allocator`.
patch_text :: (patch: Git_Patch) -> string, Git_Error {
    if !patch.handle return "", not_open("patch_text", "Git_Patch");
    buf: C.git_buf;
    code := C.git_patch_to_buf(*buf, patch.handle);
    if code < 0 return "", make_error(code, "patch_text");
    defer C.git_buf_dispose(*buf);
    return copy_string(from_c(buf)), .{};
}

// One hunk of a patch. `header` is the "@@ -1,2 +1,2 @@ ..." line with its line ending, borrowed from the patch.
Git_Patch_Hunk :: struct {
    old_start: int;
    old_lines: int;
    new_start: int;
    new_lines: int;
    header: string;
    line_count: int; // How many lines [lines] gives for it.
}

// What a line of a hunk is: its first character in a patch, and the three markers for a missing newline at the end.
Git_Line_Origin :: enum u8 {
    CONTEXT :: #char " ";
    ADDITION :: #char "+";
    DELETION :: #char "-";
    CONTEXT_EOFNL :: #char "="; // Neither side ends with a newline.
    ADD_EOFNL :: #char ">"; // The old side has no newline at the end; the new side does.
    DEL_EOFNL :: #char "<"; // The new side has no newline at the end; the old side does.
}

// One line of a hunk. `old_line` and `new_line` count from 1, and are -1 on the side the line isn't on. `content` is
// the line with its line ending, without the origin character, borrowed from the patch.
Git_Patch_Line :: struct {
    origin: Git_Line_Origin;
    old_line: int;
    new_line: int;
    content: string;
}

// The hunks of a patch, for `for`. See [hunks].
Git_Patch_Hunks :: struct {
    patch: Git_Patch;
}

// Goes through a patch's hunks: `for h: hunks(patch)`. Each `it` is a [Git_Patch_Hunk] and `it_index` is what [lines]
// takes.
hunks :: (patch: Git_Patch) -> Git_Patch_Hunks {
    return .{ patch };
}

for_expansion :: (list: Git_Patch_Hunks, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.hunks: this goes forward, by value";
    it_index := -1;
    it: Git_Patch_Hunk;
    count := ifx list.patch.handle then cast(int) C.git_patch_num_hunks(list.patch.handle) else 0;
    while it_index + 1 < count {
        it_index += 1;
        h: *C.git_diff_hunk;
        line_count: u64;
        if C.git_patch_get_hunk(*h, *line_count, list.patch.handle, cast(u64) it_index) < 0 break;
        header: string;
        header.data = h.header.data;
        header.count = cast(int) h.header_len;
        it = .{ h.old_start, h.old_lines, h.new_start, h.new_lines, header, cast(int) line_count };
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// The lines of one hunk of a patch, for `for`. See [lines].
Git_Patch_Lines :: struct {
    patch: Git_Patch;
    hunk: int;
}

// Goes through the lines of the patch's hunk number `hunk`: `for l: lines(patch, h_index)`. Each `it` is a
// [Git_Patch_Line].
lines :: (patch: Git_Patch, hunk: int) -> Git_Patch_Lines {
    return .{ patch, hunk };
}

for_expansion :: (list: Git_Patch_Lines, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.lines: this goes forward, by value";
    it_index := -1;
    it: Git_Patch_Line;
    count := 0;
    if list.patch.handle && list.hunk >= 0 && list.hunk < cast(int) C.git_patch_num_hunks(list.patch.handle) {
        count = C.git_patch_num_lines_in_hunk(list.patch.handle, cast(u64) list.hunk);
    }
    while it_index + 1 < count {
        it_index += 1;
        l: *C.git_diff_line;
        if C.git_patch_get_line_in_hunk(*l, list.patch.handle, cast(u64) list.hunk, cast(u64) it_index) < 0 break;
        line_text: string;
        line_text.data = l.content;
        line_text.count = cast(int) l.content_len;
        it = .{ cast(Git_Line_Origin) l.origin, l.old_lineno, l.new_lineno, line_text };
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// ---- Applying patches ---------------------------------------------------------------------------------------------

// Reads a patch in `git diff`'s format into a diff, for [apply]. `text` is borrowed until the diff is closed. [patch_text]
// of a parsed patch with no "index" lines leaves out its "---" and "+++" lines: libgit2 prints those only when the two
// IDs differ.
parse_patch :: (text: string) -> Git_Diff, Git_Error {
    ensure_initialized();
    diff: Git_Diff;
    code := C.git_diff_from_buffer(*diff.handle, text.data, cast(u64) text.count);
    if code < 0 return .{}, make_error(code, "parse_patch");
    return diff, .{};
} @Opens

// What [apply] changes.
Git_Apply_Location :: enum u32 {
    WORKDIR; // The working tree, as `git apply` does.
    INDEX; // The index, as `git apply --cached` does, and writes it.
    BOTH; // Both, as `git apply --index` does.
}

// What [apply] applies.
Git_Apply_Options :: struct {
    // These hunks alone; all, if empty. They're counted from 0 through the whole diff, in the order [open_patch] and
    // [hunks] give them, so a deleted file's hunk has a number too. Only files with a chosen hunk change at all: another
    // file's deletion, mode change or new file is left out, and so is any file with no hunks, such as a binary one or a
    // change of mode alone, since those can't be chosen. Choosing a deleted or new file's hunk applies that whole file.
    // A number with no such hunk fails with `.INVALID`.
    only_hunks: [] int;
}

// Applies a diff, or some of its hunks, as `git apply` does: all of it or nothing. To stage one hunk of a file, make the
// diff with [diff_index_to_workdir] and `paths`, and apply that hunk to `.INDEX`; to unstage one, make it with
// [diff_tree_to_index], `paths` and `reverse`. Fails with `.APPLY_FAIL` if it doesn't fit.
//
// ```jai,no_run
// repo, error := open_repository(".");
// defer close(*repo);
// diff: Git_Diff;
// diff, error = diff_index_to_workdir(repo, .{ paths = .["src/main.c"] });
// defer close(*diff);
// error = apply(repo, diff, .INDEX, .{ only_hunks = .[1] });
// ```
apply :: (repo: Git_Repository, diff: Git_Diff, location: Git_Apply_Location, options := Git_Apply_Options.{}) -> Git_Error {
    if !repo.handle return not_open("apply", "Git_Repository");
    if !diff.handle return not_open("apply", "Git_Diff");
    if !options.only_hunks.count {
        refused := refuse_copies(diff.handle, location);
        if refused.code != .OK return refused;
        proof := guard_patch(repo, diff.handle, location);
        if !proof.passed return proof.error;
        opts: C.git_apply_options;
        C.git_apply_options_init(*opts, C.GIT_APPLY_OPTIONS_VERSION);
        refusal: Git_Error;
        code := raw_apply(proof, repo, diff.handle, location, *opts, *refusal);
        if refusal.code != .OK return refusal;
        if code < 0 return make_error(code, "apply");
        return .{};
    }

    // libgit2's callbacks can't do this. A hunk callback isn't called for a deleted file's hunks, nor for a file with no
    // hunks, which is applied anyway. Skipping a file in the delta callback leaves a new file empty, and a deleted or
    // renamed one is removed regardless, since git_apply goes through all of a diff's deltas again to update the index
    // and working tree. So the files with a chosen hunk are made into a diff of their own, and that one is filtered.
    count := delta_count(diff);
    first_hunk := NewArray(count + 1, int,, temp);
    patches := NewArray(count, *C.git_patch,, temp);
    defer for patches if it C.git_patch_free(it);
    total := 0;
    for i: 0..count - 1 {
        first_hunk[i] = total;
        code := C.git_patch_from_diff(*patches[i], diff.handle, cast(u64) i);
        if code < 0 return make_error(code, "apply");
        if patches[i] total += cast(int) C.git_patch_num_hunks(patches[i]);
    }
    first_hunk[count] = total;
    for options.only_hunks if it < 0 || it >= total return invalid("apply", tprint("no hunk % in a diff of %", it, total));
    included := NewArray(count, bool,, temp);
    for i: 0..count - 1 for options.only_hunks if it >= first_hunk[i] && it < first_hunk[i + 1] included[i] = true;
    refused := refuse_copies(diff.handle, location, included);
    if refused.code != .OK return refused;

    Hunk_Filter :: struct {
        wanted: [..] bool; // By hunk of the new diff.
        first_hunk: [..] int; // By delta of the new diff.
        delta: int;
        next: int;
    }
    filter: Hunk_Filter;
    filter.wanted.allocator = temp;
    filter.first_hunk.allocator = temp;
    text: String_Builder;
    text.allocator = temp;
    for i: 0..count - 1 {
        if !included[i] continue;
        buf: C.git_buf;
        code := C.git_patch_to_buf(*buf, patches[i]);
        if code < 0 return make_error(code, "apply");
        append_patch_for_parsing(*text, from_c(buf), C.git_patch_get_delta(patches[i]));
        C.git_buf_dispose(*buf);
        array_add(*filter.first_hunk, filter.wanted.count);
        for number: first_hunk[i]..first_hunk[i + 1] - 1 {
            keep := false;
            for options.only_hunks if it == number keep = true;
            array_add(*filter.wanted, keep);
        }
    }
    patch_bytes := builder_to_string(*text,, temp);
    chosen_diff: *C.git_diff;
    code := C.git_diff_from_buffer(*chosen_diff, patch_bytes.data, cast(u64) patch_bytes.count);
    if code < 0 return make_error(code, "apply");
    defer C.git_diff_free(chosen_diff);
    proof := guard_patch(repo, chosen_diff, location);
    if !proof.passed return proof.error;

    keep_delta :: (delta: *C.git_diff_delta, payload: *void) -> s32 #c_call {
        filter := cast(*Hunk_Filter) payload;
        filter.next = filter.first_hunk[filter.delta];
        filter.delta += 1;
        return 0;
    }
    keep_hunk :: (hunk: *C.git_diff_hunk, payload: *void) -> s32 #c_call {
        filter := cast(*Hunk_Filter) payload;
        number := filter.next;
        filter.next += 1;
        return ifx filter.wanted[number] then cast(s32) 0 else cast(s32) 1;
    }
    opts: C.git_apply_options;
    C.git_apply_options_init(*opts, C.GIT_APPLY_OPTIONS_VERSION);
    opts.delta_cb = keep_delta;
    opts.hunk_cb = keep_hunk;
    opts.payload = *filter;
    refusal: Git_Error;
    code = raw_apply(proof, repo, chosen_diff, location, *opts, *refusal, *filter.delta);
    if refusal.code != .OK return refusal;
    if code < 0 return make_error(code, "apply");
    return .{};
}

#scope_module

// An error if the diff copies a file in a way that libgit2's git_apply (1.9.7) gets wrong, as `git apply` doesn't:
//
// - In the working tree, the file copied from is deleted: its checkout is told of that path, and then finds no file for it among
//   the patch's results. Unless the patch changes or removes it too: then it has the result it should.
// - The copy is made from what the patch has already changed the file to, and not from what it was.
//
// With `included`, only those of the diff's files are applied.
refuse_copies :: (diff: *C.git_diff, location: Git_Apply_Location, included: [] bool = .[]) -> Git_Error {
    count := cast(int) C.git_diff_num_deltas(diff);
    for i: 0..count - 1 {
        copy := C.git_diff_get_delta(diff, cast(u64) i);
        if copy.status != .COPIED || (included.count && !included[i]) continue;
        source := to_string(copy.old_file.path);
        refuse :: (copy: *C.git_diff_delta, why: string) -> Git_Error {
            return .{ .APPLY_FAIL, .PATCH, tprint("git2.apply: the patch copies % to %, %: make it without copies, as `git diff` does without -C", to_string(copy.old_file.path), to_string(copy.new_file.path), why) };
        }
        handled := false;
        for j: 0..count - 1 {
            other := C.git_diff_get_delta(diff, cast(u64) j);
            if other.status == .COPIED || (included.count && !included[j]) continue;
            makes := other.status != .DELETED && to_string(other.new_file.path) == source;
            if !makes && to_string(other.old_file.path) != source continue;
            handled = true;
            if j < i && makes {
                // A change of mode alone, or none, leaves the content.
                patch: *C.git_patch;
                code := C.git_patch_from_diff(*patch, diff, cast(u64) j);
                if code < 0 return make_error(code, "apply");
                defer C.git_patch_free(patch);
                same := other.status != .ADDED && other.status != .RENAMED && (!patch || (!C.git_patch_num_hunks(patch) && !(C.git_patch_get_delta(patch).flags & cast(u32) C.git_diff_flag_t.BINARY)));
                if !same return refuse(copy, "after changing it, which libgit2 gets wrong");
            }
        }
        if !handled && location != .INDEX return refuse(copy, "and libgit2 would delete the first from the working tree");
    }
    return .{};
}

#scope_export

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
//
// Nothing here writes through a symbolic link: libgit2 1.9.7 alone would, even outside the repository. Whatever these
// options say, a link at a folder above any path that the target, HEAD or the index has fails with `.CONFLICT` before
// anything's written, tracked or not. So does a link at a path where the target has a file, unless it can be replaced. That's a
// tracked link with no changes or, with `.FORCE`, as with `git reset --hard`, any link standing in for what HEAD or the index
// has, and only for the whole tree: not with `paths`, nor `.UPDATE_ONLY`. `.FORCE` also refuses where a file and a folder
// changing places would delete or trip over an untracked file, and without `.FORCE` so does a folder becoming a file. A tree with a name `git` wouldn't check out, such as "..",
// ".git" or one with a "/" in it, fails with `.INVALID`, and a locked index with `.LOCKED`, also before anything's written. See the README's security section.
Git_Checkout_Options :: struct {
    strategy: Git_Checkout_Strategy;
    paths: [] string; // Only these paths or patterns; all, if empty.
}

// Makes the working tree and index match HEAD, as `git checkout -- .` does with `.FORCE`. See [Git_Checkout_Options] for
// what `.FORCE` does about symbolic links and folders in the way.
checkout_head :: (repo: Git_Repository, options := Git_Checkout_Options.{}) -> Git_Error {
    if !repo.handle return not_open("checkout_head", "Git_Repository");
    head: Git_Oid;
    head_code := C.git_reference_name_to_id(c_oid(*head), repo.handle, "HEAD");
    if head_code < 0 return make_error(head_code, "checkout_head");
    proof := guard_checkout(repo, head, options, "checkout_head");
    if !proof.passed return proof.error;
    opts := to_c(options);
    code := raw_checkout_head(*proof, repo, *opts);
    if code < 0 return guarded_error(proof, code, "checkout_head");
    return .{};
}

// Makes the working tree and index match the commit or tree `id`, leaving HEAD where it is: see [checkout_branch].
checkout_tree :: (repo: Git_Repository, id: Git_Oid, options := Git_Checkout_Options.{}) -> Git_Error {
    if !repo.handle return not_open("checkout_tree", "Git_Repository");
    return checkout_object(repo, id, options, "checkout_tree");
}

// Switches to the local branch `name`, given as "topic" or "refs/heads/topic", as `git switch` does: checks out its
// commit, then points HEAD at it.
checkout_branch :: (repo: Git_Repository, name: string, options := Git_Checkout_Options.{}) -> Git_Error {
    if !repo.handle return not_open("checkout_branch", "Git_Repository");
    reference := tprint("refs/heads/%", local_branch_name(name));
    id, error := reference_id(repo, reference);
    if error.code != .OK return error;
    error = checkout_tree(repo, id, options);
    if error.code != .OK return error;
    return set_head(repo, reference);
}

// How far [reset] goes.
Git_Reset_Kind :: enum u32 {
    SOFT :: 1; // Moves the branch HEAD is on, as `git reset --soft`. The index and working tree stay as they are.
    MIXED :: 2; // Also makes the index match, as `git reset`. The working tree stays as it is.
    HARD :: 3; // Also makes the working tree match, as `git reset --hard`, losing changes to tracked files.
}

// Moves the branch HEAD is on (or a detached HEAD) to the commit `id`, or the commit a tag `id` points to, and records
// where it was in ORIG_HEAD, as `git reset` does. `.MIXED` and `.HARD` also end a merge, cherry-pick or revert in
// progress. `reset(repo, head, .HARD)` isn't `git merge --abort`, though: that keeps changes to files the merge didn't
// touch, and this loses every change to a tracked file. `.HARD` treats links and folders as [Git_Checkout_Options] says
// `.FORCE` does, and fails with `.CONFLICT` if a file marked `--skip-worktree` has edits, which `git` would keep. It takes no checkout options: libgit2 overrides them, a dry run among them.
reset :: (repo: Git_Repository, id: Git_Oid, kind: Git_Reset_Kind) -> Git_Error {
    if !repo.handle return not_open("reset", "Git_Repository");
    object: *C.git_object;
    code := C.git_object_lookup(*object, repo.handle, c_oid(*id), .ANY);
    if code < 0 return make_error(code, "reset");
    defer C.git_object_free(object);
    proof := guard_result(.{});
    if kind == .HARD {
        proof = guard_checkout(repo, id, .{ strategy = .FORCE }, "reset");
        if !proof.passed return proof.error;
    }
    before: Git_Oid;
    had_head := C.git_reference_name_to_id(c_oid(*before), repo.handle, "HEAD") == 0;
    code = raw_reset(*proof, repo, object, kind);
    if code < 0 return guarded_error(proof, code, "reset");
    if had_head {
        ref: *C.git_reference;
        code = C.git_reference_create(*ref, repo.handle, "ORIG_HEAD", c_oid(*before), 1, null);
        if code < 0 return make_error(code, "reset");
        C.git_reference_free(ref);
    }
    return .{};
}

// Takes staged changes to `paths` back out of the index, as `git reset -- <paths>` does: each file's entry goes back to
// what HEAD has, or away if HEAD doesn't have it, which also works before the first commit. The working tree is left
// alone, and the index is written. Paths are relative to the top of the working tree; "." means all of it, and a leading
// "./" is dropped. Not to be confused with [remove_path], which stages a deletion.
unstage :: (repo: Git_Repository, paths: [] string) -> Git_Error {
    if !repo.handle return not_open("unstage", "Git_Repository");
    if !paths.count return invalid("unstage", "no paths given");
    head: *C.git_object;
    code := C.git_revparse_single(*head, repo.handle, "HEAD");
    if code < 0 && code != cast(s32) Git_Error_Code.NOT_FOUND && code != cast(s32) Git_Error_Code.UNBORN_BRANCH return make_error(code, "unstage");
    defer if head C.git_object_free(head);
    // libgit2 compares these with index paths as they are, so "." and "./a" match nothing and it reports success.
    tidied := NewArray(paths.count, string,, temp);
    for paths {
        path := it;
        while has_prefix(path, "./") {
            path.data += 2;
            path.count -= 2;
        }
        tidied[it_index] = ifx path == "." || path == "" then "*" else path;
    }
    strings := to_c(tidied);
    code = C.git_reset_default(repo.handle, head, *strings);
    if code < 0 return make_error(code, "unstage");
    return .{};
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
    NONE; // Give up: the call fails with `.AUTH`.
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
// server asking for a login makes the call fail: with `.AUTH`, or on Windows `.ERROR` and "status code: 401". A callback
// that gives up always makes it `.AUTH`.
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
// A remote: a repository elsewhere, by name from the configuration, or by URL alone with [anonymous_remote].
//
// For a mirror, as `git clone --mirror` makes, which a bare [clone] doesn't: [init_repository] with `bare`, then
// [anonymous_remote] and `fetch(*remote, .["+refs/*:refs/*"])`. (A named remote's configured refspec also updates
// refs/remotes/<name>.)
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

// A remote for `url` with no name and no configuration, as `git fetch <url>` uses: [fetch] takes the refspecs to say
// where things go.
anonymous_remote :: (repo: Git_Repository, url: string) -> Git_Remote, Git_Error {
    if !repo.handle return .{}, not_open("anonymous_remote", "Git_Repository");
    remote: Git_Remote;
    code := C.git_remote_create_anonymous(*remote.handle, repo.handle, temp_c_string(url));
    if code < 0 return .{}, make_error(code, "anonymous_remote");
    return remote, .{};
} @Opens

// A remote for `url` with no repository at all, for [remote_references] alone: `git ls-remote <url>`.
anonymous_remote :: (url: string) -> Git_Remote, Git_Error {
    ensure_initialized();
    remote: Git_Remote;
    code := C.git_remote_create_detached(*remote.handle, temp_c_string(url));
    if code < 0 return .{}, make_error(code, "anonymous_remote");
    return remote, .{};
} @Opens

// The names of a repository's remotes, for `for`. See [remotes].
Git_Remotes :: struct {
    repo: Git_Repository;
    error: *Git_Error;
}

// Goes through the names of the repository's remotes, sorted: `for name: remotes(repo)`, as `git remote` lists them.
// Each `it` is a string lasting until the loop ends. A failure leaves no turns and, if `error` is given, is stored there;
// it's cleared when the loop starts.
remotes :: (repo: Git_Repository, error: *Git_Error = null) -> Git_Remotes {
    return .{ repo, error };
}

for_expansion :: (list: Git_Remotes, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.remotes: this goes forward, by value";
    it_index := -1;
    it: string;
    if list.error list.error.* = .{};
    names: C.git_strarray;
    if !list.repo.handle {
        if list.error list.error.* = not_open("remotes", "Git_Repository");
    } else {
        code := C.git_remote_list(*names, list.repo.handle);
        if code < 0 && list.error list.error.* = make_error(code, "remotes");
    }
    defer C.git_strarray_dispose(*names);
    while it_index + 1 < cast(int) names.count {
        it_index += 1;
        it = to_string(names.strings[it_index]);
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// One reference on a remote, as [remote_references] lists it. Strings come from `context.allocator`, freed by
// [free_remote_references].
Git_Remote_Reference :: struct {
    name: string; // The full name: "HEAD", "refs/heads/main", "refs/tags/v1", or for an annotated tag "refs/tags/v1^{}" too, with the commit.
    id: Git_Oid;
    symbolic_target: string; // For a symbolic reference the server names: HEAD's is the remote's default branch. Else "".
}

// What's on the remote, without downloading anything, as `git ls-remote` lists it, connecting and disconnecting again.
// `callbacks` supplies a login, if the server wants one. Over SSH, a `core.sshCommand` in the repository's own configuration is
// refused, as by [fetch]. The list and its strings come from `context.allocator`: release them with
// [free_remote_references].
remote_references :: (remote: *Git_Remote, callbacks := Git_Remote_Callbacks.{}) -> [..] Git_Remote_Reference, Git_Error {
    result: [..] Git_Remote_Reference;
    if !remote.handle return result, not_open("remote_references", "Git_Remote");
    given := callbacks;
    state := Callback_State.{ callbacks = *given, caller = *context };
    opts: C.git_remote_connect_options;
    C.git_remote_connect_options_init(*opts, C.GIT_REMOTE_CONNECT_OPTIONS_VERSION);
    set_c_callbacks(*opts.callbacks, *state);
    address := to_string(C.git_remote_url(remote.handle));
    refused := refuse_repository_ssh_command(remote.handle, address, "remote_references");
    if refused.code != .OK return result, refused;
    code := C.git_remote_connect_ext(remote.handle, .FETCH, *opts);
    if code < 0 return result, ssh_error(callback_error(code, *state, "remote_references"), address);
    defer C.git_remote_disconnect(remote.handle);
    heads: **C.git_remote_head;
    count: u64;
    code = C.git_remote_ls(*heads, *count, remote.handle);
    if code < 0 return result, make_error(code, "remote_references");
    array_reserve(*result, cast(int) count);
    for 0..cast(int) count - 1 {
        head := heads[it];
        array_add(*result, .{ copy_string(to_string(head.name)), from_c(*head.oid), copy_string(to_string(head.symref_target)) });
    }
    return result, .{};
}

// Frees what [remote_references] returned, under the allocator the list was made with, and empties it. Safe twice.
free_remote_references :: (references: *[..] Git_Remote_Reference) {
    if references.allocator.proc {
        push_allocator(references.allocator);
        for references.* {
            free(it.name);
            free(it.symbolic_target);
        }
        array_free(references.*);
    }
    empty: [..] Git_Remote_Reference;
    references.* = empty;
}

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
    bare := false; // No working tree. Unlike `git clone --bare`, branches still go to refs/remotes/origin: for a mirror, see [Git_Remote].
    branch := ""; // The branch to check out; "" for the remote's default.
    checkout := true; // False to leave the working tree empty.
    depth := 0; // Fetch only this many commits of history; 0 for all. Paths and `file://` URLs refuse this with `.NOT_SUPPORTED`.
}

// Copies the repository at `url` into a new folder `path`, with its branches as remote-tracking branches of "origin",
// and checks out its default branch, as `git clone` does. `url` is an HTTPS URL, a `file://` URL, a local path or an SSH
// address (`ssh://git@host/path` or `git@host:path`), which needs the `ssh` program: see the README's "SSH". Fails if
// `path` exists and isn't empty. If only checking out fails, the clone is left in `path`, as `git` leaves it: open it with
// [open_repository].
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
    // Checking out is done here, by the guarded route: what's cloned can have a link where it also has a folder.
    opts.checkout_opts.checkout_strategy = cast(u32) C.git_checkout_strategy_t.NONE;
    repo: Git_Repository;
    code := C.git_clone(*repo.handle, temp_c_string(url), temp_c_string(tidy_path(path)), *opts);
    if code < 0 return .{}, ssh_error(callback_error(code, *state, "clone"), url);
    if options.checkout && !options.bare && !is_head_unborn(repo) {
        head, error := head_id(repo);
        if error.code == .OK error = checkout_object(repo, head, .{}, "clone");
        if error.code != .OK {
            close(*repo);
            return .{}, error;
        }
    }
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
    broken := refuse_broken_commits(repo, our_commit, their_commit, "merge_commits");
    if broken.code != .OK return .{}, broken;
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
// "Merge branch 'topic'\n", in temporary storage. After a conflict it has "#Conflicts:" lines: see [clean_message]. Fails
// with `.NOT_FOUND` when there's none.
merge_message :: (repo: Git_Repository) -> string, Git_Error {
    if !repo.handle return "", not_open("merge_message", "Git_Repository");
    buf: C.git_buf;
    code := C.git_repository_message(*buf, repo.handle);
    if code < 0 return "", make_error(code, "merge_message");
    defer C.git_buf_dispose(*buf);
    return copy_temporary_string(from_c(buf)), .{};
}

// Ends a merge, revert or cherry-pick, deleting MERGE_HEAD, MERGE_MSG and the like so the state is `.NONE`: after
// committing the result, or, with [checkout_head] and `.FORCE` first, to give it up. Unlike `git merge --abort`, that
// also loses changes to files the merge didn't touch: commit or stash those first, or check out the merge's paths alone. The
// index and working tree are left alone.
cleanup_state :: (repo: Git_Repository) -> Git_Error {
    if !repo.handle return not_open("cleanup_state", "Git_Repository");
    code := C.git_repository_state_cleanup(repo.handle);
    if code < 0 return make_error(code, "cleanup_state");
    return .{};
}

// ---- Cherry-picking and reverting ---------------------------------------------------------------------------------

// How [cherry_pick] and [revert] go.
Git_Pick_Options :: struct {
    mainline := 0; // For a merge commit, which parent is the main line, from 1, as `git cherry-pick -m`. Fails if it's a merge and this is 0.
    merge: Git_Merge_Options; // How its changes meet HEAD's. Its `checkout` is safe by default.
}

// Applies the change the commit `id` made to the index and working tree, as `git cherry-pick --no-commit` does, and
// leaves the repository in the `.CHERRYPICK` state, with its message in [merge_message] and any conflicts in the index
// and files as a merge leaves them. Then commit (with [create_commit], usually with the original's [author] and
// [message]), and [cleanup_state]. Local changes it would overwrite make it fail with `.CONFLICT`.
cherry_pick :: (repo: Git_Repository, id: Git_Oid, options := Git_Pick_Options.{}) -> Git_Error {
    if !repo.handle return not_open("cherry_pick", "Git_Repository");
    commit, error := lookup_commit(repo, id);
    defer close(*commit);
    if error.code != .OK return error;
    merge_options := to_c(options.merge);
    ours: *C.git_commit;
    proof := guard_result(.{}); // Without a HEAD, git_cherrypick refuses before writing.
    if head_commit_or_null(repo, *ours) {
        defer C.git_commit_free(ours);
        result: *C.git_index;
        broken := refuse_broken_commits(repo, ours, commit.handle, "cherry_pick", parents = true);
        if broken.code != .OK return broken;
        code := C.git_cherrypick_commit(*result, repo.handle, commit.handle, ours, cast(u32) options.mainline, *merge_options);
        if code < 0 return make_error(code, "cherry_pick");
        proof = guard_merge_result(repo, result, "cherry_pick");
        if !proof.passed return proof.error;
    }
    opts: C.git_cherrypick_options;
    C.git_cherrypick_options_init(*opts, C.GIT_CHERRYPICK_OPTIONS_VERSION);
    opts.mainline = cast(u32) options.mainline;
    opts.merge_opts = to_c(options.merge);
    opts.checkout_opts = to_c_checkout(options.merge);
    look_inside(*opts.checkout_opts, repo);
    code := raw_cherrypick(proof, repo, commit.handle, *opts);
    if code < 0 return make_error(code, "cherry_pick");
    return .{};
}

// Undoes the change the commit `id` made in the index and working tree, as `git revert --no-commit` does, and leaves the
// repository in the `.REVERT` state, with `git`'s message for it in [merge_message]. Otherwise as [cherry_pick].
revert :: (repo: Git_Repository, id: Git_Oid, options := Git_Pick_Options.{}) -> Git_Error {
    if !repo.handle return not_open("revert", "Git_Repository");
    commit, error := lookup_commit(repo, id);
    defer close(*commit);
    if error.code != .OK return error;
    merge_options := to_c(options.merge);
    ours: *C.git_commit;
    proof := guard_result(.{}); // Without a HEAD, git_revert refuses before writing.
    if head_commit_or_null(repo, *ours) {
        defer C.git_commit_free(ours);
        result: *C.git_index;
        broken := refuse_broken_commits(repo, ours, commit.handle, "revert", parents = true);
        if broken.code != .OK return broken;
        code := C.git_revert_commit(*result, repo.handle, commit.handle, ours, cast(u32) options.mainline, *merge_options);
        if code < 0 return make_error(code, "revert");
        proof = guard_merge_result(repo, result, "revert");
        if !proof.passed return proof.error;
    }
    opts: C.git_revert_options;
    C.git_revert_options_init(*opts, C.GIT_REVERT_OPTIONS_VERSION);
    opts.mainline = cast(u32) options.mainline;
    opts.merge_opts = to_c(options.merge);
    opts.checkout_opts = to_c_checkout(options.merge);
    look_inside(*opts.checkout_opts, repo);
    code := raw_revert(proof, repo, commit.handle, *opts);
    if code < 0 return make_error(code, "revert");
    return .{};
}

// ---- Describing ---------------------------------------------------------------------------------------------------

// Which references [describe] looks at.
Git_Describe_Strategy :: enum u32 {
    ANNOTATED_TAGS; // As `git describe`.
    TAGS; // Lightweight tags too, as `git describe --tags`.
    ALL; // Every reference, as `git describe --all`.
}

// How [describe] goes.
Git_Describe_Options :: struct {
    strategy := Git_Describe_Strategy.ANNOTATED_TAGS;
    pattern := ""; // Only tags matching this, as `--match`.
    first_parent := false; // Follow only first parents, as `--first-parent`.
    fallback_to_id := false; // With no tag to name, give the abbreviated ID instead of failing, as `--always`.
    abbrev := 7; // Digits of the ID in "v1.0-3-gabcdef0"; 0 gives the tag alone, as `--abbrev=0`.
    long := false; // Always "v1.0-0-gabcdef0", even exactly on the tag, as `--long`.
    dirty_suffix := ""; // Added when the working tree has changes, as `--dirty=<suffix>`. Only with a working tree.
}

// Names the commit HEAD is on and the state of the working tree after the nearest tag, as `git describe` does, in
// temporary storage. Fails with `.NOT_FOUND` where no tag reaches it, without `fallback_to_id`.
describe :: (repo: Git_Repository, options := Git_Describe_Options.{}) -> string, Git_Error {
    if !repo.handle return "", not_open("describe", "Git_Repository");
    opts := to_c(options);
    result: *C.git_describe_result;
    code := C.git_describe_workdir(*result, repo.handle, *opts);
    if code < 0 return "", describe_error(code);
    defer C.git_describe_result_free(result);
    text, error := describe_format(result, options);
    return text, error;
}

// Names the commit `id` after the nearest tag, as `git describe <commit>` does. `dirty_suffix` has no effect here.
describe :: (repo: Git_Repository, id: Git_Oid, options := Git_Describe_Options.{}) -> string, Git_Error {
    if !repo.handle return "", not_open("describe", "Git_Repository");
    object: *C.git_object;
    code := C.git_object_lookup(*object, repo.handle, c_oid(*id), .ANY);
    if code < 0 return "", make_error(code, "describe");
    defer C.git_object_free(object);
    opts := to_c(options);
    result: *C.git_describe_result;
    code = C.git_describe_commit(*result, object, *opts);
    if code < 0 return "", describe_error(code);
    defer C.git_describe_result_free(result);
    text, error := describe_format(result, options);
    return text, error;
}

// ---- Submodules ---------------------------------------------------------------------------------------------------

// Where a submodule stands: which of HEAD, the index, `.gitmodules` and the working tree have it, and how they differ.
Git_Submodule_Status :: enum_flags u32 {
    IN_HEAD :: 0x1;
    IN_INDEX :: 0x2;
    IN_CONFIG :: 0x4;
    IN_WORKDIR :: 0x8;
    INDEX_ADDED :: 0x10;
    INDEX_DELETED :: 0x20;
    INDEX_MODIFIED :: 0x40;
    WORKDIR_UNINITIALIZED :: 0x80; // Not cloned yet: [update_submodule] with `init`.
    WORKDIR_ADDED :: 0x100;
    WORKDIR_DELETED :: 0x200;
    WORKDIR_MODIFIED :: 0x400; // Its HEAD isn't the commit recorded here: what `git submodule status` marks with "+".
    WORKDIR_INDEX_MODIFIED :: 0x800; // Staged changes inside it.
    WORKDIR_WD_MODIFIED :: 0x1000; // Unstaged changes inside it.
    WORKDIR_UNTRACKED :: 0x2000; // New files inside it.
}

// A submodule. Strings are borrowed for one turn of [submodules]' loop, and are in temporary storage from
// [lookup_submodule]. An ID is the null ID where that side doesn't have it.
Git_Submodule_Info :: struct {
    name: string; // Its name in `.gitmodules`, usually its path.
    path: string; // Its folder, relative to the top of the working tree, with "/".
    url: string; // As `.gitmodules` or the configuration gives it, which may be relative.
    branch: string; // The branch `.gitmodules` asks for, or "".
    head_id: Git_Oid; // The commit HEAD records for it.
    index_id: Git_Oid; // The commit the index records for it.
    workdir_id: Git_Oid; // The commit its folder has checked out.
    status: Git_Submodule_Status;
}

// The submodules of a repository, for `for`. See [submodules].
Git_Submodules :: struct {
    repo: Git_Repository;
    error: *Git_Error;
}

// Goes through the repository's submodules, as `git submodule status` lists them: `for s: submodules(repo)`. Each `it`
// is a [Git_Submodule_Info]. A failure ends the loop early and, if `error` is given, is stored there; it's cleared when
// the loop starts.
submodules :: (repo: Git_Repository, error: *Git_Error = null) -> Git_Submodules {
    return .{ repo, error };
}

for_expansion :: (list: Git_Submodules, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "git2.submodules: this goes forward, by value";
    it_index := -1;
    it: Git_Submodule_Info;
    if list.error list.error.* = .{};
    names, list_error := submodule_names(list.repo);
    defer free_submodule_names(*names);
    if list_error.code != .OK {
        if list.error list.error.* = list_error;
    }
    while it_index + 1 < names.count {
        info, sm, info_error := submodule_info(list.repo, names[it_index + 1]);
        if info_error.code != .OK {
            if list.error list.error.* = info_error;
            break;
        }
        defer C.git_submodule_free(sm);
        it_index += 1;
        it = info;
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// The submodule called `name` or at the path `name`. Strings in temporary storage. Fails with `.NOT_FOUND` if there's
// none.
lookup_submodule :: (repo: Git_Repository, name: string) -> Git_Submodule_Info, Git_Error {
    if !repo.handle return .{}, not_open("lookup_submodule", "Git_Repository");
    info, sm, error := submodule_info(repo, name);
    if error.code != .OK return .{}, error;
    defer C.git_submodule_free(sm);
    info.name = copy_temporary_string(info.name);
    info.path = copy_temporary_string(info.path);
    info.url = copy_temporary_string(info.url);
    info.branch = copy_temporary_string(info.branch);
    return info, .{};
}

// How [update_submodule] goes.
Git_Submodule_Update_Options :: struct {
    init := true; // Copy its URL into the configuration first if needed, as `git submodule update --init`.
    allow_fetch := true; // Fetch if the recorded commit isn't there; false fails instead.
    callbacks: Git_Remote_Callbacks; // Progress and credentials, for its clone or fetch.
    checkout: Git_Checkout_Options; // How its working tree is updated. Safe by default.
}

// Clones the submodule if needed and checks out the commit this repository's index records, as
// `git submodule update --init -- <name>` does. `update = none` in its configuration makes this do nothing and succeed,
// as `git` skips it; `rebase`, `merge` and a command, which libgit2 can't do and would replace with a checkout, fail with
// `.NOT_SUPPORTED`. A link at or above its folder, or at its ".git", fails with `.CONFLICT`, and inside it
// [Git_Checkout_Options] applies as anywhere. If it has to fetch over SSH, a `core.sshCommand` in the submodule's own
// configuration is refused: see the README's "SSH". A clone that fails leaves nothing behind. A repository still in
// `.git/modules`, as `git submodule deinit` leaves it, is used again. Its folder must be there, as a checkout of the parent leaves it, empty:
// a folder that's been removed fails with `.NOT_FOUND`, where `git` would make it again. Not recursive: [open_submodule]
// it and go through its own [submodules].
update_submodule :: (repo: Git_Repository, name: string, options := Git_Submodule_Update_Options.{}) -> Git_Error {
    if !repo.handle return not_open("update_submodule", "Git_Repository");
    sm: *C.git_submodule;
    code := C.git_submodule_lookup(*sm, repo.handle, temp_c_string(name));
    if code < 0 return make_error(code, "update_submodule");
    defer C.git_submodule_free(sm);
    // libgit2 reads this from .gitmodules alone, and git_submodule_update ignores it anyway. `git` lets .git/config win.
    update_text := "";
    config, config_error := open_config(repo);
    defer close(*config);
    if config_error.code == .OK {
        value, value_error := get_string(config, tprint("submodule.%.update", to_string(C.git_submodule_name(sm))));
        if value_error.code == .OK update_text = value;
    }
    if !update_text {
        update_strategy := C.git_submodule_update_strategy(sm);
        if update_strategy == .NONE update_text = "none";
        if update_strategy == .REBASE update_text = "rebase";
        if update_strategy == .MERGE update_text = "merge";
    }
    if update_text == "none" return .{};
    if update_text && update_text != "checkout" {
        return .{ .NOT_SUPPORTED, .SUBMODULE, tprint("git2.update_submodule: '%' is set to update by '%', which libgit2 can't do", name, update_text) };
    }
    path := to_string(C.git_submodule_path(sm));
    proof := guard_submodule(repo, path);
    if !proof.passed return proof.error;
    status_bits: u32;
    code = C.git_submodule_status(*status_bits, repo.handle, C.git_submodule_name(sm), .UNSPECIFIED);
    if code < 0 return make_error(code, "update_submodule");
    if status_bits == cast(u32) Git_Submodule_Status.IN_CONFIG return .{}; // In .gitmodules, and never added.
    recorded := C.git_submodule_index_id(sm);
    if !recorded return .{ .NOT_FOUND, .SUBMODULE, tprint("git2.update_submodule: the index records no commit for '%'", name) };
    target := from_c(recorded);

    // This is git_submodule_update's work, done here. That one decides what to check out after it has fetched, past any
    // guard, and when a clone fails it empties the folder of the submodule's path in the *process's* working folder.
    callbacks := options.callbacks;
    state := Callback_State.{ callbacks = *callbacks, caller = *context };
    inner: Git_Repository;
    defer close(*inner);
    checkout_options := options.checkout;
    git_file := tprint("%1%2/.git", workdir(repo), path);
    attached := false; // And not yet checked out: detached again on a failure, so that trying again does all of it.
    defer if attached file_delete(git_file);
    if status_bits & cast(u32) Git_Submodule_Status.WORKDIR_UNINITIALIZED {
        config, config_error = open_config(repo);
        if config_error.code != .OK return config_error;
        key := tprint("submodule.%.url", to_string(C.git_submodule_name(sm)));
        url, url_error := get_string(config, key);
        if url_error.code == .NOT_FOUND {
            if !options.init return .{ .ERROR, .SUBMODULE, tprint("git2.update_submodule: '%' is not initialized", name) };
            code = C.git_submodule_init(sm, 0);
            if code < 0 return make_error(code, "update_submodule");
            close(*config);
            config, config_error = open_config(repo);
            if config_error.code != .OK return config_error;
            url, url_error = get_string(config, key);
        }
        if url_error.code != .OK return url_error;
        kept, kept_error := kept_submodule_repository(repo, sm);
        if kept_error.code != .OK return kept_error;
        if kept.folder {
            attach_error := raw_attach_submodule(proof, repo, path, kept.folder);
            if attach_error.code != .OK return attach_error;
            attached = true;
            code = C.git_submodule_open(*inner.handle, sm);
            if code < 0 return make_error(code, "update_submodule");
            // Nothing's in the folder, though its index may say otherwise.
            checkout_options.strategy |= .RECREATE_MISSING;
        } else {
            opts: C.git_clone_options;
            C.git_clone_options_init(*opts, C.GIT_CLONE_OPTIONS_VERSION);
            opts.checkout_opts.checkout_strategy = cast(u32) C.git_checkout_strategy_t.NONE;
            set_c_callbacks(*opts.fetch_opts.callbacks, *state);
            // So that what's deleted after a failure is only ever what the clone made.
            if link_state(git_file) != .ABSENT return .{ .EXISTS, .SUBMODULE, tprint("git2.update_submodule: '%' is in the way", git_file) };
            cloning := Submodule_Clone.{ proof = proof, submodule = sm };
            // libgit2 takes this as the folder it's cloning to, and deletes it if that fails. It's where the repository is made,
            // and `kept_submodule_repository` has seen that there's nothing there.
            code = raw_submodule_clone(*cloning, *inner.handle, url, kept.free, *opts);
            if code < 0 {
                error := ssh_error(callback_error(code, *state, "update_submodule"), url);
                file_delete(git_file); // Made a moment ago, for a repository that's gone.
                return error;
            }
        }
    } else {
        code = C.git_submodule_open(*inner.handle, sm);
        if code < 0 return make_error(code, "update_submodule");
    }

    // The recorded commit may be newer than the clone, or on no branch of it.
    found: *C.git_object;
    code = C.git_object_lookup(*found, inner.handle, c_oid(*target), .COMMIT);
    if code == cast(s32) Git_Error_Code.NOT_FOUND && options.allow_fetch {
        remote: *C.git_remote;
        remote_name := default_remote_name(inner);
        code = C.git_remote_lookup(*remote, inner.handle, temp_c_string(remote_name));
        if code < 0 return make_error(code, "update_submodule");
        defer C.git_remote_free(remote);
        address := to_string(C.git_remote_url(remote));
        // The submodule's own configuration is what libgit2 reads here, not this repository's.
        refused := refuse_repository_ssh_command(remote, address, "update_submodule");
        if refused.code != .OK return refused;
        opts: C.git_fetch_options;
        C.git_fetch_options_init(*opts, C.GIT_FETCH_OPTIONS_VERSION);
        set_c_callbacks(*opts.callbacks, *state);
        code = C.git_remote_fetch(remote, null, *opts, null);
        if code < 0 return ssh_error(callback_error(code, *state, "update_submodule"), address);
        code = C.git_object_lookup(*found, inner.handle, c_oid(*target), .COMMIT);
    }
    if code < 0 return make_error(code, "update_submodule");
    C.git_object_free(found);

    // The same guarded checkout as anywhere else, then HEAD.
    error := checkout_object(inner, target, checkout_options, "update_submodule");
    if error.code != .OK return error;
    code = C.git_repository_set_head_detached(inner.handle, c_oid(*target));
    if code < 0 return make_error(code, "update_submodule");
    attached = false;
    return .{};
}

// Opens the repository inside the submodule's folder. Fails if it hasn't been cloned: see [update_submodule].
open_submodule :: (repo: Git_Repository, name: string) -> Git_Repository, Git_Error {
    if !repo.handle return .{}, not_open("open_submodule", "Git_Repository");
    sm: *C.git_submodule;
    code := C.git_submodule_lookup(*sm, repo.handle, temp_c_string(name));
    if code < 0 return .{}, make_error(code, "open_submodule");
    defer C.git_submodule_free(sm);
    result: Git_Repository;
    code = C.git_submodule_open(*result.handle, sm);
    if code < 0 return .{}, make_error(code, "open_submodule");
    return result, .{};
} @Opens

// ---- Rebasing -----------------------------------------------------------------------------------------------------

// A rebase in progress, as `git rebase` does it: [start_rebase], then for each operation, [commit_operation] (after
// resolving any conflicts it left in the index), then [finish] or [abort]. Release it with [close], which doesn't
// end the rebase: [open_rebase] picks it up again. `error` holds what stopped the last [operations] loop, if anything.
Git_Rebase :: struct {
    handle: *C.git_rebase;
    error: Git_Error;
    repo: Git_Repository; // Borrowed: for what checks the working tree first.
    merge: Git_Merge_Options;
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
// already; and with `.CONFLICT` where a tracked link is a file there: [checkout_branch] or [checkout_tree] with
// [set_head_detached] to it first, and give `branch`.
start_rebase :: (repo: Git_Repository, upstream: Git_Oid, options := Git_Rebase_Options.{}) -> Git_Rebase, Git_Error {
    if !repo.handle return .{}, not_open("start_rebase", "Git_Repository");
    guard_target := ifx is_zero(options.onto) then upstream else options.onto;
    proof := guard_checkout(repo, guard_target, options.merge.checkout, "start_rebase", may_move_links = false);
    if !proof.passed return .{}, proof.error;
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
    look_inside(*opts.checkout_options, repo);
    rebase: Git_Rebase;
    code = raw_rebase_init(proof, *rebase.handle, repo, branch, upstream_commit, onto, *opts);
    if code < 0 return .{}, make_error(code, "start_rebase");
    rebase.repo = repo;
    rebase.merge = options.merge;
    return rebase, .{};
} @Opens

// Picks up the rebase in progress in `repo`, as `git rebase --continue` would. Fails with `.NOT_FOUND` when there's
// none.
open_rebase :: (repo: Git_Repository, options := Git_Rebase_Options.{}) -> Git_Rebase, Git_Error {
    if !repo.handle return .{}, not_open("open_rebase", "Git_Repository");
    opts := to_c(options);
    look_inside(*opts.checkout_options, repo);
    rebase: Git_Rebase;
    code := C.git_rebase_open(*rebase.handle, repo.handle, *opts);
    if code < 0 return .{}, make_error(code, "open_rebase");
    rebase.repo = repo;
    rebase.merge = options.merge;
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
    proof := guard_next_operation(rebase);
    if !proof.passed return .{}, false, proof.error;
    op: *C.git_rebase_operation;
    code := raw_rebase_next(proof, *op, rebase.handle);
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
    // git_rebase_abort moves HEAD back, then does a hard reset to it, narrowed by the rebase's own `paths`.
    proof := guard_checkout(rebase.repo, original_head_id(rebase), .{ strategy = .FORCE, paths = rebase.merge.checkout.paths }, "abort");
    if !proof.passed return proof.error;
    code := raw_rebase_abort(*proof, rebase);
    if code < 0 return guarded_error(proof, code, "abort");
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
// would stash every new file. Fails with `.CONFLICT`, making no stash and changing nothing, when libgit2 leaves something out of
// the stash that would then be gone, such as local settings that are ignored and out of the index, and that HEAD still has.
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
    // libgit2 1.9.7's own reset after a stash can't be guarded, and, given paths, resets every file to HEAD, losing changes
    // to the others. So it's told to reset nothing, and the reset is done here, by the guarded route, as
    // `git stash push -- <paths>` does. The guard looks first, so a refusal comes before there's a stash.
    guard_target, guard_id_error := stash_reset_target(repo, options.keep_index);
    proof := guard_result(.{}); // With no HEAD or no tree, libgit2 refuses before writing.
    if guard_id_error.code == .OK {
        proof = guard_checkout(repo, guard_target, .{ strategy = .FORCE, paths = options.paths }, "stash_save", stashing = true);
        if !proof.passed return .{}, proof.error;
    }
    opts.flags |= cast(u32) C.git_stash_flags.KEEP_ALL;
    id: Git_Oid;
    code := raw_stash_save(proof, c_oid(*id), repo, *opts);
    if code < 0 return .{}, make_error(code, "stash_save");
    // The stash is made, and nothing else has changed. If it hasn't got all that the reset below takes away, it goes again.
    if guard_id_error.code == .OK {
        left_out, look_error := left_out_of_stash(repo, id, guard_target, options);
        if left_out || look_error.code != .OK {
            kept := ifx take_back_stash(repo, *id) then "" else ". The stash that was made couldn't be removed from the list";
            if look_error.code != .OK {
                look_error.message = tprint("%1%2", look_error.message, kept);
                return .{}, look_error;
            }
            return .{}, .{ .CONFLICT, .STASH, tprint("git2.stash_save: the stash wouldn't have what's in '%' now, and it would be gone: commit it or move it away first%", left_out, kept) };
        }
    }
    {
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
        strategy := Git_Checkout_Strategy.FORCE;
        if options.include_untracked strategy |= .REMOVE_UNTRACKED;
        if options.include_ignored strategy |= .REMOVE_IGNORED;
        error = checkout_object(repo, reset_to, .{ strategy = strategy, paths = options.paths }, "stash_save");
        if error.code != .OK return id, error;
    }
    return id, .{};
}

// What a stash will leave the files as: HEAD, or with `keep_index` what's staged.
stash_reset_target :: (repo: Git_Repository, keep_index: bool) -> Git_Oid, Git_Error {
    if keep_index {
        index, error := open_index(repo);
        defer close(*index);
        if error.code != .OK return .{}, error;
        tree:, error = write_tree(*index);
        return tree, error;
    }
    id, error := head_id(repo);
    return id, error;
}

// How [stash_apply] and [stash_pop] restore a stash.
Git_Stash_Apply_Options :: struct {
    reinstate_index := false; // Restore what was staged as staged, as `git stash apply --index` does; else it's all left unstaged.
    checkout: Git_Checkout_Options; // Safe by default: changes in the way make it fail with `.CONFLICT`, changing nothing.
}

// Restores the stash `index` (0 is the newest) to the working tree, keeping it in the list, as `git stash apply`
// does. Its changes are merged with the files as they are now: changes to the same lines are left as conflicts in
// the index and the files, as a [merge] leaves them. Fails, changing nothing, with `.NOT_FOUND` if there's no such
// stash, `.UNCOMMITTED` while the index has staged changes, `.LOCKED` while another process has the index, and `.CONFLICT`
// when unstaged changes or other files, ignored ones too, are in the way or, with `reinstate_index`, what was staged can't be. It's tried as a dry run first,
// since libgit2 alone would already have restored the stash's new files by then.
stash_apply :: (repo: Git_Repository, index := 0, options := Git_Stash_Apply_Options.{}) -> Git_Error {
    if !repo.handle return not_open("stash_apply", "Git_Repository");
    if index < 0 return .{ .NOT_FOUND, .STASH, tprint("git2.stash_apply: no stash at index %", index) };
    proof := guard_stash(repo, index, "stash_apply", (options.checkout.strategy & .FORCE) != 0);
    if !proof.passed return proof.error;
    rehearsed := raw_rehearse_stash(proof, repo, index, options, "stash_apply");
    if rehearsed.code != .OK || (options.checkout.strategy & .DRY_RUN) return rehearsed;
    opts := to_c(options);
    code := raw_stash_apply(proof, repo, index, *opts);
    if code < 0 return make_error(code, "stash_apply");
    return .{};
}

// Restores the stash `index` (0 is the newest), as [stash_apply] does, and then drops it, as `git stash pop` does.
// When applying fails, or is a `.DRY_RUN`, the stash is kept.
stash_pop :: (repo: Git_Repository, index := 0, options := Git_Stash_Apply_Options.{}) -> Git_Error {
    if !repo.handle return not_open("stash_pop", "Git_Repository");
    if index < 0 return .{ .NOT_FOUND, .STASH, tprint("git2.stash_pop: no stash at index %", index) };
    proof := guard_stash(repo, index, "stash_pop", (options.checkout.strategy & .FORCE) != 0);
    if !proof.passed return proof.error;
    rehearsed := raw_rehearse_stash(proof, repo, index, options, "stash_pop");
    if rehearsed.code != .OK || (options.checkout.strategy & .DRY_RUN) return rehearsed;
    opts := to_c(options);
    code := raw_stash_pop(proof, repo, index, *opts);
    if code < 0 return make_error(code, "stash_pop");
    return .{};
}

// libgit2 restores a stash's new files first, and only then finds changes in the way of the rest, leaving the new files. So it's
// all tried before, as a dry run. libgit2's own ends by writing the index, so this stops it just before that, and uses another
// handle on the repository, whose index nobody else has.
raw_rehearse_stash :: (proof: Guard_Passed, repo: Git_Repository, index: int, options: Git_Stash_Apply_Options, what: string) -> Git_Error {
    other: Git_Repository;
    defer close(*other);
    code := C.git_repository_open(*other.handle, temp_c_string(git_dir(repo)));
    if code < 0 return make_error(code, what);
    if workdir(other) != workdir(repo) {
        code = C.git_repository_set_workdir(other.handle, temp_c_string(workdir(repo)), 0); // For this handle alone.
        if code < 0 return make_error(code, what);
    }
    opts := to_c(options);
    opts.checkout_options.checkout_strategy |= cast(u32) (Git_Checkout_Strategy.DRY_RUN | .DONT_UPDATE_INDEX);
    finished := false;
    opts.progress_payload = *finished;
    opts.progress_cb = (progress: C.git_stash_apply_progress_t, payload: *void) -> s32 #c_call {
        if progress != .DONE return 0;
        (cast(*bool) payload).* = true;
        return cast(s32) Git_Error_Code.USER;
    };
    code = raw_stash_apply(proof, other, index, *opts);
    if finished return .{};
    return make_error(code, what);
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

from_c :: (d: *C.git_diff_delta) -> Git_Diff_Delta {
    binary := Git_Binary_State.UNKNOWN;
    if d.flags & cast(u32) C.git_diff_flag_t.BINARY binary = .BINARY;
    else if d.flags & cast(u32) C.git_diff_flag_t.NOT_BINARY binary = .TEXT;
    return .{
        status = cast(Git_Delta_Status) d.status,
        old_path = to_string(d.old_file.path),
        new_path = to_string(d.new_file.path),
        old_id = from_c(*d.old_file.id),
        new_id = from_c(*d.new_file.id),
        old_mode = cast(Git_File_Mode) d.old_file.mode,
        new_mode = cast(Git_File_Mode) d.new_file.mode,
        similarity = d.similarity,
        binary = binary,
    };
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

has_prefix :: (s: string, prefix: string) -> bool {
    if s.count < prefix.count return false;
    start := s;
    start.count = prefix.count;
    return start == prefix;
}

// The branch's short name, given a short name or "refs/heads/<name>", which is what [head_branch] returns.
local_branch_name :: (name: string) -> string {
    if !has_prefix(name, "refs/heads/") return name;
    result := name;
    result.data += "refs/heads/".count;
    result.count -= "refs/heads/".count;
    return result;
}

to_c :: (options: Git_Describe_Options) -> C.git_describe_options {
    opts: C.git_describe_options;
    C.git_describe_options_init(*opts, C.GIT_DESCRIBE_OPTIONS_VERSION);
    opts.describe_strategy = cast(u32) options.strategy;
    opts.pattern = c_string_or_null(options.pattern);
    opts.only_follow_first_parent = xx options.first_parent;
    opts.show_commit_oid_as_fallback = xx options.fallback_to_id;
    return opts;
}

// libgit2 gives `.ERROR`, not `.NOT_FOUND`, when the repository has no references at all to name anything after.
describe_error :: (code: s32) -> Git_Error {
    error := make_error(code, "describe");
    if error.code == .ERROR && error.error_class == .DESCRIBE error.code = .NOT_FOUND;
    return error;
}

describe_format :: (result: *C.git_describe_result, options: Git_Describe_Options) -> string, Git_Error {
    format: C.git_describe_format_options;
    C.git_describe_format_options_init(*format, C.GIT_DESCRIBE_FORMAT_OPTIONS_VERSION);
    format.abbreviated_size = cast(u32) options.abbrev;
    format.always_use_long_format = xx options.long;
    format.dirty_suffix = c_string_or_null(options.dirty_suffix);
    buf: C.git_buf;
    code := C.git_describe_format(*buf, result, *format);
    if code < 0 return "", make_error(code, "describe");
    defer C.git_buf_dispose(*buf);
    return copy_temporary_string(from_c(buf)), .{};
}

// The names of the submodules, which libgit2 gives sorted. From `context.allocator`, not temporary storage,
// since a loop's body may reset that: release them with free_submodule_names.
submodule_names :: (repo: Git_Repository) -> [..] string, Git_Error {
    Gathering :: struct {
        names: [..] string;
        caller: *#Context;
    }
    gather :: (sm: *C.git_submodule, name: *u8, payload: *void) -> s32 #c_call {
        g := cast(*Gathering) payload;
        push_context g.caller.* {
            array_add(*g.names, copy_string(to_string(name)));
        }
        return 0;
    }
    gathering: Gathering;
    gathering.caller = *context;
    if !repo.handle return gathering.names, not_open("submodules", "Git_Repository");
    code := C.git_submodule_foreach(repo.handle, gather, *gathering);
    if code < 0 return gathering.names, make_error(code, "submodules");
    names := gathering.names;
    return names, .{};
}

free_submodule_names :: (names: *[..] string) {
    for names.* free(it);
    array_free(names.*);
}

// The caller frees the returned handle with git_submodule_free; the info's strings are borrowed from it.
submodule_info :: (repo: Git_Repository, name: string) -> Git_Submodule_Info, *C.git_submodule, Git_Error {
    sm: *C.git_submodule;
    code := C.git_submodule_lookup(*sm, repo.handle, temp_c_string(name));
    if code < 0 return .{}, null, make_error(code, "submodules");
    status_bits: u32;
    code = C.git_submodule_status(*status_bits, repo.handle, C.git_submodule_name(sm), .UNSPECIFIED);
    if code < 0 {
        error := make_error(code, "submodules");
        C.git_submodule_free(sm);
        return .{}, null, error;
    }
    oid_or_zero :: (id: *C.git_oid) -> Git_Oid {
        if !id return .{};
        return from_c(id);
    }
    info := Git_Submodule_Info.{
        name = to_string(C.git_submodule_name(sm)),
        path = to_string(C.git_submodule_path(sm)),
        url = to_string(C.git_submodule_url(sm)),
        branch = to_string(C.git_submodule_branch(sm)),
        head_id = oid_or_zero(C.git_submodule_head_id(sm)),
        index_id = oid_or_zero(C.git_submodule_index_id(sm)),
        workdir_id = oid_or_zero(C.git_submodule_wd_id(sm)),
        status = cast(Git_Submodule_Status) status_bits,
    };
    return info, sm, .{};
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
    if options.include_untracked flags |= (cast(u32) C.git_diff_option_t.INCLUDE_UNTRACKED) | (cast(u32) C.git_diff_option_t.RECURSE_UNTRACKED_DIRS);
    if options.show_untracked_content flags |= (cast(u32) C.git_diff_option_t.INCLUDE_UNTRACKED) | (cast(u32) C.git_diff_option_t.RECURSE_UNTRACKED_DIRS) | (cast(u32) C.git_diff_option_t.SHOW_UNTRACKED_CONTENT);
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
    // libgit2 writes the index after a dry run too: a checkout unless told not to update it, and a merge unless told not to write it.
    if options.strategy & .DRY_RUN opts.checkout_strategy |= cast(u32) (Git_Checkout_Strategy.DONT_UPDATE_INDEX | xx C.git_checkout_strategy_t.DONT_WRITE_INDEX);
    opts.paths = to_c(options.paths);
    return opts;
}

// What the C callbacks need: the Jai callbacks, the caller's context, and what happened.
Callback_State :: struct {
    callbacks: *Git_Remote_Callbacks;
    caller: *#Context;
    attempts: int;
    cancelled: bool;
    gave_up: bool;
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
    if state.gave_up {
        // libgit2 says "no callback set" here, or on Windows, as `.ERROR`, "request failed with status code: 401".
        error := make_error(code, what);
        attempts := state.attempts;
        reason := ifx attempts > 1 then tprint("the server refused the login, and the credentials callback gave up on request %", attempts)
                                   else "the server asked for a login, and the credentials callback gave none";
        return .{ .AUTH, error.error_class, tprint("git2.%: %", what, reason) };
    }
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
    return ifx keep_going then cast(s32) 0 else cast(s32) Git_Error_Code.USER;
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
        } else {
            state.gave_up = true;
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
    theirs_id := C.git_annotated_commit_id(head);
    ours: *C.git_commit;
    theirs: *C.git_commit;
    code := C.git_commit_lookup(*theirs, repo.handle, theirs_id);
    if code < 0 return make_error(code, "merge");
    defer C.git_commit_free(theirs);
    // Without a HEAD, git_merge refuses before writing.
    proof := guard_result(.{});
    if head_commit_or_null(repo, *ours) {
        defer C.git_commit_free(ours);
        result: *C.git_index;
        broken := refuse_broken_commits(repo, ours, theirs, "merge");
        if broken.code != .OK return broken;
        code = C.git_merge_commits(*result, repo.handle, ours, theirs, *opts);
        if code < 0 return make_error(code, "merge");
        proof = guard_merge_result(repo, result, "merge");
        if !proof.passed return proof.error;
    }
    checkout := to_c_checkout(options);
    look_inside(*checkout, repo);
    heads := head;
    code = raw_merge(proof, repo, *heads, *opts, *checkout);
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
    proof := guard_checkout(repo, id, options, what);
    if !proof.passed return proof.error;
    opts := to_c(options);
    code = raw_checkout_tree(*proof, repo, object, *opts);
    if code < 0 return guarded_error(proof, code, what);
    return .{};
}

// Adds one file's patch text, to be parsed again. libgit2 prints no "---" and "+++" lines when both IDs are the same,
// which they are, both zero, for a parsed patch with no "index" line, and can't then parse what it printed.
append_patch_for_parsing :: (text: *String_Builder, patch: string, delta: *C.git_diff_delta) {
    if from_c(*delta.old_file.id) != from_c(*delta.new_file.id) {
        append(text, patch);
        return;
    }
    hunks_at := -1;
    for i: 0..patch.count - 4 {
        if patch[i] == #char "\n" && patch[i + 1] == #char "@" && patch[i + 2] == #char "@" {
            hunks_at = i + 1;
            break;
        }
    }
    if hunks_at < 0 {
        append(text, patch);
        return;
    }
    // The "diff --git" line is good, and rename lines. It writes a new or deleted file's modes as "old mode 0", which its
    // own parser refuses, so those are written here.
    head := patch;
    head.count = hunks_at;
    first := true;
    while head.count {
        end := 0;
        while end < head.count && head[end] != #char "\n" end += 1;
        line := head;
        line.count = min(end + 1, head.count);
        if first || has_prefix(line, "similarity index ") || has_prefix(line, "rename ") || has_prefix(line, "copy ") append(text, line);
        first = false;
        head.data += line.count;
        head.count -= line.count;
    }
    octal :: (mode: u32) -> string {
        return tprint("%", formatInt(mode, base = 8));
    }
    if delta.status == .ADDED {
        print_to_builder(text, "new file mode %\n", octal(delta.new_file.mode));
    } else if delta.status == .DELETED {
        print_to_builder(text, "deleted file mode %\n", octal(delta.old_file.mode));
    } else if delta.old_file.mode != delta.new_file.mode {
        print_to_builder(text, "old mode %\nnew mode %\n", octal(delta.old_file.mode), octal(delta.new_file.mode));
    }
    side :: (text: *String_Builder, marker: string, prefix: string, path: string, absent: bool) {
        append(text, marker);
        if absent {
            append(text, "/dev/null\n");
            return;
        }
        needs_quotes := false;
        for c: cast([] u8) path if c == #char "\"" || c == #char "\\" || c < 32 needs_quotes = true;
        if !needs_quotes {
            append(text, prefix);
            append(text, path);
        } else {
            append(text, "\"");
            append(text, prefix);
            for c: cast([] u8) path {
                if c == #char "\"" append(text, "\\\"");
                else if c == #char "\\" append(text, "\\\\");
                else if c == #char "\t" append(text, "\\t");
                else if c == #char "\n" append(text, "\\n");
                else append(text, c);
            }
            append(text, "\"");
        }
        append(text, "\n");
    }
    side(text, "--- ", "a/", to_string(delta.old_file.path), delta.status == .ADDED);
    side(text, "+++ ", "b/", to_string(delta.new_file.path), delta.status == .DELETED);
    rest := patch;
    rest.data += hunks_at;
    rest.count -= hunks_at;
    append(text, rest);
}

// ---- Files changed in the same moment as a checkout ----------------------------------------------------------------

// The index remembers each file's size and times, and a file that still has them is taken as unchanged without being read.
// A file written twice within one tick of the file system's clock (4 ms on many Linux kernels, 1 s on HFS+) can have both
// the same and still differ. Git's rule for that: a file whose time isn't older than the index file's is read anyway. libgit2
// 1.9.7 has the rule, but not everywhere, and an edit made right after a checkout was lost:
//
// - git_apply, git_merge, git_cherrypick, git_revert and git_rebase_next write the index without first looking at such
//   files, as git_index_write does. The index file is then newer than they are, and the rule no longer applies.
// - git_index_read_tree forgets how old the index is, so nothing that compares with it looks at them after that, nor does
//   git_index_write. It's in a mixed git_reset too.
// - git_stash_save compares files with a copy of the index that has no time of its own, so the rule is off.
// - git_index_write doesn't look at what's been staged since the last one. `git add` can't be interrupted there; a program
//   can change a file between [add_path] and [write].
//
// So `look_at_recent_files` reads them, as `git` does before it writes an index, and where one isn't what its entry says, the
// entry forgets the file's time, and everything after that reads the file. An unchanged file's entry stays as it is.
//
// "Older" is by the nanosecond here, as in libgit2. Most builds of `git` go by whole seconds, when they look and when they compare.
// So where a file was edited in its checkout's second, but in a later tick, this and libgit2 tell by its time, and needn't read it;
// such a `git` can't, and takes the file as unchanged once the index file is from a later second.
//
// It changes the index in memory alone, and nothing in it that says what's staged. Nothing here writes the index file: another
// process may be writing it, and only libgit2's operations hold its lock from reading it to writing it. They may also load it
// again once they have the lock, if another process has changed it. So for those, this runs inside the operation, from a
// callback libgit2 makes when it has the lock and has loaded the file.

// `patch`, if given, is about to be written to the working tree, and the index not told: its files' entries forget too.
look_at_recent_files :: (index: *C.git_index, patch: *C.git_diff = null) {
    repo := C.git_index_owner(index);
    if !repo || C.git_repository_is_bare(repo) == 1 || !C.git_index_path(index) return;
    index_path := to_string(C.git_index_path(index));
    seconds, nanoseconds, exists := index_file_time(index_path);
    // If another process has written the file, the index in memory is from an older one, of an unknown time. An entry that's
    // the same in the new file was looked at by whoever wrote that. The others have to be looked at here.
    on_disk: *C.git_index;
    changed := exists && index_file_changed(index, index_path);
    if changed && C.git_index_open(*on_disk, temp_c_string(index_path)) < 0 on_disk = null;
    defer if on_disk C.git_index_free(on_disk);

    for i: 0..cast(int) C.git_index_entrycount(index) - 1 {
        entry := C.git_index_get_byindex(index, cast(u64) i);
        if !entry.mtime.seconds || (entry.flags_extended & JUST_READ) continue;
        // Told not to look: `git update-index --assume-unchanged` and `--skip-worktree`.
        if (entry.flags & ASSUME_UNCHANGED) || (entry.flags_extended & SKIP_WORKTREE) continue;
        if is_older(entry.mtime, seconds, nanoseconds) {
            if !changed continue;
            if on_disk {
                other := C.git_index_get_bypath(on_disk, entry.path, 0);
                if other && same_time(other.mtime, unsigned_seconds(entry.mtime), cast(s64) entry.mtime.nanoseconds) && other.file_size == entry.file_size && memcmp(*other.id, *entry.id, size_of(C.git_oid)) == 0 continue;
            }
        }
        mark := get_temporary_storage_mark();
        if !is_as_staged(repo, entry) forget_time(entry);
        set_temporary_storage_mark(mark);
    }
    if patch for i: 0..cast(int) C.git_diff_num_deltas(patch) - 1 {
        delta := C.git_diff_get_delta(patch, cast(u64) i);
        sides: [2] *u8;
        sides[0], sides[1] = delta.old_file.path, delta.new_file.path;
        for sides if it {
            entry := C.git_index_get_bypath(index, it, 0);
            if entry && entry.mtime.seconds && !is_older(entry.mtime, seconds, nanoseconds) forget_time(entry);
        }
    }
}

JUST_READ :: cast(u16) C.GIT_IDXENTRY_UPTODATE; // libgit2's mark, in memory, on what's been staged since the last write.
ASSUME_UNCHANGED :: cast(u16) 0x8000; // GIT_INDEX_ENTRY_VALID
SKIP_WORKTREE :: cast(u16) 0x4000; // GIT_INDEX_ENTRY_SKIP_WORKTREE

// False if the file's content isn't the entry's. True where it's gone or another kind of thing, which everything sees.
is_as_staged :: (repo: *C.git_repository, entry: *C.git_index_entry) -> bool {
    kind := entry.mode & 0xf000;
    if kind != 0x8000 && kind != 0xa000 return true; // A submodule.
    path := tprint("%1%2", to_string(C.git_repository_workdir(repo)), to_string(entry.path));
    state := link_state(path);
    if state == .ABSENT return true;
    id: C.git_oid;
    if state == .LINK {
        if kind != 0xa000 return true; // A file become a link is seen by that.
        target, ok := link_target(path);
        if !ok || C.git_odb_hash(*id, target.data, cast(u64) target.count, .BLOB) < 0 return false;
    } else {
        // Read whatever its size and time are now: whether libgit2 will see them as the entry's isn't for this to guess.
        // Without filters for a link that's a file holding its target, where core.symlinks is off.
        if C.git_repository_hashfile(*id, repo, entry.path, .BLOB, ifx kind == 0xa000 then "".data else null) < 0 return false;
    }
    return memcmp(*id, *entry.id, size_of(C.git_oid)) == 0;
}

// What the link at `path` says. False on Windows, where it's a question of more than one form.
link_target :: (path: string) -> string, bool {
    #if OS == .WINDOWS {
        return "", false;
    } else {
        libc :: #system_library "libc";
        readlink :: (path: *u8, buffer: *u8, size: u64) -> s64 #foreign libc;
        buffer := NewArray(4096, u8, false,, temp);
        count := readlink(temp_c_string(path), buffer.data, cast(u64) buffer.count);
        if count < 0 || count == buffer.count return "", false;
        return .{ count, buffer.data }, true;
    }
}

// A time libgit2 finds equal to no file's: none has these nanoseconds in the first second of 1970 but by being given them. A `git`
// built to compare whole seconds, as most are, does find it equal to a file whose time is in that second.
forget_time :: (entry: *C.git_index_entry) {
    entry.mtime = .{ seconds = 0, nanoseconds = 999_999_999 };
}

// For a checkout inside an operation that then writes the index: libgit2 calls it when all the files are written. `payload`
// is the repository, which is there as long as a rebase keeps this.
look_after_checkout :: (perfdata: *C.git_checkout_perfdata, payload: *void) #c_call {
    // Not the caller's context, which may be gone: libgit2 keeps this for as long as the rebase is open. A new one has no
    // temporary storage, and what's asked for then comes from the heap and is never freed, so this brings its own.
    new_context: #Context;
    push_context new_context {
        page: [4096] u8 = ---;
        storage: Temporary_Storage_Paged_Alloc;
        storage.data = page.data;
        storage.size = page.count;
        storage.original_data = page.data;
        storage.original_size = page.count;
        storage.overflow_allocator = context.allocator;
        context.temporary_storage = *storage.base;
        defer reset_temporary_storage();

        index: *C.git_index;
        if C.git_repository_index(*index, cast(*C.git_repository) payload) == 0 {
            look_at_recent_files(index);
            C.git_index_free(index);
        }
    }
}

look_inside :: (checkout: *C.git_checkout_options, repo: Git_Repository) {
    checkout.perfdata_cb = look_after_checkout;
    checkout.perfdata_payload = repo.handle;
}

// git_apply has the index's lock when it calls back for the first file, and no callback after its checkout. That would load the
// file if another process changed it, so it's loaded here, for this to last. `delta_cb` and the others are the caller's own.
Apply_Look :: struct {
    repo: Git_Repository;
    patch: *C.git_diff;
    location: Git_Apply_Location;
    caller: *#Context;
    looked: bool;
    kept: Kept_Index;
    staged: [] Staged_At; // As it was before git_apply changed anything.
    delta_cb: C.git_apply_delta_cb;
    hunk_cb: C.git_apply_hunk_cb;
    payload: *void;
}

look_inside_apply :: (delta: *C.git_diff_delta, payload: *void) -> s32 #c_call {
    look := cast(*Apply_Look) payload;
    if !look.looked {
        look.looked = true;
        code: s32;
        push_context look.caller.* {
            index: *C.git_index;
            code = C.git_repository_index(*index, look.repo.handle);
            if code == 0 && look.location != .INDEX code = C.git_index_read(index, 0);
            if code == 0 {
                look_at_recent_files(index, ifx look.location == .WORKDIR then look.patch else null);
                look.kept = keep_loaded(index);
                if look.location != .WORKDIR look.staged = remember_staged(index, look.patch);
            }
            if index C.git_index_free(index);
        }
        if code < 0 return code;
    }
    return ifx look.delta_cb then look.delta_cb(delta, look.payload) else cast(s32) 0;
}

look_inside_apply_hunk :: (hunk: *C.git_diff_hunk, payload: *void) -> s32 #c_call {
    look := cast(*Apply_Look) payload;
    return look.hunk_cb(hunk, look.payload);
}

// Only a file just written can keep its time through a change after [add_path], so those staged within RECENT_SECONDS of their
// last change lose libgit2's mark, and [write] looks at them again.
RECENT_SECONDS :: 3; // More than the coarsest clock of any file system: FAT's is 2 s.

recent_since :: () -> s64 {
    now, _ := to_index_time(current_time_consensus());
    return now - RECENT_SECONDS;
}

check_again_if_recent :: (entry: *C.git_index_entry, since: s64) {
    if !entry || !entry.mtime.seconds || is_older(entry.mtime, since, 0) return;
    entry.flags_extended &= ~JUST_READ;
}

unsigned_seconds :: (time: C.git_index_time) -> s64 {
    return cast(s64) cast,no_check(u32) time.seconds; // Kept in 32 bits, which last until 2106 as unsigned.
}

same_time :: (time: C.git_index_time, seconds: s64, nanoseconds: s64) -> bool {
    return unsigned_seconds(time) == seconds && (cast(s64) time.nanoseconds) == nanoseconds;
}

is_older :: (time: C.git_index_time, seconds: s64, nanoseconds: s64) -> bool {
    own := unsigned_seconds(time);
    return own < seconds || (own == seconds && (cast(s64) time.nanoseconds) < nanoseconds);
}

// When the index file was written; 0, which nothing is older than, if it never was.
index_file_time :: (path: string) -> seconds: s64, nanoseconds: s64, exists: bool {
    written, exists := file_modtime(path);
    if !exists return 0, 0, false;
    seconds, nanoseconds := to_index_time(written);
    return seconds, nanoseconds, true;
}

to_index_time :: (time: Apollo_Time) -> seconds: s64, nanoseconds: s64 {
    BILLION :: 1_000_000_000;
    since_1970 := to_nanoseconds(time - APOLLO_TIME_FOR_JAN_1_1970);
    return since_1970 / BILLION, since_1970 % BILLION;
}

// With `index.skipHash`, which `feature.manyFiles` turns on, `git` writes zeros for the index file's checksum. libgit2 keeps the
// real one in memory, so to it the file has always changed, and each time it looks it loads the file again and drops what
// `look_at_recent_files` has marked. This gives the index in memory the file's zeros, so that libgit2 keeps it, for one
// operation: another process's write with zeros isn't seen meanwhile. `let_go` puts the checksum back.
Kept_Index :: struct {
    index: *C.git_index; // Null if there's nothing to put back.
    checksum: [20] u8;
}

keep_loaded :: (index: *C.git_index) -> Kept_Index {
    kept: Kept_Index;
    path := C.git_index_path(index);
    if !path return kept;
    on_disk, ok := file_checksum(to_string(path));
    if !ok || !is_zero(on_disk) return kept;
    in_memory := cast(*u8) C.git_index_checksum(index);
    memcpy(kept.checksum.data, in_memory, kept.checksum.count);
    memset(in_memory, 0, kept.checksum.count);
    C.git_repository_index(*kept.index, C.git_index_owner(index)); // A reference of its own, until `let_go`.
    return kept;
}

// If libgit2 has written the index since, it has that file's checksum already.
let_go :: (kept: *Kept_Index) {
    if !kept.index return;
    in_memory := cast(*u8) C.git_index_checksum(kept.index);
    now: [20] u8;
    memcpy(now.data, in_memory, now.count);
    if is_zero(now) memcpy(in_memory, kept.checksum.data, now.count);
    C.git_index_free(kept.index);
    kept.index = null;
}

is_zero :: (checksum: [20] u8) -> bool {
    for checksum if it return false;
    return true;
}

// The last 20 bytes of the index file.
file_checksum :: (path: string) -> [20] u8, bool {
    checksum: [20] u8;
    file, opened := file_open(path, log_errors = false);
    if !opened return checksum, false;
    defer file_close(*file);
    length := file_length(file);
    if length < checksum.count || !file_set_position(file, length - checksum.count) return checksum, false;
    ok, count := file_read(file, checksum.data, checksum.count);
    return checksum, ok && count == checksum.count;
}

// Whether the index file isn't the one last loaded or written here: as git_index_read tells, by its last 20 bytes, its checksum.
index_file_changed :: (index: *C.git_index, path: string) -> bool {
    checksum, ok := file_checksum(path);
    return !ok || memcmp(checksum.data, C.git_index_checksum(index), checksum.count) != 0;
}

// ---- The guard on everything that writes to the working tree --------------------------------------------------------

// libgit2 1.9.7 opens the files it writes by path. A symbolic link at the path, or at a folder above it, is followed to
// wherever it points, outside the repository too, and the call reports success. Deleting goes through a folder that is a
// link the same way. `git` never does this.
//
// So the libgit2 calls that write are all at the end of this section, each taking a `Guard_Passed`, which only a guard
// makes, and each refusing without one. tests/workflows.jai checks that no libgit2 call that writes is anywhere else.
//
// A guard goes by names and the disk, never by what libgit2 is expected to do about a link: that was got wrong three times,
// since it depends on libgit2's idea of what was there before, which differs by operation. The rules:
//
// 1. No link at a folder above a path that anything involved names: what's written, HEAD, the index, a stash's commits.
// 2. No link at a path that could be written, unless all that could be written there is a link. Making a link can't go
//    through one: the system refuses to make it where anything is.
// 3. Where there can be conflicts, libgit2 may also write "<path>~<label>", and "_0" and so on after that. So then, no link
//    with "~" in its name, in any folder named, or below a folder with one.
// 4. The same for links the operation makes itself: none above another path it writes, nor with "~" where 3 applies.
// 5. No name that `git` wouldn't check out, in any tree, index or patch involved: see `refuse_bad_name`. Rule 1 is about
//    folders, and a tree entry called "d/f" hides one.
//
// Past these there's one way: this module moves the link out of the working tree before libgit2 runs. See
// `move_links_aside`. It's only for a checkout of the whole tree.
//
// This can't close the race with something changing the working tree during the call: see the README's security note.

// What a guard found. Made only by `guard_result`.
Guard_Passed :: struct {
    passed: bool;
    error: Git_Error;
    links: [] string; // To be moved out of the way by the raw call, in temporary storage.
}

guard_result :: (error: Git_Error, links: [] string = .[]) -> Guard_Passed {
    return .{ error.code == .OK, error, links };
}

// A raw call's failure: the guard's own, if moving links out of the way failed, or else libgit2's.
guarded_error :: (proof: Guard_Passed, code: s32, what: string) -> Git_Error {
    if proof.error.code != .OK return proof.error;
    return make_error(code, what);
}

Link_State :: enum u8 {
    ABSENT;
    NOT_LINK;
    LINK;
    UNKNOWN; // Couldn't tell: treated as a link.
}

// What's at `path`, without following it. A junction on Windows counts as a link. With UNKNOWN, `failure` is the
// system's error number (GetLastError or errno), or -1.
link_state :: (path: string) -> Link_State, failure: s64 {
    #if OS == .WINDOWS {
        Windows_Api :: #import "Windows";
        // The "\\?\" form has no MAX_PATH limit, so a long path gets an answer instead of an error.
        wide_text := copy_string(path,, temp);
        for c, c_index: cast([] u8) wide_text if c == #char "/" wide_text.data[c_index] = #char "\\";
        if has_prefix(wide_text, "\\\\") {
            wide_text.data += 2;
            wide_text.count -= 2;
            wide_text = tprint("\\\\?\\UNC\\%", wide_text);
        } else {
            wide_text = tprint("\\\\?\\%", wide_text);
        }
        CP_UTF8 :: 65001;
        wide_count := Windows_Api.MultiByteToWideChar(CP_UTF8, 0, wide_text.data, cast(s32) wide_text.count, null, 0);
        if wide_count <= 0 return .UNKNOWN, -1;
        wide := NewArray(wide_count + 1, u16,, temp);
        Windows_Api.MultiByteToWideChar(CP_UTF8, 0, wide_text.data, cast(s32) wide_text.count, wide.data, wide_count);
        data: Windows_Api.WIN32_FIND_DATAW;
        handle := Windows_Api.FindFirstFileW(wide.data, *data);
        if handle == Windows_Api.INVALID_HANDLE_VALUE {
            failure := Windows_Api.GetLastError();
            // ERROR_DIRECTORY (267) is what a file where a folder belongs above `path` gives, as ENOTDIR does below. A
            // link above it is found first: the guards look at each folder from the top down.
            ERROR_DIRECTORY :: 267;
            if failure == Windows_Api.ERROR_FILE_NOT_FOUND || failure == Windows_Api.ERROR_PATH_NOT_FOUND || failure == ERROR_DIRECTORY return .ABSENT, 0;
            return .UNKNOWN, cast(s64) failure;
        }
        Windows_Api.FindClose(handle);
        if data.dwFileAttributes & Windows_Api.FILE_ATTRIBUTE_REPARSE_POINT {
            if data.dwReserved0 == 0xa000000c || data.dwReserved0 == 0xa0000003 return .LINK, 0;
        }
        return .NOT_LINK, 0;
    } else {
        POSIX :: #import "POSIX";
        libc :: #system_library "libc";
        readlink :: (path: *u8, buffer: *u8, size: u64) -> s64 #foreign libc;
        // No struct to get right per platform, and it says exactly what's wanted.
        byte: u8;
        if readlink(temp_c_string(path), *byte, 1) >= 0 return .LINK, 0;
        failure := cast(s32) POSIX.errno();
        if failure == 2 || failure == 20 return .ABSENT, 0; // ENOENT, ENOTDIR.
        if failure == 22 return .NOT_LINK, 0; // EINVAL.
        return .UNKNOWN, failure;
    }
}

Strings :: #import "String";

// When a link at a path to be written may be moved out of the way instead of refused.
Link_Replacement :: enum u8 {
    NEVER;
    IF_UNCHANGED; // A tracked link, as HEAD and the index have it: what a checkout without force may replace.
    IF_TRACKED; // Any link where HEAD or the index has something: what a forced checkout replaces.
}

Scan_Role :: enum u8 {
    NAMED; // Only the names are looked at, not the disk.
    REMOVED; // These may be deleted. Deleting a link doesn't touch what it points to, so only the folders above matter.
    WRITTEN; // These may be written.
}

Scanned_Folder :: struct {
    state: Link_State;
    written: bool; // Above a path that may be written.
}

Write_Guard :: struct {
    repo: Git_Repository;
    what: string;
    top: string;
    replacement: Link_Replacement;
    links_are_links: bool; // Or files holding the target's path, with core.symlinks off.
    head: *C.git_tree;
    index: *C.git_index;
    folders: Table(string, Scanned_Folder); // Each folder named, without its last "/". The keys are the guard's.
    new_links: [..] string; // Links that may be written.
    replaced: [..] string; // Links on disk to be moved out of the way.
    refusal: Git_Error;
}

start_guard :: (repo: Git_Repository, what: string) -> Write_Guard {
    g: Write_Guard;
    g.repo = repo;
    g.what = what;
    g.top = workdir(repo);
    g.head = head_tree_or_null(repo);
    if C.git_repository_index(*g.index, repo.handle) < 0 g.index = null;
    g.links_are_links = true;
    config, error := open_config(repo);
    defer close(*config);
    if error.code == .OK {
        symlinks, symlinks_error := get_bool(config, "core.symlinks");
        if symlinks_error.code == .OK g.links_are_links = symlinks;
        else if symlinks_error.code != .NOT_FOUND g.links_are_links = false;
    }
    return g;
}

// Ends a guard: says what was refused, or which links are to be moved out of the way.
finish_guard :: (g: *Write_Guard) -> Guard_Passed {
    if g.refusal.code == .OK refuse_new_links_above(g);
    links := NewArray(g.replaced.count, string,, temp);
    for g.replaced links[it_index] = copy_temporary_string(it);
    if g.head C.git_tree_free(g.head);
    if g.index C.git_index_free(g.index);
    for * g.folders free(it_index);
    deinit(*g.folders);
    for g.new_links free(it);
    array_free(g.new_links);
    for g.replaced free(it);
    array_free(g.replaced);
    refusal := g.refusal;
    g.* = .{};
    if refusal.code != .OK return guard_result(refusal);
    return guard_result(.{}, links);
}

refuse_link :: (g: *Write_Guard, path: string, link: string) {
    if g.refusal.code != .OK return;
    g.refusal = .{ .CONFLICT, .CHECKOUT, tprint("git2.%: '%' could be written through the symbolic link '%': nothing was changed", g.what, path, link) };
}

refuse_unknown :: (g: *Write_Guard, path: string, failure: s64) {
    if g.refusal.code != .OK return;
    g.refusal = .{ .CONFLICT, .CHECKOUT, tprint("git2.%: couldn't tell whether '%' is a symbolic link (system error %): nothing was changed", g.what, path, failure) };
}

// libgit2 writes the index last, after the files, and only then finds that another process has it locked. `git` looks first.
refuse_locked_index :: (g: *Write_Guard) {
    if g.refusal.code != .OK || !g.index return;
    path := C.git_index_path(g.index);
    if !path || link_state(tprint("%.lock", to_string(path))) == .ABSENT return;
    g.refusal = .{ .LOCKED, .INDEX, tprint("git2.%: the index is locked: there's a '%.lock', from another process or one that crashed: nothing was changed", g.what, to_string(path)) };
}

refuse_new_link :: (g: *Write_Guard, link: string) {
    if g.refusal.code != .OK return;
    g.refusal = .{ .CONFLICT, .CHECKOUT, tprint("git2.%: this would make the symbolic link '%', and something else could then be written through it: nothing was changed", g.what, link) };
}

// Names that `git` refuses to check out (its verify_path) or reports in a tree (`git fsck`), on every system, since
// what's harmless on one isn't on another:
//
// - Nothing at all, "." and "..", and a name with "/" in it, which no folder was looked at for.
// - ".git" in any case, and what some file system takes for it: with invisible characters that macOS ignores, or on Windows
//   with dots, spaces or ":stream" after it, its short name "git~1", or any of those after or before a "\".
// - The same disguises of ".gitmodules", if it's a link.
//
// On Windows, also what Windows can't have or takes for something else: a "\", any of `:*?"<>|`, a control character, a dot or
// space at the end, or a device's name such as "aux" or "con.txt".
bad_name :: (name: string, is_link: bool, windows := OS == .WINDOWS) -> reason: string {
    if !name return "it's empty";
    if name == "." || name == ".." return "it's a folder's name for itself or the one above";
    for cast([] u8) name if it == #char "/" return "it has a \"/\" in it";

    // As macOS sees it, without the characters it ignores.
    seen := NewArray(name.count, u8, false,, temp);
    count := 0;
    i := 0;
    while i < name.count {
        if i + 2 < name.count {
            a, b, c := name[i], name[i + 1], name[i + 2];
            ignored := a == 0xe2 && b == 0x80 && ((c >= 0x8c && c <= 0x8f) || (c >= 0xaa && c <= 0xae));
            ignored ||= a == 0xe2 && b == 0x81 && c >= 0xaa && c <= 0xaf;
            ignored ||= a == 0xef && b == 0xbb && c == 0xbf;
            if ignored {
                i += 3;
                continue;
            }
        }
        seen[count] = name[i];
        count += 1;
        i += 1;
    }
    on_macos := string.{ count, seen.data };
    DOT_GIT :: "it's .git, or some system takes it for that";
    DOT_GITMODULES :: "it's a link where .gitmodules belongs, or some system takes it for that";
    if Strings.equal_nocase(on_macos, ".git") return DOT_GIT;
    if is_link && Strings.equal_nocase(on_macos, ".gitmodules") return DOT_GITMODULES;

    // As Windows sees it, each part between "\"s, without a stream's name, and without dots and spaces at the end.
    start := 0;
    for at: 0..name.count {
        if at < name.count && name[at] != #char "\\" continue;
        part := string.{ at - start, name.data + start };
        start = at + 1;
        for cast([] u8) part if it == #char ":" {
            part.count = it_index;
            break;
        }
        while part.count && (part[part.count - 1] == #char "." || part[part.count - 1] == #char " ") part.count -= 1;
        if Strings.equal_nocase(part, ".git") || Strings.equal_nocase(part, "git~1") return DOT_GIT;
        if is_link && (Strings.equal_nocase(part, ".gitmodules") || is_short_gitmodules(part)) return DOT_GITMODULES;
    }

    if !windows return "";
    for cast([] u8) name {
        if it < 32 return "Windows can't have a control character in a name";
        if it == {
            case #char "\\"; #through;
            case #char ":"; #through;
            case #char "*"; #through;
            case #char "?"; #through;
            case #char "\""; #through;
            case #char "<"; #through;
            case #char ">"; #through;
            case #char "|"; return "Windows can't have that character in a name";
        }
    }
    last := name[name.count - 1];
    if last == #char "." || last == #char " " return "Windows drops a dot or space at the end";
    device := name;
    for cast([] u8) name if it == #char "." {
        device.count = it_index;
        break;
    }
    while device.count && device[device.count - 1] == #char " " device.count -= 1;
    DEVICE :: "Windows has a device of that name";
    for string.["con", "prn", "aux", "nul", "conin$", "conout$"] if Strings.equal_nocase(device, it) return DEVICE;
    if device.count >= 4 {
        port := string.{ 3, device.data };
        number := string.{ device.count - 3, device.data + 3 };
        if Strings.equal_nocase(port, "com") || Strings.equal_nocase(port, "lpt") {
            if number.count == 1 && number[0] >= #char "1" && number[0] <= #char "9" return DEVICE;
            if number == "¹" || number == "²" || number == "³" return DEVICE;
        }
    }
    return "";
}

// The short names Windows could give ".gitmodules": "gitmod~1" to 4 and then, from a hash, "gi7eba~1" and the like.
is_short_gitmodules :: (name: string) -> bool {
    if name.count != 8 return false;
    tilde := -1;
    for cast([] u8) name if it == #char "~" {
        tilde = it_index;
        break;
    }
    if tilde < 1 || tilde > 6 return false;
    stem := string.{ tilde, name.data };
    if Strings.equal_nocase(stem, "gitmod") return name[7] >= #char "1" && name[7] <= #char "4";
    if !Strings.equal_nocase(stem, .{ tilde, "gi7eba".data }) return false;
    for tilde + 1..7 if name[it] < #char "0" || name[it] > #char "9" return false;
    return name[tilde + 1] != #char "0";
}

refuse_bad_name :: (g: *Write_Guard, path: string, reason: string) {
    if g.refusal.code != .OK return;
    g.refusal = .{ .INVALID, .TREE, tprint("git2.%: the name '%' can't be checked out: %: nothing was changed", g.what, path, reason) };
}

// How a tree's entries are ordered: by their bytes, a folder as if its name ended in "/".
entry_before :: (a: string, a_is_tree: bool, b: string, b_is_tree: bool) -> bool {
    for 0..min(a.count, b.count) - 1 if a[it] != b[it] return a[it] < b[it];
    next :: (s: string, is_tree: bool, i: int) -> int {
        if i < s.count return s[i];
        return ifx is_tree && i == s.count then #char "/" else 0;
    }
    i := min(a.count, b.count);
    return next(a, a_is_tree, i) < next(b, b_is_tree, i);
}

// Looks at a folder, once, and refuses if it's a link.
scan_folder :: (g: *Write_Guard, folder: string, below: string, role: Scan_Role, parent_absent: bool) -> Link_State {
    known := table_find_pointer(*g.folders, folder);
    if known {
        if role == .WRITTEN known.written = true;
        return known.state;
    }
    state := Link_State.ABSENT;
    if !parent_absent {
        failure: s64;
        state, failure = link_state(tprint("%1%2", g.top, folder));
        if state == .LINK refuse_link(g, below, folder);
        if state == .UNKNOWN refuse_unknown(g, folder, failure);
    }
    table_add(*g.folders, copy_string(folder), .{ state, role == .WRITTEN });
    return state;
}

// One path, that isn't a folder, whose folders have been looked at.
scan_leaf :: (g: *Write_Guard, path: string, mode: u32, role: Scan_Role, parent_absent: bool) {
    if role != .WRITTEN return;
    is_link := mode == cast(u32) Git_File_Mode.LINK && g.links_are_links;
    if is_link array_add(*g.new_links, copy_string(path));
    if parent_absent return;
    state, failure := link_state(tprint("%1%2", g.top, path));
    if state == .UNKNOWN refuse_unknown(g, path, failure);
    if state != .LINK || is_link return;
    if can_replace(g, path, mode) array_add(*g.replaced, copy_string(path));
    else refuse_link(g, path, path);
}

can_replace :: (g: *Write_Guard, path: string, mode: u32) -> bool {
    if g.replacement == .NEVER return false;
    head_mode: u32;
    if g.head {
        entry: *C.git_tree_entry;
        if C.git_tree_entry_bypath(*entry, g.head, temp_c_string(path)) == 0 {
            head_mode = cast(u32) C.git_tree_entry_filemode(entry);
            C.git_tree_entry_free(entry);
        }
    }
    if g.replacement == .IF_TRACKED {
        return head_mode != 0 || (g.index && C.git_index_get_bypath(g.index, temp_c_string(path), 0) != null);
    }
    // With core.symlinks off, replacing a link with a link would turn every one into a file.
    LINK :: cast(u32) Git_File_Mode.LINK;
    if head_mode != LINK || mode == LINK return false;
    status_now, error := file_status(g.repo, path);
    return error.code == .OK && !status_now;
}

// Goes through a tree's paths. Each tree must be one that `git` would write: names in order, none twice. libgit2 searches
// trees by halves, so an entry out of order can't be found by its name. 2048 folders deep is as far as `git` goes by default.
MAX_TREE_DEPTH :: 2048;
scan_tree :: (g: *Write_Guard, tree: *C.git_tree, role: Scan_Role, prefix := "", parent_absent := false, depth := 0) {
    if g.refusal.code != .OK return;
    if depth > MAX_TREE_DEPTH {
        refuse_bad_name(g, "...", "its folders are more than 2048 deep");
        return;
    }
    count := cast(int) C.git_tree_entrycount(tree);
    for i: 0..count - 1 {
        mark := get_temporary_storage_mark();
        defer if g.refusal.code == .OK set_temporary_storage_mark(mark); // A refusal's message is in there.
        entry := C.git_tree_entry_byindex(tree, cast(u64) i);
        name := to_string(C.git_tree_entry_name(entry));
        path := tprint("%1%2", prefix, name);
        mode := cast(u32) C.git_tree_entry_filemode(entry);
        is_tree := C.git_tree_entry_type(entry) == .TREE;
        reason := bad_name(name, mode == cast(u32) Git_File_Mode.LINK, OS == .WINDOWS && role != .NAMED);
        if reason {
            refuse_bad_name(g, path, reason);
            return;
        }
        // A file, a folder, a link or a submodule. libgit2's merges crash on an entry of none of these.
        kind := (cast(u32) C.git_tree_entry_filemode_raw(entry)) & 0xf000;
        if kind != 0x8000 && kind != 0x4000 && kind != 0xa000 && kind != 0xe000 {
            refuse_bad_name(g, path, "it's neither a file, a folder, a link nor a submodule");
            return;
        }
        if i {
            before := C.git_tree_entry_byindex(tree, cast(u64) i - 1);
            in_order := entry_before(to_string(C.git_tree_entry_name(before)), C.git_tree_entry_type(before) == .TREE, name, is_tree);
            // A file and a folder of one name can have others between them, which all start with it.
            twice := false;
            j := i - 1;
            while j >= 0 && !twice {
                other := to_string(C.git_tree_entry_name(C.git_tree_entry_byindex(tree, cast(u64) j)));
                if !has_prefix(other, name) break;
                twice = other == name;
                j -= 1;
            }
            if twice || !in_order {
                refuse_bad_name(g, path, ifx twice then "its folder has it twice" else "its folder's names are out of order");
                return;
            }
        }
        if !is_tree {
            scan_leaf(g, path, mode, role, parent_absent);
            if g.refusal.code != .OK return;
            continue;
        }
        state := Link_State.ABSENT;
        if role != .NAMED state = scan_folder(g, path, tprint("%/...", path), role, parent_absent);
        if g.refusal.code != .OK return;
        object: *C.git_object;
        if C.git_tree_entry_to_object(*object, g.repo.handle, entry) < 0 {
            refuse_unknown(g, path, -1);
            return;
        }
        defer C.git_object_free(object);
        if C.git_object_type(object) != .TREE {
            refuse_bad_name(g, path, "it's a folder in name only");
            return;
        }
        scan_tree(g, cast(*C.git_tree) object, role, tprint("%/", path), state == .ABSENT, depth + 1);
        if g.refusal.code != .OK return;
    }
}

// The same for one path from a list, such as an index or a patch.
scan_path :: (g: *Write_Guard, path: string, mode: u32, role := Scan_Role.WRITTEN, check_names := true) {
    if g.refusal.code != .OK return;
    mark := get_temporary_storage_mark();
    defer if g.refusal.code == .OK set_temporary_storage_mark(mark);
    absent := false;
    start := 0;
    for i: 0..path.count {
        if i < path.count && path[i] != #char "/" continue;
        if check_names {
            last := i == path.count;
            reason := bad_name(.{ i - start, path.data + start }, last && mode == cast(u32) Git_File_Mode.LINK);
            if reason {
                refuse_bad_name(g, path, reason);
                return;
            }
        }
        start = i + 1;
        if i == path.count break;
        folder := path;
        folder.count = i;
        if scan_folder(g, folder, path, role, absent) == .ABSENT absent = true;
        if g.refusal.code != .OK return;
    }
    scan_leaf(g, path, mode, role, absent);
}

// An index's paths. What's conflicted counts as a file: see `checkout_create_conflicts` in checkout.c for all it may be.
scan_index :: (g: *Write_Guard, index: *C.git_index, role: Scan_Role) -> conflicts: bool {
    conflicts := false;
    for i: 0..cast(int) C.git_index_entrycount(index) - 1 {
        if g.refusal.code != .OK break;
        entry := C.git_index_get_byindex(index, cast(u64) i);
        conflicted := C.git_index_entry_stage(entry) != 0;
        if conflicted conflicts = true;
        scan_path(g, to_string(entry.path), ifx conflicted then cast(u32) 0 else entry.mode, role);
    }
    return conflicts;
}

// What's here now, as HEAD and the index have it: the index as this process holds it, and as it is on disk, which libgit2
// may read again.
scan_current :: (g: *Write_Guard, role: Scan_Role) {
    if g.head scan_tree(g, g.head, role);
    if !g.index return;
    scan_index(g, g.index, role);
    index_path := C.git_index_path(g.index);
    if !index_path return;
    on_disk: *C.git_index;
    if C.git_index_open(*on_disk, index_path) < 0 return; // libgit2 will fail on it too.
    defer C.git_index_free(on_disk);
    scan_index(g, on_disk, role);
}

// Where libgit2 may write "<path>~<label>" for a conflict. It checks only that nothing it can reach is there, which a
// dangling link passes. What it's called isn't worked out here: any link with "~" in its name will do, or one below a
// folder with "~", since a label can have a "/".
scan_side_files :: (g: *Write_Guard) {
    for g.new_links {
        for c: cast([] u8) it if c == #char "~" {
            refuse_new_link(g, it);
            return;
        }
    }
    Looking :: struct {
        g: *Write_Guard;
        folder: string;
        everything: bool;
    }
    look :: (g: *Write_Guard, folder: string, everything: bool) {
        looking := Looking.{ g, folder, everything };
        listed := visit_files(tprint("%1%2", g.top, folder), everything, *looking, (info: *File_Visit_Info, looking: *Looking) {
            if looking.g.refusal.code != .OK return;
            has_tilde := looking.everything;
            for c: cast([] u8) info.short_name if c == #char "~" has_tilde = true;
            if !has_tilde return;
            name := tprint("%1%2%3", looking.folder, ifx looking.folder then "/" else "", info.short_name);
            state, failure := link_state(info.full_name);
            if state == .LINK refuse_link(looking.g, "a conflict's side file", name);
            else if state == .UNKNOWN refuse_unknown(looking.g, name, failure);
            else if info.is_directory && !looking.everything look(looking.g, name, true);
        }, visit_directories = true, follow_directory_symlinks = false);
        if !listed refuse_unknown(g, folder, -1);
    }
    look(g, "", false);
    for * note, folder: g.folders {
        if g.refusal.code != .OK return;
        if !note.written || note.state != .NOT_LINK continue;
        is_folder, exists := is_directory(tprint("%1%2", g.top, folder));
        if exists && is_folder look(g, folder, false);
    }
}

// A link this would make, where something else it writes has a folder. Submodules' folders and conflicts are written
// after links.
refuse_new_links_above :: (g: *Write_Guard) {
    if !g.new_links.count return;
    ignore_case := false;
    config, error := open_config(g.repo);
    defer close(*config);
    if error.code == .OK ignore_case = get_bool(config, "core.ignorecase");
    for link: g.new_links {
        note := table_find_pointer(*g.folders, link);
        if note && note.written {
            refuse_new_link(g, link);
            return;
        }
        if !ignore_case continue;
        for * other, folder: g.folders if other.written && Strings.equal_nocase(folder, link) {
            refuse_new_link(g, link);
            return;
        }
    }
}

// Before two commits are merged, even in memory: libgit2 1.9.7 crashes on some trees that `git` wouldn't write. `parents` adds
// `theirs`'s parents, for a cherry-pick or revert, and otherwise it's what both come from that counts.
refuse_broken_commits :: (repo: Git_Repository, ours: *C.git_commit, theirs: *C.git_commit, what: string, parents := false) -> Git_Error {
    g := start_guard(repo, what);
    scan_commit :: (g: *Write_Guard, commit: *C.git_commit) {
        tree: *C.git_tree;
        if C.git_commit_tree(*tree, commit) < 0 {
            if g.refusal.code == .OK g.refusal = make_error(-1, g.what);
            return;
        }
        defer C.git_tree_free(tree);
        scan_tree(g, tree, .NAMED);
    }
    scan_bases :: (g: *Write_Guard, one: *C.git_oid, two: *C.git_oid, depth: int) {
        bases: C.git_oidarray;
        if C.git_merge_bases(*bases, g.repo.handle, one, two) < 0 return; // None.
        defer C.git_oidarray_dispose(*bases);
        for 0..cast(int) bases.count - 1 {
            commit: *C.git_commit;
            if C.git_commit_lookup(*commit, g.repo.handle, bases.ids + it) < 0 continue;
            scan_commit(g, commit);
            C.git_commit_free(commit);
            // Several are themselves merged first.
            if it && depth < 8 scan_bases(g, bases.ids + it - 1, bases.ids + it, depth + 1);
        }
    }
    scan_commit(*g, ours);
    scan_commit(*g, theirs);
    if parents {
        for 0..cast(int) C.git_commit_parentcount(theirs) - 1 {
            parent: *C.git_commit;
            if C.git_commit_parent(*parent, theirs, cast(u32) it) < 0 continue; // Not here, as in a shallow clone.
            scan_commit(*g, parent);
            C.git_commit_free(parent);
        }
    } else {
        scan_bases(*g, C.git_commit_id(ours), C.git_commit_id(theirs), 0);
    }
    return finish_guard(*g).error;
}

// True if HEAD has a commit, which goes in `out`, for the caller to free.
head_commit_or_null :: (repo: Git_Repository, out: **C.git_commit) -> bool {
    id: Git_Oid;
    if C.git_reference_name_to_id(c_oid(*id), repo.handle, "HEAD") < 0 return false;
    return C.git_commit_lookup(out, repo.handle, c_oid(*id)) == 0;
}

// The commit a rebase will replay next, worked out on HEAD as libgit2 will do it.
guard_next_operation :: (rebase: *Git_Rebase) -> Guard_Passed {
    count := C.git_rebase_operation_entrycount(rebase.handle);
    current := C.git_rebase_operation_current(rebase.handle);
    next := ifx current == 0xffff_ffff_ffff_ffff then cast(u64) 0 else current + 1;
    if next >= count return guard_result(.{}); // libgit2 will end it, writing nothing.
    operation := C.git_rebase_operation_byindex(rebase.handle, next);
    if !operation return guard_result(invalid("next_operation", "no such operation"));
    commit: *C.git_commit;
    code := C.git_commit_lookup(*commit, rebase.repo.handle, *operation.id);
    if code < 0 return guard_result(make_error(code, "next_operation"));
    defer C.git_commit_free(commit);
    ours: *C.git_commit;
    if !head_commit_or_null(rebase.repo, *ours) return guard_result(invalid("next_operation", "no HEAD to replay onto"));
    defer C.git_commit_free(ours);
    merge_options := to_c(rebase.merge);
    result: *C.git_index;
    broken := refuse_broken_commits(rebase.repo, ours, commit, "next_operation", parents = true);
    if broken.code != .OK return guard_result(broken);
    code = C.git_cherrypick_commit(*result, rebase.repo.handle, commit, ours, 0, *merge_options);
    if code < 0 return guard_result(make_error(code, "next_operation"));
    return guard_merge_result(rebase.repo, result, "next_operation");
}

head_tree_or_null :: (repo: Git_Repository) -> *C.git_tree {
    object: *C.git_object;
    if C.git_revparse_single(*object, repo.handle, "HEAD^{tree}") < 0 return null;
    return cast(*C.git_tree) object;
}

// Before a checkout of `target`, a commit, tag or tree. `paths`, `.DRY_RUN` and `.UPDATE_ONLY` don't narrow what's looked at,
// but with `paths` or `.UPDATE_ONLY` nothing is moved out of the way: it might not be written again. Nor without
// `may_move_links`.
guard_checkout :: (repo: Git_Repository, target: Git_Oid, options: Git_Checkout_Options, what: string, may_move_links := true, stashing := false) -> Guard_Passed {
    if is_bare(repo) return guard_result(.{}); // libgit2 refuses, with no working tree to write.
    object: *C.git_object;
    if C.git_object_lookup(*object, repo.handle, c_oid(*target), .ANY) < 0 return guard_result(.{}); // Nor anything to write.
    defer C.git_object_free(object);
    peeled: *C.git_object;
    if C.git_object_peel(*peeled, object, .TREE) < 0 return guard_result(.{}); // Nor here.
    defer C.git_object_free(peeled);
    tree := cast(*C.git_tree) peeled;

    forced := (options.strategy & .FORCE) != 0;
    g := start_guard(repo, what);
    if may_move_links && !options.paths.count && !(options.strategy & .UPDATE_ONLY) {
        g.replacement = ifx forced then Link_Replacement.IF_TRACKED else .IF_UNCHANGED;
    }
    if !(options.strategy & (.DRY_RUN | .DONT_UPDATE_INDEX)) refuse_locked_index(*g);
    scan_tree(*g, tree, .WRITTEN);
    scan_current(*g, .REMOVED);
    if g.refusal.code == .OK {
        keeper, keep_error := file_kept_by_git(repo, tree, what, forced);
        if keep_error.code != .OK g.refusal = keep_error;
        else if keeper g.refusal = .{ .CONFLICT, .CHECKOUT, tprint("git2.%: the untracked '%' is in the way of a file becoming a folder or a folder a file: move it first", what, keeper) };
    }
    if g.refusal.code == .OK && forced && (stashing || !options.paths.count) {
        // `git` too writes over a file that's marked --assume-unchanged, but a stash shouldn't.
        marked := edited_though_marked(repo, tree, options.paths, ifx stashing then ASSUME_UNCHANGED else 0);
        if marked g.refusal = .{ .CONFLICT, .CHECKOUT, tprint("git2.%: '%' is marked --skip-worktree or --assume-unchanged, and has edits that would be lost: move it away first", what, marked) };
    }
    return finish_guard(*g);
}

// Before a merge, cherry-pick or revert, whose result is worked out here the same way, in memory. Frees `result`.
guard_merge_result :: (repo: Git_Repository, result: *C.git_index, what: string) -> Guard_Passed {
    defer C.git_index_free(result);
    g := start_guard(repo, what);
    conflicts := scan_index(*g, result, .WRITTEN);
    scan_current(*g, .REMOVED);
    if conflicts && g.refusal.code == .OK scan_side_files(*g);
    return finish_guard(*g);
}

// ---- What a stash may take away
//
// libgit2 1.9.7 makes stashes that leave something out, in more ways than one, and applies them over files that are in no commit. So
// neither is left to what it's known to get wrong: whatever is on disk where a stash operation writes or removes has to be in the stash,
// or be what's written. These only look, and don't follow a link.

On_Disk :: enum { NOTHING; FILE; FOLDER; LINK; }

look_on_disk :: (top: string, path: string) -> On_Disk {
    on_disk := tprint("%1%2", top, path);
    state := link_state(on_disk);
    if state == .ABSENT return .NOTHING;
    if state == .LINK return .LINK;
    is_folder, exists := is_directory(on_disk);
    return ifx !exists then On_Disk.NOTHING else ifx is_folder then .FOLDER else .FILE;
}

// Whether the file or link at `path` has the content of `id`: as it would be committed, or just as it is.
has_content :: (repo: Git_Repository, top: string, path: string, there: On_Disk, id: *C.git_oid) -> bool {
    actual: C.git_oid;
    same :: () -> bool #expand { return memcmp(*`actual, `id, size_of(C.git_oid)) == 0; }
    // This reads the link itself, on Windows too. It writes an object to do so, which nothing refers to.
    if there == .LINK return C.git_blob_create_from_workdir(*actual, repo.handle, temp_c_string(path)) == 0 && same();
    c_path := temp_c_string(path);
    if C.git_repository_hashfile(*actual, repo.handle, c_path, .BLOB, null) == 0 && same() return true;
    return C.git_repository_hashfile(*actual, repo.handle, c_path, .BLOB, "\0".data) == 0 && same();
}

// The first file or link in the folder `path` that `keeps` doesn't say yes to, or the folder itself if it can't be listed. "" if none.
first_below :: (top: string, path: string, data: $T, keeps: (data: T, name: string, there: On_Disk) -> bool) -> string {
    Looking :: struct { top: string; data: T; keeps: (data: T, name: string, there: On_Disk) -> bool; found: string; }
    looking := Looking.{ top, data, keeps, "" };
    listed := visit_files(tprint("%1%2", top, path), true, *looking, (info: *File_Visit_Info, looking: *Looking) {
        if looking.found return;
        name := info.full_name;
        name.data += looking.top.count;
        name.count -= looking.top.count;
        if !looking.keeps(looking.data, name, ifx info.is_symlink then On_Disk.LINK else .FILE) looking.found = copy_temporary_string(name);
    }, visit_files = true, visit_directories = false, visit_symlinks = true, follow_directory_symlinks = false);
    return ifx !listed then path else looking.found;
}

// A file that libgit2 is told not to look at, by `git update-index --skip-worktree` or `--assume-unchanged`, and that's been edited all the
// same. libgit2 1.9.7 leaves it out of a stash, and writes over it in a reset. "" if there's none, or `target` has the same.
edited_though_marked :: (repo: Git_Repository, target: *C.git_tree, paths: [] string, assume_unchanged: u16) -> string {
    index: *C.git_index;
    if C.git_repository_index(*index, repo.handle) < 0 return "";
    defer C.git_index_free(index);
    top := workdir(repo);
    for 0..cast(int) C.git_index_entrycount(index) - 1 {
        entry := C.git_index_get_byindex(index, cast(u64) it);
        if !(entry.flags & assume_unchanged) && !(entry.flags_extended & SKIP_WORKTREE) continue;
        path := to_string(entry.path);
        if entry.mode == cast(u32) Git_File_Mode.COMMIT || (paths.count && !array_find(paths, path)) continue;
        there := look_on_disk(top, path);
        if there == .NOTHING || (there != .FOLDER && has_content(repo, top, path, there, *entry.id)) continue;
        written: *C.git_tree_entry;
        if C.git_tree_entry_bypath(*written, target, entry.path) == 0 {
            defer C.git_tree_entry_free(written);
            if there != .FOLDER && has_content(repo, top, path, there, C.git_tree_entry_id(written)) continue;
        }
        return copy_temporary_string(path);
    }
    return "";
}

// What the reset after a stash would take away that the stash, or the reset itself, doesn't have. `target` is what it resets to. "" if
// nothing. Only paths that differ between HEAD, the index and the disk can be that, and what's above and below them.
left_out_of_stash :: (repo: Git_Repository, stash: Git_Oid, target: Git_Oid, options: Git_Stash_Options) -> string, Git_Error {
    Looking :: struct {
        repo: Git_Repository;
        top: string;
        index: *C.git_index;
        trees: [3] *C.git_tree; // The stash's own, that of its untracked files if it has one, and what's reset to. What was staged doesn't count: a pop doesn't bring that back.
    }
    looking: Looking;
    looking.repo = repo;
    looking.top = workdir(repo);
    defer for looking.trees if it C.git_tree_free(it);
    commit: *C.git_commit;
    code := C.git_commit_lookup(*commit, repo.handle, c_oid(*stash));
    if code < 0 return "", make_error(code, "stash_save");
    defer C.git_commit_free(commit);
    code = C.git_commit_tree(*looking.trees[0], commit);
    if code < 0 return "", make_error(code, "stash_save");
    if C.git_commit_parentcount(commit) > 2 {
        new_files: *C.git_commit;
        code = C.git_commit_parent(*new_files, commit, 2);
        if code < 0 return "", make_error(code, "stash_save");
        defer C.git_commit_free(new_files);
        code = C.git_commit_tree(*looking.trees[1], new_files);
        if code < 0 return "", make_error(code, "stash_save");
    }
    object, peeled: *C.git_object;
    code = C.git_object_lookup(*object, repo.handle, c_oid(*target), .ANY);
    if code < 0 return "", make_error(code, "stash_save");
    defer C.git_object_free(object);
    code = C.git_object_peel(*peeled, object, .TREE);
    if code < 0 return "", make_error(code, "stash_save");
    looking.trees[2] = cast(*C.git_tree) peeled;
    code = C.git_repository_index(*looking.index, repo.handle);
    if code < 0 return "", make_error(code, "stash_save");
    defer C.git_index_free(looking.index);

    is_kept :: (looking: *Looking, path: string, there: On_Disk) -> bool {
        auto_release_temp();
        for looking.trees if it {
            entry: *C.git_tree_entry;
            if C.git_tree_entry_bypath(*entry, it, temp_c_string(path)) != 0 continue;
            defer C.git_tree_entry_free(entry);
            if C.git_tree_entry_type(entry) == .BLOB && has_content(looking.repo, looking.top, path, there, C.git_tree_entry_id(entry)) return true;
        }
        return false;
    }
    is_written :: (looking: *Looking, path: string) -> bool {
        entry: *C.git_tree_entry;
        if C.git_tree_entry_bypath(*entry, looking.trees[2], temp_c_string(path)) != 0 return false;
        defer C.git_tree_entry_free(entry);
        return C.git_tree_entry_type(entry) == .BLOB;
    }
    look_at :: (looking: *Looking, path: string) -> string {
        there := look_on_disk(looking.top, path);
        if there == {
            case .FILE; #through;
            case .LINK;
                return ifx is_kept(looking, path, there) then "" else path;
            case .FOLDER;
                // It's left there if no file goes in its place, as a repository in the working tree is.
                if is_written(looking, path) return first_below(looking.top, path, looking, is_kept);
            case .NOTHING;
                // A file where there was a folder. The reset takes it away even if it writes nothing there.
                for 1..path.count - 1 if path[it] == #char "/" {
                    above := string.{ it, path.data };
                    kind := look_on_disk(looking.top, above);
                    if (kind == .FILE || kind == .LINK) && !is_kept(looking, above, kind) return above;
                }
        }
        return "";
    }

    opts: C.git_diff_options;
    C.git_diff_options_init(*opts, C.GIT_DIFF_OPTIONS_VERSION);
    opts.ignore_submodules = .ALL;
    diffs: [2] *C.git_diff;
    defer for diffs if it C.git_diff_free(it);
    head := head_tree_or_null(repo);
    defer if head C.git_tree_free(head);
    code = C.git_diff_tree_to_index(*diffs[0], repo.handle, head, looking.index, *opts);
    if code < 0 return "", make_error(code, "stash_save");
    opts.flags |= cast(u32) C.git_diff_option_t.INCLUDE_TYPECHANGE;
    if options.include_untracked || options.include_ignored opts.flags |= cast(u32) C.git_diff_option_t.INCLUDE_UNTRACKED;
    if options.include_untracked || options.include_ignored opts.flags |= cast(u32) C.git_diff_option_t.RECURSE_UNTRACKED_DIRS;
    if options.include_ignored opts.flags |= cast(u32) C.git_diff_option_t.INCLUDE_IGNORED;
    if options.include_ignored opts.flags |= cast(u32) C.git_diff_option_t.RECURSE_IGNORED_DIRS;
    code = C.git_diff_index_to_workdir(*diffs[1], repo.handle, looking.index, *opts);
    if code < 0 return "", make_error(code, "stash_save");
    for diff: diffs for 0..cast(int) C.git_diff_num_deltas(diff) - 1 {
        delta := C.git_diff_get_delta(diff, cast(u64) it);
        path := to_string(delta.old_file.path);
        if delta.status == .UNTRACKED && !options.include_untracked continue; // New files go only if they're stashed as such.
        if options.paths.count && !array_find(options.paths, path) continue;
        lost := look_at(*looking, path);
        if lost return copy_temporary_string(lost), .{};
    }
    return "", .{};
}

// Removes this stash from the list, wherever it is by now, and no other. As libgit2's git_stash_drop does, but that goes by number, and
// another process may have made a stash since: here it's looked for while the list is locked. False if it isn't there or can't be removed.
take_back_stash :: (repo: Git_Repository, id: *Git_Oid) -> bool {
    LIST :: "refs/stash";
    change: *C.git_transaction;
    if C.git_transaction_new(*change, repo.handle) < 0 return false;
    defer C.git_transaction_free(change);
    if C.git_transaction_lock_ref(change, LIST) < 0 return false;
    log: *C.git_reflog;
    if C.git_reflog_read(*log, repo.handle, LIST) < 0 return false;
    defer C.git_reflog_free(log);
    count := cast(int) C.git_reflog_entrycount(log);
    for 0..count - 1 {
        if memcmp(C.git_reflog_entry_id_new(C.git_reflog_entry_byindex(log, cast(u64) it)), id, size_of(Git_Oid)) != 0 continue;
        if C.git_reflog_drop(log, cast(u64) it, 1) < 0 || C.git_transaction_set_reflog(change, LIST, log) < 0 return false;
        if count == 1 {
            if C.git_transaction_remove(change, LIST) < 0 return false;
        } else if it == 0 {
            newest := C.git_reflog_entry_id_new(C.git_reflog_entry_byindex(log, 0));
            if C.git_transaction_set_target(change, LIST, newest, null, null) < 0 return false;
        }
        return C.git_transaction_commit(change) == 0;
    }
    return false;
}

// What's in no commit and isn't staged, at a path where applying a stash writes a file, or above or below one. "" if nothing. A file that
// has what's written there already isn't in the way. `.FORCE` writes over files, as it says, but doesn't take folders away.
in_the_way_of_stash :: (repo: Git_Repository, base: *C.git_tree, own: *C.git_tree, new_files: *C.git_tree, what: string, forced: bool) -> string, Git_Error {
    if !base || !own return "", .{};
    index: *C.git_index;
    code := C.git_repository_index(*index, repo.handle);
    if code < 0 return "", make_error(code, what);
    defer C.git_index_free(index);
    top := workdir(repo);

    is_staged :: (index: *C.git_index, path: string, there := On_Disk.FILE) -> bool {
        auto_release_temp();
        return C.git_index_get_bypath(index, temp_c_string(path), 0) != null;
    }
    look_at :: (repo: Git_Repository, index: *C.git_index, top: string, path: string, id: *C.git_oid, forced: bool) -> string {
        there := look_on_disk(top, path);
        if there == {
            case .FILE;
                if !forced && !is_staged(index, path) && !has_content(repo, top, path, there, id) return path;
            case .FOLDER;
                return first_below(top, path, index, is_staged);
            case .NOTHING;
                for 1..path.count - 1 if path[it] == #char "/" {
                    above := string.{ it, path.data };
                    if look_on_disk(top, above) == .FILE && !is_staged(index, above) return above;
                }
        }
        // A folder that's a file in the index: libgit2 may clear it to write what's in the stash.
        for 1..path.count - 1 if path[it] == #char "/" {
            above := string.{ it, path.data };
            if is_staged(index, above) && look_on_disk(top, above) == .FOLDER return first_below(top, above, index, is_staged);
        }
        return ""; // A link is refused before this.
    }

    opts: C.git_diff_options;
    C.git_diff_options_init(*opts, C.GIT_DIFF_OPTIONS_VERSION);
    diffs: [2] *C.git_diff;
    defer for diffs if it C.git_diff_free(it);
    code = C.git_diff_tree_to_tree(*diffs[0], repo.handle, base, own, *opts);
    if code < 0 return "", make_error(code, what);
    if new_files {
        code = C.git_diff_tree_to_tree(*diffs[1], repo.handle, null, new_files, *opts);
        if code < 0 return "", make_error(code, what);
    }
    for diff: diffs if diff for 0..cast(int) C.git_diff_num_deltas(diff) - 1 {
        delta := C.git_diff_get_delta(diff, cast(u64) it);
        if delta.status == .DELETED || delta.new_file.mode == cast(u16) Git_File_Mode.COMMIT continue;
        path := to_string(delta.new_file.path);
        found := look_at(repo, index, top, path, *delta.new_file.id, forced);
        if found return copy_temporary_string(found), .{};
        // libgit2 leaves a marked file as it is, and a pop would then drop what the stash has for it.
        staged := C.git_index_get_bypath(index, delta.new_file.path, 0);
        if staged && ((staged.flags & ASSUME_UNCHANGED) || (staged.flags_extended & SKIP_WORKTREE)) {
            there := look_on_disk(top, path);
            if there != .FILE || !has_content(repo, top, path, there, *delta.new_file.id) {
                return "", .{ .CONFLICT, .CHECKOUT, tprint("git2.%: the stash changes '%', which is marked --skip-worktree or --assume-unchanged: take the mark away first", what, path) };
            }
        }
        // A new file in a folder that's a file in the rest of the stash: libgit2 writes it, and then may put the other in the folder's place.
        if diff == diffs[1] for 1..path.count - 1 if path[it] == #char "/" {
            above := string.{ it, path.data };
            entry: *C.git_tree_entry;
            if C.git_tree_entry_bypath(*entry, own, temp_c_string(above)) != 0 continue;
            defer C.git_tree_entry_free(entry);
            if C.git_tree_entry_type(entry) == .BLOB return "", .{ .CONFLICT, .CHECKOUT, tprint("git2.%: the stash has both a file '%' and a new file '%', and only one can be written", what, above, path) };
        }
    }
    return "", .{};
}

// Before applying a stash. What that writes is a merge of merges this can't repeat, so it's anything HEAD, the index or any of
// the stash's commits names: renamed files are in HEAD, and a name's link only if they all say so.
guard_stash :: (repo: Git_Repository, stash_index: int, what: string, forced: bool) -> Guard_Passed {
    id: Git_Oid;
    found := false;
    for stashes(repo) if it.index == stash_index {
        id = it.id;
        found = true;
    }
    if !found return guard_result(.{}); // libgit2 will say so, with nothing to write.

    // The stash itself, then its parents: where HEAD was, what was staged and, if there, the new files.
    UNTRACKED :: 3;
    trees: [UNTRACKED + 1] *C.git_tree;
    defer for trees if it C.git_tree_free(it);
    commit: *C.git_commit;
    code := C.git_commit_lookup(*commit, repo.handle, c_oid(*id));
    if code < 0 return guard_result(make_error(code, what));
    defer C.git_commit_free(commit);
    code = C.git_commit_tree(*trees[0], commit);
    if code < 0 return guard_result(make_error(code, what));
    parents := cast(int) C.git_commit_parentcount(commit);
    if parents > UNTRACKED return guard_result(.{ .INVALID, .STASH, tprint("git2.%: stash % isn't a stash: it has % parents", what, stash_index, parents) });
    for i: 0..parents - 1 {
        parent: *C.git_commit;
        code = C.git_commit_parent(*parent, commit, cast(u32) i);
        if code < 0 return guard_result(make_error(code, what));
        defer C.git_commit_free(parent);
        code = C.git_commit_tree(*trees[i + 1], parent);
        if code < 0 return guard_result(make_error(code, what));
    }

    g := start_guard(repo, what);
    refuse_locked_index(*g);
    // The new files are written first, by a checkout of their own, so a link among them is there for the next.
    if trees[UNTRACKED] scan_tree(*g, trees[UNTRACKED], .WRITTEN);
    for link: g.new_links {
        others := *C.git_tree.[trees[0], trees[1], trees[2], g.head];
        for others if it {
            entry: *C.git_tree_entry;
            if C.git_tree_entry_bypath(*entry, it, temp_c_string(link)) != 0 continue;
            C.git_tree_entry_free(entry);
            refuse_new_link(*g, link);
        }
    }
    for 0..UNTRACKED - 1 if trees[it] scan_tree(*g, trees[it], .WRITTEN);
    scan_current(*g, .WRITTEN);
    if g.refusal.code == .OK scan_side_files(*g);
    if g.refusal.code == .OK {
        in_the_way, look_error := in_the_way_of_stash(repo, trees[1], trees[0], trees[UNTRACKED], what, forced);
        if look_error.code != .OK g.refusal = look_error;
        else if in_the_way g.refusal = .{ .CONFLICT, .CHECKOUT, tprint("git2.%: '%' is in the way of a file in the stash, and in no commit: move it first", what, in_the_way) };
    }
    return finish_guard(*g);
}

// Before applying a patch: both sides of each file, unless it only goes to the index. Whatever a patch does at a link,
// it's refused.
guard_patch :: (repo: Git_Repository, diff: *C.git_diff, location: Git_Apply_Location) -> Guard_Passed {
    if location == .INDEX return guard_result(.{});
    g := start_guard(repo, "apply");
    for i: 0..cast(int) C.git_diff_num_deltas(diff) - 1 {
        delta := C.git_diff_get_delta(diff, cast(u64) i);
        if delta.old_file.path scan_path(*g, to_string(delta.old_file.path), 0);
        if delta.new_file.path {
            path := to_string(delta.new_file.path);
            scan_path(*g, path, 0);
            if delta.new_file.mode == cast(u16) Git_File_Mode.LINK && g.links_are_links array_add(*g.new_links, copy_string(path));
        }
    }
    return finish_guard(*g);
}

// Before updating a submodule: its folder, every folder above it, and its ".git", which a clone makes. What's inside is
// looked at by `guard_checkout`, on the submodule.
guard_submodule :: (repo: Git_Repository, path: string) -> Guard_Passed {
    g := start_guard(repo, "update_submodule");
    scan_path(*g, path, 0);
    scan_path(*g, tprint("%/.git", path), 0, check_names = false);
    return finish_guard(*g);
}

// The links a raw call has moved out of the way.
Moved_Links :: struct {
    ok := true;
    proof: *Guard_Passed;
    top: string;
    paths: [] string;
    kept_at: [..] string; // Where they are, in the repository's .git folder.
    baseline: *C.git_index;
}

// Moves the links a guard said may be replaced out of the working tree, so that nothing's at those paths when libgit2
// runs and it can only make a file. Renaming a link moves the link, whatever it points to. `opts` is told that nothing was
// ever there: libgit2 without force would take a missing link for a deletion to keep, and even with it doesn't write a
// file where a tracked link is missing.
move_links_aside :: (proof: *Guard_Passed, repo: Git_Repository, opts: *C.git_checkout_options) -> Moved_Links {
    moved := Moved_Links.{ proof = proof, top = workdir(repo) };
    moved.kept_at.allocator = temp;
    if !proof.passed || !proof.links.count return moved;
    if opts && (opts.checkout_strategy & cast(u32) C.git_checkout_strategy_t.DRY_RUN) return moved;
    give_up :: (moved: *Moved_Links, message: string) {
        put_links_back(moved);
        moved.ok = false;
        moved.proof.passed = false;
        moved.proof.error = .{ .ERROR, .OS, message };
    }
    if opts {
        code := C.git_index_new(*moved.baseline);
        head := head_tree_or_null(repo);
        defer if head C.git_tree_free(head);
        // Without an index file, libgit2's baseline is empty.
        index: *C.git_index;
        if code == 0 code = C.git_repository_index(*index, repo.handle);
        defer if index C.git_index_free(index);
        index_exists := index && C.git_index_path(index) && file_exists(to_string(C.git_index_path(index)));
        if code == 0 && head && index_exists code = C.git_index_read_tree(moved.baseline, head);
        if code < 0 {
            give_up(*moved, make_error(code, "replacing a symbolic link").message);
            return moved;
        }
    }
    moved.paths = proof.links;
    stamp := to_nanoseconds(current_time_monotonic());
    for path: moved.paths {
        from := tprint("%1%2", moved.top, path);
        to := tprint("%1jai-git2-link-%2-%3", git_dir(repo), formatInt(stamp, base = 16), it_index);
        if link_state(from) != .LINK || link_state(to) != .ABSENT || !file_move(from, to) {
            give_up(*moved, tprint("git2: couldn't move the symbolic link '%' out of the way to replace it: nothing was changed", path));
            return moved;
        }
        array_add(*moved.kept_at, to);
        if moved.baseline C.git_index_remove(moved.baseline, temp_c_string(path), 0); // Not there is fine.
    }
    if opts opts.baseline_index = moved.baseline;
    return moved;
}

// After the raw call, whatever it did: a link whose place is empty goes back, and one that's been replaced is deleted.
put_links_back :: (moved: *Moved_Links) {
    for kept_at: moved.kept_at {
        from := tprint("%1%2", moved.top, moved.paths[it_index]);
        if link_state(from) == .ABSENT {
            if !file_move(kept_at, from) {
                moved.proof.error = .{ .ERROR, .OS, tprint("git2: couldn't put the symbolic link '%' back: it's at '%'", moved.paths[it_index], kept_at) };
            }
        } else if !file_delete(kept_at) {
            delete_directory(kept_at); // A link to a folder, on Windows. This takes only a link or an empty folder.
        }
    }
    moved.kept_at.count = 0;
    if moved.baseline C.git_index_free(moved.baseline);
    moved.baseline = null;
}

// The libgit2 calls that write to a working tree. Nothing else in this module may call them: a test checks. Those that take
// the proof by pointer move links out of the way first, and the proof has the error if that fails.
GUARD_REFUSED :: -1;
raw_checkout_head :: (proof: *Guard_Passed, repo: Git_Repository, opts: *C.git_checkout_options) -> s32 {
    moved := move_links_aside(proof, repo, opts);
    defer put_links_back(*moved);
    if !proof.passed return GUARD_REFUSED;
    return C.git_checkout_head(repo.handle, opts);
}
raw_checkout_tree :: (proof: *Guard_Passed, repo: Git_Repository, object: *C.git_object, opts: *C.git_checkout_options) -> s32 {
    moved := move_links_aside(proof, repo, opts);
    defer put_links_back(*moved);
    if !proof.passed return GUARD_REFUSED;
    return C.git_checkout_tree(repo.handle, object, opts);
}
raw_reset :: (proof: *Guard_Passed, repo: Git_Repository, object: *C.git_object, kind: Git_Reset_Kind) -> s32 {
    opts: C.git_checkout_options; // git_reset keeps all of this but the strategy, which it makes FORCE.
    C.git_checkout_options_init(*opts, C.GIT_CHECKOUT_OPTIONS_VERSION);
    moved := move_links_aside(proof, repo, *opts);
    defer put_links_back(*moved);
    if proof.passed && kind == .MIXED { // A hard reset's checkout looks at them.
        index: *C.git_index;
        if C.git_repository_index(*index, repo.handle) == 0 {
            look_at_recent_files(index);
            C.git_index_free(index);
        }
    }
    if !proof.passed return GUARD_REFUSED;
    return C.git_reset(repo.handle, object, cast(C.git_reset_t) kind, *opts);
}
raw_rebase_abort :: (proof: *Guard_Passed, rebase: *Git_Rebase) -> s32 {
    // It moves HEAD to what it then resets to, so its baseline has the files that are missing, and it makes them again.
    moved := move_links_aside(proof, rebase.repo, null);
    defer put_links_back(*moved);
    if !proof.passed return GUARD_REFUSED;
    return C.git_rebase_abort(rebase.handle);
}
raw_merge :: (proof: Guard_Passed, repo: Git_Repository, heads: **C.git_annotated_commit, opts: *C.git_merge_options, checkout: *C.git_checkout_options) -> s32 {
    if !proof.passed return GUARD_REFUSED;
    return C.git_merge(repo.handle, heads, 1, opts, checkout);
}
raw_cherrypick :: (proof: Guard_Passed, repo: Git_Repository, commit: *C.git_commit, opts: *C.git_cherrypick_options) -> s32 {
    if !proof.passed return GUARD_REFUSED;
    return C.git_cherrypick(repo.handle, commit, opts);
}
raw_revert :: (proof: Guard_Passed, repo: Git_Repository, commit: *C.git_commit, opts: *C.git_revert_options) -> s32 {
    if !proof.passed return GUARD_REFUSED;
    return C.git_revert(repo.handle, commit, opts);
}
raw_rebase_init :: (proof: Guard_Passed, out: **C.git_rebase, repo: Git_Repository, branch: *C.git_annotated_commit, upstream: *C.git_annotated_commit, onto: *C.git_annotated_commit, opts: *C.git_rebase_options) -> s32 {
    if !proof.passed return GUARD_REFUSED;
    return C.git_rebase_init(out, repo.handle, branch, upstream, onto, opts);
}
raw_rebase_next :: (proof: Guard_Passed, out: **C.git_rebase_operation, rebase: *C.git_rebase) -> s32 {
    if !proof.passed return GUARD_REFUSED;
    return C.git_rebase_next(out, rebase);
}
raw_stash_save :: (proof: Guard_Passed, out: *C.git_oid, repo: Git_Repository, opts: *C.git_stash_save_options) -> s32 {
    // This only makes the stash's commits: [stash_save] has libgit2 write neither the index nor the working tree, and the reset it
    // does itself comes after `let_go`, and loads the file.
    kept: Kept_Index;
    defer let_go(*kept);
    if !proof.passed return GUARD_REFUSED;
    kept = look_before_stash(repo);
    return C.git_stash_save_with_opts(out, repo.handle, opts);
}
raw_stash_apply :: (proof: Guard_Passed, repo: Git_Repository, index: int, opts: *C.git_stash_apply_options) -> s32 {
    if !proof.passed return GUARD_REFUSED;
    return C.git_stash_apply(repo.handle, cast(u64) index, opts);
}
raw_stash_pop :: (proof: Guard_Passed, repo: Git_Repository, index: int, opts: *C.git_stash_apply_options) -> s32 {
    if !proof.passed return GUARD_REFUSED;
    return C.git_stash_pop(repo.handle, cast(u64) index, opts);
}
// `refusal` is set if the patch deletes a file that isn't what it says: libgit2 would delete it. `restart`, if given, is set to 0
// when the callbacks in `opts` start over.
raw_apply :: (proof: Guard_Passed, repo: Git_Repository, diff: *C.git_diff, location: Git_Apply_Location, opts: *C.git_apply_options, refusal: *Git_Error, restart: *int = null) -> s32 {
    // Nothing to do. libgit2 would write the index all the same, without a callback to look at anything in.
    if proof.passed && !C.git_diff_num_deltas(diff) return 0;
    // The caller's callbacks are called by the check's, and those by the look's, once it has loaded the index.
    check := Apply_Check.{ repo = repo, diff = diff, location = location, caller = *context, delta_cb = opts.delta_cb, hunk_cb = opts.hunk_cb, payload = opts.payload };
    defer if check.why refusal.* = .{ check.code, .PATCH, tprint("git2.apply: %: %", check.path, check.why) };
    check.given_modes.allocator = temp;
    defer for check.given_modes it.new_file.mode = 0; // The diff is the caller's.
    opts.delta_cb = check_delta;
    if check.hunk_cb opts.hunk_cb = check_hunk;
    opts.payload = *check;
    look := Apply_Look.{ repo = repo, patch = diff, location = location, caller = *context, delta_cb = opts.delta_cb, hunk_cb = opts.hunk_cb, payload = opts.payload };
    defer let_go(*look.kept);
    if location != .INDEX && index_is_stale(repo) {
        // Loading the index drops what the caller hasn't written. libgit2 does that only once the patch fits, so see to that first.
        trying := opts.*;
        trying.flags |= cast(u32) C.git_apply_flags_t.GIT_APPLY_CHECK;
        if !proof.passed return GUARD_REFUSED;
        code := C.git_apply(repo.handle, diff, cast(C.git_apply_location_t) location, *trying);
        if code < 0 return code;
        check.next = 0;
        if restart restart.* = 0;
    }
    opts.delta_cb = look_inside_apply;
    if look.hunk_cb opts.hunk_cb = look_inside_apply_hunk;
    opts.payload = *look;
    if !proof.passed return GUARD_REFUSED;
    code := C.git_apply(repo.handle, diff, cast(C.git_apply_location_t) location, opts);
    if code < 0 && look.staged.count {
        if !check.why refusal.* = make_error(code, "apply"); // Putting things back has errors of its own.
        put_staged_back(repo, look.staged);
    }
    return code;
}

// What's staged at a path of a patch, if anything. git_apply changes the index in memory one file after the other, with `.BOTH` as its
// checkout writes them, and then writes it. If either fails, it leaves it as far as it got. Reading the file again would drop what the
// caller has staged and not written. It changes nothing but the entries at the patch's own paths, after `check_arrival`, so those are put back.
Staged_At :: struct {
    path: string;
    found: bool;
    entry: C.git_index_entry;
}

remember_staged :: (index: *C.git_index, diff: *C.git_diff) -> [] Staged_At {
    count := cast(int) C.git_diff_num_deltas(diff);
    staged := NewArray(count * 2, Staged_At,, temp);
    for i: 0..count - 1 {
        delta := C.git_diff_get_delta(diff, cast(u64) i);
        staged[i * 2].path = to_string(delta.old_file.path);
        staged[i * 2 + 1].path = to_string(delta.new_file.path);
    }
    for * staged {
        entry := C.git_index_get_bypath(index, it.path.data, 0);
        it.found = entry != null;
        if !entry continue;
        it.entry = entry.*;
        it.entry.path = temp_c_string(to_string(entry.path)); // A copy, as it goes with the entry. Its case may not be the patch's.
    }
    return staged;
}

put_staged_back :: (repo: Git_Repository, staged: [] Staged_At) {
    index: *C.git_index;
    if C.git_repository_index(*index, repo.handle) < 0 return;
    defer C.git_index_free(index);
    as_it_was := true; // Most patches that fail do before anything's changed.
    for * staged {
        now := C.git_index_get_bypath(index, it.path.data, 0);
        if (now != null) != it.found as_it_was = false;
        if !now || !it.found continue;
        entry := now.*;
        if to_string(entry.path) != to_string(it.entry.path) as_it_was = false;
        entry.path = it.entry.path;
        if memcmp(*entry, *it.entry, size_of(C.git_index_entry)) != 0 as_it_was = false;
    }
    if as_it_was return;
    // First all that's there now, as a file may be where a folder was.
    for staged if C.git_index_get_bypath(index, it.path.data, 0) C.git_index_remove(index, it.path.data, 0);
    for * staged if it.found && C.git_index_add(index, *it.entry) == 0 {
        // libgit2 marks what it adds as just read, which the caller's entry may not be.
        C.git_index_get_bypath(index, it.path.data, 0).flags_extended = it.entry.flags_extended;
    }
}

// git_apply (libgit2 1.9.7) applies a deletion without comparing the file with what the patch removes, so it deletes whatever is at
// the path. `git` refuses. git_apply calls back for each file of the patch before it has written anything, with the index locked,
// and an error from there ends it: so the files to delete are compared there.
Apply_Check :: struct {
    repo: Git_Repository;
    diff: *C.git_diff;
    location: Git_Apply_Location;
    caller: *#Context;
    path: string; // Of a file that doesn't fit, and why.
    why: string;
    code: Git_Error_Code; // And which error that is.
    next: int; // The delta the next call is for.
    given_modes: [..] *C.git_diff_delta; // Those whose mode `check_delta` has filled in.
    setting_read: bool;
    ignores_modes: bool; // `core.fileMode` is off.
    delta_cb: C.git_apply_delta_cb; // The caller's own, like the two after it.
    hunk_cb: C.git_apply_hunk_cb;
    payload: *void;
}

check_delta :: (delta: *C.git_diff_delta, payload: *void) -> s32 #c_call {
    check := cast(*Apply_Check) payload;
    index := check.next;
    check.next += 1;
    if delta.status == .DELETED {
        code: s32;
        push_context check.caller.* {
            code = check_deletion(check, index);
        }
        if code < 0 return code;
    } else if delta.status == .ADDED || delta.status == .RENAMED || delta.status == .COPIED {
        code: s32;
        push_context check.caller.* {
            path := to_string(delta.new_file.path);
            if check.location != .WORKDIR code = check_arrival(check, index, path);
            if code == 0 && check.location != .INDEX code = check_arrival_on_disk(check, index, path);
        }
        if code < 0 return code;
    }
    if !delta.new_file.mode && (delta.status == .MODIFIED || delta.status == .RENAMED || delta.status == .COPIED) push_context check.caller.* {
        if is_executable(check, index) {
            delta.new_file.mode = cast(u16) Git_File_Mode.BLOB_EXECUTABLE;
            array_add(*check.given_modes, delta);
        }
    }
    return ifx check.delta_cb then check.delta_cb(delta, check.payload) else cast(s32) 0;
}

// Whether the file that a delta changes, renames or copies can be executed. A patch's text says so only in its "index" and mode lines,
// which `git diff` leaves out where it renames or copies a file as it is, and other programs always do. git_apply then makes it
// one that can't be. `git` keeps what the file is.
is_executable :: (check: *Apply_Check, number: int) -> bool {
    auto_release_temp();
    path := C.git_diff_get_delta(check.diff, cast(u64) number).old_file.path;
    // What the patch has made of it so far. A rename or copy is of the file as it was.
    if C.git_diff_get_delta(check.diff, cast(u64) number).status == .MODIFIED {
        made: u16;
        for 0..number - 1 {
            earlier := C.git_diff_get_delta(check.diff, cast(u64) it);
            if earlier.status != .DELETED && earlier.new_file.mode && to_string(earlier.new_file.path) == to_string(path) made = earlier.new_file.mode;
        }
        if made return made == cast(u16) Git_File_Mode.BLOB_EXECUTABLE;
    }
    if check.location == .WORKDIR {
        #if OS == .WINDOWS return false; // There's no such thing there.
        else {
            if !file_modes_count(check) return false; // As `git apply` has it, whatever is staged.
            libc :: #system_library "libc";
            access :: (path: *u8, mode: s32) -> s32 #foreign libc;
            MAY_EXECUTE :: 1;
            on_disk := tprint("%1%2", to_string(C.git_repository_workdir(check.repo.handle)), to_string(path));
            return link_state(on_disk) == .NOT_LINK && access(temp_c_string(on_disk), MAY_EXECUTE) == 0;
        }
    }
    index: *C.git_index;
    if C.git_repository_index(*index, check.repo.handle) < 0 return false;
    defer C.git_index_free(index);
    entry := C.git_index_get_bypath(index, path, 0);
    return entry && entry.mode == cast(u32) Git_File_Mode.BLOB_EXECUTABLE;
}

// `core.fileMode`: whether the executable bit of files on disk means anything.
file_modes_count :: (check: *Apply_Check) -> bool {
    if !check.setting_read {
        config := open_config(check.repo);
        defer close(*config);
        value, error := get_bool(config, "core.filemode");
        check.ignores_modes = error.code == .OK && !value;
        check.setting_read = true;
    }
    return !check.ignores_modes;
}

check_hunk :: (hunk: *C.git_diff_hunk, payload: *void) -> s32 #c_call {
    check := cast(*Apply_Check) payload;
    return check.hunk_cb(hunk, check.payload);
}

// 0 if the file is what the patch removes, or isn't there, which libgit2 refuses itself.
check_deletion :: (check: *Apply_Check, number: int) -> s32 {
    auto_release_temp();
    patch: *C.git_patch;
    code := C.git_patch_from_diff(*patch, check.diff, cast(u64) number);
    if code < 0 return code;
    defer C.git_patch_free(patch);
    delta := C.git_patch_get_delta(patch); // It knows whether the file is binary; the diff's own may not yet.
    path := to_string(C.git_diff_get_delta(check.diff, cast(u64) number).old_file.path); // It outlives the patch.

    refuse :: (check: *Apply_Check, number: int, path: string, why: string) -> s32 {
        // Where the same patch made or changed the file before this, what it deletes is that, which isn't on disk yet. libgit2 then
        // leaves the file as the patch had made it, as `git` does, so nothing's lost.
        for 0..number - 1 {
            earlier := C.git_diff_get_delta(check.diff, cast(u64) it);
            if earlier.status != .DELETED && earlier.new_file.path && to_string(earlier.new_file.path) == path return 0;
        }
        check.path = path;
        check.why = why;
        check.code = .APPLY_FAIL;
        return xx Git_Error_Code.APPLY_FAIL;
    }

    expected: C.git_oid;
    if delta.flags & cast(u32) C.git_diff_flag_t.BINARY {
        // As `git` does: by its ID, so there has to be a whole one.
        if delta.old_file.id_abbrev != 40 return refuse(check, number, path, "can't delete a binary file without its full ID in the patch");
        expected = delta.old_file.id;
    } else {
        contents, whole := removed_contents(patch);
        if !whole return refuse(check, number, path, "patch does not apply: it would leave some of the file it deletes");
        code = C.git_odb_hash(*expected, contents.data, cast(u64) contents.count, .BLOB);
        if code < 0 return code;
    }
    same :: (a: *C.git_oid, b: *C.git_oid) -> bool { return memcmp(a, b, size_of(C.git_oid)) == 0; }

    if check.location != .WORKDIR {
        // For `.BOTH`, libgit2 sees to it that the file is the index's.
        index: *C.git_index;
        code = C.git_repository_index(*index, check.repo.handle);
        if code < 0 return code;
        defer C.git_index_free(index);
        entry := C.git_index_get_bypath(index, delta.old_file.path, 0);
        if entry && !same(*entry.id, *expected) return refuse(check, number, path, "patch does not apply");
        return 0;
    }
    on_disk := tprint("%1%2", to_string(C.git_repository_workdir(check.repo.handle)), path);
    state := link_state(on_disk);
    if state == .ABSENT || state == .LINK return 0;
    // With the line endings it has in a commit, as the rest of a patch is compared, or just as it is, if the patch has those.
    actual: C.git_oid;
    code = C.git_repository_hashfile(*actual, check.repo.handle, delta.old_file.path, .BLOB, null);
    if code < 0 return code;
    if same(*actual, *expected) return 0;
    code = C.git_repository_hashfile(*actual, check.repo.handle, delta.old_file.path, .BLOB, "\0".data); // Not "", whose data is null, which asks for the filters.
    if code < 0 return code;
    if same(*actual, *expected) return 0;
    return refuse(check, number, path, "patch does not apply");
}

// It also puts an added, renamed or copied file into the index over whatever is staged at that path, and takes out what's staged at a
// folder above it, or below it. `git` refuses, unless the same patch deletes that or renames it away, before or after.
// For `.WORKDIR`, the index doesn't change, and `check_arrival_on_disk` is what counts. `.BOTH` needs both: what's staged may be missing
// on disk.
check_arrival :: (check: *Apply_Check, number: int, path: string) -> s32 {
    auto_release_temp();
    index: *C.git_index;
    code := C.git_repository_index(*index, check.repo.handle);
    if code < 0 return code;
    defer C.git_index_free(index);

    refuse :: (check: *Apply_Check, number: int) -> s32 {
        check.path = to_string(C.git_diff_get_delta(check.diff, cast(u64) number).new_file.path);
        check.why = "already exists in index";
        check.code = .APPLY_FAIL;
        return xx Git_Error_Code.APPLY_FAIL;
    }

    // `git add --intent-to-add` stages no content, and `git` takes the path as free.
    entry := C.git_index_get_bypath(index, temp_c_string(path), 0);
    ignore_case := (C.git_index_caps(index) & cast(s32) C.GIT_INDEXCAP_IGNORE_CASE) != 0;
    if entry && !(entry.flags_extended & cast(u16) C.GIT_IDXENTRY_INTENT_TO_ADD) && !leaves(check, path, ignore_case, number) return refuse(check, number);

    // A file staged where this needs a folder.
    for 1..path.count - 1 if path[it] == #char "/" {
        above := string.{ it, path.data };
        if C.git_index_get_bypath(index, temp_c_string(above), 0) && !leaves(check, above, ignore_case) return refuse(check, number);
    }

    // Files staged below it, as if it were a folder.
    below := tprint("%/", path);
    position: u64;
    if C.git_index_find_prefix(*position, index, temp_c_string(below)) < 0 return 0;
    for cast(int) position..cast(int) C.git_index_entrycount(index) - 1 {
        inside := C.git_index_get_byindex(index, cast(u64) it);
        if !has_prefix(to_string(inside.path), below) break;
        if (inside.flags & cast(u16) 0x3000) == 0 && !leaves(check, to_string(inside.path), ignore_case) return refuse(check, number);
    }
    return 0;
}

// The same for the working tree. libgit2's checkout refuses most files in the way itself, but not all:
//
// - One that's ignored is written over.
// - One where the patch needs a folder is deleted, where `core.ignorecase` is on. Elsewhere that fails, but for a rename only after the
//   old file is gone.
// - A folder where the patch makes a file is deleted with all that's in it, if that's ignored. Where `core.ignorecase` is on, also what
//   isn't tracked, if the patch takes away a file from there. Elsewhere that fails, after the patch's file is gone.
// - One whose name is the same to the disk, but not to libgit2, is written over: "readme.txt" for "README.txt", if the disk ignores case
//   and `core.ignorecase` is off.
//
// `git` looks on disk before it writes anything, and refuses any file there that the patch doesn't delete or rename away, and a folder
// that isn't empty by then. This sees that at once.
check_arrival_on_disk :: (check: *Apply_Check, number: int, path: string) -> s32 {
    auto_release_temp();
    index: *C.git_index;
    code := C.git_repository_index(*index, check.repo.handle);
    if code < 0 return code;
    defer C.git_index_free(index);
    ignore_case := (C.git_index_caps(index) & cast(s32) C.GIT_INDEXCAP_IGNORE_CASE) != 0;
    top := to_string(C.git_repository_workdir(check.repo.handle));

    On_Disk :: enum { NOTHING; FILE; FOLDER; }
    look :: (top: string, path: string) -> On_Disk {
        on_disk := tprint("%1%2", top, path);
        if link_state(on_disk) != .NOT_LINK return .NOTHING; // Or a link, which the guards see to.
        is_folder, exists := is_directory(on_disk);
        return ifx !exists then On_Disk.NOTHING else ifx is_folder then .FOLDER else .FILE;
    }
    // Its folder has files of its own, and what becomes of them is as it was.
    is_submodule :: (index: *C.git_index, path: string) -> bool {
        entry := C.git_index_get_bypath(index, temp_c_string(path), 0);
        return entry && entry.mode == cast(u32) Git_File_Mode.COMMIT;
    }
    refuse :: (check: *Apply_Check, number: int, why: string) -> s32 {
        check.path = to_string(C.git_diff_get_delta(check.diff, cast(u64) number).new_file.path);
        check.why = why;
        check.code = .CONFLICT; // As libgit2 has it for the ones it sees.
        return xx Git_Error_Code.CONFLICT;
    }

    there := look(top, path);
    if there == .FILE && !leaves(check, path, ignore_case, number) return refuse(check, number, "already exists in working directory");
    if there == .FOLDER && !is_submodule(index, path) {
        Looking :: struct {
            check: *Apply_Check;
            top: string;
            ignore_case: bool;
            stays: bool; // Something does.
        }
        looking := Looking.{ check, top, ignore_case, false };
        listed := visit_files(tprint("%1%2", top, path), true, *looking, (info: *File_Visit_Info, looking: *Looking) {
            if looking.stays return;
            name := info.full_name;
            name.data += looking.top.count;
            name.count -= looking.top.count;
            if info.is_directory && !info.is_symlink {
                // A folder goes with the last file that the patch takes from it. An empty one stays, and makes the checkout fail halfway.
                // Where case is ignored, it's removed.
                if !looking.ignore_case && !takes_from(looking.check, name) looking.stays = true;
                return;
            }
            if !leaves(looking.check, name, looking.ignore_case) looking.stays = true;
        }, visit_files = true, visit_directories = true, visit_symlinks = true, follow_directory_symlinks = false);
        if !listed || looking.stays return refuse(check, number, "there's a folder with other files in it");
    }
    for 1..path.count - 1 if path[it] == #char "/" {
        above := string.{ it, path.data };
        if look(top, above) == .FILE && !leaves(check, above, ignore_case) return refuse(check, number, "there's a file where it needs a folder");
    }
    return 0;
}

// Whether the patch deletes `path` or renames it away. With `number`, what counts is the last thing done there before that delta: if
// the patch has made a file there since, that's in the way, whatever comes later.
//
// With `core.ignorecase`, libgit2's index finds "readme.txt" for "README.txt" and has room for one of them, so they're one path here
// too. A patch that only changes the case of a name moves the old one away.
leaves :: (check: *Apply_Check, path: string, ignore_case: bool, number := -1) -> bool {
    is_path :: (name: *u8) -> bool #expand { return ifx `ignore_case then Strings.equal_nocase(to_string(name), `path) else to_string(name) == `path; }
    Last :: enum u8 { NOTHING; MADE; LEFT; }
    last := Last.NOTHING;
    for 0..cast(int) C.git_diff_num_deltas(check.diff) - 1 {
        if it == number && last != .NOTHING return last == .LEFT;
        delta := C.git_diff_get_delta(check.diff, cast(u64) it);
        if it < number && delta.status != .DELETED && is_path(delta.new_file.path) last = .MADE;
        if (delta.status == .DELETED || delta.status == .RENAMED) && is_path(delta.old_file.path) {
            // Renamed to its own name in another case, it's still there.
            stays := last == .MADE && delta.status == .RENAMED && is_path(delta.new_file.path) && to_string(delta.new_file.path) != to_string(delta.old_file.path);
            if !stays last = .LEFT;
        }
    }
    return last == .LEFT;
}

// Whether the patch deletes a file somewhere in `folder`, or renames one away.
takes_from :: (check: *Apply_Check, folder: string) -> bool {
    for 0..cast(int) C.git_diff_num_deltas(check.diff) - 1 {
        delta := C.git_diff_get_delta(check.diff, cast(u64) it);
        if delta.status != .DELETED && delta.status != .RENAMED continue;
        path := to_string(delta.old_file.path);
        if path.count > folder.count && path[folder.count] == #char "/" && has_prefix(path, folder) return true;
    }
    return false;
}

// The file that a patch of text deletes: all the lines it removes. False if it says that any stay.
removed_contents :: (patch: *C.git_patch) -> string, whole: bool {
    text: String_Builder;
    text.allocator = temp;
    last: string;
    for hunk: 0..cast(int) C.git_patch_num_hunks(patch) - 1 {
        for number: 0..C.git_patch_num_lines_in_hunk(patch, cast(u64) hunk) - 1 {
            line: *C.git_diff_line;
            if C.git_patch_get_line_in_hunk(*line, patch, cast(u64) hunk, cast(u64) number) < 0 return "", false;
            if (cast(Git_Line_Origin) line.origin) == {
                case .DELETION;
                    append(*text, last);
                    last = .{ cast(int) line.content_len, line.content };
                case .ADD_EOFNL; #through;
                case .DEL_EOFNL; // "\ No newline at end of file", about the line before.
                    if last.count && last[last.count - 1] == #char "\n" last.count -= 1;
                case;
                    return "", false;
            }
        }
    }
    append(*text, last);
    return builder_to_string(*text,, temp), true;
}

index_is_stale :: (repo: Git_Repository) -> bool {
    index: *C.git_index;
    if C.git_repository_index(*index, repo.handle) < 0 return false;
    defer C.git_index_free(index);
    path := C.git_index_path(index);
    return path && file_exists(to_string(path)) && index_file_changed(index, to_string(path));
}

// git_stash_save loads the index if another process has changed it, as soon as it knows there's a HEAD, and takes no lock.
look_before_stash :: (repo: Git_Repository) -> Kept_Index {
    index: *C.git_index;
    if C.git_repository_head_unborn(repo.handle) != 0 || C.git_repository_index(*index, repo.handle) < 0 return .{};
    defer C.git_index_free(index);
    if C.git_index_read(index, 0) != 0 return .{};
    look_at_recent_files(index);
    return keep_loaded(index);
}

Submodule_Clone :: struct {
    proof: Guard_Passed;
    submodule: *C.git_submodule;
}
// Clones a submodule's repository into `folder`, its place in the parent's .git/modules, which isn't there yet, and checks
// nothing out. The one file this writes to the working tree is the submodule's ".git". The new repository has no configuration
// of its own to name a `core.sshCommand`.
raw_submodule_clone :: (cloning: *Submodule_Clone, out: **C.git_repository, url: string, folder: string, opts: *C.git_clone_options) -> s32 {
    opts.repository_cb = (out: **C.git_repository, path: *u8, bare: s32, payload: *void) -> s32 #c_call {
        proof := (cast(*Submodule_Clone) payload).proof;
        if !proof.passed return GUARD_REFUSED;
        return C.git_submodule_repo_init(out, (cast(*Submodule_Clone) payload).submodule, 1);
    };
    opts.repository_cb_payload = cloning;
    opts.remote_cb = (out: **C.git_remote, repo: *C.git_repository, name: *u8, url: *u8, payload: *void) -> s32 #c_call {
        return C.git_remote_lookup(out, repo, name); // Made with the repository.
    };
    return C.git_clone(out, temp_c_string(url), temp_c_string(folder), opts);
}

// Where a submodule's repository is in .git/modules, from before `git submodule deinit` or a checkout that took its folder
// away, or else where a new one can go.
Kept_Submodule :: struct {
    folder: string; // "" if there's none. No "/" at the end.
    free: string;
}
kept_submodule_repository :: (repo: Git_Repository, sm: *C.git_submodule) -> Kept_Submodule, Git_Error {
    modules: C.git_buf;
    code := C.git_repository_item_path(*modules, repo.handle, .MODULES);
    if code < 0 return .{}, make_error(code, "update_submodule");
    top := copy_temporary_string(from_c(modules));
    C.git_buf_dispose(*modules);
    if top && top[top.count - 1] != #char "/" top = tprint("%/", top);
    path := to_string(C.git_submodule_path(sm));
    name := to_string(C.git_submodule_name(sm));

    // `git` names the folder by the submodule's name, which comes from .gitmodules, and libgit2 by its path.
    usable := name != path;
    start := 0;
    for 0..name.count if it == name.count || name[it] == #char "/" {
        if bad_name(.{ it - start, name.data + start }, false) usable = false;
        start = it + 1;
    }
    for candidate: string.[name, path] {
        is_path := it_index == 1;
        if !is_path && !usable continue;
        folder := tprint("%1%2", top, candidate);
        state := link_state(folder);
        if state == .ABSENT continue;
        opened: Git_Repository;
        defer close(*opened);
        if state == .NOT_LINK && C.git_repository_open(*opened.handle, temp_c_string(folder)) == 0 {
            // Another submodule's, if it says so.
            config, config_error := open_config(opened, .LOCAL);
            defer close(*config);
            if config_error.code != .OK return .{}, config_error;
            worktree, worktree_error := get_string(config, "core.worktree");
            relative, absolute := submodule_worktree(repo, path, folder);
            if worktree_error.code == .NOT_FOUND || worktree == relative || worktree == absolute return .{ folder = folder }, .{};
        }
        if !is_path continue;
        if state == .NOT_LINK && folder_is_empty(folder) continue;
        return .{}, .{ .EXISTS, .SUBMODULE, tprint("git2.update_submodule: '%' is in the way: it isn't a repository for this submodule. Move it first", folder) };
    }
    return .{ free = tprint("%1%2", top, path) }, .{};
}

folder_is_empty :: (folder: string) -> bool {
    is_folder, exists := is_directory(folder);
    if !exists || !is_folder return false;
    found := false;
    listed := visit_files(folder, false, *found, (info: *File_Visit_Info, found: *bool) {
        found.* = true;
    }, visit_directories = true, follow_directory_symlinks = false);
    return listed && !found;
}

// What a submodule's repository has as its core.worktree: relative to its own folder, as `git` writes it, where the parent's
// .git folder is in the parent's working tree, and as a full path.
submodule_worktree :: (repo: Git_Repository, path: string, folder: string) -> relative: string, absolute: string {
    top := workdir(repo);
    absolute := tprint("%1%2", top, path);
    if !has_prefix(folder, top) return absolute, absolute;
    b: String_Builder;
    b.allocator = temp;
    append(*b, "../");
    for top.count..folder.count - 1 if folder[it] == #char "/" append(*b, "../");
    append(*b, path);
    return builder_to_string(*b,, temp), absolute;
}

// Connects the submodule's folder, where there's no ".git", with its repository in `folder`, as `git submodule update` does.
raw_attach_submodule :: (proof: Guard_Passed, repo: Git_Repository, path: string, folder: string) -> Git_Error {
    if !proof.passed return proof.error;
    git_file := tprint("%1%2/.git", workdir(repo), path);
    if link_state(git_file) != .ABSENT return .{ .EXISTS, .SUBMODULE, tprint("git2.update_submodule: '%' is in the way", git_file) };
    inner: Git_Repository;
    defer close(*inner);
    code := C.git_repository_open(*inner.handle, temp_c_string(folder));
    if code < 0 return make_error(code, "update_submodule");
    config, error := open_config(inner, .LOCAL);
    defer close(*config);
    if error.code != .OK return error;
    worktree := submodule_worktree(repo, path, folder);
    error = set_string(config, "core.worktree", worktree);
    if error.code != .OK return error;
    target := folder;
    top := workdir(repo);
    if has_prefix(folder, top) {
        b: String_Builder;
        b.allocator = temp;
        append(*b, "../");
        for cast([] u8) path if it == #char "/" append(*b, "../");
        append(*b, string.{ folder.count - top.count, folder.data + top.count });
        target = builder_to_string(*b,, temp);
    }
    if !write_entire_file(git_file, tprint("gitdir: %\n", target)) return .{ .ERROR, .OS, tprint("git2.update_submodule: couldn't write '%'", git_file) };
    return .{};
}

// The remote a submodule fetches from: its branch's, or as usual, with HEAD detached, "origin".
default_remote_name :: (repo: Git_Repository) -> string {
    branch, branch_error := head_branch(repo);
    if branch_error.code != .OK || !branch return "origin";
    config, config_error := open_config(repo);
    defer close(*config);
    if config_error.code != .OK return "origin";
    name, error := get_string(config, tprint("branch.%.remote", local_branch_name(branch)));
    if error.code != .OK || !name return "origin";
    return name;
}

// A file in the way of a checkout, which libgit2 mishandles. Where HEAD has a file and the target a folder, and
// the folder on disk holds something the target doesn't, libgit2 deletes it and `git` keeps it. Where HEAD has a folder
// and the target a file, and the folder on disk holds something HEAD doesn't, libgit2 fails partway through and `git`
// deletes it. Refused either way, before anything changes. Without force, libgit2 sees the first itself, and the second only
// partway, with other files changed. "" if none. In temporary storage.
file_kept_by_git :: (repo: Git_Repository, target: *C.git_tree, what: string, forced: bool) -> string, Git_Error {
    head := head_tree_or_null(repo);
    if !head return "", .{};
    defer C.git_tree_free(head);
    opts: C.git_diff_options;
    C.git_diff_options_init(*opts, C.GIT_DIFF_OPTIONS_VERSION);
    diff: *C.git_diff;
    code := C.git_diff_tree_to_tree(*diff, repo.handle, head, target, *opts);
    if code < 0 return "", make_error(code, what);
    defer C.git_diff_free(diff);
    top := workdir(repo);
    // A file in the folder `path` on disk that `tree` doesn't have.
    untracked_below :: (top: string, path: string, tree: *C.git_tree) -> string {
        folder := tprint("%1%2", top, path);
        if link_state(folder) != .NOT_LINK return "";
        folder_is_there, _ := is_directory(folder);
        if !folder_is_there return "";
        found := file_list(folder, recursive = true, follow_directory_symlinks = false,, temp);
        for found {
            relative := it;
            relative.data += top.count;
            relative.count -= top.count;
            for c, c_index: cast([] u8) relative if c == #char "\\" relative.data[c_index] = #char "/";
            inner: *C.git_tree_entry;
            if C.git_tree_entry_bypath(*inner, tree, temp_c_string(relative)) < 0 return copy_temporary_string(relative);
            C.git_tree_entry_free(inner);
        }
        return "";
    }
    for i: 0..cast(int) C.git_diff_num_deltas(diff) - 1 {
        d := C.git_diff_get_delta(diff, cast(u64) i);
        if d.status == .DELETED {
            if !forced continue;
            // A file in HEAD, and perhaps a folder in the target: libgit2 deletes the folder on disk, untracked files too.
            path := to_string(d.old_file.path);
            entry: *C.git_tree_entry;
            if C.git_tree_entry_bypath(*entry, target, temp_c_string(path)) < 0 continue;
            is_folder := C.git_tree_entry_type(entry) == .TREE;
            C.git_tree_entry_free(entry);
            if !is_folder continue;
            kept := untracked_below(top, path, target);
            if kept return kept, .{};
        } else if d.status == .ADDED {
            // A file in the target where HEAD perhaps has a folder: libgit2 leaves untracked files, and then can't write it.
            path := to_string(d.new_file.path);
            if !forced {
                was: *C.git_tree_entry;
                if C.git_tree_entry_bypath(*was, head, temp_c_string(path)) < 0 continue;
                was_folder := C.git_tree_entry_type(was) == .TREE;
                C.git_tree_entry_free(was);
                if !was_folder continue;
            }
            kept := untracked_below(top, path, head);
            if kept return kept, .{};
        }
    }
    return "", .{};
}

// ---- Ignore rules --------------------------------------------------------------------------------------------------

Ignore_Rule :: struct {
    pattern: string;
    negative: bool;
    folder_only: bool;
    with_path: bool; // Matched against the path from `base`; else against the last name alone.
}

// One file's rules, and the folder they're relative to, with a trailing "/" ("" for the top).
Ignore_File :: struct {
    base: string;
    rules: [..] Ignore_Rule;
}

parse_ignore_file :: (base: string, path: string) -> Ignore_File {
    result: Ignore_File;
    result.base = base;
    result.rules.allocator = temp;
    // `git` doesn't follow a link here either.
    if link_state(path) != .NOT_LINK return result;
    text, ok := read_entire_file(path, log_errors = false,, temp);
    if !ok return result;
    if has_prefix(text, "\xEF\xBB\xBF") {
        text.data += 3;
        text.count -= 3;
    }
    while text.count {
        end := 0;
        while end < text.count && text[end] != #char "\n" end += 1;
        line := text;
        line.count = end;
        text.data += min(end + 1, text.count);
        text.count -= min(end + 1, text.count);
        // A line of only "\r" still counts as text, as with spaces: `git` drops the "\r" after deciding the line isn't empty.
        had_text := line.count > 0;
        if line.count && line[line.count - 1] == #char "\r" line.count -= 1;
        // Trailing spaces go unless escaped.
        while line.count && line[line.count - 1] == #char " " && !(line.count > 1 && line[line.count - 2] == #char "\\") line.count -= 1;
        if !line.count {
            // Only spaces: to `git`, an empty pattern, which an empty last name matches.
            if had_text array_add(*result.rules, Ignore_Rule.{ pattern = "" });
            continue;
        }
        if line[0] == #char "#" continue;
        rule: Ignore_Rule;
        if line[0] == #char "!" {
            rule.negative = true;
            line.data += 1;
            line.count -= 1;
        }
        if line.count && line[line.count - 1] == #char "/" {
            rule.folder_only = true;
            line.count -= 1;
            // Only "/": an empty pattern for folders, matched against the last name as a pattern without "/" is. A path
            // asked about with a trailing "/" has an empty last name, so it matches any folder from this file's down.
        }
        for c: cast([] u8) line if c == #char "/" rule.with_path = true;
        if line.count && line[0] == #char "/" {
            line.data += 1;
            line.count -= 1;
        }
        rule.pattern = line;
        array_add(*result.rules, rule);
    }
    return result;
}

// wildmatch, as Git documents it for gitignore: `*`, `?`, `[...]`, backslash, and with `slashes`, `*` and `?` and classes
// stop at "/", and `**` as a whole path part matches any number of folders.
ignore_match :: (pattern: string, text: string, slashes: bool, fold: bool) -> bool {
    lower :: (c: u8) -> u8 {
        return ifx c >= #char "A" && c <= #char "Z" then c + 32 else c;
    }
    same :: (a: u8, b: u8, fold: bool) -> bool {
        return a == b || (fold && lower(a) == lower(b));
    }
    match :: (p: string, pi: int, t: string, ti: int, slashes: bool, fold: bool) -> bool {
        while pi < p.count {
            c := p[pi];
            if c == #char "*" {
                stars := pi;
                while stars < p.count && p[stars] == #char "*" stars += 1;
                count := stars - pi;
                starts_part := pi == 0 || p[pi - 1] == #char "/";
                ends_part := stars == p.count || p[stars] == #char "/";
                if slashes && count == 2 && starts_part && ends_part {
                    if stars == p.count return true;
                    // "**/": this position, or just after any "/" from here on.
                    next := stars + 1;
                    i := ti;
                    while true {
                        if match(p, next, t, i, slashes, fold) return true;
                        while i < t.count && t[i] != #char "/" i += 1;
                        if i >= t.count return false;
                        i += 1;
                    }
                }
                i := ti;
                while true {
                    if match(p, stars, t, i, slashes, fold) return true;
                    if i >= t.count || (slashes && t[i] == #char "/") return false;
                    i += 1;
                }
            }
            if ti >= t.count return false;
            ch := t[ti];
            if c == #char "?" {
                if slashes && ch == #char "/" return false;
            } else if c == #char "[" {
                j := pi + 1;
                negate := j < p.count && (p[j] == #char "!" || p[j] == #char "^");
                if negate j += 1;
                matched := false;
                first := true;
                closed := false;
                while j < p.count {
                    item := p[j];
                    if item == #char "]" && !first {
                        closed = true;
                        break;
                    }
                    first = false;
                    if item == #char "[" && j + 1 < p.count && p[j + 1] == #char ":" {
                        k := j + 2;
                        while k + 1 < p.count && !(p[k] == #char ":" && p[k + 1] == #char "]") k += 1;
                        if k + 1 < p.count {
                            name := p;
                            name.data += j + 2;
                            name.count = k - (j + 2);
                            if in_class(name, ch) matched = true;
                            j = k + 2;
                            continue;
                        }
                    }
                    if item == #char "\\" && j + 1 < p.count {
                        j += 1;
                        item = p[j];
                    }
                    if j + 2 < p.count && p[j + 1] == #char "-" && p[j + 2] != #char "]" {
                        high := p[j + 2];
                        if high == #char "\\" && j + 3 < p.count {
                            high = p[j + 3];
                            j += 1;
                        }
                        if (ch >= item && ch <= high) || (fold && lower(ch) >= lower(item) && lower(ch) <= lower(high)) matched = true;
                        j += 3;
                        continue;
                    }
                    if same(item, ch, fold) matched = true;
                    j += 1;
                }
                if !closed return false;
                if slashes && ch == #char "/" return false;
                if matched == negate return false;
                pi = j;
            } else {
                if c == #char "\\" && pi + 1 < p.count {
                    pi += 1;
                    c = p[pi];
                }
                if !same(c, ch, fold) return false;
            }
            pi += 1;
            ti += 1;
        }
        return ti == t.count;
    }
    return match(pattern, 0, text, 0, slashes, fold);
}

in_class :: (name: string, c: u8) -> bool {
    upper := c >= #char "A" && c <= #char "Z";
    lower := c >= #char "a" && c <= #char "z";
    digit := c >= #char "0" && c <= #char "9";
    if name == "alpha" return upper || lower;
    if name == "digit" return digit;
    if name == "alnum" return upper || lower || digit;
    if name == "upper" return upper;
    if name == "lower" return lower;
    if name == "space" return c == #char " " || (c >= 9 && c <= 13);
    if name == "blank" return c == #char " " || c == #char "\t";
    if name == "punct" return c > 32 && c < 127 && !upper && !lower && !digit;
    if name == "xdigit" return digit || (c >= #char "a" && c <= #char "f") || (c >= #char "A" && c <= #char "F");
    if name == "cntrl" return c < 32 || c == 127;
    if name == "print" return c >= 32 && c < 127;
    if name == "graph" return c > 32 && c < 127;
    return false;
}

// The last rule of `file` matching `path`: 1 ignored, 0 re-included, -1 no match.
ignore_file_verdict :: (file: Ignore_File, path: string, is_folder: bool, fold: bool) -> int {
    if !has_prefix(path, file.base) return -1;
    relative := path;
    relative.data += file.base.count;
    relative.count -= file.base.count;
    last_name := relative;
    for < i: 0..relative.count - 1 {
        if relative[i] == #char "/" {
            last_name.data = relative.data + i + 1;
            last_name.count = relative.count - i - 1;
            break;
        }
    }
    for < i: 0..file.rules.count - 1 {
        rule := file.rules[i];
        if rule.folder_only && !is_folder continue;
        hit := ifx rule.with_path then ignore_match(rule.pattern, relative, true, fold) else ignore_match(rule.pattern, last_name, false, fold);
        if hit return ifx rule.negative then 0 else 1;
    }
    return -1;
}

rules_ignore :: (repo: Git_Repository, given: string) -> bool, Git_Error {
    top := workdir(repo);
    path := given;
    #if OS == .WINDOWS {
        path = copy_temporary_string(given);
        for c, c_index: cast([] u8) path if c == #char "\\" path.data[c_index] = #char "/";
    }
    if has_prefix(path, top) {
        path.data += top.count;
        path.count -= top.count;
    }
    while has_prefix(path, "./") {
        path.data += 2;
        path.count -= 2;
    }
    trailing_slash := path.count > 0 && path[path.count - 1] == #char "/";
    if trailing_slash path.count -= 1;
    if !path.count return false, .{};

    // Everything the path's folders might read, top first.
    files: [..] Ignore_File;
    files.allocator = temp;
    array_add(*files, parse_ignore_file("", tprint("%.gitignore", top)));
    for i: 0..path.count - 1 {
        if path[i] != #char "/" continue;
        base := path;
        base.count = i + 1;
        // `git` doesn't read rules beyond a link.
        folder := base;
        folder.count = i;
        if link_state(tprint("%1%2", top, folder)) != .NOT_LINK break;
        array_add(*files, parse_ignore_file(base, tprint("%1%2.gitignore", top, base)));
    }
    // A trailing "/" makes the path a folder whose own rules count, as `git check-ignore` reads it.
    if trailing_slash && link_state(tprint("%1%2", top, path)) == .NOT_LINK {
        base := tprint("%/", path);
        array_add(*files, parse_ignore_file(base, tprint("%1%2.gitignore", top, base)));
    }
    config, config_error := open_config(repo);
    defer close(*config);
    if config_error.code != .OK return false, config_error;
    fold, fold_error := get_bool(config, "core.ignorecase");
    exclude := parse_ignore_file("", tprint("%info/exclude", git_common_dir(repo)));
    global_file, global_error := get_path(config, "core.excludesFile");
    if global_error.code != .OK global_file = default_excludes_file();
    global := parse_ignore_file("", global_file);

    // Each part of the path in turn: an ignored folder settles it for all below.
    for i: 0..path.count {
        if i < path.count && path[i] != #char "/" continue;
        part := path;
        part.count = i;
        is_last := i == path.count;
        is_folder := !is_last || trailing_slash;
        if is_last && !is_folder {
            // A link to a folder isn't a folder to `git`.
            folder_on_disk, _ := is_directory(tprint("%1%2", top, part));
            is_folder = folder_on_disk && link_state(tprint("%1%2", top, part)) == .NOT_LINK;
        }
        name_start := i;
        while name_start > 0 && path[name_start - 1] != #char "/" name_start -= 1;
        name := part;
        name.data += name_start;
        name.count -= name_start;
        if name == ".git" return true, .{};

        verdict := -1;
        for < depth: 0..files.count - 1 {
            // Only files in folders above this part.
            base := files[depth].base;
            if base.count > part.count continue;
            verdict = ignore_file_verdict(files[depth], part, is_folder, fold);
            if verdict >= 0 break;
        }
        if verdict < 0 verdict = ignore_file_verdict(exclude, part, is_folder, fold);
        if verdict < 0 verdict = ignore_file_verdict(global, part, is_folder, fold);
        if is_last && !trailing_slash return verdict == 1, .{};
        if verdict == 1 return true, .{};
    }
    if !trailing_slash return false, .{};
    // With the "/": it can match as text, as "foo/**" does, and by its own folder's rules, with an empty last name.
    // Here a rule for folders alone, such as a lone "/", needs a real folder on disk: `git` looks, as it doesn't for a
    // named folder above.
    text := tprint("%/", path);
    folder_on_disk, _ := is_directory(tprint("%1%2", top, path));
    real_folder := folder_on_disk && link_state(tprint("%1%2", top, path)) == .NOT_LINK;
    verdict := -1;
    for < depth: 0..files.count - 1 {
        verdict = ignore_file_verdict(files[depth], text, real_folder, fold);
        if verdict >= 0 break;
    }
    if verdict < 0 verdict = ignore_file_verdict(exclude, text, real_folder, fold);
    if verdict < 0 verdict = ignore_file_verdict(global, text, real_folder, fold);
    return verdict == 1, .{};
}

// The folder shared by a repository and its linked worktrees, with a trailing "/".
git_common_dir :: (repo: Git_Repository) -> string {
    return to_string(C.git_repository_commondir(repo.handle));
}

// `git`'s default for core.excludesFile: "ignore" in the folder holding the XDG configuration.
default_excludes_file :: () -> string {
    buf: C.git_buf;
    if C.git2_jai_get_search_path(cast(s32) Git_Config_Level.XDG, *buf) < 0 return "";
    defer C.git_buf_dispose(*buf);
    folder := from_c(buf);
    for i: 0..folder.count - 1 {
        if folder[i] == #char ":" && OS != .WINDOWS {
            folder.count = i;
            break;
        }
    }
    if !folder return "";
    return tprint("%/ignore", folder);
}
