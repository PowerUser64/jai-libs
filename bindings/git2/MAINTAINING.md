# Maintaining git2

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/git2 in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/git2). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does |
|---|---|
| `jacket test` | Runs the tests |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/git2.h`. It needs libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |

## How it's built

`tools/build_libs.jai` replaces libgit2's CMake. It downloads libgit2's release (and on Linux mbedTLS's) with pinned SHA-256s, writes the `git2_features.h` and PCRE2 `config.h` that CMake would generate for each platform, with the answers CMake's checks give there, and compiles the sources CMake's lists name, eight at a time (`jobs=N` to change it). It does nothing if the archive exists, unless given `-- force`.

| Platform | Needs | Then |
|---|---|---|
| Linux | `cc`, `ar`, `ld`, `objcopy`, `nm`, `readelf` | `ld -r` merges everything into one object, and `objcopy --keep-global-symbols` leaves only names starting `git_`, `giterr_` and `git2_jai_` global, so the bundled zlib, mbedTLS, PCRE2, llhttp and xdiff can't clash with other copies (Jacket's own HTTP module links mbedTLS). The script checks that, that nothing asks for an executable stack, that no `__isoc23_*` symbols are needed, and on x64 that nothing is needed from libgcc, which the official Jai compiler doesn't link (releases after 1.9.7-3) |
| macOS | Xcode Command Line Tools | `ld -r -exported_symbols_list` does the same |
| Windows | A Visual Studio prompt (`cl`, `lib`) | `/MD`; plain objects in a `.lib`. zlib is compiled with `Z_PREFIX`, so its names start `z_`; PCRE2's start `pcre2_`, llhttp's `llhttp_`, xdiff's `xdl_` |

The published archives are built by the `publish-prebuilts` workflow, Linux on Ubuntu 22.04 and its arm64 counterpart, which sets the glibc floor. They're 4.0 MB (linux-x64), 4.2 MB (linux-arm64), 2.0 MB (macos-arm64), 2.3 MB (macos-x64) and 6.3 MB (windows-x64). To cross-build for linux-arm64 locally, see the top of `tools/build_libs.jai`.

### mbedTLS without 128-bit division, and timing

`MBEDTLS_NO_UDBL_DIVISION` is defined because dividing a 128-bit number is a call to `__udivti3` in libgcc, which the official Jai compiler doesn't link. Releases up to 1.9.7-3 were built without it. In those after 1.9.7-3, the linux-x64 archive needs nothing from libgcc. Looked at for mbedTLS 3.6.8, on x64 and arm64. Look again when updating mbedTLS:

- **What it changes:** compiled with and without it, only `bignum.o` and the list of option names differ. In `library/bignum.c` it changes `mbedtls_int_div_int`, which only `mbedtls_mpi_div_mpi` calls. The results are the same as `__udivti3`'s in 19.8 million divisions, with edge cases.
- **What it doesn't change:** the loops in `mbedtls_mpi_div_mpi` depend on its operands with or without it. With it, `mbedtls_int_div_int` has loops of its own that do, where libgcc's procedure on x64 takes one `div` instruction there.
- **What mbedTLS promises** (its `SECURITY.md`):
  - "Remote attacks", the usual case for a Git client: the attacker can observe "the content and timing of individual packets", and "Mbed TLS aims to fully protect against remote attacks". A warning there says that block ciphers "do not yet achieve full protection against attackers who can measure the timing of packets with sufficient precision".
  - "Local attacks", by software on the same machine, under "Timing attacks": "Mbed TLS provides limited protection against timing attacks."
  - Neither section mentions this option.
- **Where secrets meet it:** counted per operation, no division happens in ECDH with x25519, x448 or the secp curves, in a DHE shared secret whose key is used once, or in encrypting with an RSA key used before (the first use divides for the public modulus). ECDH on the Brainpool curves does divide with secrets. They come after the other elliptic curves in mbedTLS's default list, and the key is for one connection. Private keys that last (RSA, ECDSA) would meet it too, but libgit2 gives mbedTLS none.

On Windows, the archive is built for the `/MD` C runtime.

## How it was checked

No test leaves this computer: the SSH tests' `sshd` is on 127.0.0.1. The tests that compare with the `git` program skip, saying so, where it isn't installed (and the `git merge-tree` one where it's older than 2.38); with `CI` set in the environment, a missing `git` fails them instead. Repositories are made in each test's temporary folder, with the user's Git configuration shut out, and every ID is checked against SHA-1 computed in the test itself (`tests/support/module.jai`, checked against FIPS 180-4's vectors), over the object's bytes written out by hand.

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
- **SSH:** `tests/ssh.jai` starts its own `sshd` on 127.0.0.1 with throwaway keys and configuration in the test's folder, and runs `ssh -F` on a file there that names every key and known-hosts file (and no agent, except with one the test starts). It never uses the user's keys: on Linux, `strace` over a clone, fetch and push through it shows no path under any `.ssh` folder touched. It clones `ssh://` and `host:path` addresses, fetches and pushes, with results read by `git` and the server's log showing the login; a refused key, an unknown host and a changed host key; an agent's key; the callback not being asked; no `ssh` on the PATH; addresses that look like options; and a repository's `core.sshCommand`. They skip where there's no `sshd` or `git`, but fail instead under GitHub Actions, so CI can't pass by skipping. On Windows they use the runner's own `C:\Windows\System32\OpenSSH\sshd.exe` as the runner's user, on a port of their own, with `ssh.exe` reached through a `.cmd` that adds `-F`; the agent test is Linux and macOS only, because Windows' agent is a system service. Run directly with no settings, `ssh` is only proven to be found and run (one test, in CI only, because it would read `~/.ssh/config`), not to complete a clone.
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

`examples/clone_https.jai` is the HTTPS check, run by this binding's workflow on all five platforms: it clones https://github.com/libgit2/TestGitRepository and checks two commit IDs that `git ls-remote` reports, then checks that local servers (`tests/tls/serve.py`, on 127.0.0.1, run by the workflow) with a self-signed and an expired certificate are refused with `.CERTIFICATE`; on Linux, where the test authority can be trusted, the expired one fails only for its dates, and a server with a good certificate from the same authority gets past the check to HTTP's 404, so the refusals are about the certificates. Run alone, without the servers, it says it skipped the refusals. Given `local`, it talks to those servers only. `publish-prebuilts` runs it that way on Linux against each archive it builds, since no test makes a TLS connection through the archive.

**SSH, in CI,** ran against a local `sshd` on all five platforms: clone, fetch and push on each. Linux and macOS use `GIT_SSH_COMMAND`, with an agent's key too. Windows uses `ssh.exe` through a `.cmd` named by `GIT_SSH`, and with no settings is only shown to find and run `ssh.exe`.

## The certificates for HTTPS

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
