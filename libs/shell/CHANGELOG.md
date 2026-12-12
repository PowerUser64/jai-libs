# Changes to shell

## 0.2.0

It's a smaller library, built around `cmd()`, and most programs written for 0.1.0 have to change.

- **Everything that reads or changes files, this program's working folder or environment, or the clock is gone,** the guarded `rm`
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
  [Killing and timeouts](README.md#killing-and-timeouts). `Shell_Status` has `NEEDS_TERMINAL`, and `Shell_Result` has `stderr`.
- On Windows, a writer before a Jai stage that stopped reading early succeeds whatever its exit code.

### What to use instead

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
| `rm` | `file_delete`, and `delete_directory` for an empty folder (File) | `cmd("rm", "-r", path)`. The guarded `rm` is gone, and a check on a path's text isn't a guard: see [Commands of your own](README.md#commands-of-your-own) |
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
