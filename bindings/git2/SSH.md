# git2: SSH

How git2 reaches SSH remotes, in full. [README.md](README.md#ssh) has the short version. "Tested" means by this binding's own tests.

`clone`, `fetch` and `push` take `ssh://git@host/path` and `git@host:path` addresses. libgit2's `exec` backend runs the system's `ssh` as `ssh [-p port] [user@]host "git-upload-pack 'path'"` and speaks Git through its pipes, so **`ssh` does all the SSH work, with what it finds in the user's `~/.ssh` and agent**, just as for `git` itself:

- **Logins:** `on_credentials` is never called for SSH (tested), and there's no way to hand a key to this module. `ssh` uses `~/.ssh/config`, its usual key files and `SSH_AUTH_SOCK`'s agent (an agent's key is tested on Linux and macOS).
- **Host keys:** `ssh` checks them against `known_hosts`, and no callback is called. An unknown host or a changed key makes the call fail (tested). Add a new host beforehand: `ssh-keyscan` and comparing the result, or one `ssh host` by hand.
- **Prompts:** `ssh` asks on the terminal, not through this program, for a passphrase or an unknown host, and the call waits until someone answers (seen on Linux). With no terminal it fails, or tries an `ssh-askpass` program if there's one. A program that mustn't wait should set `BatchMode yes`, as below.
- **Errors:** `ssh`'s reason goes straight to this program's standard error, which libgit2 doesn't capture. The `Git_Error` is `.EOF`, class `.NET`, and says to look there, whether the cause was an unknown host, a refused key, a closed port or a missing repository.
- **Addresses that differ from `git`:** `ssh://host/~/repo.git` gives the server `/~/repo.git`, a folder named `~` at the root, where `git` gives `~/repo.git`: use the scp form, `host:~/repo.git`, which works (both tested). And a local path with a colon in it, such as `/x/a:b/o.git`, is now an scp-style SSH address, where `git` and git2 1.9.7-1 took it as a folder: write it as `file:///x/a:b/o.git` (tested).
- **A finished `ssh` stays a zombie until the program ends:** libgit2 never waits for it, and nothing here can tell its process ID (tested on Linux and macOS). That's one process-table entry per connection. A long-running program should call `waitpid(-1, ...)` from time to time, if it can't be confused by that with its own children. Windows has no such thing.

## Which program runs

The first of these found, as libgit2 reads them:

| Setting | Linux and macOS | Windows |
|---|---|---|
| `GIT_SSH_COMMAND` in the environment | Run by `/bin/sh`, so `ssh -i key -o BatchMode=yes` works. Set but empty, it means plain `ssh` | One program's name, with no arguments: `ssh -i key` fails. Set but empty, it counts as not set, as does an empty `GIT_SSH` |
| `GIT_SSH` in the environment | One program's name, with no arguments | The same; a `.cmd` file can add arguments |
| `core.sshCommand` in global configuration | One program's name, with no arguments, unlike `git` | The same |
| `core.sshCommand` in the repository's own configuration | **Refused by everything that connects:** see [below](#repositories-from-someone-else) | The same |
| Otherwise | `ssh` on the PATH | The same |

## Addresses from someone else

An address reaches `ssh` as an argument, and an argument starting with `-`, such as `-oProxyCommand=...`, would be an option that runs a command. libgit2 refuses a host, user or path starting with `-`, percent-encoded or not, with "is ambiguous with command-line option", before running anything, so this module adds no check. Tests cover nine such addresses in every form, and what `ssh` is then given exactly, including that a path can't escape its quotes on a real server's shell. As with `git`, on OpenSSH older than 9.6 a host with shell characters could still reach a `ProxyCommand` of the user's own that uses `%h`.

## On Windows

libgit2 runs `ssh.exe` from the PATH with the same arguments, with no shell: the first row of the [table](#which-program-runs) shows what that changes. A `.cmd` file named by `GIT_SSH` can add arguments, but `cmd.exe` then reads the address too, so don't do that with addresses from someone else. A Windows server's default shell is `cmd.exe`, which doesn't understand the quotes around the path, as with `git`: its administrator has to set a shell for Git.

## Repositories from someone else

A `core.sshCommand` in a repository's `.git/config` would be run by libgit2 when anything fetched from it, and that's enough to run code: with `/bin/sh` there and a remote URL of `/path/evil.sh:y`, libgit2 runs `evil.sh`, which a test proves through the raw API. So `fetch`, `push`, `remote_references` and `update_submodule` refuse with `.INVALID`, class `.SSH`, when the repository's own configuration, a file it includes, or its `config.worktree` (with `extensions.worktreeConfig`) sets it for an SSH remote. For `push` that's the push URL when there is one, and either URL counts as SSH after the repository's `insteadOf` or `pushInsteadOf` rewrites it (all tested). To use one you trust, set it in the environment or in global configuration. For `update_submodule` it's the submodule's own configuration that counts, since that's what its fetch reads: the parent's is never run (tested). A clone, a submodule's first one included, has no such configuration to read, and the raw API `git2/c` has no such guard. `git` itself would run it: this is stricter on purpose.

```sh
# A program with nobody at the terminal, with its own key and known hosts:
GIT_SSH_COMMAND='ssh -i /path/to/key -o IdentitiesOnly=yes -o UserKnownHostsFile=/path/to/known_hosts -o BatchMode=yes' ./my_program
```
