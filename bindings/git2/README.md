# git2 for Jai

> **Don't let an untrusted party change a working tree during these calls, and don't call the raw C API on one.** libgit2's checkout can follow a symbolic link and write outside the repository, where `git` wouldn't. Everything here that writes to the working tree refuses where it would, but it can't close the race with a link appearing during the call: see [Security](#security-symbolic-links-in-the-working-tree).

Git as a library, through [libgit2](https://libgit2.org) 1.9.7: create, open and clone repositories, read and write commits, trees, blobs and tags, walk history, manage branches and references, stage files or single hunks, see their status, diff them line by line, check out, reset, merge, rebase, cherry-pick, revert, stash, blame, describe, read and write configuration, update submodules, and fetch and push over the local file system, `file://` URLs, HTTPS and SSH (which runs the system's `ssh`). libgit2 is linked statically, with its own zlib, HTTP parser, regular expressions, diff engine and SHA-1, and with mbedTLS on Linux; there's no shared library to ship and no system Git, OpenSSL or zlib involved.

## Quick start

```jai
#import "Basic";
#import "git2";

main :: () {
    repo, error := init_repository("notes", .{initial_branch = "main"});
    defer close(*repo);
    if error.code != .OK { print("%\n", error_text(error)); exit(1); }

    // A file, a folder listing it, and a commit of that folder.
    blob:, error = write_blob(repo, "hello\n");
    builder: Git_Tree_Builder;
    builder, error = make_tree_builder(repo);
    defer close(*builder);
    insert(*builder, "hello.txt", blob, .BLOB);
    tree:, error = write_tree(*builder);

    me := Git_Signature.{name = "Ada Lovelace", email = "ada@example.com", time = 1700000000};
    commit:, error = create_commit(repo, "HEAD", me, me, "Say hello\n", tree);
    print("%\n", to_hex(commit));   // 3daf9bcc44f860b288e656802d219596b2324c1f, as `git commit-tree` gives
}
```

Cloning over HTTPS, with progress and, for private repositories, a token:

```jai
options: Git_Clone_Options;
on_progress(*options.callbacks, null, (user: *void, p: Git_Transfer_Progress) -> bool {
    print("\r% of % objects", p.received_objects, p.total_objects);
    return true;   // false cancels
});
token := "...";
on_credentials(*options.callbacks, *token, (token: *string, request: Git_Credential_Request) -> Git_Credential {
    if request.attempt > 1 return .{};  // refused once: give up
    return user_pass_credential("x-access-token", token.*);
});
repo, error := clone("https://github.com/libgit2/TestGitRepository", "TestGitRepository", options);
defer close(*repo);
```

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jacket test
```

| Example | What it does |
|---|---|
| [hello](examples/hello.jai) | Makes a repository in a temporary folder, commits a file, reads the commit back |
| [history](examples/history.jai) | Commits through the working tree and index, then shows what `git log`, `git status` and `git diff` would |
| [sync](examples/sync.jai) | Clones over a `file://` URL, fetches new work, pushes to a bare repository |
| [workflows](examples/workflows.jai) | Sets `user.name` through the configuration, merges a branch with a conflict and resolves it, stashes and pops an edit, rebases a branch, and blames a file |
| [clone_https](examples/clone_https.jai) | Needs the network: clones a public repository over HTTPS and checks known commit IDs; given the local servers of `tests/tls/serve.py`, checks that a self-signed and an expired certificate are refused |

## What can lose files

The published version, 1.9.7-3, can lose files, in `apply` and `stash_save`, without an error. [Changed after 1.9.7-3](#changed-after-197-3-lost-files-and-edits) lists how, and what changes for your code. All of that is fixed here, for the next release.

Still open: a stash can lose a file's text where `core.ignorecase` is on, as by default on Windows and macOS. See "A file over a staged link" under the API.

## Getting it into a project

1. Copy this folder, `bindings/git2/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name git2 --module bindings/git2`, then `jacket run`.

`for` over a tree's entries, history, references, branches, remotes, submodules, the index, a diff, a patch's hunks and lines, a merge's conflicts, a rebase's operations, stashes, a blame's hunks or configuration entries needs a plain `#import "git2"`, or a `using` of a named import.

## What you need

Jacket and the platform's linker, which Jacket uses for every program: Xcode Command Line Tools on macOS, MSVC Build Tools on Windows, and `cc`/`ld` on Linux. Nothing else at build time: no CMake, no libgit2, OpenSSL, zlib or PCRE package. At run time, only what the system has anyway:

- **Linux:** libc and libpthread. **The one thing read from the system is its list of trusted certificate authorities,** for HTTPS. mbedTLS, inside the archive, doesn't know where a distribution keeps them, so on first use the binding looks, in order, for the file named by `SSL_CERT_FILE`, then `/etc/ssl/certs/ca-certificates.crt` (Debian, Ubuntu, Arch), `/etc/pki/tls/certs/ca-bundle.crt` (Fedora, RHEL), `/etc/ssl/ca-bundle.pem` (openSUSE), `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem` and `/etc/ssl/cert.pem` (Alpine), and failing those the folder named by `SSL_CERT_DIR`, then `/etc/ssl/certs`. `git2_certificate_location()` says what it found; `git2_set_certificate_locations(file, folder)` points it elsewhere. With none found, every HTTPS connection fails its certificate check; nothing falls back to trusting the server.
- **macOS:** the Security and CoreFoundation frameworks and libiconv, which are always there. HTTPS goes through SecureTransport, which checks certificates against the system's keychains.
- **Windows:** WinHTTP, Winsock, secur32, crypt32, rpcrt4, ole32 and advapi32, which are always there. HTTPS goes through WinHTTP, which checks certificates against the Windows certificate store. The archive is built against the `/MD` CRT, like every C runtime Jacket links.

**SSH remotes need OpenSSH's `ssh` program on the PATH, at run time. That is a system dependency, the only one this binding has that a system might not have.** The archive doesn't contain an SSH client: libgit2 runs `ssh`. Everything else works without it. Without it, an SSH address fails with `.ERROR`, class `.SSH`, and "cannot run ssh: No such file or directory: SSH remotes need the `ssh` program (OpenSSH) on the PATH, or GIT_SSH_COMMAND or GIT_SSH naming one". See [SSH](#ssh).

libgit2 reads Git configuration as `git` does (the repository's `.git/config`, `~/.gitconfig`, `~/.config/git/config`, `/etc/gitconfig`) for settings such as `init.defaultBranch` and `core.autocrlf`. `git2_set_config_search_path(level, folder)` moves or empties those.

## API

Everything from `#import "git2"`. The doc comments in [module.jai](module.jai) have the details, and `jacket doc` renders them.

| | |
|---|---|
| `open_repository(path, search_parents = false)`, `init_repository(path, .{bare, initial_branch, origin_url})`, `close(*repo)` | Open or create. `close` is safe twice, and on a zero or failed value, for every handle here |
| `workdir(repo)`, `git_dir(repo)`, `is_bare`, `is_head_unborn`, `head_id`, `head_branch`, `set_head`, `set_head_detached` | The repository and its HEAD |
| `Git_Oid`, `to_hex(id)`, `to_hex(id, 7)`, `parse_oid(hex)`, `is_zero`, `==` | Object IDs |
| `hash_object(data, .BLOB)` | The ID data would have, as `git hash-object` gives |
| `lookup_commit`, `lookup_tree`, `lookup_blob`, `lookup_tag`, `read_object` | Read objects |
| `message`, `summary`, `body`, `author`, `committer`, `tree_id`, `parent_count`, `parent_id`, `object_id` | A commit's fields. Text is borrowed from the commit until it's closed |
| `for entry: entries(tree)`, `entry_count`, `find_entry(tree, name)`, `entry_by_path(tree, "src/main.c")` | A tree's entries: `name`, `id`, `type`, `mode` |
| `content(blob)`, `is_binary(blob)` | A file's bytes, borrowed from the blob |
| `name(tag)`, `message(tag)`, `target(tag)`, `tagger(tag)` | An annotated tag |
| `write_blob`, `write_object`, `make_tree_builder`, `insert`, `remove_entry`, `write_tree(*builder)` | Write objects |
| `create_commit(repo, update_ref, author, committer, message, tree, parents)`, `signature_now(name, email)`, `default_signature(repo)`, `clean_message(text, strip_comments)` | Commits, with signatures as values: `Git_Signature.{name, email, time, offset_minutes}`. `default_signature` is who `git commit` would name, from the environment and `user.name`; `clean_message` tidies a message as `git commit` does |
| `create_tag`, `create_lightweight_tag` | Tags |
| `reference_id(repo, "refs/heads/main")`, `resolve_revision(repo, "main~2")`, `peel_to_commit(repo, id)`, `create_reference`, `delete_reference`, `for ref: references(repo, "refs/tags/*")` | References |
| `create_branch`, `delete_branch`, `rename_branch`, `for b: branches(repo, .LOCAL)` | Branches: `name`, `reference`, `target`, `is_head`. These take "topic" or "refs/heads/topic", except that a new name is the short one |
| `branch_upstream(repo, name)`, `set_branch_upstream(repo, name, "origin/main")`, `ahead_behind(repo, local, upstream)` | What a prompt shows: the upstream's name and commit, and the ⇡ and ⇣ counts |
| `merge_base(repo, a, b)`, `is_descendant(repo, commit, ancestor)`, `describe(repo, .{strategy, abbrev, dirty_suffix, ...})`, `describe(repo, id)` | History questions. `describe` is `git describe`, for the working tree or a commit |
| `open_revwalk(repo, .TOPOLOGICAL \| .TIME)`, `push`, `push_head`, `push_glob(*walk, "refs/*")`, `push_range(*walk, "main..topic")`, `hide`, `hide_glob`, `first_parent_only`, `for id: commits(*walk)` | `git log`, `--all`, `--first-parent`. For `git log -- <path>`, see the doc of `commits` |
| `open_index(repo)`, `add_path`, `add_all`, `add_data`, `remove_path`, `read_tree`, `read(*index)`, `write(*index)`, `write_tree(*index)`, `for e: entries(index)` | The staging area. `read` picks up what another process wrote |
| `unstage(repo, paths)`, `reset(repo, id, .SOFT)` (`.MIXED`, `.HARD`) | `git reset -- <paths>`, and `git reset <commit>`, which records ORIG_HEAD and also ends a merge, though `.HARD` isn't `git merge --abort`: it loses changes to files the merge didn't touch |
| `status(repo, .{include_untracked, find_renames, paths})`, `free_status(*list)`, `file_status(repo, path)`, `is_ignored(repo, path)` | `git status`, with `Git_Status` flags such as `.WT_MODIFIED` and `.INDEX_NEW`, and `old_path` for a rename. `is_ignored` is `git check-ignore`, for a path that needn't exist |
| `diff_trees`, `diff_tree_to_workdir`, `diff_index_to_workdir`, `diff_tree_to_index`, `for d: deltas(diff)`, `patch_text(diff)`, `diff_stats(diff)` | `git diff`, file by file or as patch text |
| `open_patch(diff, i)`, `diff_text(old, new)`, `for h: hunks(patch)`, `for l: lines(patch, h_index)`, `delta(patch)`, `is_binary(patch)`, `line_stats(patch)`, `patch_text(patch)` | One file's changes: hunks (`old_start`, `old_lines`, `new_start`, `new_lines`, `header`) and lines (`origin`, `old_line`, `new_line`, `content`), from a diff, or between two strings |
| `apply(repo, diff, .INDEX, .{only_hunks})`, `parse_patch(text)` | `git apply`, to `.WORKDIR`, `.INDEX` or `.BOTH`: how to stage or unstage one hunk. Hunks count through the whole diff, a deleted file's too; only files with a chosen hunk change. A deletion needs the file to be what the patch removes, and an added, renamed or copied file needs a path with nothing staged. Some patches that copy a file are refused: see below |
| `checkout_head`, `checkout_tree(repo, id, .{strategy = .FORCE})`, `checkout_branch(repo, "topic")` | Update the working tree |
| `merge_analysis(repo, "topic")`, `fast_forward(repo, id)`, `merge(repo, "topic", .{favor, conflict_style, fail_on_conflict})`, `merge_commits(repo, ours, theirs)`, `write_tree(*index, repo)` | `git merge`: `Git_Merge_Analysis` flags (`.UP_TO_DATE`, `.FASTFORWARD`, `.NORMAL`, `.UNBORN`), a merge into the index and working tree, or one in memory |
| `for c: conflicts(index)`, `repository_state(repo)`, `merge_message(repo)`, `cleanup_state(repo)` | A merge's conflicts (`path`, and `ancestor`, `ours`, `theirs` index entries), the `.MERGE` state, MERGE_MSG, and ending it |
| `cherry_pick(repo, id, .{mainline, merge})`, `revert(repo, id, .{mainline, merge})` | `git cherry-pick --no-commit` and `git revert --no-commit`: the same conflicts and ending as a merge, with the commit left to you |
| `start_rebase(repo, upstream, .{branch, onto})`, `open_rebase`, `for op: operations(*rebase)`, `next_operation`, `commit_operation(*rebase, committer)`, `finish`, `abort`, `operation_count`, `operation` | `git rebase`, one commit at a time |
| `stash_save(repo, stasher, .{message, keep_index, include_untracked, paths})`, `stash_apply(repo, 0, .{reinstate_index})`, `stash_pop`, `stash_drop`, `for s: stashes(repo)` | `git stash`: `index`, `message`, `id` for each, newest first |
| `blame_file(repo, path, .{newest_commit, oldest_commit, first_line, last_line})`, `blame_text(blame, text)`, `for h: hunks(blame)`, `hunk_for_line(blame, n)`, `hunk_count` | `git blame`: `start_line`, `line_count`, `commit_id`, `author`, `committer`, `original_path`, `original_start_line`, `is_boundary` |
| `open_config(repo)`, `open_config(repo, .GLOBAL)`, `open_config_file(path)`, `make_config`, `add_config_file`, `get_string`, `get_int`, `get_bool`, `get_path`, `set_string`, `set_int`, `set_bool`, `add_value`, `remove_entry`, `for e: entries(config, "^user\\.")` | `git config`, merged over every level or at one level (`Git_Config_Level`: `.SYSTEM`, `.XDG`, `.GLOBAL`, `.LOCAL`, ...); each entry's `name`, `value` and `level` |
| `clone(url, path, .{bare, branch, depth, callbacks})`, `create_remote`, `lookup_remote`, `anonymous_remote(repo, url)`, `anonymous_remote(url)`, `for name: remotes(repo)`, `fetch(*remote)`, `push(*remote, refspecs)`, `remote_references(*remote)`, `free_remote_references` | Remotes over paths, `file://` and HTTPS. `remote_references` is `git ls-remote`: HEAD's `symbolic_target` is the default branch |
| `for s: submodules(repo)`, `lookup_submodule`, `update_submodule(repo, name, .{init, callbacks})`, `open_submodule` | Submodules: `name`, `path`, `url`, `branch`, `head_id`, `index_id`, `workdir_id`, and `Git_Submodule_Status` flags |
| `on_progress(*callbacks, user, proc)`, `on_credentials(*callbacks, user, proc)`, `user_pass_credential(user, password)` | Callbacks for clone, fetch and push |
| `make_pack_builder`, `insert_history`, `insert_commit`, `insert_object`, `write_pack(*pb, folder)` | Pack files |
| `git2_version()`, `git2_https_backend()`, `git2_certificate_location()`, `git2_set_certificate_locations`, `git2_set_config_search_path`, `git2_set_timeouts` | The library |

Things worth knowing:

- **Setup** is automatic: the first call sets libgit2 up, once, safely from any thread. It's never torn down; its memory goes when the process ends.
- **Errors** are a `Git_Error` returned last: `code` to branch on (`.OK`, `.NOT_FOUND`, `.EXISTS`, `.UNBORN_BRANCH`, `.CONFLICT`, `.NON_FAST_FORWARD`, `.AUTH`, `.CERTIFICATE`, `.MISMATCH`, ...: libgit2's own codes), `error_class` for which part of libgit2 reported it (`.REPOSITORY`, `.ODB`, `.NET`, `.SSL`, ...), and `message`, in temporary storage, naming the procedure and giving libgit2's reason. `error_text(error)` makes one line of it. A zero or closed handle gives `.INVALID`. Errors never need freeing.
- **Memory.** libgit2 allocates its handles and objects with `malloc`, and `close` frees them. Text and data from an object (a commit's message, a blob's content, a tree entry's name, a diff's paths, a blame's paths) are borrowed from it until it's closed. `to_hex`, error messages, configuration values, `merge_message` and a few small strings that say so are in temporary storage. What's returned for keeping (`patch_text`, `read_object`, `status`) comes from `context.allocator`, and the caller frees it: `free`, `array_free`, `free_status`.
- **Iterators** say how long `it` lasts: a tree's entries, a diff's deltas, a patch's hunks and lines and a blame's hunks as long as the tree, diff, patch or blame, references, branches, submodules and configuration entries for one turn of the loop, stashes and remotes until the loop ends. A loop that can fail (references, branches, remotes, submodules, history, conflicts, stashes, configuration entries, a rebase's operations) stops early and leaves the error where it says: `walk.error`, `rebase.error`, or an `error` pointer passed in.
- **Callbacks** run on the calling thread, during the call, in the caller's context, so `tprint` and `context.allocator` work in them as anywhere. Typed user data: `on_progress(*options.callbacks, *my_state, (state: *My_State, p: Git_Transfer_Progress) -> bool { ... })`.
- **Credentials** (not for SSH, which has [its own section](#ssh)). With no credentials callback, a server asking for a login makes the call fail, with `.AUTH`, or on Windows `.ERROR` and "status code: 401". A callback that gives up always gives `.AUTH`. The callback is asked again with `attempt` one higher when the server refuses an answer, so give up after a try: return `.{}`. Over HTTPS most hosts take an access token as the password. On Windows, `.DEFAULT` answers with the user's own Windows login, for NTLM and Negotiate.
- **Certificates** are always checked; there's no way here to accept a bad one. A refusal is `.CERTIFICATE`.
- **Paths** are UTF-8 everywhere, with `/` or, on Windows, `\`. libgit2 converts them to UTF-16 on Windows. Paths inside a repository (`add_path`, `file_status`, tree paths) are relative to its top, with `/`.
- **Pushing to a repository on this computer** (a path or `file://` URL) writes into it directly. On Windows, close any handle this process has open on that repository first: the push may need to replace a pack file the open handle holds, which Windows refuses, and libgit2 then gives no reason. (Seen in CI on Windows; the cause is inferred from where libgit2 failed.)
- **A program that stays open.** Every `Git_Index` of a repository is one object, and libgit2 doesn't reload it by itself. When something else may run `git` meanwhile, call `read(*index)` before using it: a stale index shows old entries, and makes `start_rebase` refuse with "uncommitted changes exist in index". `status` reloads it on its own.
- **Edits right after a checkout.** A file changed within one tick of the file system's clock of being checked out, and left the same size, has the size and time the index remembers. libgit2 1.9.7 alone loses such an edit in `stash_save`, and takes the file as unchanged from then on after `merge`, `cherry_pick`, `revert`, a rebase step, `apply`, `reset(.MIXED)` and `read_tree`. Here those read such files first, and so does `write` after `add_path` and `add_all`. Nothing you've staged and not written is written for it. What's left:
    - An edit made during the call can still be missed.
    - Files marked `--assume-unchanged` or `--skip-worktree` aren't read.
    - Most builds of `git` compare times in whole seconds, and this and libgit2 compare them to the nanosecond. So an edit made in the same second as the checkout but not in the same tick, which leaves the size the same, is seen here, but after one of these procedures has written the index, `git status` can miss it, until the file's time or size changes.
    - A file found changed is marked in the index with a time of 0 seconds. To such a `git`, a file whose own time is then set to the start of 1970 looks unchanged.
    - The raw `C` API has none of this.
- **Where `apply` differs from `git apply`:**
    - A patch that only renames a file committed with CRLF line endings keeps the endings the file has. `git apply` rewrites them where they're mixed and `core.autocrlf` is on, and in any such file where it's `input`. With `core.autocrlf=true` and only CRLF, the result is the same.
    - A patch without CR doesn't fit a file committed with CRLF, whether it changes or deletes it, where `git apply` accepts it for the working tree if line endings are converted.
    - With `.WORKDIR` and `.BOTH`, patches to files with a clean filter (such as LFS) or a `working-tree-encoding` are refused with `.APPLY_FAIL`: libgit2 runs neither. `git apply` accepts them.
    - A patch that deletes a file without its content, as `git diff -D` makes, is refused, as there's nothing to compare the file with. `git apply` refuses it too, unless the file is empty.
    - If a patch changes a file and then deletes it, the file stays as changed, as with `git apply`, but that deletion isn't checked: where it doesn't fit, `git apply` refuses the whole patch, and this applies the rest and returns `.OK`.
    - The same goes for a patch that adds a file where one is staged and then deletes it with other content: with `.INDEX`, what was staged is replaced, where `git apply --cached` refuses.
    - **A patch that copies a file** (`copy from`, as `git diff -C` makes) is refused with `.APPLY_FAIL` for `.WORKDIR` and `.BOTH`, unless it also changes, renames or deletes the file copied from: libgit2 would delete that from the working tree. It's refused everywhere if the copy comes after a change to that file, as libgit2 would copy what it's changed to. `git apply` accepts both. Make the patch without `-C`, and the copy is a new file.
    - A hunk has to be at the line it says. `git apply` also finds it where lines were added or removed above it.
    - A hunk that says it's at the end of a file, or that the file was empty, also fits a file that has more in it, whose other lines stay. `git apply` refuses it.
    - With `.BOTH`, a file that's staged and missing on disk can't be changed or removed, where `git apply --index` restores it first. With `.WORKDIR` and `.BOTH`, a file whose executable bit isn't what the patch's "index" or mode line says is refused with `.CONFLICT`, and with `.INDEX` it gets the mode of the "index" line. `git apply` only warns, and with an "index" line keeps the mode the file has. With `.BOTH` and `core.fileMode` off, a file whose executable bit on disk isn't the staged one is refused, where `git apply --index` ignores the bit on disk. On Windows that's every file staged as executable: use `.INDEX` and `.WORKDIR` there.
    - With `.INDEX`, a patch that adds a file at a path in conflict, or renames one to it, leaves the conflict's other entries beside the new one, and `git commit` then refuses. `git apply --cached` resolves the conflict. `remove_path` and then `add_path` or `add_data` do that here.
    - With `.BOTH`, if writing fails halfway, such as on a full disk, the files already written stay on disk. The index is as it was, in the file and in the `Git_Index`, so they show as changes that aren't staged.
    - With `core.ignorecase` on, as it is by default on Windows and macOS, names that differ only in case are one path in the index. Changing the case of a name works. Adding `F.txt` where `f.txt` is staged is refused, where `git apply --cached` stages both. And with `.INDEX`, a patch that changes or deletes `F.txt` is applied to `f.txt`, which is called `F.txt` from then on if it's changed, where `git apply --cached` refuses.
    - While the index has conflicts, `.WORKDIR` and `.BOTH` refuse patches with `.CONFLICT`, where `git apply` takes those for other files.
    - A patch that adds the same new file twice leaves both contents in it, one after the other. `git apply` leaves the second.
    - A patch that adds a file where there is one on disk, and then deletes it, is refused with `.CONFLICT`, where `git apply` accepts it.
    - On a disk that ignores case, a patch that changes the case of a name is applied to the working tree, and the file keeps its content. `git apply` refuses that there.
    - With `.INDEX`, a patch that adds a file and deletes it again fails with `.NOT_FOUND`, and so does a diff in which the raw `git_diff_find_similar` has found two renames of one file. `git apply --cached` accepts both. Nothing changes, in the file or in the `Git_Index`.
    - A patch's text that adds or deletes an empty file, with nothing after its header, isn't read by `parse_patch`. A diff made here of the same change can be applied.
    - This is for ordinary files. Patches to symbolic links and submodules haven't been compared with `git apply`.
- **Binary files in a diff.** A diff doesn't read files, so a delta's `binary` is `.UNKNOWN` until something has (`open_patch`, `patch_text`, `diff_stats`, `find_renames`); `is_binary(patch)` always knows.
- **Mirrors.** A bare `clone` puts branches under `refs/remotes/origin`, unlike `git clone --bare`. For a mirror, `init_repository` with `bare`, then `anonymous_remote` and `fetch(*remote, .["+refs/*:refs/*"])`.
- **Threads.** A repository and anything from it belong to one thread at a time. Open the repository once per thread to use it from several.
- **Merging and rebasing** leave conflicts in the index (`for c: conflicts(index)`) and the files, with `git`'s markers; a conflict isn't an error. Resolve one by writing the file and `add_path`, then commit (`create_commit` with both parents after a merge, `commit_operation` in a rebase). The conflict style follows the repository's `merge.conflictStyle` unless `conflict_style` says otherwise. Local changes a merge, fast-forward or stash would overwrite make it fail with `.CONFLICT` (a stash applied over staged changes: `.UNCOMMITTED`) and change nothing; a rebase won't start with any local changes (class `.REBASE`).
- **Stashing while another process stages.** A file that another process stages while `stash_save` runs isn't in the stash, and the reset that follows also deletes it from the disk. Don't run `git add` or the like meanwhile.
- **Stashing only some paths** works as `git stash push -- <paths>` does, with exact paths. libgit2 1.9.7 itself, given paths, still resets every other file to HEAD afterwards, losing its changes; this module tells it to reset nothing and resets the given paths itself. With paths, `include_untracked` and `include_ignored` are refused (`.INVALID`), since libgit2 would stash every new file.
- **A file over a staged link is lost by a stash** where `core.ignorecase` is on, as on Windows and macOS by default: libgit2 1.9.7 leaves the file out of the stash and then resets it, so neither the stash nor the working tree keeps its text. Not prevented here yet. Commit or copy such a file first.
- **Logging.** libgit2 prints nothing; neither does this module.

### SSH

`clone`, `fetch` and `push` take `ssh://git@host/path` and `git@host:path` addresses. libgit2's `exec` backend runs the system's `ssh` as `ssh [-p port] [user@]host "git-upload-pack 'path'"` and speaks Git through its pipes, so **`ssh` does all the SSH work, with what it finds in the user's `~/.ssh` and agent**, just as for `git` itself:

- **Logins:** `on_credentials` is never called for SSH (tested), and there's no way to hand a key to this module. `ssh` uses `~/.ssh/config`, its usual key files and `SSH_AUTH_SOCK`'s agent (an agent's key is tested on Linux and macOS).
- **Host keys:** `ssh` checks them against `known_hosts`, and no callback is called. An unknown host or a changed key makes the call fail (tested). Add a new host beforehand: `ssh-keyscan` and comparing the result, or one `ssh host` by hand.
- **Prompts:** `ssh` asks on the terminal, not through this program, for a passphrase or an unknown host, and the call waits until someone answers (seen on Linux). With no terminal it fails, or tries an `ssh-askpass` program if there's one. A program that mustn't wait should set `BatchMode yes`, as below.
- **Errors:** `ssh`'s reason goes straight to this program's standard error, which libgit2 doesn't capture. The `Git_Error` is `.EOF`, class `.NET`, and says to look there, whether the cause was an unknown host, a refused key, a closed port or a missing repository.
- **Addresses that differ from `git`:** `ssh://host/~/repo.git` gives the server `/~/repo.git`, a folder named `~` at the root, where `git` gives `~/repo.git`: use the scp form, `host:~/repo.git`, which works (both tested). And a local path with a colon in it, such as `/x/a:b/o.git`, is now an scp-style SSH address, where `git` and git2 1.9.7-1 took it as a folder: write it as `file:///x/a:b/o.git` (tested).
- **A finished `ssh` stays a zombie until the program ends:** libgit2 never waits for it, and nothing here can tell its process ID (tested on Linux and macOS). That's one process-table entry per connection. A long-running program should call `waitpid(-1, ...)` from time to time, if it can't be confused by that with its own children. Windows has no such thing.

Which program runs, the first of these found, as libgit2 reads them:

| Setting | Linux and macOS | Windows |
|---|---|---|
| `GIT_SSH_COMMAND` in the environment | Run by `/bin/sh`, so `ssh -i key -o BatchMode=yes` works. Set but empty, it means plain `ssh` | One program's name, with no arguments: `ssh -i key` fails. Set but empty, it counts as not set, as does an empty `GIT_SSH` |
| `GIT_SSH` in the environment | One program's name, with no arguments | The same; a `.cmd` file can add arguments |
| `core.sshCommand` in global configuration | One program's name, with no arguments, unlike `git` | The same |
| `core.sshCommand` in the repository's own configuration | **Refused by everything that connects,** below | The same |
| Otherwise | `ssh` on the PATH | The same |

**Addresses from someone else.** An address reaches `ssh` as an argument, and an argument starting with `-`, such as `-oProxyCommand=...`, would be an option that runs a command. libgit2 refuses a host, user or path starting with `-`, percent-encoded or not, with "is ambiguous with command-line option", before running anything, so this module adds no check. Tests cover nine such addresses in every form, and what `ssh` is then given exactly, including that a path can't escape its quotes on a real server's shell. As with `git`, on OpenSSH older than 9.6 a host with shell characters could still reach a `ProxyCommand` of the user's own that uses `%h`.

**On Windows,** libgit2 runs `ssh.exe` from the PATH with the same arguments, with no shell: the first table row shows what that changes. A `.cmd` file named by `GIT_SSH` can add arguments, but `cmd.exe` then reads the address too, so don't do that with addresses from someone else. A Windows server's default shell is `cmd.exe`, which doesn't understand the quotes around the path, as with `git`: its administrator has to set a shell for Git.

**Repositories from someone else.** A `core.sshCommand` in a repository's `.git/config` would be run by libgit2 when anything fetched from it, and that's enough to run code: with `/bin/sh` there and a remote URL of `/path/evil.sh:y`, libgit2 runs `evil.sh`, which a test proves through the raw API. So `fetch`, `push`, `remote_references` and `update_submodule` refuse with `.INVALID`, class `.SSH`, when the repository's own configuration, a file it includes, or its `config.worktree` (with `extensions.worktreeConfig`) sets it for an SSH remote. For `push` that's the push URL when there is one, and either URL counts as SSH after the repository's `insteadOf` or `pushInsteadOf` rewrites it (all tested). To use one you trust, set it in the environment or in global configuration. For `update_submodule` it's the submodule's own configuration that counts, since that's what its fetch reads: the parent's is never run (tested). A clone, a submodule's first one included, has no such configuration to read, and the raw API `git2/c` has no such guard. `git` itself would run it: this is stricter on purpose.

```sh
# A program with nobody at the terminal, with its own key and known hosts:
GIT_SSH_COMMAND='ssh -i /path/to/key -o IdentitiesOnly=yes -o UserKnownHostsFile=/path/to/known_hosts -o BatchMode=yes' ./my_program
```

### Security: symbolic links in the working tree

libgit2 1.9.7 opens the files it writes by path. A symbolic link at the path, or at a folder above it, is followed wherever it points, outside the repository too, and the call reports success. It deletes through a linked folder the same way. `git` does neither. So everything here that writes to a working tree looks first, and refuses with `.CONFLICT`, naming the link, before anything is written: `reset(.HARD)`, `checkout_head`, `checkout_tree`, `checkout_branch`, `fast_forward`, `merge`, `cherry_pick`, `revert`, `start_rebase`, `next_operation`, a rebase's `abort`, `stash_save`, `stash_apply`, `stash_pop`, `apply`, `update_submodule` and `clone`'s checkout.

The rule goes by names and by what's on disk, not by what libgit2 is expected to do with a link. Earlier versions of this guard relied on that, and were wrong. It refuses:

- **A link above a path:** a link at any folder above a path named by what's being written, by HEAD, by the index, or by any of a stash's commits. Tracked or not, whether or not that path would change.
- **A link at a path that could be written,** unless what's written there is a link too: making a link never goes through one. With `core.symlinks` off libgit2 writes links as files, so then there's no exception. What's written is the target tree, or a merge's result. For a stash it can't be known, so it's every path in HEAD, the index and the stash, and they must all say it's a link. A patch is refused at any link.
- **A link where a conflict's side file could go.** Where a file meets a folder, libgit2 writes `<path>~<label>`. So where a merge, cherry-pick, revert or rebase step has conflicts, and for every `stash_apply` and `stash_pop`, a link with `~` in its name, or below a folder with one, refuses, in any folder with a tracked path.
- **A link the operation would itself make** where something else it writes could then go through it: one with `~` in its path where there can be conflicts, one whose name is also a folder's, or one among a stash's new files whose name something else has.
- **What can't be checked,** such as a name the system won't look up.

**Trees with names `git` wouldn't check out are refused whole,** with `.INVALID`, class `.TREE`, before anything's written. libgit2 takes most of them, and a tree entry called `l/f` gets past a look at the folder `l`. It applies to every tree, index and patch path the procedures above use, HEAD's included, at any depth, and to the commits `merge_commits` merges. The rules are `git`'s own, from what it refuses to check out and what `git fsck` reports, though for names with a `/` and for a disguised `.git` that's mostly a warning there, and here it's always refused:

- A name that's empty, `.`, `..`, or has a `/` in it.
- `.git` in any case, or what some system takes for it: with the invisible characters macOS ignores, with dots, spaces or `:stream` after it, or Windows' short name `git~1`. Refused on every system, whatever `core.protectHFS` and `core.protectNTFS` say. The same for `.gitmodules`, if it's a link.
- On Windows, also a name with a `\`, a control character or any of `:*?"<>|`, one ending in a dot or space, and a device's, such as `aux` or `con.txt`.
- A tree with a name twice or its names out of order, an entry that's no file, folder, link or submodule, a folder that isn't one, and folders more than 2,048 deep. libgit2 crashes merging some of these.

If HEAD is such a commit, `reset(repo, good, .MIXED)` gets away from it, then `.HARD`.

**The one way past is that this module moves the link away first,** so nothing is at the path when libgit2 runs. It renames it into the `.git` folder, which never touches what it points to, then deletes it, or puts it back if it wasn't replaced (a process killed in between leaves it there, as `jai-git2-link-...`). It does this for a checkout of the whole tree, which includes `reset(.HARD)`, `abort`, `stash_save` and submodules: with `.FORCE` for a link standing in for a file that HEAD or the index has, as `git` does, and without it for a tracked link with no changes. It doesn't with `paths` or `.UPDATE_ONLY`, or where the link isn't tracked. Options narrow what's written, never what's looked at.

**The price is false refusals, and they're on purpose.** `git` goes ahead in these cases, and here you get a `.CONFLICT`, to deal with by moving the link:

- A local link standing in for a tracked file or folder, on any checkout without `.FORCE`, merge, cherry-pick, revert, rebase or stash, even one that doesn't change that path. For a folder, with `.FORCE` too, also where only the index has something below it.
- A tracked link becoming a folder, anywhere, even a clean one.
- A tracked link becoming a file in a merge, cherry-pick, revert or rebase step, and in a stash being applied. In a checkout it's fine.
- `start_rebase` onto a commit where a tracked link is now a file. Check that commit out first, then start the rebase with `branch`, which works.
- `apply`, to the working tree, of any patch that changes, deletes or replaces a link, or adds something where there is one.
- `stash_apply` and `stash_pop` while there's a link with `~` in its name, in HEAD, the stash or a folder with tracked files.
- An untracked link where the target adds a file, even an ignored one.
- No link at all: an ignored file in a tracked folder that becomes a file, on any checkout. `git` deletes it.
- With no index file, or `core.symlinks` off, a checkout without `.FORCE` over a tracked link.

Checkouts, merges, picks, rebases and stashes in repositories whose links stay links aren't refused, short of a `~` or two sides changing one link: 964 random cases gave the same files, index and HEAD tree as `git`, or failed or conflicted where it did.

`clone` and a submodule's clone check nothing out themselves; it's then done by the guarded route. If that refuses, the clone is there, with nothing checked out. A submodule's clone that itself fails leaves nothing, and one whose repository is still in `.git/modules`, as after `git submodule deinit`, is connected to it again. `init_repository` and `write_pack` aren't guarded: they make new files where they're told to.

**What this can't do:**

- **It's a check before the call, not part of it.** Something changing the working tree during the call can still put a link in place after the look and before the write; a test flipping a file to a link in a loop got through repeatedly. Don't run these calls on a working tree an untrusted party can change at the same time. Only a change inside libgit2 could close this.
- **Hard links are written in place.** Where a tracked file is a hard link, libgit2 writes to the file it shares, so its other names change too, outside the repository as well. `git` replaces the file and leaves the others. Nothing here looks for this. A repository's contents can't make one, so it needs someone to have put it there, such as a `cp -al` copy of a working tree.
- **A failure partway isn't undone.** A refusal, a conflict or a locked index is found before any file is written. A full disk, a file or folder that can't be written to, a missing object or a locked branch can stop a checkout with some files already changed, as it can `git`'s.
- **What's inside `.git` is trusted,** links in it included, and a submodule's `.git` file pointing elsewhere is followed, as `git` does.
- **The raw `C` API has no guard.** Anything reached through `C :: #import "git2/c"`, such as `git_checkout_tree` or `git_reset`, behaves as libgit2 does.
- **Repository contents aren't otherwise vetted.** Hooks aren't run by libgit2, but a filter, attribute or configuration value is taken as libgit2 takes it.

### Performance

libgit2 is slower than `git` at the things `git` has spent years on. Measured on a bare clone of [git/git](https://github.com/git/git) (83,252 commits, 4,876 files at HEAD), on one Linux x64 machine with the release toolchain, in seconds:

| Task | Here | `git` |
|---|---|---|
| Walk all history (`rev-list --count`) | 0.92 | 0.57 |
| Log of ID, author and subject | 0.39, after the walk has loaded the commits | 0.66 |
| Log of one path, comparing it with each parent as the doc of `commits` shows | 9.4 | 0.58 |
| 2,000 commits' diffs against their first parents | 4.2 | 0.25 |
| Blame of `Makefile` (2,109 hunks, 3,300 commits touching it) | **123** | 0.94 |
| Read every blob at HEAD by walking the tree (51 MB) | 0.37 | not compared |

`status` on 100,000 files with two changed: 0.15 here, 0.04 for `git`, which uses threads. A blame of a long-lived file is the one to plan for: run it off the interface's thread, and limit it with `oldest_commit` or a line range.

Looking for links and bad names before writing costs time. On the Linux kernel's tree (97,401 files), in milliseconds, before this guard and with it:

| Task | Before | Now |
|---|---|---|
| Checkout | 195 | 390 |
| `stash_save` | 640 | about 1,100 |
| `stash_pop` | 410 | about 1,600 |
| `merge_commits` | 64 | about 115 |
| `status` | unchanged | |

### Changed after 1.9.7-3: lost files and edits

**1.9.7-3 and earlier can lose files without an error.** If you use `apply` or `stash_save`, update. What 1.9.7-3 does wrong, each of it returning `.OK`:

- **`apply` deletes a file that isn't what the patch removes,** from the working tree, the index or both. If somebody has changed the file since the patch was made, the change is gone.
- **`apply` with `.WORKDIR` or `.BOTH` writes over an ignored file** where the patch adds a file or renames one to. Ignored files are often local settings that are in no commit.
- **`apply` with `.WORKDIR` or `.BOTH` deletes a folder with everything in it** where the patch makes a file, if the folder is ignored. Where `core.ignorecase` is on, as by default on Windows and macOS, it also deletes untracked and ignored files in a folder that the patch turns into a file.
- **`apply` with `.INDEX` replaces what's staged** at a path that the patch adds, or renames or copies a file to.
- **`apply` deletes the file that a patch copies from** (`git diff -C`), with `.WORKDIR` and `.BOTH`. The content is in the copy.
- **On disks that ignore case, as on Windows and macOS, `apply` deletes a file** where the patch needs a folder of that name.
- **`stash_save` can leave out an edit, and then reset the file,** if the edit keeps the file's size and was made within the same few milliseconds as the checkout before it. After `merge`, `cherry_pick`, `revert`, a rebase step, `apply`, `reset(.MIXED)` and `read_tree`, such an edit goes unseen, and the next checkout can write over it.
- **`apply` makes an executable file one that isn't,** if the patch doesn't say its mode. That loses no content.

`git` does none of this: it refuses the patches that would lose something, copies files without deleting them, stashes the edit and keeps the mode. Now this does the same, except that it refuses most patches that copy. What that means for your code:

- `apply` fails where it returned `.OK` before: with `.APPLY_FAIL` if a file or what's staged isn't what the patch needs, and with `.CONFLICT` if there's a file in the way on disk, or a folder with other files in it. Nothing is changed then. Check its error, if you didn't.
- Patches that copy a file are refused in most cases: make them without `-C`.
- A patch with no files in it does nothing. With `.INDEX` it used to write the index, and with that what you'd staged: call `write`.
- If `apply` fails with `.INDEX` or `.BOTH`, the `Git_Index` is as it was before. It used to keep half of the patch, which the next `write` saved.

The other differences between `apply` and `git apply` are under [Where `apply` differs](#api).

### Breaking changes

There are no outside users yet, so these were made outright:

- `Git_Diff_Delta.is_binary` is now `binary`, a `Git_Binary_State` (`.UNKNOWN`, `.TEXT`, `.BINARY`). The bool said false for binary files until something had read them. `is_binary(patch)` always knows.
- `create_branch` refuses a name starting "refs/" with `.INVALID`, where it used to make `refs/heads/refs/heads/x`.
- `reset(.HARD)`, and checkouts with `.FORCE`, fail with `.CONFLICT` where untracked files are in the way of a file and a folder changing places. Without `.FORCE`, a folder becoming a file fails before any file changes.
- Any procedure writing to the working tree fails with `.CONFLICT` where it could go through a symbolic link, and in some cases where it wouldn't: see the security section. That includes a link above a tracked path, which `git reset --hard` would replace.
- A tree with a name `git` wouldn't check out, or that's broken, fails with `.INVALID`: see the security section.
- A checkout's `.DRY_RUN` no longer writes the index, and `stash_pop` with it keeps the stash, which it used to drop.
- A `clone` whose checkout fails leaves the clone, with nothing or only some files checked out, as `git` does. libgit2 deletes it.
- `reset` takes no checkout options: libgit2 overrides them, including `.DRY_RUN`.
- `apply`'s `only_hunks` counts hunks through the whole diff, a deleted file's too, and only files with a chosen hunk change.

### Not included

- **The SHA-256 object format.** libgit2 has it only as an experimental build option, which changes its API. This build is SHA-1 only, with collision detection (SHA-1DC), as `git` uses. libgit2's own SHA-256 code is compiled in for hashing, but no repository can use it.
- **NTLM and Negotiate on Linux and macOS** (libgit2's `ntlmclient` and GSSAPI). WinHTTP does both on Windows.
- Worktrees (opening a linked one works; listing and making them don't), attributes (`git_attr_get`), reflogs, mailmaps, notes, renaming or deleting remotes, commit signing and merges of single files (`git_merge_file`) have no Jai wrapper. Of ten programs studied, each is used by three or fewer. They're in the raw API below.
- **History limited to a path** isn't something libgit2 has. The doc of `commits` shows how to do nearly what `git log -- <path>` does; it also keeps commits on side branches that a merge discarded (3,549 commits for `Makefile` in git/git, where `git log` lists 3,301: the 248 more are all on such branches).

### The raw C API

Everything libgit2 declares in `git2.h`, under its C names, is in the module `git2/c`. It's private to this module, so plain imports stay clean. To reach it, import it under a name you choose. It's the same module, so `repo.handle` passes straight to it:

```jai
C :: #import "git2/c";
count := C.git_repository_is_shallow(repo.handle);
```

**Changed after 1.9.7-3:** constants that are older names for others, such as `C.GIT_OBJ_COMMIT`, `C.GIT_REF_OID`, `C.GITERR_OS` and `C.GIT_CREDTYPE_SSH_KEY`, no longer have the type `s32`.

- They pass where the enum is wanted, so a cast such as `xx C.GIT_OBJ_COMMIT` can go. It also still works.
- A variable made from one is an `s64`, and no longer passes to an `s32` parameter: write `x: s32 = C.GITERR_OS;`, not `x := C.GITERR_OS;`.

`git_libgit2_opts`, which is variadic, isn't usable from Jai on every platform (Apple's arm64 passes variadic arguments differently), so [tools/git2_jai.c](tools/git2_jai.c), compiled into the archive, wraps the options this module uses with fixed arguments: `C.git2_jai_set_ssl_cert_locations` and the like.

### Compile time

There's no shared build of the archive, so libgit2 can't be called from `#run`. `,no_dll` keeps `#run` from silently loading a system libgit2 instead.

## Platforms

| Platform | TLS | Status |
|---|---|---|
| linux-x64 | mbedTLS 3.6.8, in the archive | Ran: all tests and examples, locally on Jacket 0.44.0 and on a source checkout of that time, and in CI on Ubuntu 22.04, on Jacket 0.45.0 too (integration run 48505388574); HTTPS clone and certificate refusals locally and in CI. Linked and run in one program with every other binding in this repository |
| linux-arm64 | mbedTLS 3.6.8, in the archive | Ran: all tests and examples in CI on Ubuntu 22.04 arm64, and locally under qemu (with the HTTPS example too); HTTPS in CI |
| macos-arm64, macos-x64 | SecureTransport (system) | Ran: all tests and examples in CI on macOS 15 (arm64 and Intel); HTTPS in CI. The SSH guard's tests added on 2026-12-10 (worktree configuration, push URL, insteadOf, local paths with a colon) haven't run there yet |
| windows-x64 | WinHTTP (system) | Ran: all tests and examples in CI on Windows Server 2025; HTTPS in CI |

SSH, in CI against a local `sshd`, run 48472789613 (`publish-prebuilts`) on all five platforms: clone, fetch and push on each. Linux and macOS use `GIT_SSH_COMMAND`, with an agent's key too. Windows uses `ssh.exe` through a `.cmd` named by `GIT_SSH`, and with no settings is only shown to find and run `ssh.exe`.

## How it was checked

No test leaves this computer: the SSH tests' `sshd` is on 127.0.0.1. The tests that compare with the `git` program skip, saying so, where it isn't installed (and the `git merge-tree` one where it's older than 2.38); with `CI` set in the environment, a missing `git` fails them instead. Repositories are made in each test's temporary folder, with the user's Git configuration shut out, and every ID is checked against SHA-1 computed in the test itself ([tests/support/module.jai](tests/support/module.jai), checked against FIPS 180-4's vectors), over the object's bytes written out by hand.

- **Objects:** blob IDs against `git hash-object` (`hello\n` is `ce013625...`, the empty tree `4b825dc6...`, the empty blob `e69de29b...`); commits with fixed authors, committers, times and time zones (+0000 and -0500), with and without parents; trees with files, executables and folders in Git's order; annotated and lightweight tags; binary blobs.
- **History:** merge bases and ancestry in a history with a branch and a merge, and a revision walk's order, reversed and with commits hidden.
- **References and branches:** creating, forcing, listing, deleting, refusing to delete the current branch, revision expressions (`main~1`, short IDs), detached HEAD.
- **Index and status:** `add_all` writes the tree Git would; modified, deleted, new and staged files show as `git status` would; staging data with no file behind it.
- **Diffs:** the patch text for a known change, compared character for character with what `git diff` printed for the same commits (abbreviated IDs computed in the test), plus deltas, stats, path limits, untracked files, staged changes and rename detection.
- **Checkout:** a safe checkout refusing to overwrite an edit, forced checkouts, one path, switching branches, a dry run.
- **Merging:** a clean merge's file, tree and merge commit worked out by hand (and the same tree from an in-memory merge); a conflict's three sides as blob IDs of known text, the conflicted file's exact bytes in each style (`.MERGE`, `.DIFF3`, and `merge.conflictStyle` from the configuration), and its resolution; favouring a side; fast-forwards, including from an unborn HEAD, refused for a diverged commit and over a local edit; merges refused over a local edit or with `fail_on_conflict`, changing nothing; missing branches and commits. With `git` installed, `git merge-tree --write-tree` gives the same tree and the same conflict entries, and `git merge` in an identical repository writes the same file, `git ls-files -u` and MERGE_HEAD.
- **Rebasing:** two commits replayed onto another branch, with the new commit IDs worked out by hand (original authors and messages, the rebaser as committer); an already-applied change refused with `.APPLIED`; a conflict, refused commit (`.UNMERGED`), reopening with `open_rebase` and `abort` restoring branch, HEAD and file; refusals over local changes, of a second rebase, and for missing commits and branches.
- **Stashing:** an unstaged edit with CR LF and a zero byte, a staged edit and a new file stashed and restored byte for byte, with the stash commit's tree and parents worked out by hand; git's default message; `reinstate_index`; refusals over staged changes (`.UNCOMMITTED`) and an unstaged edit (`.CONFLICT`) keeping the stash; `paths` leaving other files' changes alone, with and without `keep_index`; pop, drop and missing indexes; an unborn HEAD. With `git` installed, `git stash list`, `git rev-parse stash@{n}` and `git show` agree, and `git stash pop` takes back a stash made here.
- **Blame:** a file written by two known authors, line by line, with root-commit lines marked as boundary lines as `git` marks them; as of an older commit, a line range, a stopping commit, an uncommitted edit through `blame_text`, and failures. With `git` installed, `git blame --porcelain` names the same commit for every line.
- **Configuration:** values written to `.git/config` with the bytes checked, read back as strings, numbers (`8k` is 8192), booleans and with case-blind names; one level alone; writing the global level creating its file; several values for one name; removal; stacked files where the higher level wins, each file written alone with its exact bytes checked; failures for missing names, values of the wrong type, names without a section and names with several values. With `git` installed, `git config --file` reads what was written here, and this reads what it wrote, listed entry for entry the same.
- **SSH:** [tests/ssh.jai](tests/ssh.jai) starts its own `sshd` on 127.0.0.1 with throwaway keys and configuration in the test's folder, and runs `ssh -F` on a file there that names every key and known-hosts file (and no agent, except with one the test starts). It never uses the user's keys: on Linux, `strace` over a clone, fetch and push through it shows no path under any `.ssh` folder touched. It clones `ssh://` and `host:path` addresses, fetches and pushes, with results read by `git` and the server's log showing the login; a refused key, an unknown host and a changed host key; an agent's key; the callback not being asked; no `ssh` on the PATH; addresses that look like options; and a repository's `core.sshCommand`. They skip where there's no `sshd` or `git`, but fail instead under GitHub Actions, so CI can't pass by skipping. On Windows they use the runner's own `C:\Windows\System32\OpenSSH\sshd.exe` as the runner's user, on a port of their own, with `ssh.exe` reached through a `.cmd` that adds `-F`; the agent test is Linux and macOS only, because Windows' agent is a system service. Run directly with no settings, `ssh` is only proven to be found and run (one test, in CI only, because it would read `~/.ssh/config`), not to complete a clone.
- **Remotes:** cloning over `file://` and plain paths (bare, one branch), the progress callback's exact object counts, fetching new commits, pruning, pushing (including a refused non-fast-forward push, a forced one and a deletion), and a clone cancelled from its progress callback.
- **Packs:** a whole history and part of one packed, the pack's header read, then the objects read back by another repository from it.
- **Damage:** an object file whose content hashes to another ID is refused with `.MISMATCH`, and one that isn't zlib data with libgit2's "failed to inflate".
- **Hunks and lines:** a file with two known hunks, every line's origin, numbers and text written out by hand, and the patch's text the same as `git diff`'s; a text diff with a missing final newline; bad indexes; a binary file's state before and after reading.
- **Applying:** one hunk of two staged, by blob ID of the text it should give, and taken back out by its reverse; a parsed patch applied once, then refused with `.APPLY_FAIL` and nothing changed.
- **Unstaging and resetting:** `unstage`, also before the first commit; each `reset` kind's status and file bytes; a hard reset ending a merge; `read` seeing what another handle wrote, and dropping unwritten changes when forced.
- **Prompts:** upstream names and commits from a real clone, +2 -1 for a diverged branch by hand and from `git rev-list --left-right --count`; setting, clearing and missing upstreams; renames carrying HEAD and the upstream with them; peeling tags of tags; status limited to paths and rename sources; `add_all` staging deletions; ignore rules against `git check-ignore`.
- **Walks:** a known merge history with `first_parent_only`, `push_range`, `push_glob` and `hide_glob`, by sets of commit IDs and, with `git`, by `rev-list`'s counts.
- **Cherry-picking and reverting:** a pick's file, message, state and resulting commit; a conflict's three blobs and markers; a revert's `git`-style message; a merge commit refused without `mainline`, and undone with it. **Describing:** every option against strings worked out from the commit IDs, and `git describe --dirty`.
- **Remotes and submodules:** `git ls-remote`'s list over a `file://` URL, with and without a repository, including a peeled tag and HEAD's target; fetching by URL; a mirror; a gitlink and `.gitmodules` written by hand, listed, cloned (three objects), opened and seen dirty. A server on 127.0.0.1 answering 401, in the test, for what giving up on a login reports.
- **Symbolic links:** every procedure that writes to the working tree against a link above a path, nested, tracked, untracked and excluded, and at a path, tracked, untracked, ignored and dangling, 306 pairs in all, with the files outside checked byte for byte and listed. Each case an independent check got past: a rebase's abort over upstream's link, a stash's side files and renames, no index file, a submodule's removed folder and its `.git`. Crafted trees: some 110 names as files, folders and links, the whole way from a clone and fetch to a fast-forward, and in HEAD and each of a stash's trees. Links brought by the branch, stash, patch or tree itself. A link put back when the checkout fails, or when another can't be moved. Links inside a submodule; a name that can't be looked up; dry runs, exact paths, patterns and `.UPDATE_ONLY`. The libgit2 calls that write can only be reached through a `raw_` procedure taking a proof that only a guard makes, and a test reads module.jai and fails otherwise. Files and folders changing places, with and without untracked files. Outside the test suite, tens of thousands of random cases of trees, links and options, a part of them with crafted trees, with nothing outside the repository changed.
- **Edits in a checkout's tick:** after each procedure that writes the index or the working tree, and in a stash, an edit that keeps a file's size and time is seen, kept by a checkout and undone by a forced one, with line endings converted and for links too; files nobody edited stay clean to `git diff-files`. The tests set the times, so they don't depend on a clock. With another process's changes to the index, and the caller's own that aren't written: theirs are kept, and the caller's aren't written by what loads the file again. Operations that fail, over a file in the way or a locked index, leave HEAD, the branch, the index file, the tracked files and the latest stash as they were, byte for byte.
- **Choosing hunks:** a deleted file, a two-hunk file, a new file and a binary file, by blob ID and file bytes, in the index and working tree. **Ignore rules:** 35 paths against nested, negated and folder rules, and 14 more on line order, byte-order marks, classes and `**`, as `git check-ignore` answers; case by `core.ignorecase`; folders on disk; links not followed. **Bodies:** 12 messages as `git log --format=%b` shows them.
- **Errors and handles:** opening a folder that isn't a repository (`.NOT_FOUND`, class `.REPOSITORY`), every handle type's zero value and second `close`, libgit2's feature flags (HTTPS, SSH and threads on, SHA-256 off).

[examples/clone_https.jai](examples/clone_https.jai) is the HTTPS check, run by this binding's workflow on all five platforms: it clones https://github.com/libgit2/TestGitRepository and checks two commit IDs that `git ls-remote` reports, then checks that local servers ([tests/tls/serve.py](tests/tls/serve.py), on 127.0.0.1, run by the workflow) with a self-signed and an expired certificate are refused with `.CERTIFICATE`; on Linux, where the test authority can be trusted, the expired one fails only for its dates, and a server with a good certificate from the same authority gets past the check to HTTP's 404, so the refusals are about the certificates. Run alone, without the servers, it says it skipped the refusals. Given `local`, it talks to those servers only. `publish-prebuilts` runs it that way on Linux against each archive it builds, since no test makes a TLS connection through the archive.

The certificates in `tests/tls` are for those tests alone, made with OpenSSL 3.4 or later; the authority's key was deleted. To make them again, in that folder:

```sh
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -subj "/CN=jai-libs git2 test CA" -days 36500 -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
openssl req -newkey rsa:2048 -nodes -keyout server.key -out server.csr -subj "/CN=127.0.0.1"
printf 'subjectAltName = IP:127.0.0.1, DNS:localhost\nbasicConstraints = critical, CA:FALSE\nkeyUsage = critical, digitalSignature, keyEncipherment\nextendedKeyUsage = serverAuth\n' > san.cnf
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -set_serial 2 -days 36500 -extfile san.cnf -out good.pem
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -set_serial 3 -not_before 20000101000000Z -not_after 20010101000000Z -extfile san.cnf -out expired.pem
openssl req -x509 -key server.key -out self-signed.pem -subj "/CN=127.0.0.1" -days 36500 -addext "subjectAltName=IP:127.0.0.1,DNS:localhost"
rm ca.key server.csr san.cnf
```

## Maintainers

`tools/build_libs.jai` replaces libgit2's CMake. It downloads libgit2's release (and on Linux mbedTLS's) with pinned SHA-256s, writes the `git2_features.h` and PCRE2 `config.h` that CMake would generate for each platform, with the answers CMake's checks give there, and compiles the sources CMake's lists name, eight at a time (`jobs=N` to change it). It does nothing if the archive exists, unless given `-- force`.

| Platform | Needs | Then |
|---|---|---|
| Linux | `cc`, `ar`, `ld`, `objcopy`, `nm`, `readelf` | `ld -r` merges everything into one object, and `objcopy --keep-global-symbols` leaves only names starting `git_`, `giterr_` and `git2_jai_` global, so the bundled zlib, mbedTLS, PCRE2, llhttp and xdiff can't clash with other copies (Jacket's own HTTP module links mbedTLS). The script checks that, that nothing asks for an executable stack, that no `__isoc23_*` symbols are needed, and on x64 that nothing is needed from libgcc, which the official Jai compiler doesn't link (releases after 1.9.7-3) |
| macOS | Xcode Command Line Tools | `ld -r -exported_symbols_list` does the same |
| Windows | A Visual Studio prompt (`cl`, `lib`) | `/MD`; plain objects in a `.lib`. zlib is compiled with `Z_PREFIX`, so its names start `z_`; PCRE2's start `pcre2_`, llhttp's `llhttp_`, xdiff's `xdl_` |

The published archives are built by the `publish-prebuilts` workflow, Linux on Ubuntu 22.04 and its arm64 counterpart, which sets the glibc floor. They're 4.0 MB (linux-x64), 4.2 MB (linux-arm64), 2.0 MB (macos-arm64), 2.3 MB (macos-x64) and 6.3 MB (windows-x64). To cross-build for linux-arm64 locally, see the top of `tools/build_libs.jai`.

**mbedTLS without 128-bit division, and timing.** `MBEDTLS_NO_UDBL_DIVISION` is defined because dividing a 128-bit number is a call to `__udivti3` in libgcc, which the official Jai compiler doesn't link. Releases up to 1.9.7-3 were built without it. In those after 1.9.7-3, the linux-x64 archive needs nothing from libgcc. Looked at for mbedTLS 3.6.8, on x64 and arm64. Look again when updating mbedTLS:

- **What it changes:** compiled with and without it, only `bignum.o` and the list of option names differ. In `library/bignum.c` it changes `mbedtls_int_div_int`, which only `mbedtls_mpi_div_mpi` calls. The results are the same as `__udivti3`'s in 19.8 million divisions, with edge cases.
- **What it doesn't change:** the loops in `mbedtls_mpi_div_mpi` depend on its operands with or without it. With it, `mbedtls_int_div_int` has loops of its own that do, where libgcc's procedure on x64 takes one `div` instruction there.
- **What mbedTLS promises** (its `SECURITY.md`):
  - "Remote attacks", the usual case for a Git client: the attacker can observe "the content and timing of individual packets", and "Mbed TLS aims to fully protect against remote attacks". A warning there says that block ciphers "do not yet achieve full protection against attackers who can measure the timing of packets with sufficient precision".
  - "Local attacks", by software on the same machine, under "Timing attacks": "Mbed TLS provides limited protection against timing attacks."
  - Neither section mentions this option.
- **Where secrets meet it:** counted per operation, no division happens in ECDH with x25519, x448 or the secp curves, in a DHE shared secret whose key is used once, or in encrypting with an RSA key used before (the first use divides for the public modulus). ECDH on the Brainpool curves does divide with secrets. They come after the other elliptic curves in mbedTLS's default list, and the key is for one connection. Private keys that last (RSA, ECDSA) would meet it too, but libgit2 gives mbedTLS none.

```sh
jaic tools/build_libs.jai -interp -- force     # the archive
jaic tools/generate.jai -interp                # c/module.jai, from vendor/include/git2.h
```

## License

libgit2 is under the **GNU General Public License, version 2, with a linking exception** ([vendor/licenses/libgit2-COPYING](vendor/licenses/libgit2-COPYING)). The exception says:

> In addition to the permissions in the GNU General Public License, the authors give you unlimited permission to link the compiled version of this library into combinations with other programs, and to distribute those combinations without any restriction coming from the use of this file. (The General Public License restrictions do apply in other respects; for example, they cover modification of the file, and distribution when not linked into a combined executable.)

So a program that links this binding, closed-source or under any license, can be distributed without the GPL applying to it on libgit2's account. The GPL does still cover libgit2 itself: changes to libgit2's files, or distributing libgit2 other than linked into a program (as this repository's archive files), come under its terms.

What's in the archive, as libgit2's COPYING and each component's own files state:

| Part | License |
|---|---|
| libgit2 1.9.7 | GPL-2.0 with the linking exception above |
| xdiff (`deps/xdiff`), from LibXDiff by way of Git | Its files' headers say LGPL-2.1 or later. libgit2 ships it as part of the library; its COPYING has the LGPL's text but doesn't name xdiff. The notice is in [libgit2-third-party.txt](vendor/licenses/libgit2-third-party.txt). Whether libgit2's linking exception covers LibXDiff's code, or the LGPL's terms for linking apply to it, is a legal question that this README doesn't answer |
| zlib (`deps/zlib`) | zlib License |
| llhttp (`deps/llhttp`) | MIT |
| PCRE2 (`deps/pcre2`) | PCRE2's BSD licence (the JIT isn't built) |
| SHA-1 collision detection (`src/util/hash/sha1dc`) | MIT |
| SHA-224/256 from RFC 6234 (`src/util/hash/rfc6234`) | The IETF Trust's BSD-style terms, in COPYING |
| wildmatch, `git_fs_path_basename_r` (from Android), xoroshiro256**, sheredom's utf8.h | BSD; BSD; public domain; public domain (the Unlicense), as COPYING lists them |
| Binary search, histogram diff (from JGit), hash tables (from khash), UTF-8 (from utf8proc), sorting | BSD; BSD; MIT; MIT; MIT. COPYING doesn't have these: [vendor/licenses/libgit2-third-party.txt](vendor/licenses/libgit2-third-party.txt) does |
| mbedTLS 3.6.8, Linux only | Apache-2.0 or GPL-2.0-or-later, at your option ([vendor/licenses/mbedtls-LICENSE](vendor/licenses/mbedtls-LICENSE)). Apache-2.0 asks that programs carry its notice |
| This binding's Jai code and `tools/git2_jai.c` | MIT, as the repository |

Not in the archive, though their notices are in COPYING: ntlmclient (and the portions of Team Explorer Everywhere, LLVM, Unicode and RFC 1320 it uses), the WinHTTP definitions for MinGW, the OpenSSL headers, and the Clar test framework.

A program you distribute should carry these notices: libgit2's COPYING covers most of them, `libgit2-third-party.txt` the rest of libgit2's, and mbedTLS's LICENSE its own on Linux.
