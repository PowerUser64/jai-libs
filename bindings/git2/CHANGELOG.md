# Changes to git2

Only what can break a program or matters for your files, newest first. Versions are those of the packages.

## After 1.9.7-3: lost files and edits

**1.9.7-3 and earlier can lose files without an error.** If you use `apply`, `stash_save`, `stash_apply` or `stash_pop`, update. What 1.9.7-3 does wrong, each of it returning `.OK`:

- **`apply` deletes a file that isn't what the patch removes,** from the working tree, the index or both. If somebody has changed the file since the patch was made, the change is gone.
- **`apply` with `.WORKDIR` or `.BOTH` writes over an ignored file** where the patch adds a file or renames one to. Ignored files are often local settings that are in no commit.
- **`apply` with `.WORKDIR` or `.BOTH` deletes a folder with everything in it** where the patch makes a file, if the folder is ignored. Where `core.ignorecase` is on, as by default on Windows and macOS, it also deletes untracked and ignored files in a folder that the patch turns into a file.
- **`apply` with `.INDEX` replaces what's staged** at a path that the patch adds, or renames or copies a file to.
- **`apply` deletes the file that a patch copies from** (`git diff -C`), with `.WORKDIR` and `.BOTH`. The content is in the copy.
- **On disks that ignore case, as on Windows and macOS, `apply` deletes a file** where the patch needs a folder of that name.
- **`stash_save` can leave out an edit, and then reset the file,** if the edit keeps the file's size and was made within the same few milliseconds as the checkout before it. After `merge`, `cherry_pick`, `revert`, a rebase step, `apply`, `reset(.MIXED)` and `read_tree`, such an edit goes unseen, and the next checkout can write over it.
- **`stash_pop` and `stash_apply` delete an untracked file** in a folder that the stash makes a file, where `core.ignorecase` is on, as by default on Windows and macOS. It's in no commit.
- **`stash_save` loses what's on disk where a symbolic link is staged and the last commit has a file, or the other way round,** where `core.ignorecase` is on. The stash leaves it out, and the file is reset.
- **`stash_save` with `paths` loses a file that's out of the index and still on disk,** as after `git rm --cached`. The stash takes it for deleted, and the file is reset.
- **`apply` makes an executable file one that isn't,** if the patch doesn't say its mode. That loses no content.

`git` does none of this: it refuses the patches and stashes that would lose something, copies files without deleting them, stashes edits and links as they are, and keeps the mode. Now this does the same, except that it refuses most patches that copy, and stashes where a path has become a link or a file where it was the other. What that means for your code:

- `apply` fails where it returned `.OK` before: with `.APPLY_FAIL` if a file or what's staged isn't what the patch needs, and with `.CONFLICT` if there's a file in the way on disk, or a folder with other files in it. Nothing is changed then. Check its error, if you didn't.
- `stash_save`, `stash_apply` and `stash_pop` fail with `.CONFLICT` where they'd lose one of those files. Nothing is changed then, and the stash is still there. Stage, commit or move the file that the error names.
- Patches that copy a file are refused in most cases: make them without `-C`.
- A patch with no files in it does nothing. With `.INDEX` it used to write the index, and with that what you'd staged: call `write`.
- If `apply` fails with `.INDEX` or `.BOTH`, the `Git_Index` is as it was before. It used to keep half of the patch, which the next `write` saved.

The other differences between `apply` and `git apply` are in [APPLY.md](APPLY.md).

### In the raw C API

Constants that are older names for others, such as `C.GIT_OBJ_COMMIT`, `C.GIT_REF_OID`, `C.GITERR_OS` and `C.GIT_CREDTYPE_SSH_KEY`, no longer have the type `s32`.

- They pass where the enum is wanted, so a cast such as `xx C.GIT_OBJ_COMMIT` can go. It also still works.
- A variable made from one is an `s64`, and no longer passes to an `s32` parameter: write `x: s32 = C.GITERR_OS;`, not `x := C.GITERR_OS;`.

## 1.9.7-3

**Versions before this one have no guard against symbolic links, and can write and delete outside the repository.**

- `Git_Diff_Delta.is_binary` is now `binary`, a `Git_Binary_State` (`.UNKNOWN`, `.TEXT`, `.BINARY`). The bool said false for binary files until something had read them. `is_binary(patch)` always knows.
- `create_branch` refuses a name starting "refs/" with `.INVALID`, where it used to make `refs/heads/refs/heads/x`.
- `reset(.HARD)`, and checkouts with `.FORCE`, fail with `.CONFLICT` where untracked files are in the way of a file and a folder changing places. Without `.FORCE`, a folder becoming a file fails before any file changes.
- Any procedure writing to the working tree fails with `.CONFLICT` where it could go through a symbolic link, and in some cases where it wouldn't: see [SYMBOLIC_LINKS.md](SYMBOLIC_LINKS.md). That includes a link above a tracked path, which `git reset --hard` would replace.
- A tree with a name `git` wouldn't check out, or that's broken, fails with `.INVALID`: see [SYMBOLIC_LINKS.md](SYMBOLIC_LINKS.md).
- A checkout's `.DRY_RUN` no longer writes the index, and `stash_pop` with it keeps the stash, which it used to drop.
- A `clone` whose checkout fails leaves the clone, with nothing or only some files checked out, as `git` does. libgit2 deletes it.
- `reset` takes no checkout options: libgit2 overrides them, including `.DRY_RUN`.
- `apply`'s `only_hunks` counts hunks through the whole diff, a deleted file's too, and only files with a chosen hunk change.

## 1.9.7-2

- A local path with a colon in it, such as `/x/a:b/o.git`, is an scp-style SSH address, as SSH came with this version. Write it as `file:///x/a:b/o.git`.
