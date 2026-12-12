# git2: where `apply` differs from `git apply`

`apply(repo, diff, .INDEX, .{only_hunks})` applies a diff or a parsed patch to the working tree (`.WORKDIR`), the index (`.INDEX`) or both (`.BOTH`). For everything else, see [README.md](README.md). **The published version, 1.9.7-3, can lose files here:** see [CHANGELOG.md](CHANGELOG.md#after-197-3-lost-files-and-edits). This page is about the code after it.

- **Hunks** that you choose with `only_hunks` count through the whole diff, a deleted file's too. Only files with a chosen hunk change.
- **A deletion** needs the file to be what the patch removes.
- **An added, renamed or copied file** needs a path with nothing staged.

## The differences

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
