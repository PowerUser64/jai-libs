# git2: symbolic links in the working tree

How git2 keeps libgit2 from writing outside a repository, in full. [README.md](README.md#security) has the short version.

libgit2 1.9.7 opens the files it writes by path. A symbolic link at the path, or at a folder above it, is followed wherever it points, outside the repository too, and the call reports success. It deletes through a linked folder the same way. `git` does neither. So everything here that writes to a working tree looks first, and refuses with `.CONFLICT`, naming the link, before anything is written: `reset(.HARD)`, `checkout_head`, `checkout_tree`, `checkout_branch`, `fast_forward`, `merge`, `cherry_pick`, `revert`, `start_rebase`, `next_operation`, a rebase's `abort`, `stash_save`, `stash_apply`, `stash_pop`, `apply`, `update_submodule` and `clone`'s checkout.

The rule goes by names and by what's on disk, not by what libgit2 is expected to do with a link. Earlier versions of this guard relied on that, and were wrong. It refuses:

- **A link above a path:** a link at any folder above a path named by what's being written, by HEAD, by the index, or by any of a stash's commits. Tracked or not, whether or not that path would change.
- **A link at a path that could be written,** unless what's written there is a link too: making a link never goes through one. With `core.symlinks` off libgit2 writes links as files, so then there's no exception. What's written is the target tree, or a merge's result. For a stash it can't be known, so it's every path in HEAD, the index and the stash, and they must all say it's a link. A patch is refused at any link.
- **A link where a conflict's side file could go.** Where a file meets a folder, libgit2 writes `<path>~<label>`. So where a merge, cherry-pick, revert or rebase step has conflicts, and for every `stash_apply` and `stash_pop`, a link with `~` in its name, or below a folder with one, refuses, in any folder with a tracked path.
- **A link the operation would itself make** where something else it writes could then go through it: one with `~` in its path where there can be conflicts, one whose name is also a folder's, or one among a stash's new files whose name something else has.
- **What can't be checked,** such as a name the system won't look up.

## Names that are refused

**Trees with names `git` wouldn't check out are refused whole,** with `.INVALID`, class `.TREE`, before anything's written. libgit2 takes most of them, and a tree entry called `l/f` gets past a look at the folder `l`. It applies to every tree, index and patch path the procedures above use, HEAD's included, at any depth, and to the commits `merge_commits` merges. The rules are `git`'s own, from what it refuses to check out and what `git fsck` reports, though for names with a `/` and for a disguised `.git` that's mostly a warning there, and here it's always refused:

- A name that's empty, `.`, `..`, or has a `/` in it.
- `.git` in any case, or what some system takes for it: with the invisible characters macOS ignores, with dots, spaces or `:stream` after it, or Windows' short name `git~1`. Refused on every system, whatever `core.protectHFS` and `core.protectNTFS` say. The same for `.gitmodules`, if it's a link.
- On Windows, also a name with a `\`, a control character or any of `:*?"<>|`, one ending in a dot or space, and a device's, such as `aux` or `con.txt`.
- A tree with a name twice or its names out of order, an entry that's no file, folder, link or submodule, a folder that isn't one, and folders more than 2,048 deep. libgit2 crashes merging some of these.

If HEAD is such a commit, `reset(repo, good, .MIXED)` gets away from it, then `.HARD`.

## Links that are moved away

**The one way past is that this module moves the link away first,** so nothing is at the path when libgit2 runs. It renames it into the `.git` folder, which never touches what it points to, then deletes it, or puts it back if it wasn't replaced (a process killed in between leaves it there, as `jai-git2-link-...`). It does this for a checkout of the whole tree, which includes `reset(.HARD)`, `abort`, `stash_save` and submodules: with `.FORCE` for a link standing in for a file that HEAD or the index has, as `git` does, and without it for a tracked link with no changes. It doesn't with `paths` or `.UPDATE_ONLY`, or where the link isn't tracked. Options narrow what's written, never what's looked at.

## What's refused though `git` does it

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

## What this can't do

- **It's a check before the call, not part of it.** Something changing the working tree during the call can still put a link in place after the look and before the write; a test flipping a file to a link in a loop got through repeatedly. Don't run these calls on a working tree an untrusted party can change at the same time. Only a change inside libgit2 could close this.
- **Hard links are written in place.** Where a tracked file is a hard link, libgit2 writes to the file it shares, so its other names change too, outside the repository as well. `git` replaces the file and leaves the others. Nothing here looks for this. A repository's contents can't make one, so it needs someone to have put it there, such as a `cp -al` copy of a working tree.
- **A failure partway isn't undone.** A refusal, a conflict or a locked index is found before any file is written. A full disk, a file or folder that can't be written to, a missing object or a locked branch can stop a checkout with some files already changed, as it can `git`'s.
- **What's inside `.git` is trusted,** links in it included, and a submodule's `.git` file pointing elsewhere is followed, as `git` does.
- **The raw `C` API has no guard.** Anything reached through `C :: #import "git2/c"`, such as `git_checkout_tree` or `git_reset`, behaves as libgit2 does.
- **Repository contents aren't otherwise vetted.** Hooks aren't run by libgit2, but a filter, attribute or configuration value is taken as libgit2 takes it.

## What the guard costs

Looking for links and bad names before writing costs time. On the Linux kernel's tree (97,401 files), in milliseconds, before this guard and with it:

| Task | Before | Now |
|---|---|---|
| Checkout | 195 | 390 |
| `stash_save` | 640 | about 1,100 |
| `stash_pop` | 410 | about 1,600 |
| `merge_commits` | 64 | about 115 |
| `status` | unchanged | |
