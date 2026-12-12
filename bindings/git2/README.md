# git2

Git from Jai, through [libgit2](https://libgit2.org) 1.9.7: create, open and clone repositories, commit, branch, merge, rebase, stash, diff, blame, stage single hunks, and fetch and push over HTTPS, SSH and paths. No `git` program is needed. Use it for tools, editors and prompts that work with repositories.

**Read these three before you use it on files that matter:**

- **[Versions up to 1.9.7-3 can lose files](#what-can-lose-files), and a few ways are still open.**
- **[Don't let somebody you don't trust change a working tree](#security) during these calls,** and don't call the raw C API on one. libgit2 can follow a symbolic link and write or delete outside the repository.
- **[`apply` isn't quite `git apply`](APPLY.md).**

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | GPL-2.0 **with an exception that lets any program link it**, and other parts: [details](#license) |
| **At run time** | On Linux the C library, glibc 2.25 or newer, and a list of certificate authorities, on macOS and Windows only the system. **SSH needs the `ssh` program:** [details](#what-it-needs) |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## What can lose files

**Versions up to 1.9.7-3 can lose files without an error, in `apply`, `stash_save`, `stash_apply` and `stash_pop`, and edits in files marked `--skip-worktree` also in `reset(.HARD)` and checkouts with `.FORCE`. If you use one of those, update to a later one, or to the code in this repository.** [CHANGELOG.md](CHANGELOG.md#after-197-3-lost-files-and-edits) lists how, and what changes for your code. After 1.9.7-3 that's fixed, except for what is still open here.

Still open:

- **Don't run `git add` or the like while `stash_save` runs.** A file that another process stages meanwhile isn't in the stash, and the reset that follows also deletes it from the disk. If another process marks a file with `git update-index --skip-worktree` meanwhile, `stash_save` can fail and leave its stash in the list. Nothing is lost then.
- **`apply` can still replace or change something without an error** in two rare cases. With `.INDEX`, a patch that adds a file where one is staged, and then deletes it with other content, replaces what's staged. And where `core.ignorecase` is on, a patch for `F.txt` changes or deletes the staged `f.txt`. [APPLY.md](APPLY.md#the-differences) has all the differences.
- **An edit made while one of these calls runs can be missed,** and then be lost: see [Edits right after a checkout](#edits-right-after-a-checkout).
- **Files marked `--skip-worktree` or `--assume-unchanged`:** `reset(.HARD)` misses a mark that another process sets after this one has read the index, and writes over the file. A checkout with `.FORCE` that names such a file in `paths` writes over its edits. So do `reset(.HARD)` and every checkout with `.FORCE` if it's marked `--assume-unchanged`, as `git` does. `reset`, other than `.SOFT`, also takes the `--skip-worktree` marks away, and `stash_save`, `reset(.HARD)` and checkouts with `.FORCE` bring back marked files that aren't on disk, as in a sparse checkout.
- **`reset(.HARD)` isn't `git merge --abort`:** it also loses changes to files that the merge didn't touch.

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
    print("%\n", to_hex(commit));   // 3daf9bcc44f860b288e656802d219596b2324c1f, as git gives
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Cloning over HTTPS, with progress and, for a private repository, a token:

```jai,ignore
options: Git_Clone_Options;
on_progress(*options.callbacks, null, (user: *void, p: Git_Transfer_Progress) -> bool {
    print("\r% of % objects", p.received_objects, p.total_objects);
    return true;   // false cancels
});
token := "...";
on_credentials(*options.callbacks, *token,
    (token: *string, request: Git_Credential_Request) -> Git_Credential {
        if request.attempt > 1 return .{};   // Refused once: give up.
        return user_pass_credential("x-access-token", token.*);
    });
URL :: "https://github.com/libgit2/TestGitRepository";
repo, error := clone(URL, "TestGitRepository", options);
defer close(*repo);
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs git2` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=git2&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `git2/`, or put `git2/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name git2 --module bindings/git2 --min-release-age 0`, then `jaic modules/git2/build.jai -interp -- libs git2`. Then `jacket run`, or compile with `-import_dir modules/git2/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## What it needs

| Platform | At run time |
|---|---|
| Linux | The C library. **For HTTPS, the system's list of certificate authorities.** With none found, every HTTPS connection fails. It never falls back to trusting the server |
| macOS | Security, CoreFoundation and libiconv, which are part of it. HTTPS uses the system's keychains |
| Windows | WinHTTP and others, which are part of it. HTTPS uses Windows' certificate store |
| **All, for SSH** | **OpenSSH's `ssh` program on the `PATH`.** Without it, everything else works, and an SSH address fails with an error that says so |

**Where Linux keeps the authorities:** these are tried in order. `git2_certificate_location()` says what was found, and `git2_set_certificate_locations(file, folder)` sets another.

| Place | For |
|---|---|
| The file that `SSL_CERT_FILE` names | Your choice |
| `/etc/ssl/certs/ca-certificates.crt` | Debian, Ubuntu, Arch |
| `/etc/pki/tls/certs/ca-bundle.crt` | Fedora, RHEL |
| `/etc/ssl/ca-bundle.pem` | openSUSE |
| `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`, `/etc/ssl/cert.pem` | Others, Alpine |
| The folder that `SSL_CERT_DIR` names, then `/etc/ssl/certs` | If there's no such file |

libgit2 reads Git's configuration as `git` does: the repository's, `~/.gitconfig`, `~/.config/git/config` and `/etc/gitconfig`. `git2_set_config_search_path(level, folder)` moves or empties those.

## API

[module.jai](module.jai) documents each of these. `close` frees every kind of handle.

**Repositories and objects**

| Call | What it does |
|---|---|
| `open_repository(path, search_parents = false)`, `init_repository(path, options)` | Opens or creates one |
| `workdir`, `git_dir`, `is_bare`, `is_head_unborn`, `head_id`, `head_branch`, `set_head`, `set_head_detached` | The repository and its HEAD |
| `to_hex(id)`, `parse_oid(hex)`, `is_zero`, `hash_object(data, .BLOB)` | Object IDs, as `Git_Oid` |
| `lookup_commit`, `lookup_tree`, `lookup_blob`, `lookup_tag`, `read_object` | Reads objects |
| `message`, `summary`, `body`, `author`, `committer`, `tree_id`, `parent_count`, `parent_id`, `object_id` | A commit |
| `for entries(tree)`, `entry_count`, `find_entry`, `entry_by_path` | A tree's `name`, `id`, `type` and `mode` |
| `content(blob)`, `is_binary(blob)`, `name(tag)`, `message(tag)`, `target(tag)`, `tagger(tag)` | Files and tags |
| `write_blob`, `write_object`, `make_tree_builder`, `insert`, `remove_entry`, `write_tree(*builder)` | Writes objects |
| `create_commit(repo, update_ref, author, committer, message, tree, parents)`, `signature_now`, `default_signature`, `clean_message` | Commits, and who makes them |
| `make_pack_builder`, `insert_history`, `insert_commit`, `insert_object`, `write_pack` | Pack files |

**Branches and history**

| Call | Like |
|---|---|
| `create_branch`, `delete_branch`, `rename_branch`, `for branches(repo, .LOCAL)`, `branch_upstream`, `set_branch_upstream` | `git branch` |
| `create_tag`, `create_lightweight_tag` | `git tag` |
| `reference_id`, `create_reference`, `delete_reference`, `for references(repo, "refs/tags/*")`, `resolve_revision(repo, "main~2")`, `peel_to_commit` | `git rev-parse`, `git update-ref` |
| `open_revwalk`, `push`, `push_head`, `push_glob`, `push_range`, `hide`, `hide_glob`, `first_parent_only`, `for commits(*walk)` | `git log` |
| `ahead_behind(repo, local, upstream)`, `merge_base`, `is_descendant` | What a prompt shows |
| `describe(repo, options)`, `describe(repo, id)` | `git describe` |
| `blame_file`, `blame_text`, `for hunks(blame)`, `hunk_for_line`, `hunk_count` | `git blame` |

**The index and the working tree**

| Call | Like |
|---|---|
| `open_index`, `add_path`, `add_all`, `add_data`, `remove_path`, `read_tree`, `read(*index)`, `write(*index)`, `write_tree(*index)`, `for entries(index)` | `git add`, `git rm` |
| `status(repo, options)`, `free_status`, `file_status`, `is_ignored` | `git status`, `git check-ignore` |
| `unstage(repo, paths)`, `reset(repo, id, .SOFT)`, `.MIXED`, `.HARD` | `git reset`. [`.HARD` can lose more than you'd think](#what-can-lose-files) |
| `checkout_head`, `checkout_tree(repo, id, options)`, `checkout_branch` | `git checkout`, `git switch` |
| `diff_trees`, `diff_tree_to_workdir`, `diff_index_to_workdir`, `diff_tree_to_index`, `for deltas(diff)`, `patch_text(diff)`, `diff_stats(diff)` | `git diff` |
| `open_patch(diff, i)`, `diff_text(old, new)`, `for hunks(patch)`, `for lines(patch, h_index)`, `delta`, `is_binary(patch)`, `line_stats` | One file's hunks and lines, or two strings' |
| `apply(repo, diff, .INDEX, .{only_hunks})`, `parse_patch(text)` | `git apply`, and staging single hunks. [It differs](APPLY.md) |
| `stash_save`, `stash_apply`, `stash_pop`, `stash_drop`, `for stashes(repo)` | `git stash` |

**Merging and rebasing**

| Call | Like |
|---|---|
| `merge_analysis`, `fast_forward`, `merge(repo, "topic", options)`, `merge_commits`, `write_tree(*index, repo)` | `git merge`, also in memory |
| `for conflicts(index)`, `repository_state`, `merge_message`, `cleanup_state` | Conflicts, and ending a merge |
| `cherry_pick`, `revert` | With `--no-commit`: the commit is up to you |
| `start_rebase`, `open_rebase`, `for operations(*rebase)`, `next_operation`, `commit_operation`, `finish`, `abort`, `operation_count`, `operation` | `git rebase` |

**Remotes, submodules, configuration and the library**

| Call | Like |
|---|---|
| `clone(url, path, options)`, `fetch(*remote)`, `push(*remote, refspecs)`, `create_remote`, `lookup_remote`, `anonymous_remote`, `for remotes(repo)` | `git clone`, `fetch`, `push`, `remote` |
| `remote_references(*remote)`, `free_remote_references` | `git ls-remote` |
| `on_progress`, `on_credentials`, `user_pass_credential` | Callbacks for these |
| `for submodules(repo)`, `lookup_submodule`, `update_submodule`, `open_submodule` | `git submodule` |
| `open_config`, `open_config_file`, `make_config`, `add_config_file`, `get_string`, `get_int`, `get_bool`, `get_path`, `set_string`, `set_int`, `set_bool`, `add_value`, `remove_entry`, `for entries(config, "^user\\.")` | `git config` |
| `git2_version`, `git2_https_backend`, `git2_certificate_location`, `git2_set_certificate_locations`, `git2_set_config_search_path`, `git2_set_timeouts` | The library |

## Good to know

- **Errors** come last, as a `Git_Error`. Branch on its `code`, such as `.NOT_FOUND`, `.CONFLICT`, `.NON_FAST_FORWARD`, `.AUTH` or `.CERTIFICATE`, and print `error_text(error)`. Never free them. A handle that's zero or closed gives `.INVALID`, and closing twice is safe.
- **Conflicts aren't errors.** They're in the index (`for conflicts(index)`), and in the files with `git`'s markers. Resolve one by writing the file and `add_path`, then commit: with `create_commit` and both parents after a merge, and with `commit_operation` in a rebase. The markers follow `merge.conflictStyle`, unless `conflict_style` says otherwise.
- **Local changes that would be overwritten** make a merge, fast-forward or stash fail with `.CONFLICT`, and change nothing. A stash applied over staged changes gives `.UNCOMMITTED`. One that would lose something is refused with `.CONFLICT` too, when it's made and when it's applied, also where `git` goes ahead: for example, when local settings are ignored and out of the index, and HEAD still has them. A rebase doesn't start with any local changes.
- **Something else runs `git` too:** call `read(*index)` before you use an index. A stale one shows old entries, and makes `start_rebase` refuse with "uncommitted changes exist in index". `status` reloads it by itself.
- **Memory:** text and data from an object are borrowed from it until it's closed. `patch_text`, `read_object` and `status` come from `context.allocator`, and you free them. Small text, such as `to_hex` and configuration values, is in temporary storage. The rest is `malloc`'s, and `close` frees it.
- **Threads:** a repository, and all that comes from it, belongs to one thread at a time. To use one from several, open it once in each.
- **Loops** need a plain `#import "git2"`, or a `using`. One that can fail stops early and leaves the error in `walk.error`, `rebase.error`, or where a pointer that you give points. `it` is good for that turn for references, branches, submodules and configuration, and otherwise as long as what you loop over.
- **Callbacks** run on your thread, in your context, during the call.
- **Logins over HTTPS:** most hosts take an access token as the password. `on_credentials` is asked again, with a higher `attempt`, if the server refuses, so give up then: return `.{}`. Without a callback, a server that wants a login gives `.AUTH`, or on Windows `.ERROR` and "status code: 401". On Windows, `.DEFAULT` answers with the user's own login.
- **Certificates are always checked.** There's no way here to accept a bad one.
- **Paths** are UTF-8, with `/`. Those inside a repository are relative to its top.
- **Pushing to a repository on this computer, on Windows:** first close any handle that this process has open on it. Otherwise the push can fail without a reason.
- **Mirrors:** a bare `clone` puts branches under `refs/remotes/origin`, unlike `git clone --bare`. For a mirror, use `init_repository` with `bare`, then `anonymous_remote` and `fetch(*remote, .["+refs/*:refs/*"])`.
- **Stashing some paths** works as `git stash push -- <paths>` does, with exact paths. `include_untracked` and `include_ignored` are refused then, with `.INVALID`, since libgit2 would stash every new file.
- **Binary files in a diff:** a delta's `binary` is `.UNKNOWN` until something has read the file. `is_binary(patch)` always knows.

### Edits right after a checkout

A file that's changed within one tick of the file system's clock of being checked out, and left the same size, looks unchanged to libgit2. By itself, it loses such an edit in `stash_save`, and takes the file as unchanged from then on after `merge`, `cherry_pick`, `revert`, a rebase step, `apply`, `reset(.MIXED)` and `read_tree`. Here, those read such files first, and so does `write` after `add_path` and `add_all`. Nothing that you've staged and not written is written for it. What's left:

- **An edit made during the call** can still be missed.
- **Files marked `--assume-unchanged` or `--skip-worktree`** aren't read.
- **`git status` can miss an edit that this sees,** after one of these procedures has written the index, and until the file's time or size changes. That's if the edit was made in the same second as the checkout and left the size the same. Most builds of `git` compare times in whole seconds.
- **A file found changed** is marked in the index with a time of 0 seconds. To such a `git`, a file whose own time is then set to the start of 1970 looks unchanged.
- **The raw C API** has none of this.

## SSH

`clone`, `fetch` and `push` take `ssh://git@host/path` and `git@host:path`. They run the system's `ssh`, which does all the SSH work with what's in the user's `~/.ssh` and agent, as for `git`.

- **`ssh` can ask on the terminal,** for a passphrase or an unknown host, and the call waits for an answer. A program with nobody there needs `BatchMode yes`.
- **`on_credentials` isn't called for SSH,** and there's no way to hand over a key.
- **An unknown host, or a changed key, makes the call fail.** Add a host to `known_hosts` beforehand. The reason is on standard error, and the `Git_Error` is always `.EOF`.
- **`core.sshCommand` in a repository's own configuration is refused,** with `.INVALID`, by everything that connects, since it would run somebody else's command. `git` runs it.
- **On Linux and macOS, each finished `ssh` stays a zombie** until your program ends. [SSH.md](SSH.md) says what to do in one that runs long.
- **`git@host:path` also looks like a path:** a local one with a colon in it, such as `/x/a:b/o.git`, has to be `file:///x/a:b/o.git`.

On Linux and macOS:

```sh
# A program with nobody at the terminal, with its own key and known hosts:
GIT_SSH_COMMAND='ssh -i /path/to/key -o IdentitiesOnly=yes -o UserKnownHostsFile=/path/to/known_hosts -o BatchMode=yes' ./my_program
```

[SSH.md](SSH.md) has all of it: which program runs, addresses from somebody else, and Windows.

## Security

libgit2 opens the files that it writes by path, and follows a symbolic link wherever it points, outside the repository too. It deletes through a linked folder the same way. `git` does neither. So everything here that writes to a working tree looks first, and refuses with `.CONFLICT`, naming the link, before anything is written. Trees with names that `git` wouldn't check out, such as `.git` in disguise, are refused whole, with `.INVALID`.

**What that can't do:**

- **It's a check before the call, not part of it.** Something that changes the working tree during the call can still put a link in place. **Don't run these calls on a working tree that somebody you don't trust can change at the same time.**
- **Hard links are written in place,** so a file's other names change too, outside the repository as well.
- **A failure partway isn't undone,** such as a full disk. Some files are changed then.
- **The raw C API has no guard.**

**The price is that it refuses some things that `git` does.** Move the link away then. [SYMBOLIC_LINKS.md](SYMBOLIC_LINKS.md) has the rules, the cases that are refused, and everything that isn't covered.

**Damaged repositories, and ones from strangers:** libgit2 1.9.7 can crash on a repository whose objects are damaged or made to be wrong. Trees with [names and entries that `git` wouldn't check out](SYMBOLIC_LINKS.md#names-that-are-refused) are refused before libgit2 works with them, but that isn't all that can be wrong. Open a repository that you don't trust in a process that may crash.

## Speed

libgit2 is slower than `git` in some things. Measured on [git/git](https://github.com/git/git) (83,252 commits, 4,876 files), on one Linux x64 machine, in seconds:

| Task | Here | `git` |
|---|---:|---:|
| Walk all history | 0.92 | 0.57 |
| ID, author and subject of all commits, after that walk | 0.39 | 0.66 |
| The history of one path, as the comment on `commits` shows | 9.4 | 0.58 |
| 2,000 commits' diffs | 4.2 | 0.25 |
| **Blame of `Makefile`, with 2,109 hunks** | **123** | 0.94 |
| Read every file at HEAD, 51 MB | 0.37 | not compared |
| `status` of 100,000 files, two of them changed | 0.15 | 0.04 |

**Run a blame of an old file off the interface's thread,** and limit it with `oldest_commit` or a range of lines. Looking for links costs time too: [the figures](SYMBOLIC_LINKS.md#what-the-guard-costs).

## Limits

| Not available | State |
|---|---|
| Repositories with SHA-256 | Only SHA-1, with collision detection, as `git` uses |
| NTLM and Negotiate on Linux and macOS | Not built. Windows has both |
| Listing and making worktrees, attributes, reflogs, mailmaps, notes, renaming or deleting remotes, signing commits, merging single files | Only in the raw C API. Opening a linked worktree works |
| The history of one path | libgit2 hasn't it. The comment on `commits` shows nearly what `git log -- <path>` does. It also keeps commits on side branches that a merge discarded |
| `#run` | Compile-time code can't call it |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | A repository in a temporary folder, a commit, and reading it back |
| [history](examples/history.jai) | Commits through the index, then what `git log`, `git status` and `git diff` would show |
| [sync](examples/sync.jai) | Cloning, fetching and pushing, with a repository on this computer |
| [workflows](examples/workflows.jai) | Configuration, a merge with a conflict, a stash, a rebase and a blame |
| [clone_https](examples/clone_https.jai) | Cloning a public repository over HTTPS. It needs the network |

## The raw C API

All of `git2.h`, with C's names, is in `git2/c`. `repo.handle` passes straight to it. **It has none of this module's guards.** For example, libgit2's own stash with paths also resets every other file to HEAD, and loses its changes.

```jai,ignore
C :: #import "git2/c";
count := C.git_repository_is_shallow(repo.handle);
```

C's `git_libgit2_opts` takes variable arguments, which Jai can't call everywhere. `C.git2_jai_set_ssl_cert_locations` and others like it do what this module needs of it.

## Testing

The tests check every ID against SHA-1 computed by themselves, and results against the `git` program. They and the examples pass in CI on all five platforms, with HTTPS against a public repository and SSH against a local server. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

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
| This binding's Jai code and `tools/git2_jai.c` | The [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE) |

Not in the archive, though their notices are in COPYING: ntlmclient (and the portions of Team Explorer Everywhere, LLVM, Unicode and RFC 1320 it uses), the WinHTTP definitions for MinGW, the OpenSSL headers, and the Clar test framework.

A program you distribute should carry these notices: libgit2's COPYING covers most of them, `libgit2-third-party.txt` the rest of libgit2's, and mbedTLS's LICENSE its own on Linux.

The source of libgit2 and mbedTLS is on the [same release](https://github.com/PowerUser64/jai-libs/releases?q=git2&expanded=true) as the packages, as `git2-<version>-source.tar.gz`.
