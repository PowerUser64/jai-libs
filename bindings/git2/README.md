# git2 for Jai

> **Don't run working-tree operations on a repository or working tree you don't trust.** libgit2's checkout can follow a symbolic link and write outside the repository, where `git` wouldn't. This affects `checkout_head`, `checkout_tree`, `checkout_branch`, `merge`, `stash_apply` and `stash_pop`, and possibly `clone`'s submodule handling. A guard in this wrapper is in progress. Until it lands, use these only on repositories you trust.

Git as a library, through [libgit2](https://libgit2.org) 1.9.7: create, open and clone repositories, read and write commits, trees, blobs and tags, walk history, manage branches and references, stage files, see their status, diff them, check out, merge, rebase, stash, blame, read and write configuration, and fetch and push over the local file system, `file://` URLs, HTTPS and SSH (which runs the system's `ssh`). libgit2 is linked statically, with its own zlib, HTTP parser, regular expressions, diff engine and SHA-1, and with mbedTLS on Linux; there's no shared library to ship and no system Git, OpenSSL or zlib involved.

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
| [clone_https](examples/clone_https.jai) | Needs the network: clones a public repository over HTTPS, checks known commit IDs, and checks that a self-signed and an expired certificate are refused |

## Getting it into a project

1. Copy this folder, `bindings/git2/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name git2 --module bindings/git2`, then `jacket run`.

`for` over a tree's entries, history, references, branches, the index, a diff, a merge's conflicts, a rebase's operations, stashes, a blame's hunks or configuration entries needs a plain `#import "git2"`, or a `using` of a named import.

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
| `message`, `summary`, `author`, `committer`, `tree_id`, `parent_count`, `parent_id`, `object_id` | A commit's fields. Text is borrowed from the commit until it's closed |
| `for entry: entries(tree)`, `entry_count`, `find_entry(tree, name)`, `entry_by_path(tree, "src/main.c")` | A tree's entries: `name`, `id`, `type`, `mode` |
| `content(blob)`, `is_binary(blob)` | A file's bytes, borrowed from the blob |
| `name(tag)`, `message(tag)`, `target(tag)`, `tagger(tag)` | An annotated tag |
| `write_blob`, `write_object`, `make_tree_builder`, `insert`, `remove_entry`, `write_tree(*builder)` | Write objects |
| `create_commit(repo, update_ref, author, committer, message, tree, parents)`, `signature_now(name, email)` | Commits, with signatures as values: `Git_Signature.{name, email, time, offset_minutes}` |
| `create_tag`, `create_lightweight_tag` | Tags |
| `reference_id(repo, "refs/heads/main")`, `resolve_revision(repo, "main~2")`, `create_reference`, `delete_reference`, `for ref: references(repo, "refs/tags/*")` | References |
| `create_branch`, `delete_branch`, `for b: branches(repo, .LOCAL)` | Branches: `name`, `reference`, `target`, `is_head` |
| `merge_base(repo, a, b)`, `is_descendant(repo, commit, ancestor)` | History questions |
| `open_revwalk(repo, .TOPOLOGICAL \| .TIME)`, `push`, `push_head`, `hide`, `for id: commits(*walk)` | `git log` |
| `open_index(repo)`, `add_path`, `add_all`, `add_data`, `remove_path`, `read_tree`, `write(*index)`, `write_tree(*index)`, `for e: entries(index)` | The staging area |
| `status(repo, .{include_untracked, find_renames})`, `free_status(*list)`, `file_status(repo, path)` | `git status`, with `Git_Status` flags such as `.WT_MODIFIED` and `.INDEX_NEW` |
| `diff_trees`, `diff_tree_to_workdir`, `diff_index_to_workdir`, `diff_tree_to_index`, `for d: deltas(diff)`, `patch_text(diff)`, `diff_stats(diff)` | `git diff`, file by file or as patch text |
| `checkout_head`, `checkout_tree(repo, id, .{strategy = .FORCE})`, `checkout_branch(repo, "topic")` | Update the working tree |
| `merge_analysis(repo, "topic")`, `fast_forward(repo, id)`, `merge(repo, "topic", .{favor, conflict_style, fail_on_conflict})`, `merge_commits(repo, ours, theirs)`, `write_tree(*index, repo)` | `git merge`: `Git_Merge_Analysis` flags (`.UP_TO_DATE`, `.FASTFORWARD`, `.NORMAL`, `.UNBORN`), a merge into the index and working tree, or one in memory |
| `for c: conflicts(index)`, `repository_state(repo)`, `merge_message(repo)`, `cleanup_state(repo)` | A merge's conflicts (`path`, and `ancestor`, `ours`, `theirs` index entries), the `.MERGE` state, MERGE_MSG, and ending it |
| `start_rebase(repo, upstream, .{branch, onto})`, `open_rebase`, `for op: operations(*rebase)`, `next_operation`, `commit_operation(*rebase, committer)`, `finish`, `abort`, `operation_count`, `operation` | `git rebase`, one commit at a time |
| `stash_save(repo, stasher, .{message, keep_index, include_untracked, paths})`, `stash_apply(repo, 0, .{reinstate_index})`, `stash_pop`, `stash_drop`, `for s: stashes(repo)` | `git stash`: `index`, `message`, `id` for each, newest first |
| `blame_file(repo, path, .{newest_commit, oldest_commit, first_line, last_line})`, `blame_text(blame, text)`, `for h: hunks(blame)`, `hunk_for_line(blame, n)`, `hunk_count` | `git blame`: `start_line`, `line_count`, `commit_id`, `author`, `committer`, `original_path`, `original_start_line`, `is_boundary` |
| `open_config(repo)`, `open_config(repo, .GLOBAL)`, `open_config_file(path)`, `make_config`, `add_config_file`, `get_string`, `get_int`, `get_bool`, `get_path`, `set_string`, `set_int`, `set_bool`, `add_value`, `remove_entry`, `for e: entries(config, "^user\\.")` | `git config`, merged over every level or at one level (`Git_Config_Level`: `.SYSTEM`, `.XDG`, `.GLOBAL`, `.LOCAL`, ...); each entry's `name`, `value` and `level` |
| `clone(url, path, .{bare, branch, depth, callbacks})`, `create_remote`, `lookup_remote`, `fetch(*remote)`, `push(*remote, refspecs)` | Remotes over paths, `file://` and HTTPS |
| `on_progress(*callbacks, user, proc)`, `on_credentials(*callbacks, user, proc)`, `user_pass_credential(user, password)` | Callbacks for clone, fetch and push |
| `make_pack_builder`, `insert_history`, `insert_commit`, `insert_object`, `write_pack(*pb, folder)` | Pack files |
| `git2_version()`, `git2_https_backend()`, `git2_certificate_location()`, `git2_set_certificate_locations`, `git2_set_config_search_path`, `git2_set_timeouts` | The library |

Things worth knowing:

- **Setup** is automatic: the first call sets libgit2 up, once, safely from any thread. It's never torn down; its memory goes when the process ends.
- **Errors** are a `Git_Error` returned last: `code` to branch on (`.OK`, `.NOT_FOUND`, `.EXISTS`, `.UNBORN_BRANCH`, `.CONFLICT`, `.NON_FAST_FORWARD`, `.AUTH`, `.CERTIFICATE`, `.MISMATCH`, ...: libgit2's own codes), `error_class` for which part of libgit2 reported it (`.REPOSITORY`, `.ODB`, `.NET`, `.SSL`, ...), and `message`, in temporary storage, naming the procedure and giving libgit2's reason. `error_text(error)` makes one line of it. A zero or closed handle gives `.INVALID`. Errors never need freeing.
- **Memory.** libgit2 allocates its handles and objects with `malloc`, and `close` frees them. Text and data from an object (a commit's message, a blob's content, a tree entry's name, a diff's paths, a blame's paths) are borrowed from it until it's closed. `to_hex`, error messages, configuration values, `merge_message` and a few small strings that say so are in temporary storage. What's returned for keeping (`patch_text`, `read_object`, `status`) comes from `context.allocator`, and the caller frees it: `free`, `array_free`, `free_status`.
- **Iterators** say how long `it` lasts: a tree's entries, a diff's deltas and a blame's hunks as long as the tree, diff or blame, references, branches and configuration entries for one turn of the loop, stashes until the loop ends. A loop that can fail (references, branches, history, conflicts, stashes, configuration entries, a rebase's operations) stops early and leaves the error where it says: `walk.error`, `rebase.error`, or an `error` pointer passed in.
- **Callbacks** run on the calling thread, during the call, in the caller's context, so `tprint` and `context.allocator` work in them as anywhere. Typed user data: `on_progress(*options.callbacks, *my_state, (state: *My_State, p: Git_Transfer_Progress) -> bool { ... })`.
- **Credentials** (not for SSH, which has [its own section](#ssh)). With no credentials callback, a server asking for a login makes the call fail. The callback is asked again with `attempt` one higher when the server refuses an answer, so give up after a try: return `.{}`. Over HTTPS most hosts take an access token as the password. On Windows, `.DEFAULT` answers with the user's own Windows login, for NTLM and Negotiate.
- **Certificates** are always checked; there's no way here to accept a bad one. A refusal is `.CERTIFICATE`.
- **Paths** are UTF-8 everywhere, with `/` or, on Windows, `\`. libgit2 converts them to UTF-16 on Windows. Paths inside a repository (`add_path`, `file_status`, tree paths) are relative to its top, with `/`.
- **Pushing to a repository on this computer** (a path or `file://` URL) writes into it directly. On Windows, close any handle this process has open on that repository first: the push may need to replace a pack file the open handle holds, which Windows refuses, and libgit2 then gives no reason. (Seen in CI on Windows; the cause is inferred from where libgit2 failed.)
- **Threads.** A repository and anything from it belong to one thread at a time. Open the repository once per thread to use it from several.
- **Merging and rebasing** leave conflicts in the index (`for c: conflicts(index)`) and the files, with `git`'s markers; a conflict isn't an error. Resolve one by writing the file and `add_path`, then commit (`create_commit` with both parents after a merge, `commit_operation` in a rebase). The conflict style follows the repository's `merge.conflictStyle` unless `conflict_style` says otherwise. Local changes a merge, fast-forward or stash would overwrite make it fail with `.CONFLICT` (a stash applied over staged changes: `.UNCOMMITTED`) and change nothing; a rebase won't start with any local changes (class `.REBASE`).
- **Stashing only some paths** works as `git stash push -- <paths>` does, with exact paths. libgit2 1.9.7 itself, given paths, still resets every other file to HEAD afterwards, losing its changes; this module tells it to reset nothing and resets the given paths itself. With paths, `include_untracked` and `include_ignored` are refused (`.INVALID`), since libgit2 would stash every new file.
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
| `core.sshCommand` in the repository's own configuration | **Refused by `fetch` and `push`,** below | The same |
| Otherwise | `ssh` on the PATH | The same |

**Addresses from someone else.** An address reaches `ssh` as an argument, and an argument starting with `-`, such as `-oProxyCommand=...`, would be an option that runs a command. libgit2 refuses a host, user or path starting with `-`, percent-encoded or not, with "is ambiguous with command-line option", before running anything, so this module adds no check. Tests cover nine such addresses in every form, and what `ssh` is then given exactly, including that a path can't escape its quotes on a real server's shell. As with `git`, on OpenSSH older than 9.6 a host with shell characters could still reach a `ProxyCommand` of the user's own that uses `%h`.

**On Windows,** libgit2 runs `ssh.exe` from the PATH with the same arguments, with no shell: the first table row shows what that changes. A `.cmd` file named by `GIT_SSH` can add arguments, but `cmd.exe` then reads the address too, so don't do that with addresses from someone else. A Windows server's default shell is `cmd.exe`, which doesn't understand the quotes around the path, as with `git`: its administrator has to set a shell for Git.

**Repositories from someone else.** A `core.sshCommand` in a repository's `.git/config` would be run by libgit2 when anything fetched from it, and that's enough to run code: with `/bin/sh` there and a remote URL of `/path/evil.sh:y`, libgit2 runs `evil.sh`, which a test proves through the raw API. So `fetch` and `push` refuse with `.INVALID`, class `.SSH`, when the repository's own configuration, a file it includes, or its `config.worktree` (with `extensions.worktreeConfig`) sets it for an SSH remote. For `push` that's the push URL when there is one, and either URL counts as SSH after the repository's `insteadOf` or `pushInsteadOf` rewrites it (all tested). To use one you trust, set it in the environment or in global configuration. A clone has no such configuration to read, and the raw API `git2/c` has no such guard. `git` itself would run it: this is stricter on purpose.

```sh
# A program with nobody at the terminal, with its own key and known hosts:
GIT_SSH_COMMAND='ssh -i /path/to/key -o IdentitiesOnly=yes -o UserKnownHostsFile=/path/to/known_hosts -o BatchMode=yes' ./my_program
```

### Not included

- **The SHA-256 object format.** libgit2 has it only as an experimental build option, which changes its API. This build is SHA-1 only, with collision detection (SHA-1DC), as `git` uses. libgit2's own SHA-256 code is compiled in for hashing, but no repository can use it.
- **NTLM and Negotiate on Linux and macOS** (libgit2's `ntlmclient` and GSSAPI). WinHTTP does both on Windows.
- Cherry-picking, reverting, submodules, worktrees, notes and patches from a merge of single files (`git_merge_file`) have no Jai wrapper yet. They're in the raw API below.

### The raw C API

Everything libgit2 declares in `git2.h`, under its C names, is in the module `git2/c`. It's private to this module, so plain imports stay clean. To reach it, import it under a name you choose. It's the same module, so `repo.handle` passes straight to it:

```jai
C :: #import "git2/c";
count := C.git_repository_is_shallow(repo.handle);
```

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

No test uses the network, except SSH tests' `sshd` on 127.0.0.1. The tests that compare with the `git` program skip, saying so, where it isn't installed (and the `git merge-tree` one where it's older than 2.38). Repositories are made in each test's temporary folder, with the user's Git configuration shut out, and every ID is checked against SHA-1 computed in the test itself ([tests/support/module.jai](tests/support/module.jai), checked against FIPS 180-4's vectors), over the object's bytes written out by hand.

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
- **Errors and handles:** opening a folder that isn't a repository (`.NOT_FOUND`, class `.REPOSITORY`), every handle type's zero value and second `close`, libgit2's feature flags (HTTPS, SSH and threads on, SHA-256 off).

[examples/clone_https.jai](examples/clone_https.jai) is the HTTPS check, run by this binding's workflow on all five platforms: it clones https://github.com/libgit2/TestGitRepository and checks two commit IDs that `git ls-remote` reports, then checks that https://self-signed.badssl.com and https://expired.badssl.com are refused with `.CERTIFICATE`.

## Maintainers

`tools/build_libs.jai` replaces libgit2's CMake. It downloads libgit2's release (and on Linux mbedTLS's) with pinned SHA-256s, writes the `git2_features.h` and PCRE2 `config.h` that CMake would generate for each platform, with the answers CMake's checks give there, and compiles the sources CMake's lists name, eight at a time (`jobs=N` to change it). It does nothing if the archive exists, unless given `-- force`.

| Platform | Needs | Then |
|---|---|---|
| Linux | `cc`, `ar`, `ld`, `objcopy`, `nm`, `readelf` | `ld -r` merges everything into one object, and `objcopy --keep-global-symbols` leaves only names starting `git_`, `giterr_` and `git2_jai_` global, so the bundled zlib, mbedTLS, PCRE2, llhttp and xdiff can't clash with other copies (Jacket's own HTTP module links mbedTLS). The script checks that, that nothing asks for an executable stack, and that no `__isoc23_*` symbols are needed |
| macOS | Xcode Command Line Tools | `ld -r -exported_symbols_list` does the same |
| Windows | A Visual Studio prompt (`cl`, `lib`) | `/MD`; plain objects in a `.lib`. zlib is compiled with `Z_PREFIX`, so its names start `z_`; PCRE2's start `pcre2_`, llhttp's `llhttp_`, xdiff's `xdl_` |

The published archives are built by the `publish-prebuilts` workflow, Linux on Ubuntu 22.04 and its arm64 counterpart, which sets the glibc floor. They're 4.0 MB (linux-x64), 4.2 MB (linux-arm64), 2.0 MB (macos-arm64), 2.3 MB (macos-x64) and 6.3 MB (windows-x64). To cross-build for linux-arm64 locally, see the top of `tools/build_libs.jai`.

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
| xdiff (`deps/xdiff`), from LibXDiff by way of Git | Its files' headers say LGPL-2.1 or later. libgit2 ships it as part of the library, under the terms above; its COPYING lists no separate notice for it |
| zlib (`deps/zlib`) | zlib License |
| llhttp (`deps/llhttp`) | MIT |
| PCRE2 (`deps/pcre2`) | PCRE2's BSD licence (the JIT isn't built) |
| SHA-1 collision detection (`src/util/hash/sha1dc`) | MIT |
| SHA-224/256 from RFC 6234 (`src/util/hash/rfc6234`) | The IETF Trust's BSD-style terms, in COPYING |
| wildmatch, `git_fs_path_basename_r` (from Android), xoroshiro256**, sheredom's utf8.h | BSD; BSD; public domain; public domain (the Unlicense), as COPYING lists them |
| mbedTLS 3.6.8, Linux only | Apache-2.0 or GPL-2.0-or-later, at your option ([vendor/licenses/mbedtls-LICENSE](vendor/licenses/mbedtls-LICENSE)). Apache-2.0 asks that programs carry its notice |
| This binding's Jai code and `tools/git2_jai.c` | MIT, as the repository |

Not in the archive, though their notices are in COPYING: ntlmclient (and the portions of Team Explorer Everywhere, LLVM, Unicode and RFC 1320 it uses), the WinHTTP definitions for MinGW, the OpenSSL headers, and the Clar test framework.

A program you distribute should carry these notices: libgit2's COPYING covers most of them, and mbedTLS's LICENSE the rest on Linux.
