# Maintaining shell

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [libs/shell in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/shell). Packages leave out `tests/`.

## Tests

`jacket test` and `jacket test --interp`, from this folder. On the official compiler, the tests need a module with the procedures of Jacket's `Extensions/Testing`. They cover:

- **Every platform, against a real process** (`tests/processes.jai`). `tests/helper/child.jai` is compiled along
  with the tests, in a workspace of its own, so no test starts a compiler, and run as the child: exit codes, arguments with quotes, backslashes, shell syntax, line
  breaks and non-ASCII text arriving byte for byte, 50 MiB through four processes and a Jai stage, 10 MB captures,
  stdin from text, files and NUL, `>`, `>>`, `2>&1`, `1>&2`, per-command, inherited and cleared environments, the working
  directory, PATH lookup, pipefail, a reader that stops early, timeouts, kills, concurrent jobs, and pipe ends not
  leaking into other children.
- **Failures** (`tests/failures.jai`): `/dev/full`, a folder as input, few descriptors (set in the test's own child), standard
  handles closed at the start, NULs, timeouts, descriptors given back, `exit_on_error`, `trace`, `die`, `prompt`, colours and
  signals, named pipes, and what's only catching up after a timeout. To see whether they'd notice, the library was broken on purpose in about 160 ways on Linux,
  one at a time. Eight of them no test notices. Three change nothing but speed at most: the child's signal mask, which was empty already, how `tail` clamps, and
  looking at a long line again. One matters only on macOS (SIGPIPE on a named pipe). The others need a moment that no test can choose: `errno` lost under `-interp`
  just after an interrupted read, a process that ends by itself while it's being killed, a kill in the instant between someone's coming to a named
  pipe and the start of its program, and a signal handler that has a job's number in its hands just as the job is collected.
- **Windows only:** `sort`, `findstr` and `cmd` from the system, `.cmd` files (arguments, exit code, PATHEXT lookup, and the
  refusal of `%`, `"` and line breaks).
- **Linux and macOS only** (`tests/posix.jai`), because they use tools Windows doesn't have: the same behaviours as
  `tests/processes.jai` through `yes`, `head`, `sort`, `wc` and `sh`, and a process dying of a signal.
- **Against the real tools** (`against_coreutils`): `sort`, `sort -r/-u/-n/-nu`, `cut`, `uniq`, `tr` and `wc` compared
  with the installed tools on 3000 generated lines, using the ones that come with Git on Windows (skipped when a tool is
  missing).
- **Everywhere, with no process:** 50 MB through Jai stages, and the text commands against known values, on lines and as
  stages.

Redirection needs real files. Those tests work in a folder each made for itself, and `tests/helper/scratch.jai` ends the
test before a write to any path outside it.

**Named pipes, waiting and signals on macOS** go by its kernel's source, as its own pages don't say enough. The comments in `platform_posix.jai` name the procedures.
The test `what_is_known_of_a_named_pipe` asks for each thing that the waiting relies on, so start there if something fails on a new macOS.

## Design

What other tools do, and what this takes from them:

| Tool | Commands | Errors | Pipelines |
|---|---|---|---|
| zx (Google) | shell template strings with auto-quoted `${}` values; quoting inside `${}` "may result in an unsafe injection" | throws by default, `nothrow()` | `.pipe()`, streams |
| plumbum (Python) | `ls["-l"]`, a list of arguments | `ProcessExecutionError` by default, `retcode=` to accept others | `\|`; only the last command's stderr is captured |
| sh (Python) | functions with arguments | `ErrorReturnCode_N` by default, `_ok_code` | buffered by default; `_piped` streams |
| xshell (Rust) | `cmd!` parsed at compile time, "no shell injection by construction" | non-zero is an error | none (it points to duct); `push_dir` and `push_env` guards scope cwd and env |
| duct (Rust) | `cmd!("echo", "hi")`, "whitespace is never significant" | non-zero is an error, `.unchecked()` | `.pipe()`, `stderr_to_stdout()` |
| bitfield/script (Go) | `ExecCommand` doesn't parse arguments; `Exec` splits them | the error is sticky through the pipe | concurrent stages written in Go |
| Nushell | externals take parsed arguments, not text | the `pipefail` option fails a pipeline if any external fails | `complete` captures the code |
| PowerShell | `$PSNativeCommandArgumentPassing` sets argument quoting per platform | native non-zero exits ignored by default (`$PSNativeCommandUseErrorActionPreference = $false`) | object pipelines; byte pipes since 7.4 |

Sources: [zx](https://google.github.io/zx/process-promise) and [quoting](https://google.github.io/zx/quotes),
[plumbum](https://plumbum.readthedocs.io/en/latest/local_commands.html),
[sh](https://sh.readthedocs.io/en/latest/sections/exit_codes.html), [xshell](https://docs.rs/xshell/latest/xshell/),
[duct](https://docs.rs/duct/latest/duct/), [script](https://pkg.go.dev/github.com/bitfield/script),
[Nushell](https://www.nushell.sh/book/pipelines.html),
[PowerShell](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_preference_variables).

So, as duct and xshell do: arguments are separate strings, a non-zero exit is an error by default. As zx and Nushell do: errors carry stderr, and pipefail is on. As bitfield/script does:
stages written in the host language stream concurrently. Shell syntax is a separate, plainly named procedure
(`system_shell`) rather than the default.

What Jacket's stdlib provides, and why this library starts its own processes:

- `Process` (`run_command`, `create_process`) captures a child's output into this program or shares its handles. It
  can't connect one child's stdout to another's stdin, so it can't build OS pipelines.
- The `POSIX` and `Windows` modules differ between Jacket 0.44.0 and the source checkout. 0.44.0's `POSIX` has no
  `posix_spawn` on Linux. So this library declares the few foreign functions it needs itself, in
  `platform_posix.jai` (`posix_spawn` with `addchdir_np`, which needs glibc 2.29+ or macOS 10.15+) and
  `platform_windows.jai` (`CreateProcessW` with `PROC_THREAD_ATTRIBUTE_HANDLE_LIST`, so concurrent spawns don't
  inherit each other's pipes).
- Used as they are: `String`, `Thread`, `Sort`, `File_Utilities` (whether a file or folder exists), and where the compiler is Jacket the
  Ctrl-C flag of `Extensions/Io`. Regular expressions are this repository's own [uniform](https://github.com/PowerUser64/jai-libs/blob/trunk/libs/uniform/README.md).

Children start with no blocked signals and SIGPIPE at its default. For this program's own writes to a pipe, a closed
reader is an EPIPE rather than this program dying: pump threads block SIGPIPE on Linux, where it goes to the writing
thread, and set `F_SETNOSIGPIPE` on those pipes on macOS, where it goes to the whole process.
