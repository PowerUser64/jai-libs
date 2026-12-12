# shell

Run programs from Jai, and work on their text: arguments that are never re-parsed, real OS pipes, redirection, timeouts and
background jobs, with `grep`, `sed`, `sort`, `uniq`, `wc`, `cut`, `tr`, `head` and `tail` as Jai procedures and pipeline
stages. It's pure Jai with no C library, MIT licensed.

- Arguments are never split, globbed or expanded, so there's nothing to inject into.
- A failing command is an error value by default (`set -euo pipefail`), and the message names the command and its
  exit code, with the end of its stderr when you capture that.
- It handles standard input and output and transforms text, and nothing else: no `rm`, `cp` or `find`, no changing this
  program's folder or environment. The one thing that touches a file is a command's own redirection. For the rest, run the
  program you want or use the standard library: see [What to use instead](#what-to-use-instead).

```jai
#import "Basic";
#import "String";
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

    // The text commands also work on lines you have.
    kept, _ := grep(split_lines("one\ntwo\nthree\n"), "t");    // "two", "three"
}
```

## Status

The examples and tests run in CI natively and under `-interp`, on Jacket 0.45.0 (`.github/workflows/shell.yml`).

| Platform | Tests run (each mode) | Skipped |
|---|---|---|
| linux-x64, linux-arm64 | 127 | 3, which are Windows-only |
| windows-x64 | 88 | 29, using Unix tools or behaviour; `tests/processes.jai` and `tests/failures.jai` cover most of the same there |

That's [run 48948216312](https://github.com/PowerUser64/jai-libs/actions/runs/48948216312), from before the last changes for macOS. **On macOS, arm64 and
x64, 118 of 125 tests passed in it, natively. The other seven were about named pipes and about a timeout while text is written to a command.** The code
for both has been changed since, by what Apple's kernel source says, and hasn't run on macOS yet. Nor has any of this version in the interpreter there.

The process layer runs against a real child process on every platform, including `CreateProcessW`, command-line quoting,
`.cmd` files and PATHEXT on Windows. See [Differences between platforms](#differences-between-platforms).

**The official Jai compiler:** tried on linux-x64, last in round 13 (2026-12-12), in a state from before the changes to jobs, forks and threads.
All of the module type-checked, and both examples compiled and linked. 53 tests passed: 45 of those here, and eight others that start only
`/bin/sh`. Two didn't end, as they read the stdin of whoever started them. They no longer do, which hasn't been tried there. About half of the
tests haven't run there, most of them because they start other programs or signal processes. The module needs nothing that only Jacket has. With Jacket it also looks at the Ctrl-C flag of `Extensions/Io`
(`interrupts.jai`). The tests need a module with the procedures of Jacket's `Extensions/Testing`.

## Getting it

1. Copy `libs/shell/` and `libs/uniform/` (its regular expressions) into `modules/` beside your program, or
2. `jaic main.jai -import_dir path/to/jai-libs/libs`, or
3. `jacket dep add <this repository> --name shell --module libs/shell`, then `jacket run`.

The `|` operators need a plain `#import "shell"` (or a local `using`).

## Scripts under `jaic -interp` (Jacket only)

A file can be run as a script, with no build: `jaic script.jai -interp`, or `./script.jai` with the first line
`#!/usr/bin/env -S jaic -interp` (Linux and macOS; `env -S` is in coreutils 8.30 and later). Everything in `shell` works
there, pipelines, threads and jobs included. The official compiler has no such mode.

`jaic` changes to the script's folder before running it, so a relative path is taken from there and not from where the script was
started. And it takes a program's arguments only after `--` (`jaic script.jai -interp -- a b`), so `./script.jai a b` fails. For a command
that takes arguments, compile it.

## Commands of your own

Anything missing is a few lines: a procedure that builds a command, with the checks you want ([examples/own_commands.jai](examples/own_commands.jai)):

```jai
// `git tag`, only for a version.
is_version :: (text: string) -> bool {
    if !begins_with(text, "v") return false;
    parts := split(slice(text, 1, text.count - 1), ".",, temp);
    for parts {
        if !it return false;
        for c: cast([] u8) it if c < #char "0" || c > #char "9" return false;
    }
    return parts.count == 3;
}

tag_release :: (version: string) -> error: string {
    if !is_version(version) return tprint("\"%\" isn't a version like v1.2.3", version);
    c := cmd("git", "tag", "-a", version, "-m", tprint("Release %", version));
    if dry_run { print("would run: %\n", command_text(c)); return ""; }
    _, error := run(c);
    return error;
}
```

The same works around `rm`, but think about what you check. A path's text doesn't say where it leads: `build/x/y` is outside
`build/` if `x` is a link to another folder, and `build/` itself begins with `build/` too. Deleting a path that came from
somewhere else safely takes resolving it first, and even then it can change before the deletion.

A pipeline stage is a procedure too: `filter_lines`, `map_lines` and `each_line` take one that sees a line at a time, and
`stage` one that reads and writes as it likes, with data of its own:

```jai
number_lines :: (input: *Shell_Reader, output: *Shell_Writer, first: *int) -> error: string {
    n := first.*;
    while true {
        line, ok := read_line(input);
        if !ok break;
        if !write_line(output, tprint("%  %", n, line)) break;   // the next stage has seen enough
        n += 1;
        reset_temporary_storage();
    }
    return "";    // text here fails the pipeline, and so does a read or a write that failed, whatever this returns
}

text, error := output(cmd("git", "log", "--oneline") | stage(number_lines, *first, "number_lines") | head(10));
```

## On Windows

**`cp`, `rm`, `mv`, `ls`, `cat`, `grep`, `find` and the like aren't programs there,** so `cmd("rm", ...)` fails with "no `rm` on
PATH" (unless Git's Unix tools are on PATH, which you can't count on), and `sort` and `find` are different programs. `copy`,
`del`, `dir` and `mkdir` aren't programs either: they're built into `cmd.exe`. A script that has to run there uses

- the text procedures here, which are the same everywhere: `grep`, `sed`, `sort`, `head`, ...;
- the standard library's `File` and `File_Utilities` for files;
- `system_shell("rmdir /s /q build")`, for what `cmd.exe` has built in. Never build that text from untrusted input.

## What to use instead

Versions before 0.2.0 had procedures for these. In the second column, `cmd` means a Unix program.

| Was | On every platform | Or |
|---|---|---|
| `ls`, `find`, `glob` | `file_list` or `visit_files` (File_Utilities), with `glob_match` on the names | `cmd("find", ...)`, `lines(system_shell("ls *.c"))` |
| `cat`, `read_lines` | `read_entire_file` (File), then `split_lines`; `c.stdin = from_file(path)` for a command or pipeline | `cmd("cat", ...)` |
| `write_file` | `write_entire_file` (File) | `c.stdout = to_file(path)` |
| `touch` | `file_open(path, for_writing = true, keep_existing_content = true)` makes it if it isn't there (File). **Not `write_entire_file`, which empties a file that is** | `cmd("touch", path)` |
| `append_file` | `file_open(path, for_writing = true, keep_existing_content = true)`, `file_set_position` to its end, `file_write` (File) | `c.stdout = append_to(path)` |
| `tee(path)` | a `stage` that writes to a file as well | `cmd("tee", path)` |
| `grep_files` | `grep(split_lines(text), pattern, line_numbers = true)` for each file | `cmd("grep", "-rn", ...)` |
| `mkdir` | `make_directory_if_it_does_not_exist(path, recursive = true)` (File) | `cmd("mkdir", "-p", path)` |
| `cp` | `copy_file` (File_Utilities), one file; its permissions aren't promised | `cmd("cp", "-r", from, to)` |
| `mv` | `file_move` (File) | `cmd("mv", from, to)` |
| `rm` | `file_delete`, and `delete_directory` for an empty folder (File) | `cmd("rm", "-r", path)`. The guarded `rm` is gone, and a check on a path's text isn't a guard: see [above](#commands-of-your-own) |
| `ln_s`, `chmod` | | `cmd("ln", "-s", ...)`, `cmd("chmod", "755", path)`; Windows: `system_shell("mklink ...")`, `cmd("attrib", ...)` |
| `file_info`, `exists`, `is_file`, `is_dir` | `file_exists`, `is_directory`, `file_modtime_and_size` (File_Utilities) | |
| `is_link`, `is_executable` | `which(path)` isn't empty for a program (on Windows, for any file given by its path) | `succeeds(cmd("test", "-L", path))` |
| `realpath` | `get_absolute_path` (File) | `output(cmd("realpath", path))` |
| `shell_home`, `expand_tilde` | `HOME` (`USERPROFILE` on Windows), read as any variable, below. **Not `get_home_directory`** (System): it asks the system for the account's home and ignores `HOME`, so a test or sandbox with a home of its own gets the real one | |
| `make_temp_dir` | | `output(cmd("mktemp", "-d"))` |
| `parse_mode` | `string_to_int(text, 8)` (Basic) | |
| `shell_cwd`, `shell_cd`, `push_dir` | `c.dir` for a command; `get_working_directory`, `set_working_directory` (Basic) | |
| `env`, `has_env`, `shell_env` | `environment_variable` (Extensions/Environment, Jacket's); `getenv` (POSIX) | `lines(cmd("env"))` |
| `set_env(name, value)`, `unset_env(name)`, `push_env` | `set_env(*c, name, value)` and `unset_env(*c, name)`, for one command | |
| `path_with(dir)` | `set_env(*c, "PATH", tprint("%:%", dir, path))`, with `;` on Windows | |
| `sleep` | `sleep_milliseconds` (Basic) | |
| `format_date`, `shell_unix_time` | `to_calendar`, `calendar_to_string`, `current_time_consensus` (Basic) | `output(cmd("date", "+%Y-%m-%d"))` |

## API

Memory: a `Shell_Command` or `Shell_Pipeline` borrows its strings and keeps its lists in temporary storage (build it,
run it, don't keep it across `reset_temporary_storage`, and for a `start`ed job with `from_text` or built-in stages,
not until it has ended). Captured output, `lines` and the text
commands return data from `context.allocator` (`free`, `free_lines`, `free_result`). Error strings and `which` are in
temporary storage.

### Commands

- `cmd("prog", "arg", ...)` and `add_args(*c, ..list)`. Fields: `dir`, `env` (`set_env(*c, k, v)`, `unset_env(*c, k)`),
  `clear_env`, `stdin`, `stdout`, `stderr`, `check` (default true), `ok_exit_codes`, `timeout_ms`.
- `system_shell("ls *.txt | wc -l")` is the opt-in way to use shell syntax (`/bin/sh -c`, or `cmd.exe /d /s /c`, which
  gets the text untouched). Never build it from untrusted text.
- Running: `run(c) -> Shell_Result, error`, `output(c) -> string, error` (without the line ends at its end, like `$(...)`; a `\r\n` is one, and a `\r` by itself isn't),
  `lines(c)`, `capture(c)` (exact bytes and the result), and `succeeds(c) -> bool` for `if`.
- Jobs: `start(c, capture_output = false) -> Shell_Job, error`, then `wait(*job)`, `is_running`, `kill(*job, force)`,
  `wait_all(jobs)` and `close(*job)` (kill, wait, release; safe twice). `start`'s error says that nothing could be started;
  if only some stages of a pipeline could, `wait` reports the rest. See [Killing and timeouts](#killing-and-timeouts).
- `which(name)` searches PATH. A command is looked up on its own PATH if it sets one, and otherwise on this program's,
  also with `clear_env`. The current folder is never searched, Windows included. `command_text(c)` gives the command line, shell-quoted.
- Before anything starts, every pipe and thread has been made, so running out of either is an error and not a pipeline with
  a hole in it. A NUL byte in the program, an argument, the environment, the folder or a path is refused, since the system
  would take the text to end there.
- `shell_options.trace` is `set -x`. `shell_options.exit_on_error` is `set -e`: any failing command prints its error
  and exits 1.

### Redirection

`c.stdin = from_file(path) | from_text(text) | NULL_DEVICE`. `c.stdout = to_file(path) | append_to(path) |
NULL_DEVICE | TO_STDERR`. `c.stderr = to_file(..) | append_to(..) | NULL_DEVICE | TO_STDOUT (2>&1) | INHERIT | CAPTURE`.

A first stage with no `stdin` reads this program's own, as in a shell, whether it's a program or a Jai stage. If that's open and nobody ever
writes to it, as it can be when a build or another tool started this program, the stage waits for ever. Give it `NULL_DEVICE` if there's nothing to read.

A child's stderr is this program's stderr, as in a shell, with nothing in between: colours stay on, and whatever it
leaves running goes on writing there. Use `c.stderr = CAPTURE` for a command you're probing: nothing is shown,
`result.stderr` has all of it (free with `free_result`), and error messages carry its end. A capture is read to its end,
as Python's `capture_output` does: if the command leaves a daemon holding the pipe, `run` waits for the daemon, so set
`timeout_ms`, which also ends the daemon, or don't capture. The same goes for stdout through `output` and `capture`,
as with `$(...)`. A `Shell_Pipeline` has its own `stdin`, `stdout` and `timeout_ms`
for its ends. A command's own redirection wins over the pipe, as in a shell: `a > f | b` gives `b` an empty input.
`from_text` is written by a thread, so any size works. `wait` and `run` wait until it has all been read or nobody can read it any more. So a
daemon that keeps that stdin open, unread, holds them up, if the text is more than a pipe takes (64 KiB on Linux).

A **named pipe** (`mkfifo`) works as in a shell: its program is started once someone has the other end, and gets the named pipe
itself, so it reads what it wants and leaves the rest to the next reader. The rest of the pipeline doesn't wait for that, so one
stage may write to the named pipe that another reads.

- What's wrong with a command (no such program, no such folder) is an error at once, and not when someone comes.
- `kill`, `close`, a timeout and Ctrl-C end the waiting, and the program is then never started. The error says which named pipe
  it was waiting for.
- A Jai stage reads ahead into its buffer (64 KiB), as `sed` and `head` do, so what it hasn't used by its end is gone.
- This program looks every 5 ms. On Linux it sees that someone has come and gone in between. On macOS a writer that did so,
  having written nothing, isn't seen, and the waiting goes on.
- What deadlocks in a shell does here too: `cmd > p 2> q | sh -c "cat p; cat q"` waits for a reader of `q` before it starts, and
  that reader for the end of `p`.

### Killing and timeouts

`kill`, `close` and `timeout_ms` end a whole process tree: `npm run x`, `make`, `sh -c`, a `.cmd` file and whatever those
started. Ending only the program named would leave its children running, and since they hold its pipes, `wait` would
go on until they ended, so a 300 ms timeout on `sh -c "sleep 6; ..."` took 6 s. Anything started with `start`, or with
a `timeout_ms`, therefore gets its own process group on Linux and macOS (as GNU `timeout` does) and its own job object
on Windows. A plain `run` has no need and stays in this program's group.

- **Ctrl-C:** the terminal signals only its foreground group. So the first `start` or `timeout_ms` installs a handler in
  this program for SIGINT, SIGQUIT, SIGHUP and SIGTERM, for each one still at its default action. It passes the signal on
  and SIGCONT, to those groups, then takes the default action. A signal that comes while a job is being started waits the
  moment that takes, so the job gets it too. **That's its cost:** a library holds a process-wide signal disposition
  for the rest of the program, runs in a signal handler (only `getpid`, `waitid`, `poll`, `kill`, `sigaction` and `raise`), and a handler the program
  installs later replaces it, without warning, ending the forwarding. It remembers at most 1024 groups at once; jobs
  beyond that miss a forwarded signal. Handlers already set, and ignored signals, are never written to.
- **Your own handler:** with `catch_interrupts` from `Extensions/Io`, `wait` and `run` send the job SIGINT when they see
  the flag rise, and return its error like any other, so `defer`s run. `defer close(*job)` ends jobs you aren't waiting
  on. A later command isn't stopped by a flag still set from before it started. With any other handler of yours, nothing
  here knows of the signal: have the handler set a flag, and call `kill(*job)` from a thread that looks at it. It may be called while another
  thread is in `wait(*job)`, with that same `Shell_Job` and not a copy. Don't call it in the handler itself.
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
  reused while a signal might still go to it. Before each signal the system is asked whether the process is still this program's and
  uncollected, and if not, nothing is sent.
- **Somebody else collects them:** if this program calls `waitpid` for any child, or a library in it does, that can take away how a command
  ended. Its status is then `UNKNOWN`, which is an error whatever `check` says, and what the job left running isn't signalled any more. In the
  instant between the question and the signal, such a call on another thread could still free the number. So don't do that in a program with
  jobs: wait for your own processes by their numbers.
- **SIGCHLD ignored:** the system then collects every process by itself, so no command can be started, and the error says so. A program can have
  that from whoever started it. Give the signal its default action first:

  ```jai
  POSIX :: #import "POSIX";
  default_action: POSIX.sigaction_t;                           // all zero
  POSIX.sigaction(POSIX.SIGCHLD, *default_action, null);
  ```
- **`fork`:** a process forked from this one, without an exec, has none of its jobs. There, `kill` and `close` do nothing to them, `is_running` is
  false and `wait` gives an error. It can start its own.
- **A timeout needs someone looking:** for a `start`ed job it's acted on by `wait` and `is_running`, whichever comes first
  after it has passed. Nothing watches a job that's never asked about, and one that had ended by itself when someone first
  looks didn't time out, however late that is. If the timeout ended any of it, the status is `TIMED_OUT`; stages that had
  ended by then keep their own. If all had, and only something they left behind held a pipe, the error says that.
- **How exact:** it's acted on within 10 ms or so. On Windows it can be 50 ms more if all processes have ended and something
  they left behind holds a pipe, and 200 ms if that goes on writing: whether a pipe has a writer can't be told there, only whether
  data still comes.
- A timeout also ends a Jai stage that waits for a pipe, or for this program's stdin or stdout, however much or little it still has to write.
  It's given 1 s more, as after a kill. (If another process writes to the same stdout at that moment, it can still be held up.) A stage busy in its own procedure can't
  be stopped from outside and is waited for.

### Pipelines and Jai stages

`cmd(..) | cmd(..) | filter_lines(f) | map_lines(g) | cmd(..)`. Every stage starts at once. To watch a command's lines
as they arrive, end with `each_line`; to watch them and capture them too, `output(c | map_lines(print_and_return_it))`. Processes are joined by OS
pipes, and each Jai stage runs on its own thread between two pipes. Data streams: 50 MiB through five stages finishes
in well under a second, in constant memory, except `sort` and `tail`, which must hold their input.

- `filter_lines(keep)`, `map_lines(change)` and `each_line(use, *data)` take a procedure, optionally with typed data.
  `stage(proc, *data)` gives a procedure the raw `Shell_Reader` (`read_line`, `read_chunk`, `read_all`) and
  `Shell_Writer` (`write`, `write_line`). `read_line`, and so every stage that works on lines, takes a `\r` before the `\n` off, on every
  platform, and what's written ends in `\n`. `read_chunk` gives what's there.
- The text commands are stages too: `grep(pattern, regex, ignore_case, invert, line_numbers)`, `head(n)`, `tail(n)`,
  `sort(numeric, reverse, unique)`, `uniq(count)`, `wc()`, `cut(fields, delimiter)`, `tr(from, to)`, `tr_delete`,
  and `sed(pattern, replacement, regex, all)`.
- **A Jai stage's reads and writes count too.** If one fails (a full disk, a folder as input), the stage fails with
  "can't write: ..." or "can't read: ...", as a program would, whatever it returned. Inside a stage, `output.error` and
  `input.error` say so. A reader that has gone (`| head(1)`) isn't a failure: `output.closed` is set, with no error, and the
  stage should stop and return "". An error it returns is always reported.
- **pipefail:** every stage's status counts, and the last failing stage gives the pipeline's `exit_code`, as with
  bash's `set -o pipefail`. One exception: a stage before the last that ends because a later one stopped reading
  (`yes | head -1`) counts as success, where bash would report 141. Windows has no SIGPIPE, so see below for how far
  it can be told there.

### Text

- On values (`[] string` in, a new `[..] string` out): `split_lines`, `join_lines`, `grep`, `head`, `tail`,
  `sort`, `uniq`, `uniq_counts`, `wc`, `cut`, `field(line, n)` (awk's `$n`), `fields`, `tr`, `tr_delete` and `sed`.
  `sort` compares bytes, as `LC_ALL=C sort` does. `numeric` compares the leading number exactly, digit by digit, decimals
  included, so nanosecond timestamps don't run together; `1.5` and `1.50` are equal, and `1e3` is 1. `unique` keeps the first
  of equal keys. The tests check `sort`, `uniq`, `cut`, `tr` and `wc` against coreutils.
- Not as the tools do it: `cut` gives fields in the order asked for, repeats included. `tr` has `\n`, `\r`, `\t`, `\\` and `\-`, no
  classes or octal numbers. `wc` counts words between ASCII blanks; GNU's also splits at the byte 0xA0, which is part of
  letters such as `à` in UTF-8.
- Patterns, as text only: `glob_match(p, name)` tests one name against `*`, `?`, `[a-z]` and `[!x]`, none of which match `/` (a leading dot must be
  matched explicitly), and `brace_expand("{a,b}{1..3}")` gives every combination. Ranges are
  of whole numbers, without padding, and an unmatched brace leaves its text as it is.
- Paths, as text only: `shell_basename`, `shell_dirname`.

### Regular expressions

With `regex = true`, `grep` and `sed` take the syntax of RE2 and Go, from [uniform](../uniform/README.md#the-syntax), this repository's library for
it: `[a-z]`, `\d \w \s \b`, `* + ? {2,5}`, lazy with a `?` after, `(...)`, `(?P<name>...)`, `|`, `^ $` for the line, `(?i)`, `[[:alpha:]]`, `\pL`. In a
replacement, `$1`, `${1}`, `$name` and `${name}` are groups, `$0` is the whole match, and `$$` a dollar sign. (`sed` writes `\1` and `&` for those.)

- **No backreferences and no look-ahead or look-behind,** because the time is linear in the text, whatever the pattern. They're errors.
- **`\w`, `\d`, `\s` and `\b` are about ASCII,** as in `LC_ALL=C grep`. `\w` isn't `é`: write `[\pL\pN_]` for letters and digits of every script.
- **`\<` and `\>` are errors,** with a hint to write `\b`. In GNU's `grep` they're the edges of a word, and in RE2 the characters themselves, so such a
  pattern would match nothing and say nothing.
- **Text that isn't UTF-8** doesn't stop a search: its stray bytes match only `\C`.
- **What's wrong with a pattern** is in the error, in one line: ``bad regular expression `a(b`: missing closing )``. A stage with a bad one fails the pipeline.
- **How large a pattern may be:** 10,000 instructions, set by `shell_options.max_regex_instructions`, at most 100,000. A letter takes one, `\pL` about
  1,100, `x{100}` a hundred times what `x` does. Long patterns written by hand stay under 5,000, and a list of 1,400 words fits. Past it, or past uniform's other limits (256 KiB, 1000
  parentheses within each other, the memory and work of compiling), it's an error that says "too large", and nothing has been searched.
- **Patterns from someone else** are safe to compile, but they can be slow: the worst that fits takes 0.25 ms for each byte, so 4 minutes for one line of a
  megabyte, and a timeout stops a stage only between lines. The time grows with the size. For such patterns, set the limit to 500, which is
  enough for anything without `\pL`.
- **Speed:** 10 to 180 MB a second for ordinary patterns on an x64 desktop, with `-o`. Plain text (no `regex`) is faster: about 600 MB a second.

### This program's own input and output

`echo`, `prompt(question)`, `die(message, code)`, `is_terminal(.STDOUT)`, and `colored(text, .RED)`, which honours
`NO_COLOR`, `FORCE_COLOR` and `TERM=dumb`. For command-line arguments, use the stdlib's `Extensions/Args`.

## Examples

Each one runs with no arguments and cleans up after itself.

- `examples/log_grep.jai`: `grep | awk | sort | uniq -c | sort -rn | head` as Jai stages. On Unix it checks the
  result against the same pipeline built from the system's tools.
- `examples/own_commands.jai`: a command and a pipeline stage of your own. It only prints what it would run.

## Tests

`jacket test` and `jacket test --interp`. They cover:

- **Every platform, against a real process** (`tests/processes.jai`). `tests/helper/child.jai` is compiled along
  with the tests, in a workspace of its own, so no test starts a compiler, and run as the child: exit codes, arguments with quotes, backslashes, shell syntax, line
  breaks and non-ASCII text arriving byte for byte, 50 MiB through four processes and a Jai stage, 10 MB captures,
  stdin from text, files and NUL, `>`, `>>`, `2>&1`, `1>&2`, per-command, inherited and cleared environments, the working
  directory, PATH lookup, pipefail, a reader that stops early, timeouts, kills, concurrent jobs, and pipe ends not
  leaking into other children.
- **Failures** (`tests/failures.jai`): `/dev/full`, a folder as input, few descriptors (set in the test's own child), standard
  handles closed at the start, NULs, timeouts, descriptors given back, `exit_on_error`, `trace`, `die`, `prompt`, colours and
  signals, named pipes, and what's only catching up after a timeout. Before the last changes, the tests were checked with 133 mutations of the library on Linux, of which seven
  survive, and those changes with 29 of their own, of which one does: a signal handler that has a job's number in its hands just as the job is
  collected. Of the seven, three change nothing but speed at most: the child's signal mask, which was empty already, how `tail` clamps, and looking at a
  long line again. One matters only on macOS (SIGPIPE on a named pipe). The others need a moment that no test can choose: `errno` lost
  under `-interp` just after an interrupted read, a process that ends by itself while it's being killed, and a kill in the instant between
  someone's coming to a named pipe and the start of its program.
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
  Ctrl-C flag of `Extensions/Io`. Regular expressions are this repository's own [uniform](../uniform/README.md).

Children start with no blocked signals and SIGPIPE at its default. For this program's own writes to a pipe, a closed
reader is an EPIPE rather than this program dying: pump threads block SIGPIPE on Linux, where it goes to the writing
thread, and set `F_SETNOSIGPIPE` on those pipes on macOS, where it goes to the whole process.

On Windows, arguments are quoted with the rules the Microsoft C runtime uses to split them again. A `.bat` or `.cmd`
runs through `cmd.exe`, which re-parses the line, so arguments holding `%`, `"` or a line break are refused rather than
"escaped" (the BatBadBut class of bugs). Programs are found on PATH with PATHEXT, never in the current folder.

## Differences between platforms

Each of these has its own assertion per platform in `tests/processes.jai`.

| | Linux, macOS | Windows |
|---|---|---|
| A reader stops early (`yes \| head(1)`) | the writer dies of SIGPIPE, which counts as success for a stage before the last | no SIGPIPE: the write fails and the program picks its own exit code. When the reader is a Jai stage that returned before the end of its input, any exit code from what came before counts as success, even a failure of its own that happened to come later. When it's a process (`cmd("head", ...)`), nothing tells a broken pipe from another failure, so it counts as a failure: list the code in `ok_exit_codes`, or use the `head` stage. The output is kept either way |
| `kill(*job)` | SIGTERM to the group, so a program may clean up (`force`: SIGKILL); status `SIGNALED`, with `signal` set | every process in the job object ends at once, with no chance to clean up: Windows has no request to stop that works without a shared console; status `EXITED`, exit code 1 |
| Exit codes | low 8 bits | all 32 bits |
| A crash | status `SIGNALED`, with `signal` set | status `EXITED`, with the exception's code as `exit_code`; the error says "crashed with status 0xc0000005" |
| Environment names | case-sensitive | case-insensitive: the later `set_env` replaces the earlier one |
| `system_shell` | `/bin/sh -c` syntax | `cmd.exe` syntax, so scripts usually differ |
| Text from `output` | as written | as written, so a program writing `\r\n`, as most do there, has it between lines. `lines` and `read_line` take it off, on every platform |
| `.bat`, `.cmd` | not applicable | run through `cmd.exe`, with the refusals above |
| Program lookup | the execute bit | on PATH, the extension must be in PATHEXT, and may be left out of the name. A path to an existing file is run whatever its extension, and the system says if it isn't a program |

A relative program path given along with `c.dir` isn't read the same way everywhere, so use an absolute path in that case.

## What a bash user will still miss

- No interactive shell or job control (`fg`, `bg`, Ctrl-Z).
- No `<(...)` process substitution, no here-doc syntax (use `from_text` with a `#string`), and no aliases or functions
  sourced from other files.
- No `trap`: use `defer`. `defer` doesn't run when a signal ends the program, nor after `exit_on_error` or `die`. For
  Ctrl-C, see [Killing and timeouts](#killing-and-timeouts).
- Locale-aware `sort`: only byte order (`LC_ALL=C`). `sort -k`, `sort -t`, `cut -c`, `grep -o`, `grep -A/-B/-C`,
  `sed` beyond `s///`, and `awk` beyond `field(line, n)`.
- `exit_on_error` is process-wide and ends the program. It isn't scoped like `set -e` in a subshell.
- Startup time: `-interp` compiles the script on every run. Build natively for scripts that run often.

## Breaking changes

**Changed after 0.1.0:** it's a smaller library, built around `cmd()`, and most programs written for 0.1.0 have to change. No outside users were known,
so there's no transition.

- **Everything that reads or changes files, this program's folder or environment, or the clock is gone,** the guarded `rm`
  included. [What to use instead](#what-to-use-instead) has a replacement for each.
- `script_start` and the launcher for scripts, `jai-script`, are gone: they existed to start `jaic`, and nothing here starts a compiler.
- A Jai stage whose read or write failed fails the pipeline; before, that was a success. An error a stage returns is
  reported even if its reader had gone.
- `output` leaves a `\r` at the end that isn't part of a `\r\n`, as a shell does.
- `Shell_Status` has `UNKNOWN`, and with SIGCHLD ignored nothing starts.
- `shell_options.exit_on_error` doesn't end the program for a job that `close` killed.
- `start` gives an error when nothing could be started, rather than a job that `wait` reports on.
- `sort -n` compares exactly. `glob_match`'s `*`, `?` and `[...]` don't match `/`, as its comment always said.
- `grep` and `sed` with `regex = true` use uniform (RE2's rules) and not Jacket's `Extensions/Regex` (Rust's). Over 420,000 random patterns and texts,
  the matches and replacements were the same except for these:
  - `\w`, `\d`, `\s`, `\b` and their opposites are about ASCII. They took letters, digits and spaces of every script.
  - In a class, `--`, `&&` and `[` are themselves: no `[a-z&&[^b]]` and no class within a class.
  - In text that isn't UTF-8, `.` and classes such as `[^a]` also take a surrogate and a character written with too many bytes.
  - Refused now: `(?x)`, `(?-u)`, `a**`, `a{2}{3}`, `\u00e9` (write `\x{e9}`), long names such as `\p{Alphabetic}` and `\p{Uppercase_Letter}` (write `\pL`,
    `\p{Lu}`), counts over 1000, `\<` and `\>`. Accepted now: `\Q...\E`, `\C`, `\101`, a `{` that begins no count. `\b{start}` is a `\b` and then the text.
  - It takes 4 to 12 times as long.
  - The error says what's wrong with the pattern.
- A child's stderr is this program's, with no pipe in between. An error message no longer has the end of stderr unless
  `c.stderr = CAPTURE`.
- `start` and `timeout_ms` put commands in a process group of their own, and take away a terminal as stdin; see
  [Killing and timeouts](#killing-and-timeouts). `Shell_Status` has `NEEDS_TERMINAL`, and `Shell_Result` has `stderr`.
- On Windows, a writer before a Jai stage that stopped reading early succeeds whatever its exit code.

## License

MIT, like the rest of this repository. All code here is new. Error and option behaviour is modelled on the tools
above, but no code is taken from them. A program that uses it also holds uniform, most of which is translated
from RE2: MIT and BSD-3-Clause, with two smaller notices, which the program has to carry ([uniform's license section](../uniform/README.md#license)).
