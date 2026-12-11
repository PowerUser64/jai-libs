# shell

Shell scripting in Jai: run programs, join them with real OS pipes, redirect, glob, and use Jai built-ins for the
usual commands (`ls`, `cp -r`, `rm -r`, `find`, `grep`, `sort`, `uniq`, `wc`, `cut`, `tr`, `sed`, `head`, `tail`, ...).
It's pure Jai with no C library, MIT licensed, and meant as a safer alternative to bash or fish scripts:

- Arguments are never split, globbed or expanded, so there's nothing to inject into.
- A failing command is an error value by default (`set -euo pipefail`), and the message names the command and its
  exit code, with the end of its stderr when you capture that.
- `rm` refuses `/`, the home folder and the current folder or anything above it, whatever the flags.

```jai
#import "Basic";
#import "shell";

main :: () {
    // Processes and Jai stages in one pipeline, streaming through OS pipes.
    is_jai :: (line: string) -> bool { return ends_with(line, ".jai"); }
    count, error := output(cmd("git", "ls-files") | filter_lines(is_jai) | cmd("wc", "-l"));
    if error die(error);
    print("% Jai files\n", count);

    c := cmd("make", "-j4");
    c.dir = "build";
    c.stdout = to_file("build.log");
    c.timeout_ms = 60_000;
    c.stderr = CAPTURE;
    _, error = run(c);    // "`make -j4` exited with code 2: <its last stderr lines>"

    for glob("src/**/*.jai") print("%\n", it);
}
```

## Status

