# Probes for the official Jai compiler

This folder is a set of small test programs ("probes") from [jai-libs](https://github.com/PowerUser64/jai-libs). The
project is built with Jacket, an independent Jai compiler, and can't run the official one. Each probe asks one question
about how the official compiler behaves: whether a feature exists, how arguments arrive, whether a failed build stops
the whole compile. The questions come from `docs/OFFICIAL_JAI_COMPATIBILITY.md` (its UNKNOWN entries) and
`docs/BUILD_PLAN.md` (what a build without Jacket's `-interp` would rely on), plus patterns the repository uses a lot.

**Everything here is the project's own code.** Nothing in it was copied from the official compiler, its standard
library or its documentation, and running it never needs you to show any of those.

## Run it

From inside this folder:

```sh
jai run_all.jai                # every probe (use the path of your compiler binary if it isn't "jai")
jai run_all.jai - verbose      # the same, plus the compiler's messages for probes that failed to compile
jai run_all.jai - note_text    # only the probes named (several names, and "verbose", can be combined)
```

The driver does all its work at compile time (`#run`) and writes no executable of its own. For each probe it starts
the running compiler again (`get_path_of_running_executable()`) as
`<compiler> <id>.jai -output_path .out/<id> -exe <id> [extra arguments]`, so one probe failing doesn't stop the rest,
then runs the executable if one was written. `-verbose` is accepted as well as `verbose`.

To run one probe by hand instead, from this folder:

```sh
jai <id>.jai                                   # most probes
jai ctcl_contents.jai - alpha beta             # also dash_args and ct_args_run
jai module_parameters.jai -import_dir helpers/modules
```

then run the executable it writes, if any. A probe prints its line either while compiling or when its program runs.

## What the report looks like

```
=== jai-libs official probes: 46 of 46 probes, host OS=LINUX CPU=X64 ===
INFO ws_fail_exit: metaprogram saw broken=FAILED good=NONE (the answer is the compile exit code) [compile 1, exe no, run -]
PASS note_text [compile 0, exe yes, run 0]
...
=== 38 PASS, 0 FAIL, 8 INFO, 0 NOLINE in 26 s ===
```

Each line is the probe's own line, `PASS <id>`, `FAIL <id>: <reason>` or `INFO <id>: <value>`, then the compiler's exit
code, whether an executable was written, and the program's exit code. If the program prints a line, it replaces the one
printed while compiling. `NOLINE <id>` means the probe printed nothing, usually because it didn't compile: that is an
answer too (the feature is missing or spelled differently). In normal mode the report contains nothing from the
compiler's output except the probes' own lines. Probes print no local paths: where a value is a path, only its file name
is shown.

## What to paste back

The report, from the first `===` line to the last. Add the compiler version and platform if you're happy to share them.
If you used `- verbose`, the compiler's messages appear between `--- compiler messages for <id> ---` lines: they may
quote the standard library or show paths, so **redact anything you aren't sure about** (lines of library source, paths
inside your Jai installation) with `[REDACTED]`, or leave them out. Never paste standard-library source or
documentation; the probes are designed so that it's never needed.

## Where it writes

Only inside this folder: `.out/<id>/` (executables, workspace outputs, small scratch files) and, when a probe is built
by hand, the executable beside it. No probe uses the network. `run_command_run` starts `sh -c "echo probe-ok"`
(`cmd /c echo probe-ok` on Windows); `buildcpp` runs the system C compiler on a one-line C file; `ct_limit` and the
driver start the running compiler again. Delete `.out/` to clean up.

## The probes, and what Jacket gives

Jacket 0.45.0 on Linux x64, 2026-12-10, `jaic run_all.jai` (Jacket's binary is called `jaic`). The "Official" column
is for your results.

Exit codes are the compiler's unless noted. "Args" are the extra arguments when run alone.

### Questions the compatibility page leaves UNKNOWN

| Probe | Asks | Args | Jacket | Official |
| --- | --- | --- | --- | --- |
| `ws_fail_exit` | A metaprogram builds a broken workspace and a good one and handles the failure. Does the whole compile still exit non-zero? **The answer is the compile exit code.** | | `INFO ... broken=FAILED good=NONE`, compile 1 | |
| `ctcl_contents` | What `get_build_options().compile_time_command_line` holds: just the words after `-`, or also the file name and `-`? | `- alpha beta` | `INFO ctcl_contents: count=2 [alpha\|beta]` | |
| `system_library_link_always` | Is `#system_library,link_always "m"` accepted and callable (the repository's spelling, 72 lines)? | | PASS | |
| `string_cr` | Is `#string,cr` accepted, and what does it do to line endings? | | `INFO string_cr: plain="ab\ncd\n" cr="ab\r\ncd\r\n"` | |
| `note_text` | Does a note like `@Param(name=Gain,min=-60,max=24,unit=%)` come back unchanged through `type_info`? | | PASS | |
| `env_getenv` | Does our own `#foreign` `getenv` work at run time and agree with `POSIX.getenv`? (Windows: reports only a length.) | | PASS | |
| `env_getenv_run` | The same `#foreign` `getenv` inside `#run`. | | PASS | |
| `ct_args_run` | What `get_command_line_arguments()` returns inside `#run` (file names only). | `- alpha beta` | `INFO ct_args_run: count=0 []` | |
| `ct_limit` | Is compile-time execution limited? Compiles, with a child compiler, a `#run` loop of up to 2e9 steps that stops itself at 30 s and records progress; reports the child's exit and the last progress. | | `INFO ct_limit: child compile exit 1, after about 19 s; progress file: 1000000000` (Jacket's budget is 10^9 steps per `#run`) | |
| `jai_lexer_fields` | Does `Jai_Lexer` have the names build.jai reads (`Lexer`, `set_input_from_string`, `peek_next_token`, `eat_token`, `.IDENT`/`.STRING`/`.END_OF_INPUT`, `ident_value.name`, `string_value`, `reported_error`)? | | PASS | |
| `curl_module` | Is there a module named `Curl`? (Only imports it.) | | PASS | |
| `is_cross_compiling` | Does `IS_CROSS_COMPILING` exist, and its value in a normal build. | | `INFO is_cross_compiling: false` | |

### What the build plan depends on

| Probe | Asks | Args | Jacket | Official |
| --- | --- | --- | --- | --- |
| `dash_args` | Do the words after a lone `-` reach the metaprogram, read as BUILD_PLAN.md reads them? | `- alpha beta` | PASS | |
| `exe_path_run` | In `#run`, the file name of `get_path_of_running_executable()` (expected: the compiler). | | `INFO exe_path_run: file name "jaic"` | |
| `do_output_false` | Does `set_build_options_dc(.{do_output = false})` stop the executable? Expect `PASS` with `exe no`; a written executable prints FAIL. | | PASS, exe no | |
| `ws_build` | `compiler_create_workspace`, `set_build_options`, `compiler_begin_intercept`, `add_build_file`, a message loop to `Message_Complete.error_code == .NONE`, and the executable in `output_path`. | | PASS | |
| `ws_no_output` | A workspace with `output_type = .NO_OUTPUT` type-checks. | | PASS | |
| `test_discovery` | Collect `@test` procedures from `Message_Typechecked.procedure_headers[i].expression.notes`, add a `main` with `add_build_string` at `.TYPECHECKED_ALL_WE_CAN`, build and run it. | | PASS | |
| `copy_fields` | `copy_commonly_propagated_fields(from, *to)` exists and runs. | | PASS | |
| `buildcpp` | `BuildCpp.build_cpp_static_lib` builds a one-function C file at `#run` (needs a C compiler; a FAIL that compiled means the module is there but the build failed). | | PASS | |
| `library_system_link_always` | `#library,system,link_always "m"` callable at run time and from `#run`. | | PASS | |
| `add_context` | `#add_context` adds a context field. | | PASS | |
| `module_parameters` | `#module_parameters` with a module imported by name with arguments. | `-import_dir helpers/modules` | PASS | |
| `foreign_libc_run` | `#run` calls `strlen` through a `#foreign` declaration. | | PASS | |
| `run_command_run` | `Process.run_command` in `#run` with `working_directory`, `capture_and_return_output`, `timeout_ms`, and its four results. | | PASS | |
| `write_file_run` | `write_entire_file`, `read_entire_file`, `file_delete` in `#run`. | | PASS | |
| `stdlib_modules` | Which of 17 standard modules the repository imports are missing (each imported alone in a workspace; lists failures). | | PASS | |

### Patterns the repository uses a lot

| Probe | Asks | Args | Jacket | Official |
| --- | --- | --- | --- | --- |
| `os_cpu` | `OS`, `CPU`, and which `#if OS == ...` branch is taken. | | `INFO os_cpu: OS=LINUX CPU=X64 branch=linux` | |
| `load_relative` | `#load` of a path relative to the loading file. | | PASS | |
| `import_file` | `#import,file` relative to the importing file. | | PASS | |
| `import_dir` | `#import,dir` relative to the importing file. | | PASS | |
| `insert_code` | `#insert` of a `Code` argument in a `#expand` macro, `#insert #run tprint(...)`, `#insert #run -> string {...}`. | | PASS | |
| `caller_location` | `loc := #caller_location` gives the caller's line and file. | | PASS | |
| `bake_arguments` | `#bake_arguments add(b = 5)`. | | PASS | |
| `context_comma_comma` | `copy_string(x,, temp)` and `tprint(...,, allocator = temp)`. | | PASS | |
| `type_distinct` | `#type,distinct` with casts. | | PASS | |
| `type_info_members` | `type_info(T).members` names, offsets, types. | | PASS | |
| `c_call_callback` | A `#c_call` procedure passed to C's `qsort`. | | PASS | |
| `atomics_add_cas` | `Atomics`: `atomic_add`, `compare_and_swap`. | | PASS | |
| `atomics_load_store` | `Atomics`: `atomic_load`, `atomic_store`. | | PASS | |
| `atomics_read_write` | `Atomics`: `atomic_read`, `atomic_write`. | | PASS | |
| `atomics_exchange` | `Atomics`: `atomic_exchange`. | | PASS | |
| `file_mkdir_recursive` | `make_directory_if_it_does_not_exist(..., recursive = true)`. | | PASS | |
| `file_read_log_errors` | `read_entire_file(..., log_errors = false)` on a missing file. | | PASS | |
| `file_open_for_writing` | `file_open(..., for_writing = true)`, `file_write`, `file_close`. | | PASS | |
| `file_visit_names` | `visit_files(..., visit_directories = true, follow_directory_symlinks = false)`, `File_Visit_Info.short_name`, `.is_directory`. | | PASS | |

Jacket's totals: 38 PASS, 0 FAIL, 8 INFO, 0 NOLINE; the driver itself exits 0.

## Reading the results

- A probe that prints `NOLINE` with a non-zero compile exit didn't compile. With `- verbose`, the message usually says
  which name or directive was not found; a short description in your own words is enough.
- `ws_fail_exit`, `ct_limit` and `stdlib_modules` build other programs. On Jacket any failed workspace makes the whole
  compile exit 1, so `stdlib_modules` exits 1 there if a module is missing; read its line, not the exit code.
- The driver itself uses only `Basic`, `Compiler`, `Process`, `System`, `File` and `File_Utilities`, a `#run`, and the
  flags `-output_path` and `-exe`. If the driver doesn't compile, run the probes by hand as above.

## Files

- `run_all.jai`: the driver.
- `<id>.jai`: one probe each; the comment at the top says what it asks and why.
- `helpers/`: files that some probes load, import or build (`load_relative`, `import_file`, `import_dir`,
  `module_parameters`, `ws_build`, `test_discovery`).
- `.gitattributes` keeps `.jai` files LF (the `string_cr` probe compares bytes); `.gitignore` ignores `.out/` and
  executables.