The examples and tests (native and `-interp`) run in CI on all five platforms, on Jacket 0.45.0 (`.github/workflows/shell.yml`).
Last checked on all five in [run 48472755417](https://github.com/PowerUser64/jai-libs/actions/runs/48472755417), which still had the three `rm`
guard tests and `mv` across file systems (see [Tests](#tests)):

| Platform | Tests run (each mode) | Skipped |
|---|---|---|
| linux-x64, linux-arm64 | 97 | 4: Windows-only, and the case-insensitive `rm` guard |
| macos-arm64, macos-x64 | 96 | 5: Windows-only, `mv` across file systems, and the subreaper |
| windows-x64 | 75 | 10, using Unix tools; `tests/processes.jai` covers the same behaviours there, except that Windows has no signals to die of |

There, on macos-x64 under `-interp` only, `a_job_and_the_terminal` failed: the system doesn't stop a group's processes
at the same instant, so a status could say `SIGNALED`. That's fixed since. Linux and Windows have run the fix; macOS hasn't.

The process layer runs against a real child process on all of them, including `CreateProcessW`, command-line quoting,
`.cmd` files and PATHEXT on Windows. See [Differences between platforms](#differences-between-platforms).

## Getting it

1. Copy `libs/shell/` into `modules/` beside your program, or
2. `jaic main.jai -import_dir path/to/jai-libs/libs`, or
3. `jacket dep add <this repository> --name shell --module libs/shell`, then `jacket run`.

`for` loops over `glob(...)` and the `|` operators need a plain `#import "shell"` (or a local `using`).

## Scripts

```sh
./script.jai                       # Linux, macOS: with the first line  #!/usr/bin/env -S jaic -interp
jaic script.jai -interp -- a b     # any platform, with arguments
jai-script script.jai a b          # with the launcher below; shebang  #!/usr/bin/env jai-script
```

Jacket 0.44.0 facts that shape this:

- **Shebangs work, without arguments.** The lexer skips a `#!` first line (`crates/jaic-syntax/src/lexer/scan.rs`), so
  `#!/usr/bin/env -S jaic -interp` runs a script (`env -S` exists in coreutils 8.30+ and on macOS). But `jaic` takes
  program arguments only after `--`, and the kernel puts them after the file name, so `./script.jai x` fails with
  "unexpected argument". The launcher `tools/jai_script.jai` fixes that: build it once
  (`jaic tools/jai_script.jai -import_dir .. -o -exe ~/.local/bin/jai-script`) and use
  `#!/usr/bin/env jai-script`. It passes `-import_dir $JAI_LIBS` when that's set.
- **`jaic` starts in the script's folder** (it changes directory before compiling, `crates/jaic-cli/src/run.rs`). Call
  `script_start()` first in `main`: under the interpreter it goes back to where the script was started
  (`JAI_SHELL_START_DIR` from the launcher, else the shell's `PWD`). It does nothing in a native build.
- **Imports:** the examples use `#import,dir ".."`, so they find this library from any folder with no `-import_dir`.
- **Windows** has no shebangs: run `jaic script.jai -interp -- args`, the launcher, or a native build. A `.cmd` file
  holding `@jai-script "%~dpn0.jai" %*` next to the script works too.
- Everything works both natively and under `-interp`, including pipelines, threads and jobs. The test suite runs both
  ways. Under `-interp`, startup costs about 0.1 to 1 s of compiling.

## API

Memory: a `Shell_Command` or `Shell_Pipeline` borrows its strings and keeps its lists in temporary storage (build it,
run it, don't keep it across `reset_temporary_storage`, and for a `start`ed job with `from_text` or built-in stages,
not until it has ended). Captured output, `lines`, `ls`, `glob`, `find` and the text
built-ins return data from `context.allocator` (`free`, `free_lines`, `free_result`, `free_matches`). Error strings and
path helpers (`realpath`, `which`, `expand_tilde`, `shell_cwd`, `env`) are in temporary storage.

### Commands

- `cmd("prog", "arg", ...)` and `add_args(*c, ..list)`. Fields: `dir`, `env` (`set_env(*c, k, v)`, `unset_env(*c, k)`),
  `clear_env`, `stdin`, `stdout`, `stderr`, `check` (default true), `ok_exit_codes`, `timeout_ms`.
- `system_shell("ls *.txt | wc -l")` is the opt-in way to use shell syntax (`/bin/sh -c`, or `cmd.exe /d /s /c`, which
  gets the text untouched). Never build it from untrusted text.
- Running: `run(c) -> Shell_Result, error`, `output(c) -> string, error` (trailing newlines trimmed, like `$(...)`),
  `lines(c)`, `capture(c)` (exact bytes and the result), and `succeeds(c) -> bool` for `if`.
- Jobs: `start(c, capture_output = false) -> Shell_Job, error`, then `wait(*job)`, `is_running`, `kill(*job, force)`,
  `wait_all(jobs)` and `close(*job)` (kill, wait, release; safe twice). See [Killing and timeouts](#killing-and-timeouts).
- `which(name)` searches PATH, or the command's own PATH if it sets one. The current folder is never searched,
  Windows included. `command_text(c)` gives the command line, shell-quoted.
- `shell_options.trace` is `set -x`. `shell_options.exit_on_error` is `set -e`: any failing command prints its error
  and exits 1.

### Redirection

`c.stdin = from_file(path) | from_text(text) | NULL_DEVICE`. `c.stdout = to_file(path) | append_to(path) |
NULL_DEVICE | TO_STDERR`. `c.stderr = to_file(..) | append_to(..) | NULL_DEVICE | TO_STDOUT (2>&1) | INHERIT | CAPTURE`.

A child's stderr is this program's stderr, as in a shell, with nothing in between: colours stay on, and whatever it
leaves running goes on writing there. Use `c.stderr = CAPTURE` for a command you're probing: nothing is shown,
`result.stderr` has all of it (free with `free_result`), and error messages carry its end. A capture is read to its end,
as Python's `capture_output` does: if the command leaves a daemon holding the pipe, `run` waits for the daemon, so set
`timeout_ms`, which also ends the daemon, or don't capture. The same goes for stdout through `output` and `capture`,
as with `$(...)`. A `Shell_Pipeline` has its own `stdin`, `stdout` and `timeout_ms`
for its ends. A command's own redirection wins over the pipe, as in a shell: `a > f | b` gives `b` an empty input.
`from_text` is written by a thread, so any size works. Use `tee(path)` as a stage.

### Killing and timeouts

`kill`, `close` and `timeout_ms` end a whole process tree: `npm run x`, `make`, `sh -c`, a `.cmd` file and whatever those
started. Ending only the program named would leave its children running, and since they hold its pipes, `wait` would
go on until they ended, so a 300 ms timeout on `sh -c "sleep 6; ..."` took 6 s. Anything started with `start`, or with
a `timeout_ms`, therefore gets its own process group on Linux and macOS (as GNU `timeout` does) and its own job object
on Windows. A plain `run` has no need and stays in this program's group.

- **Ctrl-C:** the terminal signals only its foreground group. So the first `start` or `timeout_ms` installs a handler in
  this program for SIGINT, SIGQUIT, SIGHUP and SIGTERM, for each one still at its default action. It passes the signal on
  and SIGCONT, to those groups, then takes the default action. **That's its cost:** a library holds a process-wide signal disposition
  for the rest of the program, runs in a signal handler (only `kill`, `sigaction` and `raise`), and a handler the program
  installs later replaces it, without warning, ending the forwarding. It remembers at most 1024 groups at once; jobs
  beyond that miss a forwarded signal. Handlers already set, and ignored signals, are never written to.
- **Your own handler:** with `catch_interrupts` from `Extensions/Io`, `wait` and `run` send the job SIGINT when they see
  the flag rise, and return its error like any other, so `defer`s run. `defer close(*job)` ends jobs you aren't waiting
  on. A later command isn't stopped by a flag still set from before it started. With any other handler of yours, nothing
  here knows of the signal: call `kill(*job)` yourself.
- **The terminal:** a process outside the foreground group is stopped by the system if it reads the terminal or changes
  its modes. So a job with no `stdin` of its own, when this program's stdin is a terminal, reads nothing, as `command &`
  does in a shell script. One of this program's own children stopped for using the terminal (`stty`, `sudo`'s password,
  `less`) ends the job with status `NEEDS_TERMINAL`, rather than waiting. The system stops the whole group for that, so
  a process further down is seen too, through its parent, and every stage stopped is named, since which one did it can't
  be told. A SIGTTIN or SIGTTOU sent by hand looks the same if this program has a terminal; with none, it's a plain
  stop. Only a descendant in a group of its own can stop unseen. A timeout ends any stopped job. To give a command the terminal, set
  `c.foreground = true`, which keeps it in this program's group, where a kill or timeout reaches only its own process.
- **What escapes:** a descendant in a session or group of its own (`setsid`, a daemon, a `start`ed job of its own) isn't
  reached on Linux and macOS, and can hold a pipe open. So `wait` stops reading a pipe 1 s after a kill or timeout, and
  what's written after that is lost. On Windows nothing escapes, because job objects nest, unless a process was created
  to break away from its job.
- **Not a stranger:** a job's processes aren't collected until the end of `wait`, so the number naming its group can't be
  reused while a signal might still go to it.
- A timeout also bounds Jai stages blocked on a pipe or on this program's stdin. A stage busy in its own procedure can't
  be stopped from outside and is waited for.

### Pipelines and Jai stages

`cmd(..) | cmd(..) | filter_lines(f) | map_lines(g) | cmd(..)`. Every stage starts at once. To watch a command's lines
as they arrive, end with `each_line`; to watch them and capture them too, `output(c | map_lines(print_and_return_it))`. Processes are joined by OS
pipes, and each Jai stage runs on its own thread between two pipes. Data streams: 50 MiB through five stages finishes
in well under a second, in constant memory, except `sort` and `tail`, which must hold their input.

- `filter_lines(keep)`, `map_lines(change)` and `each_line(use, *data)` take a procedure, optionally with typed data.
  `stage(proc, *data)` gives a procedure the raw `Shell_Reader` (`read_line`, `read_chunk`, `read_all`) and
  `Shell_Writer` (`write`, `write_line`).
- The text built-ins are stages too: `grep(pattern, regex, ignore_case, invert, line_numbers)`, `head(n)`, `tail(n)`,
  `sort(numeric, reverse, unique)`, `uniq(count)`, `wc()`, `cut(fields, delimiter)`, `tr(from, to)`, `tr_delete`,
  and `sed(pattern, replacement, regex, all)`.
- **pipefail:** every stage's status counts, and the last failing stage gives the pipeline's `exit_code`, as with
  bash's `set -o pipefail`. One exception: a stage before the last that ends because a later one stopped reading
  (`yes | head -1`) counts as success, where bash would report 141. Windows has no SIGPIPE, so see below for how far
  it can be told there.

### Files, text, environment

- Files: `ls(dir, all)`, `cat(..paths)`, `read_lines`, `write_file`, `append_file`, `echo`, `cp(src, dst, recursive)`,
  `mv`, `rm(path, recursive, force)` (guarded, see above), `mkdir(path, parents)`, `touch`, `ln_s`,
  `chmod(path, mode)` with `parse_mode("755")` (on Windows only the read-only bit), `file_info`, `exists`, `is_file`,
  `is_dir`, `is_link`, `is_executable`, `find(root, .{name, kind, max_depth, min_size, modified_within_seconds})`,
  `grep_files(pattern, paths, recursive, ...)`, `shell_basename`, `shell_dirname`, `realpath`, `expand_tilde`,
  `shell_home`, `make_temp_dir`.
- Globs: `glob("src/**/*.{c,h}")` takes `*`, `?`, `[a-z]`, `[!x]` and `**`. A leading dot must be matched explicitly.
  No match gives an empty list (nullglob). Braces are explicit: `brace_expand("{a,b}{1..3}")`. `glob_match(p, name)`
  tests one name.
- Text on values (`[] string` in, a new `[..] string` out): `split_lines`, `join_lines`, `grep`, `head`, `tail`,
  `sort`, `uniq`, `uniq_counts`, `wc`, `cut`, `field(line, n)` (awk's `$n`), `fields`, `tr`, `tr_delete` and `sed`.
  `sort` compares bytes, as `LC_ALL=C sort` does. `-n` reads the leading number, and `-u` keeps the first of equal
  keys. The tests check all of these against coreutils.
- Directory and environment: `shell_cd`, `shell_cwd`, `push_dir(path)` (scoped, restored when the calling scope ends,
  even on an early `return`), `env`, `has_env`, `set_env`, `unset_env`, `push_env(name, value)` (scoped), `shell_env` and
  `path_with(dir)`, which is PATH with `dir` in front and this platform's separator. `push_dir` and `push_env` change
  the whole program, so set `c.dir` and `set_env(*c, ...)` instead when commands or stages run at the same time.
- Script helpers: `script_start`, `die(message, code)`, `prompt(question)`, `is_terminal(.STDOUT)`,
  `colored(text, .RED)` (honours `NO_COLOR`, `FORCE_COLOR` and `TERM=dumb`), `sleep(seconds)`,
  `format_date("%Y-%m-%d", unix_seconds)` and `shell_unix_time`. For command-line arguments, use the stdlib's
  `Extensions/Args`, a declarative parser with `--help` and completions. `examples/find_large_files.jai` shows it.

## Examples

Each one runs with no arguments and cleans up after itself.

- `examples/build_project.jai`: a build script with `set -e` and `set -x` on. It writes a project to a temporary
  folder, builds it with `jaic` inside a `push_dir` block, runs it and checks the answer.
- `examples/find_large_files.jai`: the largest files under a folder, with `Extensions/Args` options.
- `examples/log_grep.jai`: `grep -E | awk | sort | uniq -c | sort -rn | head` as Jai stages. On Unix it checks the
  result against the same pipeline built from the system's tools.
- `examples/backup_port.jai`: a typical bash backup script, ported line by line, with the original in a comment.

## Tests

`jacket test` and `jacket test --interp`. They cover:

- **Every platform, against a real process** (`tests/processes.jai`). `tests/helper/child.jai` is built with `jaic`
  (so `jaic` must be on PATH) and run as the child: exit codes, arguments with quotes, backslashes, shell syntax, line
  breaks and non-ASCII text arriving byte for byte, 50 MiB through four processes and a Jai stage, 10 MB captures,
  stdin from text, files and NUL, `>`, `>>`, `2>&1`, `1>&2`, per-command, inherited and cleared environments, the working
  directory, PATH lookup, pipefail, a reader that stops early, timeouts, kills, concurrent jobs, and pipe ends not
  leaking into other children.
- **Windows only:** `sort`, `findstr` and `cmd` from the system, `.cmd` files (arguments, exit code, PATHEXT lookup, and the
  refusal of `%`, `"` and line breaks).
- **Linux and macOS only** (`tests/posix.jai`), because they use tools Windows doesn't have: the same behaviours as
  `tests/processes.jai` through `yes`, `head`, `sort`, `wc` and `sh`, and a process dying of a signal.
- **Against the real tools** (`against_coreutils`): `sort`, `sort -r/-u/-n/-nu`, `cut`, `uniq`, `tr` and `wc` compared
  with the installed tools on 3000 generated lines, using the ones that come with Git on Windows (skipped when a tool is
  missing).
- **Everywhere, with no process:** 50 MB through Jai stages, globbing over a generated tree (including a Unicode name with
  spaces), `find`, `grep -r`, the file built-ins, and the text built-ins against known values and as stages.
- Symbolic links: `rm -r` on a link removes only the link. This is skipped only on Windows, and only when the account lacks
  the privilege to make links.

Tests that change files work in a folder each made for itself, and `tests/helper/scratch.jai` ends the test before a
call on any path outside it. A glob that accepts any character was checked to fail `globbing`.

**Not tested: what `rm` refuses, and `mv` across file systems.** The tests for the guard called `rm -r` on the real home
folder and on `/`, trusting the guard to refuse, and on 2026-12-10 they deleted part of a home folder while the guard was
switched off on purpose. They're gone, and nothing has replaced them yet. Don't write such a test against real folders.

## Design

What other tools do, and what this takes from them:

| Tool | Commands | Errors | Pipelines |
|---|---|---|---|
| zx (Google) | shell template strings with auto-quoted `${}` values; quoting inside `${}` "may result in an unsafe injection" | throws by default, `nothrow()` | `.pipe()`, streams |
| plumbum (Python) | `ls["-l"]`, a list of arguments | `ProcessExecutionError` by default, `retcode=` to accept others | `|`; only the last command's stderr is captured |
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

So, as duct and xshell do: arguments are separate strings, a non-zero exit is an error by default, and scoped
`push_dir`/`push_env` exist. As zx and Nushell do: errors carry stderr, and pipefail is on. As bitfield/script does:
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
- Used as they are: `File`, `File_Utilities` (`visit_files`, `copy_file`, `delete_directory_tree`, which never follows
  links), `String`, `Thread`, `Extensions/Regex` (linear time, no backtracking) for `grep` and `sed`, and
  `Extensions/Args`. `Extensions/Environment` only reads, so setting variables is done here.

Children start with no blocked signals and SIGPIPE at its default. For this program's own writes to a pipe, a closed
reader is an EPIPE rather than this program dying: pump threads block SIGPIPE on Linux, where it goes to the writing
thread, and set `F_SETNOSIGPIPE` on those pipes on macOS, where it goes to the whole process.

On Windows, arguments are quoted with the rules the Microsoft C runtime uses to split them again. A `.bat` or `.cmd`
runs through `cmd.exe`, which re-parses the line, so arguments holding `%`, `"` or a line break are refused rather than
"escaped" (the BatBadBut class of bugs). Programs are found on PATH with PATHEXT, never in the current folder.

## Differences between platforms

Each of these has its own assertion per platform in `tests/processes.jai` or `tests/builtins.jai`.

| | Linux, macOS | Windows |
|---|---|---|
| A reader stops early (`yes \| head(1)`) | the writer dies of SIGPIPE, which counts as success for a stage before the last | no SIGPIPE: the write fails and the program picks its own exit code. When the reader is a Jai stage that returned before the end of its input, any exit code from what came before counts as success, even a failure of its own that happened to come later. When it's a process (`cmd("head", ...)`), nothing tells a broken pipe from another failure, so it counts as a failure: list the code in `ok_exit_codes`, or use the `head` stage. The output is kept either way |
| `kill(*job)` | SIGTERM to the group, so a program may clean up (`force`: SIGKILL); status `SIGNALED`, with `signal` set | every process in the job object ends at once, with no chance to clean up: Windows has no request to stop that works without a shared console; status `EXITED`, exit code 1 |
| Exit codes | low 8 bits | all 32 bits |
| A crash | status `SIGNALED`, with `signal` set | status `EXITED`, with the exception's code as `exit_code`; the error says "crashed with status 0xc0000005" |
| Environment names | case-sensitive | case-insensitive: the later `set_env` replaces the earlier one |
| `system_shell` | `/bin/sh -c` syntax | `cmd.exe` syntax, so scripts usually differ |
| `cp` | a new file or folder has the source's permissions less the umask from its first moment; `cp -r` keeps links and named pipes | the file's attributes are copied, and a link in `cp -r` needs the same privilege as `ln_s` |
| Text from `output` | as written | as written, so a program writing `\r\n` has it between lines; `lines` and `read_line` take it off |
| `.bat`, `.cmd` | not applicable | run through `cmd.exe`, with the refusals above |
| Program lookup | the execute bit | the extension must be in PATHEXT; it may be left out of the name |
| `chmod` | the mode | only the read-only bit |
| `ln_s` | always available | needs Developer Mode or an administrator |
| `is_link` | a symbolic link | a symbolic link or a junction. Other reparse points (cloud-storage folders, app aliases) are ordinary files and folders |
| `rm` of a read-only file | the folder's permissions decide | the read-only flag is cleared first, so it works the same |
| A script's start folder under `jaic -interp` | `script_start` uses `PWD`, which shells set | PowerShell and `cmd.exe` set no `PWD`, so `script_start` can only use `JAI_SHELL_START_DIR`: use the launcher, or `jaic` from the script's own folder |

A relative program path given along with `c.dir` isn't read the same way everywhere, so use an absolute path in that case.

## What a bash user will still miss

- No interactive shell or job control (`fg`, `bg`, Ctrl-Z).
- No `<(...)` process substitution, no here-doc syntax (use `from_text` with a `#string`), and no aliases or functions
  sourced from other files.
- No `trap`: use `defer`. `defer` doesn't run when a signal ends the program, nor after `exit_on_error` or `die`. For
  Ctrl-C, see [Killing and timeouts](#killing-and-timeouts).
- Locale-aware `sort`: only byte order (`LC_ALL=C`). `sort -k`, `sort -t`, `cut -c`, `grep -o`, `grep -A/-B/-C`,
  `sed` beyond `s///`, and `awk` beyond `field(line, n)`.
- `ls -l` style modes and owners: `file_info` has size, time and kind, not permissions. `chmod +x` style strings, and
  `chmod` beyond the read-only bit on Windows.
- `date -d` parsing. `format_date` covers `%Y %m %d %H %M %S %y %z %s`.
- `exit_on_error` is process-wide and ends the program. It isn't scoped like `set -e` in a subshell.
- Startup time: `-interp` compiles the script on every run. Build natively for scripts that run often.

## Breaking changes

No outside users yet, so these were made without a transition. From the first release:

- A child's stderr is this program's, with no pipe in between. An error message no longer has the end of stderr unless
  `c.stderr = CAPTURE`.
- `start` and `timeout_ms` put commands in a process group of their own, and take away a terminal as stdin; see
  [Killing and timeouts](#killing-and-timeouts). `Shell_Status` has `NEEDS_TERMINAL`, and `Shell_Result` has `stderr`.
- On Windows, a writer before a Jai stage that stopped reading early succeeds whatever its exit code.
- `cp` gives a new file the source's permissions. `cp -r` gives folders theirs too, keeps links and named pipes, needs
  the destination's parent to exist, refuses a copy into itself however deep, and won't write a folder through a link.
- `mv` across file systems keeps permissions exactly, and keeps links and named pipes.
- `is_link` on Windows is true only for symbolic links and junctions.

## License

MIT, like the rest of this repository. All code here is new. Error and option behaviour is modelled on the tools
above, but no code is taken from them.
