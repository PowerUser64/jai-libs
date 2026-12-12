# Probes for the official Jai compiler

This folder is a set of small test programs ("probes") from [jai-libs](https://github.com/PowerUser64/jai-libs). The
project is built with Jacket, an independent Jai compiler, and can't run the official one. Each probe asks one question
about how the official compiler behaves: whether a feature exists, how arguments arrive, whether a failed build stops
the whole compile. The questions come from `docs/OFFICIAL_JAI_COMPATIBILITY.md` (its UNKNOWN entries),
`docs/BUILD_PLAN.md` (what a build without Jacket's `-interp` would rely on), patterns the repository uses a lot, and
(round 2) a list of claimed differences between the two compilers that another project reported, (round 3)
the compiler messages a metaprogram import check would rely on, and (round 4) more system-library names and the
keyword arguments the repository passes to standard-library procedures, (round 5) what the build rewrite still relies
on, and (round 6) output before `exit`, what some library modules rely on, what a build that starts no compiler relies on, (round 7) what round 6 left open, (rounds 8 and 9) comparisons with a NaN, (round 10) the new build, and (round 11) comparisons with a NaN in each place, how exact Math is, joined enum members, what the ORM relies on, and the new build's test runner.

**Everything here is the project's own code.** Nothing in it was copied from the official compiler, its standard
library or its documentation, and running it never needs you to show any of those.

## Run it

From inside this folder:

```sh
jai run_all.jai                # every probe (use the path of your compiler binary if it isn't "jai")
jai run_all.jai - verbose      # the same, plus the compiler's messages for probes that failed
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
                                               # also diff_module_params_if_jacket_form and _official_form
```

then run the executable it writes, if any. A probe prints its line either while compiling or when its program runs.

## What the report looks like

```
=== jai-libs official probes: 209 of 209 probes, host OS=LINUX CPU=X64 ===
INFO ws_fail_exit: metaprogram saw broken=FAILED good=NONE (the answer is the compile exit code) [compile 1, exe no, run -]
PASS note_text [compile 0, exe yes, run 0]
...
=== 161 PASS, 1 FAIL, 22 INFO, 16 NOLINE in 57 s ===
```

Each line is the probe's own line, `PASS <id>`, `FAIL <id>: <reason>` or `INFO <id>: <value>`, then the compiler's exit
code, whether an executable was written, and the program's exit code (or `signal N`, or `timeout`).

- **One of a probe's lines is its verdict:** a FAIL if it printed one, else a PASS, else its last INFO, wherever that stands. The others follow, as `    said: ...`, with all that its program printed.
  Many programs print a provisional `FAIL <id>: the program stopped before reporting` or `FAIL <id>: stopped during <step>` first. It counts only if no answer comes
  after it, so it's what you see if the program dies on the way. Until round 10 the last line counted, and `run_parallel`'s INFO lines hid its FAIL. The line
  `driver check: ok` says that the driver tried this rule on itself.
- `FAIL <id>: the program printed its line, and then ended badly` comes from the driver, when a program was ended by a signal or by its time limit after its line.
- `FAIL <id>: the program ended (N) without printing its line` comes from the driver, when a program exits non-zero
  and printed none of its lines.
- `NOLINE <id>` means the probe printed nothing, usually because it didn't compile: that is an answer too (the feature
  is missing or spelled differently).
- Probes ending in `_reject` expect a compile error that carries our own message; the driver adds whether that message
  (`PROBE_SENTINEL_<id>`, which the source spells in two pieces) appears in the compiler's output.

In normal mode the report contains nothing from the compiler's output except the probes' own lines. Probes print no
local paths: where a value is a path, only its file name is shown.

## What to paste back

The report, from the first `===` line to the last. Add the compiler version and platform if you're happy to share them.
If you used `- verbose`, the compiler's messages appear between `--- compiler messages for <id> ---` lines: they may
quote the standard library or show paths, so **redact anything you aren't sure about** (lines of library source, paths
inside your Jai installation) with `[REDACTED]`, or leave them out. Never paste standard-library source or
documentation; the probes are designed so that it's never needed.

## Where it writes

Only inside this folder: `.out/<id>/` (executables, workspace outputs, small scratch files) and, when a probe is built
by hand, the executable beside it. No probe uses the network. Some start other programs:

- `run_command_run` starts `sh -c "echo probe-ok"` (`cmd /c echo probe-ok` on Windows);
- `buildcpp` runs the system C compiler on a one-line C file;
- `ct_limit`, `run_exit_3`, `run_exit_after_output`, `exit_*`, `library_no_dll`, the `meta_*` probes and the driver start the running
  compiler again; `library_no_dll` also runs the system C compiler, and the `meta_*` probes the prototype's test programs;
- `run_timeout`, `run_signal`, `run_large_output`, `run_setenv`, `run_exit_after_output`, `exit_program_print` and
  `static_if_two_names` start `sh` with a short command
  (`sleep`, `awk`, `echo`; `run_signal`'s shell ends itself with signal 9).

Delete `.out/` to clean up.

## Results

Jacket: 0.45.0 on Linux x64, 2026-12-11, `jaic run_all.jai` (Jacket's binary is called `jaic`), in a sandbox. Round 6's
kit (209 probes) on Jacket: 165 PASS, 1 FAIL, 26 INFO, 17 NOLINE. Round 7 adds 17, changes `ws_nested` and `ws_memory`, and sends only those 19: see its table. The FAIL is `exported_data_symbol` (see round 6). Ten NOLINE are claimed-difference "Jacket forms" that
Jacket itself rejects (see that table); four are `libiconv`, which this machine doesn't have (glibc has iconv in libc);
one is `kw_copy_string_allocator` (see round 4), one is `import_in_procedure` (see round 6), and one is `ws_child_exit` (see round 6).

Official: round 2 report, 2026-12-10, linux-x64, beta 0.3.002 (the version comes from round 1; round 2 withheld the
version line). All 113 probes, run unmodified (the report's integrity check lists every file as matching): 75 PASS,
1 FAIL, 14 INFO, 23 NOLINE, driver exit 0. Quoted text after a result is the compiler's error message (never
standard-library lines). Round 1 (46 probes, no integrity check) agreed with round 2 on every probe that didn't change;
`jai_lexer_fields` changed between rounds (round 1: exit 1 with no line; round 2's version names the step).

Round 4b report, 2026-12-10, linux-x64, integrity check passed. Its version line is blank, so it doesn't say
which beta ran. All 169 probes: 120 PASS, 1 FAIL, 19 INFO, 29 NOLINE, driver exit 0. The 113 probes of round 2 and the
116 of round 3 gave the same answers again; only `ct_limit`'s timing moved (230 to 250 million loop iterations in 30 to
31 s). So the tables headed "Official beta 0.3.002" below hold for round 4b too. (Round 4 was the same kit with an older
prompt; no report came back.)

Round 5 report, 2026-12-11, linux-x64, integrity check passed, version line blank again. All 189 probes: 137 PASS,
2 FAIL, 20 INFO, 30 NOLINE, driver exit 0. The 169 probes of round 4b gave the same answers, and the build prototype
matched its expected output again.

Round 6 report, 2026-12-11, linux-x64, integrity check passed, version line blank again. All 209 probes: 144 PASS, 6 FAIL, 24 INFO,
35 NOLINE, driver exit 0. No answer of round 5's 189 probes changed, and the build prototype matched again.

"Args" are the extra arguments when run alone.

### Questions the compatibility page left UNKNOWN (round 1)

| Probe | Asks | Args | Jacket 0.45.0 | Official beta 0.3.002 |
| --- | --- | --- | --- | --- |
| `ws_fail_exit` | A metaprogram builds a broken workspace and a good one and handles the failure. Does the whole compile still exit non-zero? **The answer is the compile exit code.** |  | INFO: broken=FAILED good=NONE, **compile exit 1** | INFO: broken=FAILED good=NONE, **compile exit 1**; the probe's own executable was still written and ran |
| `ctcl_contents` | What `get_build_options().compile_time_command_line` holds: just the words after `-`, or also the file name and `-`? | `- alpha beta` | INFO: count=2 [alpha\|beta] | INFO: count=2 [alpha\|beta] |
| `system_library_link_always` | `#system_library,link_always "m"` accepted and callable (the repository's spelling, 72 lines)? |  | PASS | didn't compile (exit 1): "m: Dynamic library load failed ... m: cannot open shared object file" |
| `string_cr` | Is `#string,cr` accepted, and what does it do to line endings? |  | INFO: plain="ab\ncd\n" cr="ab\r\ncd\r\n" | INFO: plain="ab\ncd\n" cr="ab\r\ncd\r\n" |
| `note_text` | Does a note like `@Param(name=Gain,min=-60,max=24,unit=%)` come back unchanged through `type_info`? |  | PASS | PASS |
| `env_getenv` | Our own `#foreign` `getenv` at run time, compared with `POSIX.getenv`. |  | PASS | PASS |
| `env_getenv_run` | The same `#foreign` `getenv` inside `#run`. |  | PASS | PASS |
| `ct_args_run` | What `get_command_line_arguments()` returns inside `#run` (file names only). | `- alpha beta` | INFO: count=0 [] | INFO: count=0 [] |
| `ct_limit` | Is compile-time execution limited? A child compiler runs a `#run` loop of up to 2e9 steps that stops itself at 30 s and records progress. |  | INFO: child compile exit 1 after about 19 s; progress 1000000000 (stopped by Jacket's 10^9-step budget) | INFO: child compile exit 0 after about 31 s; progress "250000000 done time 30" (stopped itself at 30 s) |
| `jai_lexer_fields` | Does `Jai_Lexer` have the names build.jai reads? Prints a FAIL line naming each step before running it (round 2). |  | PASS | FAIL: stopped during eat_token after the string and the semicolon (program exit 1) |
| `curl_module` | Is there a module named `Curl`? (Only imports it.) |  | PASS | didn't compile (exit 1): "Dynamic library load failed ... libssl.so.1.1: cannot open shared object file", inside the module |
| `is_cross_compiling` | Does `IS_CROSS_COMPILING` exist, and its value in a normal build. |  | INFO: false | INFO: false |

### What the build plan depends on (round 1)

| Probe | Asks | Args | Jacket 0.45.0 | Official beta 0.3.002 |
| --- | --- | --- | --- | --- |
| `dash_args` | Do the words after a lone `-` reach the metaprogram, read as BUILD_PLAN.md reads them? | `- alpha beta` | PASS | PASS |
| `exe_path_run` | In `#run`, the file name of `get_path_of_running_executable()`. |  | INFO: file name "jaic" | INFO: file name "jai-linux" |
| `do_output_false` | Does `set_build_options_dc(.{do_output = false})` stop the executable? Expect PASS with no executable. |  | PASS (no executable) | PASS (no executable) |
| `ws_build` | Workspace: create, `set_build_options`, intercept, `add_build_file`, message loop to `Message_Complete.error_code == .NONE`, executable in `output_path`. |  | PASS | PASS |
| `ws_no_output` | A workspace with `output_type = .NO_OUTPUT` type-checks. |  | PASS | PASS |
| `test_discovery` | Collect `@test` procedures from `Message_Typechecked`, add a `main` with `add_build_string` at `.TYPECHECKED_ALL_WE_CAN`, build and run it. |  | PASS | PASS |
| `copy_fields` | `copy_commonly_propagated_fields(from, *to)` exists and runs. |  | PASS | PASS |
| `buildcpp` | `BuildCpp.build_cpp_static_lib` builds a one-function C file at `#run` (needs a C compiler). |  | PASS | PASS |
| `library_system_link_always` | `#library,system,link_always "m"` callable at run time and from `#run`. |  | PASS | didn't compile (exit 1): "m: Dynamic library load failed ... m: cannot open shared object file" |
| `add_context` | `#add_context` adds a context field. |  | PASS | PASS |
| `module_parameters` | `#module_parameters` on a module imported by name with arguments. | `-import_dir helpers/modules` | PASS | PASS |
| `foreign_libc_run` | `#run` calls `strlen` through `#foreign`. |  | PASS | PASS |
| `run_command_run` | `Process.run_command` in `#run` with `working_directory`, `capture_and_return_output`, `timeout_ms`, and its four results. |  | PASS | PASS |
| `write_file_run` | `write_entire_file`, `read_entire_file`, `file_delete` in `#run`. |  | PASS | PASS |
| `stdlib_modules` | Which of 17 standard modules the repository imports fail to import (each alone in a workspace)? |  | PASS | PASS |

### Patterns the repository uses a lot (round 1)

| Probe | Asks | Args | Jacket 0.45.0 | Official beta 0.3.002 |
| --- | --- | --- | --- | --- |
| `os_cpu` | `OS`, `CPU`, and which `#if OS == ...` branch is taken. |  | INFO: OS=LINUX CPU=X64 branch=linux | INFO: OS=LINUX CPU=X64 branch=linux |
| `load_relative` | `#load` of a path relative to the loading file. |  | PASS | PASS |
| `import_file` | `#import,file` relative to the importing file. |  | PASS | PASS |
| `import_dir` | `#import,dir` relative to the importing file. |  | PASS | PASS |
| `insert_code` | `#insert` of a `Code` argument in a `#expand` macro, `#insert #run tprint(...)`, `#insert #run -> string {...}`. |  | PASS | PASS |
| `caller_location` | `loc := #caller_location` gives the caller's line and file. |  | PASS | PASS |
| `bake_arguments` | `#bake_arguments add(b = 5)`. |  | PASS | PASS |
| `context_comma_comma` | `copy_string(x,, temp)` and `tprint(...,, allocator = temp)`. |  | PASS | PASS |
| `type_distinct` | `#type,distinct` with casts. |  | PASS | PASS |
| `type_info_members` | `type_info(T).members` names, offsets, types. |  | PASS | PASS |
| `c_call_callback` | A `#c_call` procedure passed to C's `qsort`. |  | PASS | PASS |
| `atomics_add_cas` | `Atomics`: `atomic_add`, `compare_and_swap`. |  | PASS | PASS |
| `atomics_load_store` | `Atomics`: `atomic_load`, `atomic_store`. |  | PASS | PASS |
| `atomics_read_write` | `Atomics`: `atomic_read`, `atomic_write`. |  | PASS | PASS |
| `atomics_exchange` | `Atomics`: `atomic_exchange`. |  | PASS | PASS |
| `file_mkdir_recursive` | `make_directory_if_it_does_not_exist(..., recursive = true)`. |  | PASS | PASS |
| `file_read_log_errors` | `read_entire_file(..., log_errors = false)` on a missing file. |  | PASS | PASS |
| `file_open_for_writing` | `file_open(..., for_writing = true)`, `file_write`, `file_close`. |  | PASS | PASS |
| `file_visit_names` | `visit_files(..., visit_directories = true, follow_directory_symlinks = false)`, `short_name`, `is_directory`. |  | PASS | PASS |

### Round 2: Jai_Lexer, one name at a time

Round 1's `jai_lexer_fields` compiled on the official compiler but its program exited 1 without a line. Each of these
asks about one name, and prints a FAIL line naming its step before the step runs. Result: every name exists and gives
the same answers on both compilers (type value 256 is `.IDENT`: both inputs to `lexer_peek` and `lexer_eat` are
identifiers). The one difference: on the official compiler `jai_lexer_fields`'s program stops in the step that eats
the string and the semicolon of `#import "Basic";`; Jacket finishes.

| Probe | Asks | Args | Jacket 0.45.0 | Official beta 0.3.002 |
| --- | --- | --- | --- | --- |
| `lexer_import` | Does `#import "Jai_Lexer"` work? |  | PASS | PASS |
| `lexer_type` | Can a program declare a `Lexer`? |  | PASS | PASS |
| `lexer_set_input` | `set_input_from_string(*lexer, text)`. |  | PASS | PASS |
| `lexer_peek` | `peek_next_token(*lexer)` returns, with a `.type` (value printed). |  | INFO: returned, type value 256 | INFO: returned, type value 256 |
| `lexer_eat` | `eat_token(*lexer)` moves to the next token (type values printed). |  | INFO: returned, type values 256 then 256 | INFO: returned, type values 256 then 256 |
| `lexer_token_ident` | An identifier's type is `.IDENT`. |  | PASS | PASS |
| `lexer_token_string` | A string literal's type is `.STRING`. |  | PASS | PASS |
| `lexer_token_end` | The end of input is `.END_OF_INPUT`. |  | PASS | PASS |
| `lexer_token_hash` | A `#` token's type is `cast(Token_Type) #char "#"`, as build.jai assumes. |  | PASS | PASS |
| `lexer_ident_value` | `token.ident_value.name` holds an identifier's text. |  | PASS | PASS |
| `lexer_string_value` | `token.string_value` holds a string's text without quotes. |  | PASS | PASS |
| `lexer_reported_error` | `lexer.reported_error` exists and is false after valid text. |  | PASS | PASS |

### Round 2: library names and link_always (Linux only)

Round 1's two `link_always` probes, both naming the library `"m"`, failed on the official compiler with
"m: Dynamic library load failed ... cannot open shared object file". These separate the library's name from the
directive and its `link_always` flag. Each calls `cos` from libm at run time; other systems print INFO and skip.
Result: every form works with `"libm"`, with or without `link_always`, at run time and from `#run`; every form with a
bare `"m"` fails on the official compiler, which loads the library at compile time by that name.

| Probe | Asks | Args | Jacket 0.45.0 | Official beta 0.3.002 |
| --- | --- | --- | --- | --- |
| `link_lib_system_m` | `#library,system "m"` |  | PASS | didn't compile (exit 1): "m: Dynamic library load failed ... m: cannot open shared object file" |
| `link_lib_system_libm` | `#library,system "libm"` |  | PASS | PASS |
| `link_lib_system_always_libm` | `#library,system,link_always "libm"` (raylib-jai's spelling) |  | PASS | PASS |
| `link_lib_system_always_libm_run` | `#library,system,link_always "libm"`, called at run time and from `#run` |  | PASS | PASS |
| `link_sys_lib_m` | `#system_library "m"` |  | PASS | didn't compile (exit 1): "m: Dynamic library load failed ... m: cannot open shared object file" |
| `link_sys_lib_libm` | `#system_library "libm"` |  | PASS | PASS |
| `link_sys_lib_always_libm` | `#system_library,link_always "libm"` |  | PASS | PASS |

### Round 2: claimed differences

Another project reported these differences between Jacket and the official compiler (beta 0.3.001); we don't know
which are accurate. Each claim has a pair of probes: `_jacket_form` uses the form the list says Jacket accepts, and
`_official_form` the form it says the official compiler wants. A probe that compiles prints PASS with a value it
computed, so a PASS also shows the code ran correctly; a compile failure is the answer. On Jacket several "Jacket
forms" don't compile: on those points the list is wrong about Jacket 0.45.0.

Verdicts (Jacket 0.45.0 and official beta 0.3.002):

- **Real differences** (the Jacket form compiles on Jacket only): 1.1 `#assert(expr, "msg")`, 2.1 `return f();`
  forwarding several values, 4.1 `..Any` on a Jai-bodied `#c_call` (`#foreign` with `..Any` works on both), 5.1 `#align`
  on a procedure-typed field, 5.2 and 13.2 `#scope_file` inside `#expand` and `for_expansion`, 9.1 `#module_parameters`
  inside `#if`, 13.3 `NewArray(..., initialized = false)`.
- **Not differences: both reject** the "Jacket form": 3.1 and 3.2 (`#modify` returning only a string), 4.1 spread into a
  `#c_call`, 6.1, 6.2, 7.1, 7.2 `*state`, 8.1 constant from a variable, 11.1 `abs` and `exp` without `Math`.
- **Wrong: both accept:** 1.2 (`#assert` with a message at module level), 11.1 `max` and `clamp` without `Math` (they
  come with `Basic`). `#elsewhere` data (8.1) works on both.
- For every pair, the official form works on both.

| Item | Claim | Probes | Jacket 0.45.0 | Official beta 0.3.002 |
| --- | --- | --- | --- | --- |
| 1.1 | `#assert(expr, "msg")` works on Jacket; the official compiler wants `#assert expr "msg"`. (Both inside a procedure.) | `diff_assert_parens_jacket_form`<br>`diff_assert_parens_official_form` | PASS: size_of(u32)=4<br>PASS: size_of(u32)=4 | didn't compile (exit 1): "Comma-separated expressions in an impermissible place."<br>PASS: size_of(u32)=4 |
| 1.2 | An `#assert` with a message isn't allowed at module level on the official compiler, only in procedure bodies. | `diff_assert_message_jacket_form`<br>`diff_assert_message_official_form` | PASS: module-level #assert with a message compiled; size_of(u16)=2<br>PASS: #assert with a message in a procedure compiled; size_of(u16)=2 | PASS: module-level #assert with a message compiled; size_of(u16)=2<br>PASS: #assert with a message in a procedure compiled; size_of(u16)=2 |
| 2.1 | `return f();` doesn't forward several return values on the official compiler. | `diff_return_forward_jacket_form`<br>`diff_return_forward_official_form` | PASS: forwarded 7 and "seven"<br>PASS: returned 7 and "seven" | didn't compile (exit 1): "Not enough return values: Wanted 2, got 1."<br>PASS: returned 7 and "seven" |
| 3.1 | For one return value, the official `#modify` must return `false, msg` / `true`; Jacket also takes just the message. The `_reject` probes call with a string and report whether our message reaches the compiler output. | `diff_modify_single_jacket_form`<br>`diff_modify_single_official_form`<br>`diff_modify_single_jacket_form_reject`<br>`diff_modify_single_official_form_reject` | didn't compile (exit 1)<br>PASS: twice(21)=42<br>INFO: the string call was rejected (our #modify message in the compiler output: no) (compile exit 1)<br>INFO: the string call was rejected (our #modify message in the compiler output: yes) (compile exit 1) | didn't compile (exit 1): "Type mismatch. Type wanted: bool; type given: string."<br>PASS: twice(21)=42<br>INFO: the string call was rejected (our #modify message in the compiler output: no) (compile exit 1)<br>INFO: the string call was rejected (our #modify message in the compiler output: yes) (compile exit 1) |
| 3.2 | For several return values, both compilers take a `#modify` returning just the message. | `diff_modify_multi_jacket_form`<br>`diff_modify_multi_official_form`<br>`diff_modify_multi_jacket_form_reject`<br>`diff_modify_multi_official_form_reject` | didn't compile (exit 1)<br>PASS: twice(21)=42 "ok"<br>INFO: the string call was rejected (our #modify message in the compiler output: no) (compile exit 1)<br>INFO: the string call was rejected (our #modify message in the compiler output: yes) (compile exit 1) | didn't compile (exit 1): "Type mismatch. Type wanted: bool; type given: string."<br>PASS: twice(21)=42 "ok"<br>INFO: the string call was rejected (our #modify message in the compiler output: no) (compile exit 1)<br>INFO: the string call was rejected (our #modify message in the compiler output: yes) (compile exit 1) |
| 4.1 | `#c_call` with `..Any` works on Jacket, not on the official compiler ("cannot spread varargs into a #c_call"). Extra forms: spreading an array into it, and C's `snprintf` through `#foreign` with `..Any`. | `diff_c_call_any_jacket_form`<br>`diff_c_call_any_official_form`<br>`diff_c_call_any_spread_form`<br>`diff_c_call_any_foreign_form` | PASS: called with 3 extra arguments, returned 13<br>PASS: called with 3 extra arguments, returned 13<br>didn't compile (exit 1)<br>PASS: snprintf wrote "7-8" (3 bytes) | didn't compile (exit 1): "#c_call procedures cannot take varargs unless they are #foreign or #elsewhere (for now)."<br>PASS: called with 3 extra arguments, returned 13<br>didn't compile (exit 1): "#c_call procedures cannot take varargs unless they are #foreign or #elsewhere (for now)."<br>PASS: snprintf wrote "7-8" (3 bytes) |
| 5.1 | `#align 8` on a procedure-typed struct field works on Jacket only. | `diff_align_proc_field_jacket_form`<br>`diff_align_proc_field_official_form` | PASS: called through the field: 42, field offset 8<br>PASS: called through the field: 42, field offset 8 | didn't compile (exit 1): "Invalid directive in procedure header."<br>PASS: called through the field: 42, field offset 8 |
| 5.2 | `#scope_file` inside an `#expand` body works on Jacket only. | `diff_scope_file_expand_jacket_form`<br>`diff_scope_file_expand_official_form` | PASS: v=7<br>PASS: v=7 | didn't compile (exit 1): "Attempt to use a scope directive in an inappropriate place. Scope directives can only be used at toplevel."<br>PASS: v=7 |
| 13.2 | `#scope_file` inside a `for_expansion` works on Jacket only. | `diff_scope_file_for_expansion_jacket_form`<br>`diff_scope_file_for_expansion_official_form` | PASS: sum=6<br>PASS: sum=6 | didn't compile (exit 1): "Attempt to use a scope directive in an inappropriate place. Scope directives can only be used at toplevel."<br>PASS: sum=6 |
| 6.1 | `name :: { x: int = 5; }` at file scope works on Jacket; the official compiler wants `struct`. | `diff_file_scope_block_jacket_form`<br>`diff_file_scope_block_official_form` | didn't compile (exit 1)<br>PASS: x=5 y=3.5 | didn't compile (exit 1): "'}' expected."<br>PASS: x=5 y=3.5 |
| 6.2 | A runtime `if` at file scope works on Jacket only (the official form uses `#if`). | `diff_file_scope_if_jacket_form`<br>`diff_file_scope_if_official_form` | didn't compile (exit 1)<br>PASS: level=2 | didn't compile (exit 1): "Attempt to use a non-static 'if' inside a data scope."<br>PASS: level=2 |
| 7.1 | `z: u64 := value;` works on Jacket only; the official compiler wants `z: u64 = value;`. | `diff_typed_colon_equals_jacket_form`<br>`diff_typed_colon_equals_official_form` | didn't compile (exit 1)<br>PASS: z=9 | didn't compile (exit 1): "Expected an expression after ':'."<br>PASS: z=9 |
| 7.2 | `*state` reads through a pointer on Jacket; the official compiler wants `state.*` or `state[0]`. (In Jai `*x` takes an address: this tests the list's example as written.) | `diff_deref_star_jacket_form`<br>`diff_deref_dot_star_official_form`<br>`diff_deref_index_official_form` | didn't compile (exit 1)<br>PASS: old=5 new=8<br>PASS: old=5 new=8 | didn't compile (exit 1): "Mismatching levels of indirection. Type wanted: u64; type given: **u64"<br>PASS: old=5 new=8<br>PASS: old=5 new=8 |
| 8.1 | Jacket is lenient with constants from non-constant expressions; `#elsewhere` data may fail on the official compiler. | `diff_constant_nonconstant_jacket_form`<br>`diff_constant_nonconstant_official_form`<br>`diff_elsewhere_data` | didn't compile (exit 1)<br>PASS: derived=6<br>PASS: environ has 167 entries | didn't compile (exit 1): "Declaration claims to be constant, but uses an expression that is not constant."<br>PASS: derived=6<br>PASS: environ has 187 entries |
| 9.1 | `#module_parameters` inside `#if` works on Jacket only. (Run alone with `-import_dir helpers/modules`.) | `diff_module_params_if_jacket_form`<br>`diff_module_params_if_official_form` | PASS: PROBE_FLAG=true PROBE_LEVEL=3<br>PASS: PROBE_FLAG=true PROBE_LEVEL=3 | didn't compile (exit 1): "#module_parameters can only be used in the toplevel scope of a module. Currently, this directive cannot be placed inside #if, a macro, or anywhere else weird."<br>PASS: PROBE_FLAG=true PROBE_LEVEL=3 |
| 11.1 | `abs`, `max`, `clamp`, `exp` are available on Jacket without importing `Math`. | `diff_math_abs_jacket_form`<br>`diff_math_abs_official_form`<br>`diff_math_max_jacket_form`<br>`diff_math_max_official_form`<br>`diff_math_clamp_jacket_form`<br>`diff_math_clamp_official_form`<br>`diff_math_exp_jacket_form`<br>`diff_math_exp_official_form` | didn't compile (exit 1)<br>PASS: abs(-3) = 3<br>PASS: max(2, 5) = 5<br>PASS: max(2, 5) = 5<br>PASS: clamp(7, 0, 5) = 5<br>PASS: clamp(7, 0, 5) = 5<br>didn't compile (exit 1)<br>PASS: exp(0.0) = 1 | didn't compile (exit 1): "Undeclared identifier 'abs'."<br>PASS: abs(-3) = 3<br>PASS: max(2, 5) = 5<br>PASS: max(2, 5) = 5<br>PASS: clamp(7, 0, 5) = 5<br>PASS: clamp(7, 0, 5) = 5<br>didn't compile (exit 1): "Undeclared identifier 'exp'."<br>PASS: exp(0.0) = 1 |
| 13.3 | The official compiler may not take `NewArray(count, T, initialized = false)` by name; positional works. | `diff_new_array_jacket_form`<br>`diff_new_array_official_form` | PASS: count=4 last=6<br>PASS: count=4 last=6 | didn't compile (exit 1): "Argument name 'initialized' (number 3) is not found in the procedure being called."<br>PASS: count=4 last=6 |

Why Jacket rejects its own "Jacket forms" (from Jacket's error messages):

- 3.1, 3.2: a `#modify` that returns only a string: Jacket wants a `bool` there too. Its `_reject` probes are
  rejected for that reason, so our message doesn't appear; the `_official_form` rejects show it.
- 4.1 spread: Jacket refuses to spread an array into a C-variadic `#c_call` ("a runtime spread cannot determine a C
  variadic ABI"). Also seen while writing the probe: inside a Jacket `#c_call` body, `..Any` isn't an array (no `.count`).
- 6.1: a braced block used as a value must end in an expression.
- 6.2: a runtime `if` is not allowed at file scope.
- 7.1: `z: u64 := value` is a parse error.
- 7.2: `*state` takes the address, so `current: u64 = *state` is a type mismatch (`**u64`), as in any Jai.
- 8.1: a constant can't be made from a variable.
- 11.1: `abs` and `exp` need `#import "Math"`; `max` and `clamp` come with `Basic`.

Not testable by a probe:

- **10.1** `Test.parent`: `Test` comes from Jacket's `Extensions/Testing`, which is Jacket-only; the official
  distribution has no test module to import (entry 9 of the compatibility page).
- **11.2** extension modules: a claim about modules, not a language form.
- **12.1** flags: `-interp` is known to be Jacket-only. `-exe` is accepted by both: round 1's driver passed
  `-exe <id>` to every probe on the official compiler, and they built.
- **12.2** command names (`jaic`, `jacket test` against `jai`): not a language question.
- **13.1** `@test`: notes are plain syntax on both; the official compiler has no test runner (compatibility entry 9).
  Probe `test_discovery` shows our own discovery works on both.

### Round 3: import and file messages

build.jai's import check (each library and example may import only what its `jai-libs.toml` declares) is to become
part of the metaprogram: it will read the `.IMPORT` and `.FILE` messages of the workspaces it compiles anyway. These ask
whether the official compiler sends them as Jacket does. They print only our own module and file names (from a fixed
list), never anything about the standard library. Official results: round 3 report, 2026-12-10, linux-x64 (beta
0.3.002 per round 1; 116 probes, integrity check passed, every probe carried over from round 2 gave the same answer).
The messages arrive, `#if false` imports are left out, and a failing workspace still reports its imports and loads.
Three differences from Jacket: the official compiler sends no import message for the main program itself; the main
program's files have an empty `enclosing_import` (Jacket names `main`); and a module found on the import path has
`module_type` printed as `FILE` (Jacket: `USER`).

| Probe | Asks | Args | Jacket 0.45.0 | Official beta 0.3.002 |
| --- | --- | --- | --- | --- |
| `ws_import_messages` | While a metaprogram watches a workspace that imports `Probe_Params` from helpers/modules and `#load`s `loaded.jai`: the `Message_Import` (`module_name`, `module_type`, file name) and `Message_File` (file name, `enclosing_import`) messages it gets, for our own names only, and whether other modules were reported too. |  | INFO: imports [main (MAIN_PROGRAM, import_target.jai); Probe_Params (USER, module.jai)] files [import_target.jai (import main); loaded.jai (import main); module.jai (import Probe_Params)] other modules reported too: yes, complete NONE | INFO: imports [Probe_Params (FILE, module.jai)] files [import_target.jai (import ); loaded.jai (import ); module.jai (import Probe_Params)] other modules reported too: yes, complete NONE |
| `ws_import_if_branch` | An `#import` under `#if false` is not reported; one under `#if true` is. |  | PASS | PASS |
| `ws_import_failed_compile` | Import and file messages still arrive for a workspace that then fails to type-check (the compile exits 1, as `ws_fail_exit`). |  | PASS (compile exit 1) | PASS (compile exit 1) |

### Round 4: system-library names (Linux; libobjc on macOS)

Round 2 showed `"libm"` works and a bare `"m"` fails on the official compiler, which loads system libraries at compile
time by the name given. These try more names, each with `#library,system` and `#system_library`, with and without
`,link_always`, and call one function so the link is proven. On current glibc `libpthread`, `libdl` and `librt` have only
versioned files (`libpthread.so.0`, `libdl.so.2`, `librt.so.1`): the question is whether the official compiler
resolves them. On Linux `libc++.so` is often a linker script (`INPUT(libc++.so.1 -lc++abi)`); `__cxa_demangle` is the
C-callable C++-runtime symbol used. `libiconv` usually doesn't exist on glibc (iconv is in libc), so a compile failure
there is expected; the message says how it failed. Jacket on this machine: every name but `libiconv` works in all four
forms; `libiconv` fails at link time ("cannot find -liconv").

Result (round 4b, linux-x64): `libpthread`, `libdl`, `librt` and `libc++` work in all four forms. `libiconv` fails in
all four with "cannot open shared object file". The same four forms work for the other names, so the directive isn't the
cause; most likely that machine has no `libiconv`, as here (inferred: the report doesn't list its libraries). Nothing in
the repository needs `libiconv` on Linux: its one use is git2 on macOS. `libobjc` is macOS only, so it was skipped.

| Probe | Asks | Args | Jacket 0.45.0 | Official (round 4b) |
| --- | --- | --- | --- | --- |
| `libname_pthread_library_system` | `#library,system "libpthread"`, calling `pthread_self` |  | PASS: pthread_self returned a nonzero id | PASS: pthread_self returned a nonzero id |
| `libname_pthread_library_system_always` | `#library,system,link_always "libpthread"`, calling `pthread_self` |  | PASS: pthread_self returned a nonzero id | PASS: pthread_self returned a nonzero id |
| `libname_pthread_system_library` | `#system_library "libpthread"`, calling `pthread_self` |  | PASS: pthread_self returned a nonzero id | PASS: pthread_self returned a nonzero id |
| `libname_pthread_system_library_always` | `#system_library,link_always "libpthread"`, calling `pthread_self` |  | PASS: pthread_self returned a nonzero id | PASS: pthread_self returned a nonzero id |
| `libname_dl_library_system` | `#library,system "libdl"`, calling `dlsym(null, "printf")` |  | PASS: dlsym found printf | PASS: dlsym found printf |
| `libname_dl_library_system_always` | `#library,system,link_always "libdl"`, calling `dlsym(null, "printf")` |  | PASS: dlsym found printf | PASS: dlsym found printf |
| `libname_dl_system_library` | `#system_library "libdl"`, calling `dlsym(null, "printf")` |  | PASS: dlsym found printf | PASS: dlsym found printf |
| `libname_dl_system_library_always` | `#system_library,link_always "libdl"`, calling `dlsym(null, "printf")` |  | PASS: dlsym found printf | PASS: dlsym found printf |
| `libname_rt_library_system` | `#library,system "librt"`, calling `clock_gettime(CLOCK_MONOTONIC)` |  | PASS: clock_gettime returned 0 with a nonzero time | PASS: clock_gettime returned 0 with a nonzero time |
| `libname_rt_library_system_always` | `#library,system,link_always "librt"`, calling `clock_gettime(CLOCK_MONOTONIC)` |  | PASS: clock_gettime returned 0 with a nonzero time | PASS: clock_gettime returned 0 with a nonzero time |
| `libname_rt_system_library` | `#system_library "librt"`, calling `clock_gettime(CLOCK_MONOTONIC)` |  | PASS: clock_gettime returned 0 with a nonzero time | PASS: clock_gettime returned 0 with a nonzero time |
| `libname_rt_system_library_always` | `#system_library,link_always "librt"`, calling `clock_gettime(CLOCK_MONOTONIC)` |  | PASS: clock_gettime returned 0 with a nonzero time | PASS: clock_gettime returned 0 with a nonzero time |
| `libname_cxx_library_system` | `#library,system "libc++"`, calling `__cxa_demangle("_Z3fooi")` |  | PASS: __cxa_demangle gave "foo(int)" | PASS: __cxa_demangle gave "foo(int)" |
| `libname_cxx_library_system_always` | `#library,system,link_always "libc++"`, calling `__cxa_demangle("_Z3fooi")` |  | PASS: __cxa_demangle gave "foo(int)" | PASS: __cxa_demangle gave "foo(int)" |
| `libname_cxx_system_library` | `#system_library "libc++"`, calling `__cxa_demangle("_Z3fooi")` |  | PASS: __cxa_demangle gave "foo(int)" | PASS: __cxa_demangle gave "foo(int)" |
| `libname_cxx_system_library_always` | `#system_library,link_always "libc++"`, calling `__cxa_demangle("_Z3fooi")` |  | PASS: __cxa_demangle gave "foo(int)" | PASS: __cxa_demangle gave "foo(int)" |
| `libname_iconv_library_system` | `#library,system "libiconv"`, calling `iconv_open` |  | didn't compile (exit 1) | didn't compile (exit 1): "libiconv: Dynamic library load failed ... libiconv: cannot open shared object file" |
| `libname_iconv_library_system_always` | `#library,system,link_always "libiconv"`, calling `iconv_open` |  | didn't compile (exit 1) | didn't compile (exit 1): "libiconv: Dynamic library load failed ... libiconv: cannot open shared object file" |
| `libname_iconv_system_library` | `#system_library "libiconv"`, calling `iconv_open` |  | didn't compile (exit 1) | didn't compile (exit 1): "libiconv: Dynamic library load failed ... libiconv: cannot open shared object file" |
| `libname_iconv_system_library_always` | `#system_library,link_always "libiconv"`, calling `iconv_open` |  | didn't compile (exit 1) | didn't compile (exit 1): "libiconv: Dynamic library load failed ... libiconv: cannot open shared object file" |
| `libname_objc_library_system` | `#library,system "libobjc"`, calling `objc_getClass("NSObject")` |  | INFO: not this platform (macOS only), skipped on LINUX | INFO: not this platform (macOS only), skipped on LINUX |
| `libname_objc_library_system_always` | `#library,system,link_always "libobjc"`, calling `objc_getClass("NSObject")` |  | INFO: not this platform (macOS only), skipped on LINUX | INFO: not this platform (macOS only), skipped on LINUX |
| `libname_objc_system_library` | `#system_library "libobjc"`, calling `objc_getClass("NSObject")` |  | INFO: not this platform (macOS only), skipped on LINUX | INFO: not this platform (macOS only), skipped on LINUX |
| `libname_objc_system_library_always` | `#system_library,link_always "libobjc"`, calling `objc_getClass("NSObject")` |  | INFO: not this platform (macOS only), skipped on LINUX | INFO: not this platform (macOS only), skipped on LINUX |

### Round 4: keyword arguments to standard-library procedures

One probe per (procedure, parameter name) the repository passes by keyword (from a survey of its calls; `expect_*`
from Jacket's `Extensions/Testing` left out). Each calls the procedure with that keyword on a harmless input (files
only under `.out/`) and prints PASS with a computed result; a compile failure means the name is wrong there.
`kw_print_to_standard_error` and `kw_write_string_to_standard_error` print their lines to standard error, which the
driver reads too. `kw_copy_string_allocator` doesn't compile on Jacket (`copy_string` has no parameter named
`allocator`): the repository's one such call is the context form `copy_string(x,, allocator = a)`, which
`context_comma_comma` covers; this probe records what a plain keyword does.

Result (round 4b, linux-x64): 27 of the 29 work. The two that don't:

- `New(T, initialized = ...)` works on Jacket only: the official `New` has no parameter of that name. No probe has tried
  another spelling (`New(T, false)`, or a plain `New(T)`), so which one works on both is UNKNOWN.
- `copy_string(s, allocator = a)` fails on both compilers, so it isn't a difference. `copy_string(s,, temp)` works on
  both (`context_comma_comma`).

| Probe | Asks | Args | Jacket 0.45.0 | Official (round 4b) |
| --- | --- | --- | --- | --- |
| `kw_New_initialized` | `New(..., initialized = ...)`. The repository passes false; this passes true so the result can be checked. |  | PASS: New(Pair, initialized = true) gave 3 and 4 | didn't compile (exit 1): "Argument name 'initialized' (number 2) is not found in the procedure being called." |
| `kw_array_resize_initialize` | `array_resize(..., initialize = ...)`. The repository passes false; this passes true so the result can be checked. |  | PASS: 5 elements, zeroed | PASS: 5 elements, zeroed |
| `kw_assert_loc` | `assert(..., loc = ...)` |  | PASS: assert(..., loc = ...) compiled and passed (line 10) | PASS: assert(..., loc = ...) compiled and passed (line 10) |
| `kw_compiler_report_mode` | `compiler_report(..., mode = ...)`. Uses .WARNING, as the repository does: the compile should go on and the program print PASS. |  | PASS: the #run above reported a warning and the compile went on | PASS: the #run above reported a warning and the compile went on |
| `kw_copy_string_allocator` | `copy_string(..., allocator = ...)`. A named argument, not the ,, context form (context_comma_comma covers that). |  | didn't compile (exit 1) | didn't compile (exit 1): "Too many arguments: Wanted 1, got 2." |
| `kw_create_process_capture_and_return_output` | `create_process(..., capture_and_return_output = ...)`. Also uses read_from_process, get_process_result and deinit. |  | PASS: read "kw-ok" from the child | PASS: read "kw-ok" from the child |
| `kw_create_process_working_directory` | `create_process(..., working_directory = ...)`. Also uses get_process_result and deinit. |  | PASS: started and exited 0 | PASS: started and exited 0 |
| `kw_file_list_recursive` | `file_list(..., recursive = ...)` |  | PASS: 2 files | PASS: 2 files |
| `kw_file_open_for_writing` | `file_open(..., for_writing = ...)` |  | PASS: wrote and read back 4 bytes | PASS: wrote and read back 4 bytes |
| `kw_formatFloat_mode` | `formatFloat(..., mode = ...)`. Uses .SCIENTIFIC, as the repository does. |  | PASS: "1.5e+03" | PASS: "1.5e+03" |
| `kw_formatFloat_trailing_width` | `formatFloat(..., trailing_width = ...)` |  | PASS: "3.14" | PASS: "3.14" |
| `kw_formatFloat_width` | `formatFloat(..., width = ...)` |  | PASS: "     1.5" is 8 characters | PASS: "     1.5" is 8 characters |
| `kw_formatFloat_zero_removal` | `formatFloat(..., zero_removal = ...)`. Uses .NO, as the repository does. |  | PASS: "2.500" | PASS: "2.500" |
| `kw_formatInt_base` | `formatInt(..., base = ...)` |  | PASS: "ff" | PASS: "ff" |
| `kw_formatInt_minimum_digits` | `formatInt(..., minimum_digits = ...)` |  | PASS: "007" | PASS: "007" |
| `kw_formatInt_padding` | `formatInt(..., padding = ...)`. Uses #char " ", as the repository does. |  | PASS: "  7" | PASS: "  7" |
| `kw_join_separator` | `join(..., separator = ...)` |  | PASS: "a, b, c" | PASS: "a, b, c" |
| `kw_make_directory_if_it_does_not_exist_recursive` | `make_directory_if_it_does_not_exist(..., recursive = ...)` |  | PASS: made a/b in one call | PASS: made a/b in one call |
| `kw_print_to_standard_error` | `print(..., to_standard_error = ...)`. This program prints its lines to standard error; run_all.jai reads both. |  | PASS: printed to standard error | PASS: printed to standard error |
| `kw_read_entire_file_log_errors` | `read_entire_file(..., log_errors = ...)` |  | PASS: read 3 bytes; a missing file reported not ok | PASS: read 3 bytes; a missing file reported not ok |
| `kw_run_command_capture_and_return_output` | `run_command(..., capture_and_return_output = ...)`. Runs "sh -c 'echo kw-ok'" (Windows: cmd /c). |  | PASS: captured "kw-ok" | PASS: captured "kw-ok" |
| `kw_run_command_timeout_ms` | `run_command(..., timeout_ms = ...)` |  | PASS: finished within the timeout, captured "kw-ok" | PASS: finished within the timeout, captured "kw-ok" |
| `kw_run_command_working_directory` | `run_command(..., working_directory = ...)`. Runs "pwd" (Windows: cmd /c cd) in .out/<id>/; prints no path. |  | PASS: the child ran in .out/kw_run_command_working_directory | PASS: the child ran in .out/kw_run_command_working_directory |
| `kw_thread_init_name` | `thread_init(..., name = ...)`. Also uses thread_start, thread_is_done and thread_deinit. |  | PASS: the named thread ran and set 42 | PASS: the named thread ran and set 42 |
| `kw_visit_files_follow_directory_symlinks` | `visit_files(..., follow_directory_symlinks = ...)` |  | PASS: 2 files | PASS: 2 files |
| `kw_visit_files_recursive` | `visit_files(..., recursive = ...)`. Also names user_data and proc, so all of the call is by keyword. |  | PASS: 1 file at the top level only | PASS: 1 file at the top level only |
| `kw_visit_files_visit_directories` | `visit_files(..., visit_directories = ...)` |  | PASS: 2 files, 1 folders | PASS: 2 files, 1 folders |
| `kw_visit_files_visit_files` | `visit_files(..., visit_files = ...)` |  | PASS: no files, 1 folders | PASS: no files, 1 folders |
| `kw_write_string_to_standard_error` | `write_string(..., to_standard_error = ...)`. This program prints its lines to standard error; run_all.jai reads both. |  | PASS: written to standard error | PASS: written to standard error |

### Round 5: what the build rewrite still relies on

These ask what round 4b left open: what can replace
`New(T, initialized = false)`, what `exit(N)` in `#run` does, and the build prototype's commands run one at a time. The
rest are things docs/BUILD_PLAN.md relies on that no probe has asked. A value read from uninitialized memory proves
nothing, so the `new_*` probes write to it and read that back. The `meta_*` probes run the prototype in a fresh copy of
`meta/` under `.out/<id>/copy_<n>/` (`helpers/meta_copy.jai`), so nothing is written in `meta/` and nothing is deleted.
The probes that use `sh` print INFO on Windows.

"If not" is what the rewrite would do if the official compiler doesn't pass. On a pass it keeps BUILD_PLAN.md's plan.

Result (round 5, linux-x64): 17 pass. The other three:

- `name_delete_directory_tree`: the official compiler doesn't know the name, with `Basic` and `File_Utilities` imported.
  Whether it has such a procedure under another name or in another module is not known.
- `run_exit_after_output`: **UNKNOWN**. The child compiler exited 1 and none of its lines arrived. That is what lost output
  looks like, but also what a child source that doesn't compile looks like: a compile error exits 1 too, and the probe
  doesn't show the child's messages. Round 6 asks again in a way that tells the two apart. This probe stays as it is, so
  later rounds can compare.
- `meta_leftovers` (INFO): the same 6 files as on Jacket, plus the compiler's own files in `.build` folders: 12 in `meta/.out/`
  and 1 outside it. Jacket leaves none.

| Probe | Asks | If not | Jacket 0.45.0 | Official (round 5) |
| --- | --- | --- | --- | --- |
| `new_plain` | `New(T)` alone gives a `T` with its default values. | No known way to write `New` for both: use `NewArray(1, T).data`. | PASS: New(Pair) gave 3 and 4 | PASS: New(Pair) gave 3 and 4 |
| `new_positional_false` | `New(T, false)`, by position, compiles and the memory is usable. | Use plain `New(T)`, or `new_array_of_one` where skipping the initialization matters. | PASS: compiled, and the memory holds what was written | PASS: compiled, and the memory holds what was written |
| `new_array_of_one` | `NewArray(1, T, false).data` gives usable memory for one `T`. Uses only a form already OK on both. | Use plain `New(T)`. | PASS: compiled, and the memory holds what was written | PASS: compiled, and the memory holds what was written |
| `run_exit_3` | `exit(3)` in `#run`: the exit code a parent process sees. | If it is another non-zero code, the build only promises zero or non-zero. If it is 0, the build must fail some other way (an error through `compiler_report`). | PASS: the child compiler exited 3 | PASS: the child compiler exited 3 |
| `run_exit_after_output` | `exit(1)` in `#run` after running two programs and printing 200 lines: exit code 1, and every line arrives through a pipe. | If lines are lost, the build flushes first or returns normally and reports an error, or writes its results to a file too. | PASS: the child compiler exited 1; 200 of 200 lines arrived, the last one too; 2 of 2 child programs reported | **UNKNOWN** (the probe is ambiguous, see above). FAIL: the child compiler exited 1; 0 of 200 lines arrived, the last one missing; 0 of 2 child programs reported |
| `meta_list` | The prototype's `list` alone: 4 `LIB` lines, exit 0. | The command needs fixing before it grows into build.jai (`all` already works there). | PASS: expected lines: 4, nothing else, exit 0 | PASS: expected lines: 4, nothing else, exit 0 |
| `meta_imports` | `imports` alone: 2 PASS and 2 FAIL lines (the fixture fails on purpose), exit 0. | As above. | PASS: expected lines: 4, nothing else, exit 0 | PASS: expected lines: 4, nothing else, exit 0 |
| `meta_test` | `test alpha` alone: 3 results, one a deliberate failure, exit 0. | As above. | PASS: expected lines: 3, nothing else, exit 0 | PASS: expected lines: 3, nothing else, exit 0 |
| `meta_test_broken` | `test delta`, a library that doesn't compile: one FAIL line, exit 0. | A broken library isn't isolated when tested alone. | PASS: expected lines: 1, nothing else, exit 0 | PASS: expected lines: 1, nothing else, exit 0 |
| `meta_leftovers` | Which files `all` leaves, and where, run in a fresh copy. | Anything outside `meta/.out/` goes in `.gitignore`, or the build sets an output folder for it. | INFO: exit 0; in meta/.out: 6 files [meta/.out/alpha/runner/runner meta/.out/alpha/runner/runner.jai meta/.out/beta/runner/runner meta/.out/beta/runner/runner.jai meta/.out/gamma/runner/runner meta/.out/gamma/runner/runner.jai] and 0 in .build folders; elsewhere: 0 files [] and 0 in .build folders | INFO: exit 0; in meta/.out: 6 files [meta/.out/alpha/runner/runner meta/.out/alpha/runner/runner.jai meta/.out/beta/runner/runner meta/.out/beta/runner/runner.jai meta/.out/gamma/runner/runner meta/.out/gamma/runner/runner.jai] and 12 in .build folders; elsewhere: 0 files [] and 1 in .build folders |
| `run_timeout` | `run_command` in `#run` stops a program that runs past `timeout_ms`, and says so. (Round 4 only showed the name is accepted.) | The build runs tests under a small compiled runner that does the timing. | PASS: timeout_reached true, returned before the program would have ended: true, the program went on to finish: false | PASS: timeout_reached true, returned before the program would have ended: true, the program went on to finish: false |
| `run_signal` | A program ended by a signal shows it in `Process_Result.signal`. | The build reports a crash as a plain non-zero exit. | PASS: signal 9, exit_code -1 | PASS: signal 9, exit_code -1 |
| `run_large_output` | 300,000 bytes on each of standard error and standard output are all captured. | Children write to a file, which the build reads. | PASS: 300000 bytes of output and 300000 of error arrived, of 300000 each; exit 0, timed out false | PASS: 300000 bytes of output and 300000 of error arrived, of 300000 each; exit 0, timed out false |
| `run_setenv` | A variable set in `#run` reaches a program started by `run_command`. | The compiler's path goes to tests as an argument, not in `JAI_LIBS_COMPILER` (BUILD_PLAN.md, question 2). | PASS: the program saw the variable | PASS: the program saw the variable |
| `run_lock_calls` | `mkdir` (failing with `EEXIST`), `getpid` and `kill(pid, 0)` from `POSIX` in `#run`: the calls behind build.jai's lock. | The lock moves into the compiled fetch tool. | PASS: made a folder true, a second mkdir failed with EEXIST true, getpid gave a process true that kill(pid, 0) finds true | PASS: made a folder true, a second mkdir failed with EEXIST true, getpid gave a process true that kill(pid, 0) finds true |
| `run_file_move` | `file_move` renames a folder with a file in it, in `#run`. | Moving folders goes into the compiled fetch tool. | PASS | PASS |
| `name_delete_directory_tree` | A call to `delete_directory_tree(path)` compiles. It is never run, so this says nothing about what it does. | The build deletes the files it listed, then the empty folders. | PASS: the call compiles (it was not run) | didn't compile (exit 1): "Undeclared identifier 'delete_directory_tree'." |
| `header_note_args` | The text of a procedure's `@timeout(5)` note in the compiler's messages. | Parse what it gives, or set timeouts in `jai-libs.toml`. | PASS: the notes are [test][timeout(5)] | PASS: the notes are [test][timeout(5)] |
| `ws_optimized` | `set_optimization(*options, .OPTIMIZED)` on a workspace builds a program that runs. | Set the `Build_Options` fields one by one. | PASS: built, and it printed 500500 | PASS: built, and it printed 500500 |
| `library_no_dll` | `#library,no_dll` links a static archive beside the source, with no shared one there. Needs a C compiler, as `buildcpp`. | Every binding's link declarations change. raylib-jai uses this form, so a failure would first be checked against the probe. | PASS: the call into the static library gave 42 | PASS: the call into the static library gave 42 |

### Round 6: output before exit, and what library modules rely on

Official results: round 6 report, 2026-12-11, linux-x64.

**The `exit_*` probes** ask again what `run_exit_after_output` couldn't answer in round 5. Each compiles a child whose `#run`
leaves a marker file when it starts and another when it reaches its end, then calls `exit(7)`, a code no compile error
gives (`helpers/exit_child.jai`). The line says whether the child started, whether it reached its end, its exit code and how
many lines arrived. `NO ANSWER` in a line means the question wasn't reached, for example because the child's source didn't
compile. In verbose mode the driver then shows the child's messages.

**The `atomics_*` probes can only prove that an ordering is missing, never that it is there.** An x64 processor keeps most loads and
stores in order by itself, so a clean run on linux-x64 says nothing about arm64, and little about x64. Every wait in them has a
time limit (20 s for the whole test), so they can't hang. `NO ANSWER` means the time ran out.

"If not" is what the project would do if the official compiler doesn't pass.

| Probe | Asks | If not | Jacket 0.45.0 | Official |
| --- | --- | --- | --- | --- |
| `exit_print` | `#run` prints one line, then calls `exit(7)`: does the line arrive through a pipe? | The build writes its results to a file too, or ends with a reported error instead of `exit`. | PASS: the child's #run started and reached its end; exit 7 (7 wanted); 1 of 1 lines arrived (1 on standard output, 0 on standard error) | FAIL: the child's #run started and reached its end; exit 7 (7 wanted); 0 of 1 lines arrived (0 on standard output, 0 on standard error) |
| `exit_program_print` | The same after running another program. | As above, if only this one fails: the build does its printing before it starts programs, or flushes. | PASS: the child's #run started and reached its end; exit 7 (7 wanted); 1 of 1 lines arrived (1 on standard output, 0 on standard error) | FAIL: the child's #run started and reached its end; exit 7 (7 wanted); 0 of 1 lines arrived (0 on standard output, 0 on standard error) |
| `exit_many_lines` | The same with 5000 lines, about 90 KB, more than a pipe holds. | As above. | PASS: the child's #run started and reached its end; exit 7 (7 wanted); 5000 of 5000 lines arrived (5000 on standard output, 0 on standard error) | FAIL: the child's #run started and reached its end; exit 7 (7 wanted); 4840 of 5000 lines arrived (4840 on standard output, 0 on standard error) |
| `static_if_two_names` | `#if OS == .WINDOWS a, b := f(); else a, b := f();` on one line each, without braces, in a loop. The child source of `run_exit_after_output` has this. | Use braces. It would also explain round 5's answer. | PASS: compiled, and both names hold their values | PASS: compiled, and both names hold their values |
| `exists_builtin` | `#if #exists(NAME)` at file scope is false, not an error, for a name nothing declares. Also says whether `BUILD_OS` exists. | Library code can't pick Jacket-only names by `#exists`. | PASS: false for a name nobody declares; BUILD_OS exists: true | PASS: false for a name nobody declares; BUILD_OS exists: false |
| `atomics_message_passing` | A thread that sees a flag set with `atomic_store` also sees the data written before it. **No stale value doesn't prove the ordering.** | `libs/realtime` needs explicit orderings there. | INFO: no stale value in 300000 rounds (this doesn't prove the ordering) | INFO: no stale value in 300000 rounds (this doesn't prove the ordering) |
| `atomics_store_buffering` | Two threads each store their own variable, then load the other's: do both ever read 0? **Never both 0 doesn't prove sequential consistency.** | Information only: `libs/realtime` doesn't rely on it. | INFO: both never read 0 in 300000 rounds (this doesn't prove sequential consistency) | INFO: both read 0 in some rounds: not sequentially consistent |
| `insert_scope_call_string` | A macro with `$call := #caller_code` reads its caller's variable through `#insert,scope(call) "name"`. | The ORM's filters and query holes need another form. | PASS: the macro read the caller's variable | didn't compile (exit 1): "Semicolon expected after expression.", at the inserted name |
| `insert_scope_call_exists` | `#if #insert,scope(call) "#exists(name)"` in a macro is true for a name the caller has and false for one it hasn't. | The ORM leaves out its own message for a misspelled name. | PASS: true for a name the caller has, false for one it hasn't | didn't compile (exit 1): "Semicolon expected after expression.", after `#exists(least)` |
| `import_in_procedure` | An `#import` of a module that doesn't exist, in a polymorphic procedure nobody calls, is left alone. | As on Jacket: every program that imports the ORM needs the modules it imports inside procedures. | didn't compile (exit 1): "module `Surely_No_Such_Module_1234` not found" | PASS: the import in a procedure nobody calls was left alone |
| `exported_data_symbol` | A shared library exports a variable with `#program_export`, found with `dlsym`. The library's exported procedure is looked up first, to show that looking up works. | Plugins keep needing another way to export `clap_entry`. | FAIL: the exported procedure is found (it returned 1234), the exported variable isn't | PASS: the exported variable is found and holds 1234 |

On Jacket, `exported_data_symbol` fails as expected: it accepts `#program_export` on a variable and ignores it
(`libs/audio-plugin/exported_data.jai`). The probe's library is an optimized build because Jacket's unoptimized one doesn't link
on Linux x64.

### Round 6, second part: what a build that starts no compiler relies on

Official results: round 6 report, 2026-12-11, linux-x64. The build plan now compiles everything in workspaces of one compiler run
(`docs/BUILD_PLAN.md`). `helpers/ws_build.jai` builds one program, given as text, in a workspace.

**For `ws_fail_exit_0`, `ws_report_fails` and `ws_child_exit` the answer is the compile exit code** (`compile N` in the driver's line), not only
the line. A `NOLINE ws_child_exit` with `last progress written: about to build ...` is an answer: the compiler ended inside the
workspace. `ws_report_fails` and `ws_unused_constant` report an error of our own on purpose, whose text starts with
`PROBE_SENTINEL_`. A compile that exits 1 is also right for `ws_shared_state` and `ws_unused_constant`, since one of their workspaces
must fail.

| Probe | Asks | If not | Jacket 0.45.0 | Official |
| --- | --- | --- | --- | --- |
| `ws_fail_exit_0` | After a failed workspace, the metaprogram's last act is `exit(0)`: does the compiler exit 0? (Without it: 1, `ws_fail_exit`.) | Checking that a program is rejected stays a command that always fails, whose output a second program reads. | INFO: compile 0 | NOLINE, **compile exit 0**; its line was lost |
| `ws_report_fails` | 200 printed lines, then `compiler_report` with an error as the last act: does the compiler exit non-zero, and does the output arrive? | Results are read only from the file the build writes. | INFO: compile 1, the line arrived | INFO: printed before compiler_report (expected: compile 1), **compile exit 1** |
| `ws_nested` | A `#run` inside a workspace builds a workspace of its own. | build.jai calls audio-plugin's `build_plugin` itself, instead of compiling the plugins' build scripts. | PASS | FAIL, a fault of the probe: the inner workspace's object files go to `helpers/.build/.build/`, which didn't exist. Asked again in round 7 |
| `ws_child_exit` | A `#run` inside a workspace calls `exit(0)`: does the whole compiler end there? | One danger less. The build looks for its last line either way. | NOLINE, compile 0: it ended there | NOLINE, compile 0: it ended there, as on Jacket |
| `ws_unused_constant` | An unused constant whose `#run` reports an error: does the metaprogram see the failure? | The tests that expect such an error use the constant. | INFO: for the unused constant no, for the used one yes | INFO: the metaprogram saw a failure: for the unused constant true, for the used one true, **compile exit 1** |
| `ws_memory` | Resident memory of one compiler run before and after 1, 10, 20 and 40 small programs. Linux only. | It sets how many programs one run may compile. | INFO: 248, 531, 708, 727, 776 MB | didn't compile (exit 1), a fault of the probe: `%%` in a format string asks for two arguments there. Asked again in round 7 |
| `ws_shared_state` | An import path, module parameters and a global changed at compile time don't carry over to the next workspace. Also says whether a changed working folder does. | The build can't compile those programs in one run. | PASS: fresh; the working folder carries over | PASS: parameters and compile-time globals start fresh: true; an import path carries over: false; a changed working folder carries over: true, **compile exit 1** |
| `run_rmdir` | Our own `#foreign` `rmdir` (`_rmdir` on Windows) in `#run` removes an empty folder and refuses one with a file in it. Only in a folder it has just made in `.out/`. | Folders are emptied and left; the lock becomes a file. | PASS | PASS: with a file in it: refused true, file kept true; empty: removed true |
| `meta_inproc` | `meta/build_inproc.jai - all`, the prototype that starts no compiler, gives the expected lines. | The line says what is missing, and the plan changes there. | PASS: 15 lines, matching; exit 1, as expected | PASS: 15 result lines, matching: true; the summary line also arrived through the pipe: true; exit 1 (1 expected) |

### Round 7: what round 6 left open

Prepared, not yet run on the official compiler. `ROUND.txt` names the probes this round sends: the new ones, and the two that failed in round 6 for a fault of their own.

| Probe | Asks | If not | Jacket 0.45.0 | Official |
| --- | --- | --- | --- | --- |
| `ws_nested` | A workspace inside a workspace, with its object folders made first. | build.jai calls `build_plugin` itself. | PASS |  |
| `ws_memory` | Resident memory of one compiler run before and after 1, 10, 20 and 40 small programs. | It sets how many programs one run may compile. | INFO: 250, 537, 727, 764, 810 MB |  |
| `insert_scope_call_semicolon` | `HOLE := #insert,scope(call) "least;";` | The next form. | PASS |  |
| `insert_scope_call_semicolon_parens` | `HOLE := (#insert,scope(call) "least;");` | The next form. | PASS |  |
| `insert_scope_call_parens_inside` | `HOLE := #insert,scope(call) "(least)";` | The next form. | PASS |  |
| `insert_scope_call_statement` | A whole statement, which hands its value on through a variable of the program. | The next form. | PASS |  |
| `insert_scope_call_direct` | `value := #insert,scope(call) #run tprint("%;", text);` in the macro itself. | The next form. | PASS |  |
| `insert_scope_call_scope_caller` | The same with a `caller := #scope_caller` parameter's scope. | The ORM's filters take their values as arguments. | PASS |  |
| `insert_scope_exists_semicolon` | `#if #insert,scope(call) "#exists(name);"` tells whether the caller has a name. | The next form. | PASS |  |
| `insert_scope_exists_constant` | `FOUND :: #insert,scope(call) "#exists(name);";` | The next form. | PASS |  |
| `insert_scope_exists_whole_if` | The whole `#if #exists(name)` inserted in the caller's scope, inside a `#run`. | The ORM leaves out its message for a misspelled name. | PASS |  |
| `exported_struct_variable` | `#program_export` on a variable that is a struct of a version and `#c_call` procedures, with an initial value. | The next form. | FAIL: not found (Jacket ignores it on data) |  |
| `exported_struct_constant` | The same on a constant. | The next form. | FAIL: not found |  |
| `exported_struct_filled_at_start` | The same on a variable that an exported procedure fills in. | CLAP plugins need a small C file there. | FAIL: not found |  |
| `header_file_by_load` | `header.enclosing_load.fully_pathed_filename` is a procedure's file. | The next form. | PASS |  |
| `header_file_by_location` | `header.location.enclosing_load.fully_pathed_filename` is. | Test discovery compares names with the file's text. | PASS |  |
| `type_from_type_info` | `(cast(*Type) *info).*` is the `Type` of a `*Type_Info`. | Names are read from the `Type_Info_*`. | PASS |  |
| `print_percent` | `\%` in a format string is a percent sign. | The sign is passed as an argument. | PASS |  |

### Round 8: NaN

ebur128's one failure in round 7 was a test that `x != x` for a NaN. Eleven probes asked where that goes wrong, each with a NaN made in another way and
compared with itself in eight ways. **Run on the official compiler, 2026-12-11, linux-x64** (files from `ci/sherpa-official` 5e15280, unmodified, no version
reported). The nine that failed all gave the same answers, whatever the NaN was made from:

| In compiled code | As it should be | Official |
| --- | --- | --- |
| `a := x != x` | true | **false** |
| `if x != x` | true | true |
| `a := x == x`, `a := !(x == x)` | false, true | false, true |
| `a := x < x`, and `<=`, `>`, `>=` | false | **true** |

In `#run` every one was right, and the NaN's bits were right everywhere. So `!(x == x)` is how to test for a NaN.

| Probe | Asks | Jacket 0.45.0 | Official |
| --- | --- | --- | --- |
| `nan_by_ifx` | does a NaN constant reach a struct's member through `ifx error.kind then NAN else value`, as ebur128 writes it? | PASS | FAIL |
| `nan_compared_in_run_float32` | does a float32 NaN compare unequal to itself in #run? The answer is worked out while compiling. | PASS | PASS |
| `nan_compared_in_run_float64` | does a float64 NaN compare unequal to itself in #run? The answer is worked out while compiling. | PASS | PASS |
| `nan_constant_float32` | is a float32 constant that #run made as 0/0 still NaN in the program? This is how ebur128 makes its FLOAT64_NAN. | PASS | FAIL |
| `nan_constant_float64` | is a float64 constant that #run made as 0/0 still NaN in the program? This is how ebur128 makes its FLOAT64_NAN. | PASS | FAIL |
| `nan_constant_from_bits_float32` | is a float32 constant that #run made from NaN's bits still NaN in the program? | PASS | FAIL |
| `nan_constant_from_bits_float64` | is a float64 constant that #run made from NaN's bits still NaN in the program? | PASS | FAIL |
| `nan_from_bits_float32` | does a float32 NaN made from its bits at run time compare unequal to itself? No arithmetic and no constant is involved, so only the comparison is asked. | PASS | FAIL |
| `nan_from_bits_float64` | does a float64 NaN made from its bits at run time compare unequal to itself? No arithmetic and no constant is involved, so only the comparison is asked. | PASS | FAIL |
| `nan_from_division_float32` | is 0/0 at run time a float32 NaN, and does it compare unequal to itself? | PASS | FAIL |
| `nan_from_division_float64` | is 0/0 at run time a float64 NaN, and does it compare unequal to itself? | PASS | FAIL |

### Round 9: comparisons with a NaN as conditions

Official compiler, round 9, 2026-12-12, linux-x64. Round 8 tried `!=` as an `if` condition, and the ordered comparisons only as values.

| Probe | Asks | Jacket 0.45.0 | Official |
| --- | --- | --- | --- |
| `nan_condition_and_or` | are ordered comparisons with a NaN false on each side of && and || in an `if`? | PASS | FAIL: true in all four places |
| `nan_condition_if` | is an ordered comparison with a NaN false as an `if` condition? (As a value, round 8 found it true.) | PASS | PASS |
| `nan_condition_ifx_while` | is an ordered comparison with a NaN false as the condition of ifx and of while? | PASS | PASS |
| `nan_condition_not` | is `if !(x > 0)` taken for a NaN? This is how the libraries refuse one in a setting. | PASS | FAIL: `!(x > 0)` is false |

### Round 10: what the new build depends on

Ran on the official compiler on 2026-12-12 (round 10, linux-x64, every file unmodified, no version reported). They come from the author of `build_new.jai`. Each stands alone.

| Probe | Asks | Jacket 0.45.0 | Official |
| --- | --- | --- | --- |
| `run_parallel` | can `#run` start several programs with `create_process` and look at each in turn? Decides whether tests run in parallel from `#run`, or from a compiled runner. | PASS | FAIL, by the probe's code: its last line is the one it prints for a program that didn't end as it should ("started true, ended false, exit 0, 100000 and 100000 bytes"). The driver kept only a probe's last line, so the verdict is lost. Asked again in round 11 |
| `run_openat` | do `openat`, `mkdirat`, `renameat`, `unlinkat`, `readdir` and `flock`, by `#foreign`, work in `#run`? The build writes, moves and deletes through open folders with them. | PASS | PASS |
| `ws_intermediate_path` | do a workspace's object files go to `intermediate_path`, if that folder exists? | PASS | PASS: no `.build` beside the source |
| `header_filename` | does `get_filename` name the file of a procedure header in `Message_Typechecked`? The build tells its own `@test` procedures by it. | PASS | PASS |
| `thread_run_command` | can a compiled program call `run_command` from several threads at once? Only needed if `run_parallel` fails. | PASS | PASS: 4 of 4, in 1007 ms |
| `ws_output_to_open_folder` | can a workspace write to `/proc/<pid>/fd/<n>`? | PASS | PASS |
| `run_links` | do `readlink`, `realpath`, `symlink` and `unlink`, by `#foreign`, work in `#run`? | PASS | PASS |
| `process_group` | can a program lead a process group, and be ended with all that it started? | PASS | PASS |
| `tracking_allocator` | does an allocator of ours in the context see a test's allocations, and does `context.stack_trace` name the line? | PASS | PASS |
| `return_invoker_nested` | does `return,invoker` through two macros end the right procedure, with its defers? | PASS | PASS |

### Round 11: comparisons with a NaN, a form each

Prepared, not yet run on the official compiler. In round 10 three of the kit's own tests of NaNs passed, and `if got == want` is the likely cause: no probe had asked about `==` as a whole condition. Each of these takes one form
through an `if`, a `while`, an `ifx`, an argument, a value and `if ... return`, for float64 and float32, unoptimized and optimized, with the NaN on each side, and answers with integers: 144 answers.

| Probe | Asks | Jacket 0.45.0 | Official |
| --- | --- | --- | --- |
| `nan_form_equal` | is `x == y` with a NaN false in each place? Round 10 left it as the likely cause of a wrong check: `if got == want`. | PASS |  |
| `nan_form_not_equal` | is `x != y` with a NaN true in each place? As a value it was false in round 8. | PASS |  |
| `nan_form_not_of_equal` | is `!(x == y)` with a NaN true in each place? | PASS |  |
| `nan_form_itself` | is `x == x` false for a NaN in each place? As a value it was right in round 8. | PASS |  |
| `nan_form_not_itself` | is `!(x == x)` true for a NaN in each place? As a value it was right in round 8. `if !(x == x) return` is the last guard of a host's parameter values in audio-plugin, in every format. | PASS |  |
| `nan_form_guarded` | is `x == x && x > 0` false for a NaN in each place? This is how the libraries accept a setting. | PASS |  |
| `nan_form_not_guarded` | is `!(x == x && x > 0)` true for a NaN in each place? This is how the libraries refuse a setting. Round 10 showed it to be right in an if: a control. | PASS |  |
| `nan_form_less` | is `x < y` with a NaN false in each place? Round 9 showed it to be right as a condition, and round 8 wrong as a value: a control. | PASS |  |
| `nan_is_number_optimized` | in optimized code, is `d := x - x; return d == d;` false for a NaN and for both infinities, and true for numbers? audio-plugin's is_number is that, inlined and with no context. An optimizer that takes x - x for 0 would break it. | PASS |  |

### Round 11: enum members joined as numbers

Prepared, not yet run on the official compiler. One file for each form, as a refused one doesn't compile.

| Probe | Asks | Jacket 0.45.0 | Official |
| --- | --- | --- | --- |
| `joined_flags_declared` | does `flags := cast(u32) E.A \| cast(u32) E.B \| ...` compile, with members of an enum? Round 10 stopped at such a line in audio-plugin's host/module.jai:434. | PASS |  |
| `joined_flags_returned` | does `return cast(u32) F.A \| cast(u32) F.B \| ...` compile, where F is the enum by another name? Round 10 stopped at such a line in audio-plugin's vst3/module.jai:1051. | PASS |  |
| `joined_flags_two_added` | does `if x flags \|= cast(u32) E.A \| cast(u32) E.B;` compile? git2's module.jai has that (1690, 4459). | PASS |  |
| `joined_flags_three_added` | does `if x flags \|= cast(u32) E.A \| cast(u32) E.B \| cast(u32) E.C;` compile? git2's module.jai has that (4460). | PASS |  |
| `joined_flags_one_at_a_time` | does `flags := cast(u32) E.A; flags \|= cast(u32) E.B;` compile? audio-plugin has it now in place of the joined form: a control. | PASS |  |
| `joined_flags_in_parentheses` | does `(cast(u32) E.A) \| (cast(u32) E.B)` compile? It would be the smaller change, if the joined form is refused because the cast takes in what follows. | PASS |  |
| `cast_reach` | what does a cast take in of what follows it: `cast(u8) a & b`, `^`, `>>`, `%`, and `+`, `-`, `*`, `/`? `\|` and `<<` are taken in (rounds 10 and 11), and are here as controls. | INFO |  |
| `xgetbv_pinned_xsave` | does `#asm XSAVE { high === d; low === a; index === c; xgetbv high, low, index; }` work, with variables of the procedure? faust/target.jai has it. | PASS |  |
| `xgetbv_pinned` | the same as `xgetbv_pinned_xsave`, with no feature named after `#asm`. | PASS |  |
| `xgetbv_declared` | the same with registers declared in the block, `hi: gpr === d;`, and copied with `mov`. | PASS |  |
| `lowest_s64_subtracted` | is `cast(s64) (-9223372036854775807 - 1)` the lowest s64, as a constant? `cast(s64) (-9223372036854775808)` is refused (round 11, ffmpeg). ffmpeg has this now. | PASS |  |
| `lowest_s64_from_bits` | is `cast,no_check(s64) 0x8000_0000_0000_0000` the lowest s64, as a constant? `cast(s64) (-9223372036854775808)` is refused (round 11, ffmpeg). | PASS |  |
| `cast_force_float` | does `cast,force(u32)` of a float32 give its bits, or its value? Round 11: 0 for 0.1, in llvm-faust's tests. | INFO |  |
| `defer_scope_caller` | does a macro's `defer,scope(caller)` run its statement at the end of the caller's block? faust's `faust_lib_context` has it. | PASS |  |
| `defer_backtick` | does a macro's `` `defer `` run its statement at the end of the caller's block? The older form of `defer_scope_caller`. | PASS |  |
| `enum_sizes` | how large are an `enum` and an `enum_flags` without a type, alone and as a member of a struct, and with u32? A difference would give a struct shared with C other offsets, with no message. | INFO |  |

### Round 11: uniform, and the new build's test runner

Prepared, not yet run on the official compiler. `test_runner_process` loads the build's own files, unchanged, from `helpers/test_runner/` (ci/build-switch at 091b089). It ends processes that it started itself: see its first lines.

| Probe | Asks | Jacket 0.45.0 | Official |
| --- | --- | --- | --- |
| `cast_before_shift` | which comes first in `cast(u64)a << 9`, the cast or the shift? On Jacket the shift does, in a's own type, and bits are lost. uniform's | INFO: the shift comes first, giving 0 |  |
| `custom_allocator_modes` | does an allocator procedure of our own work as uniform's scratch memory does: called for ALLOCATE, RESIZE and FREE with these five | PASS |  |
| `test_runner_process` | does the new build's test runner work in a compiled program here? Several threads each start tests with posix_spawn, each in a process group of its own, wait with waitid without | PASS: 31 of 31 |  |

### Round 11: Math, and float constants

Each `math_<procedure>_<type>` prints the bits of some results, and how many units in the last place each is from the right answer, worked out by `math_values.py` with 80 digits. They print INFO, as they ask for sizes. On Jacket 0.45.0 the release and the source build give the same.

| Probe | Question | Jacket 0.45.0 | Official |
| --- | --- | --- | --- |
| `math_acos_float32` | how far is `acos` from the right answer, for float32? | INFO: 8 of 8 are the nearest, the farthest is 0 units off |  |
| `math_acos_float64` | how far is `acos` from the right answer, for float64? | INFO: 6 of 8 are the nearest, the farthest is 1 units off |  |
| `math_asin_float32` | how far is `asin` from the right answer, for float32? | INFO: 8 of 8 are the nearest, the farthest is 0 units off |  |
| `math_asin_float64` | how far is `asin` from the right answer, for float64? | INFO: 6 of 8 are the nearest, the farthest is 1 units off |  |
| `math_atan2_float32` | how far is `atan2` from the right answer, for float32? | INFO: 32 of 32 are the nearest, the farthest is 0 units off |  |
| `math_atan2_float64` | how far is `atan2` from the right answer, for float64? | INFO: 29 of 32 are the nearest, the farthest is 2 units off |  |
| `math_atan_float32` | how far is `atan` from the right answer, for float32? | INFO: 11 of 11 are the nearest, the farthest is 0 units off |  |
| `math_atan_float64` | how far is `atan` from the right answer, for float64? | INFO: 9 of 11 are the nearest, the farthest is 2 units off |  |
| `math_cos_float32` | how far is `cos` from the right answer, for float32? | INFO: 19 of 19 are the nearest, the farthest is 0 units off |  |
| `math_cos_float64` | how far is `cos` from the right answer, for float64? | INFO: 19 of 19 are the nearest, the farthest is 0 units off |  |
| `math_exp_float32` | how far is `exp` from the right answer, for float32? | INFO: 20 of 20 are the nearest, the farthest is 0 units off |  |
| `math_exp_float64` | how far is `exp` from the right answer, for float64? | INFO: 12 of 20 are the nearest, the farthest is 2 units off |  |
| `math_float32_constants` | does a float32 constant converted to float64 keep its literal's own value? | INFO: the float32's, every way |  |
| `math_literals` | which type do float literals have? | INFO: float64 |  |
| `math_literals_ifx` | which type has an `ifx` of two literals? | INFO: float32, and s64 for whole ones |  |
| `math_literals_fraction` | which type has a fraction of two literals? | INFO: float64 |  |
| `math_literals_values` | are fractions of literals worked out in float32, where a float64 is wanted? | INFO: no |  |
| `math_log_float32` | how far is `log` from the right answer, for float32? | INFO: 15 of 15 are the nearest, the farthest is 0 units off |  |
| `math_log_float64` | how far is `log` from the right answer, for float64? | INFO: 14 of 17 are the nearest, the farthest is 1 units off |  |
| `math_pow_float32` | how far is `pow` from the right answer, for float32? | INFO: 37 of 37 are the nearest, the farthest is 0 units off |  |
| `math_pow_float64` | how far is `pow` from the right answer, for float64? | INFO: 27 of 39 are the nearest, the farthest is 341619 units off |  |
| `math_sin_float32` | how far is `sin` from the right answer, for float32? | INFO: 19 of 19 are the nearest, the farthest is 0 units off |  |
| `math_sin_float64` | how far is `sin` from the right answer, for float64? | INFO: 19 of 19 are the nearest, the farthest is 0 units off |  |
| `math_sqrt_float32` | how far is `sqrt` from the right answer, for float32? | INFO: 10 of 10 are the nearest, the farthest is 0 units off |  |
| `math_sqrt_float64` | how far is `sqrt` from the right answer, for float64? | INFO: 11 of 11 are the nearest, the farthest is 0 units off |  |
| `math_tan_float32` | how far is `tan` from the right answer, for float32? | INFO: 15 of 19 are the nearest, the farthest is 1 units off |  |
| `math_tan_float64` | how far is `tan` from the right answer, for float64? | INFO: 15 of 19 are the nearest, the farthest is 1 units off |  |

### Round 11: what sqlite and its ORM rely on

Prepared, not yet run on the official compiler: round 9 went without them. No round has tried `compiler_get_nodes`, which the ORM's filters and its check of `for transaction` are built on.
`nodes_members` says which members and names are missing, all at once. The others then show whether the trees are what the ORM takes them for.

| Probe | Asks | Jacket 0.45.0 | Official |
| --- | --- | --- | --- |
| `import_dir_in_module` | may a module found by name import a folder inside itself with `#import,dir`, and do that folder's names stay out of the program that imports the first? | PASS |  |
| `note_on_struct_options` | does a struct's own note keep its options, and do a few notes after one member stay apart? | PASS |  |
| `note_quoted_text` | may a note hold a quoted text with spaces and commas in it, and does type_info give it back unchanged, quotes and all? | PASS |  |
| `constant_array_indexed` | can a constant array of u64 with values above 2^63, and a constant string, be indexed by a variable at run time? | PASS |  |
| `inserted_hex_escape` | does a string literal in inserted code read \x22 and \xe9 as one byte each? | PASS |  |
| `initializer_in_run` | does Type_Info_Struct.initializer work in #run, on memory from an array, so that a member's default can be looked at? | PASS |  |
| `u64_arithmetic` | do u64 subtraction, addition and multiplication wrap, is >> on u64 unsigned, and may an int give the number of bits? | PASS |  |
| `type_info_union` | does Type_Info_Struct say that a type is a union, as textual_flags & .UNION? | PASS |  |
| `type_info_enum_internal` | does Type_Info_Enum have `internal_type` with `signed`, and `names` and `values` in the same order? | PASS |  |
| `poly_kind_from_run` | can a polymorphic procedure choose its body by a constant enum that `#run` worked out from type info, and use a type that `#run` took out of type info? | PASS |  |
| `poly_local_struct` | can a polymorphic procedure declare a struct of its own that holds a T, and see a *T as a pointer to it? | PASS |  |
| `poly_recursive_insert` | can a polymorphic procedure whose body comes from `#insert #run` call itself for a struct that holds an array of itself? | PASS |  |
| `vector3_members` | how many members does type_info show for Math's Vector3, and do any share memory? | INFO: 6 members, 3 of them over others |  |
| `nodes_members` | do the compiler's syntax nodes have the members, kinds and operators that the ORM's filters (`#code it.age > 3`) and its check of `for transaction` read? | PASS |  |
| `nodes_filter` | what tree does `#code it.age > least && it.name == "x"` give compiler_get_nodes? | PASS |  |
| `nodes_text` | does Program_Print.print_expression write an expression back as code that can be inserted? | PASS: [((twice((p.x) + 1) * list[1]) - (p.y))] |  |
| `nodes_caller` | does #caller_code of a macro give a procedure call with its arguments, as the ORM's `query` reads it? | PASS |  |
| `nodes_body` | in a for_expansion, does `#run f(body)` see the loop's statements through compiler_get_nodes' second result, with names resolved to their declarations and types? | INFO: some nodes: 1 call, 2 uses of a local with a declaration, 0 with a type |  |
| `code_default_constant` | may a constant hold a #code, be the default of a `$where: Code` parameter, and be told from a filter that was passed? | PASS |  |
| `code_struct_parameter` | may a struct have `where: Code` as a parameter, so that a for_expansion over it can work with it while compiling? | PASS |  |
| `report_at_place` | do the ways the ORM reports a mistake in a filter type-check: at a node's place, and at a file, line and character? | PASS |  |
| `constant_procedure_minus_one` | may a constant be the address -1 cast to a procedure type, as SQLite's SQLITE_TRANSIENT is? | PASS |  |
| `temporary_storage_of_its_own` | can a #c_call procedure give a fresh context temporary storage on the stack, as sqlite's does for SQL functions called with no Jai around? | PASS |  |
| `nodes_subscript` | what does compiler_get_nodes give for `it.limits["cpu"]`, `it.sizes[2]` and `-3`? | PASS |  |
| `table_api` | does Hash_Table have what the ORM uses for a `Table(string, T)` in JSON, also through a pointer to a table? | PASS |  |
| `table_type_info` | can a program tell from type info that a type is a `Table(string, T)`, and what T is? | PASS |  |
| `polymorph_alias` | can a polymorphic procedure of a named import be given a name of one's own, and be called by it? | PASS |  |
| `constant_too_large` | can a macro tell that what it was given is a constant of 2^63 or more? | PASS |  |

## Reading the results

- A probe that prints `NOLINE` with a non-zero compile exit didn't compile. With `- verbose`, the message usually says
  which name or directive was not found; a short description in your own words is enough.
- `ws_fail_exit`, `ct_limit`, `stdlib_modules`, the `ws_import_*` probes and the `_reject` probes build other
  programs. On both compilers any
  failed workspace makes the whole compile exit 1; read the probe's line, not the exit code.
- The driver itself uses only `Basic`, `Compiler`, `Process`, `System`, `File` and `File_Utilities`, a `#run`, and the
  flags `-output_path` and `-exe`. If the driver doesn't compile, run the probes by hand as above.

## Files

- `run_all.jai`: the driver.
- `<id>.jai`: one probe each; the comment at the top says what it asks and why.
- `helpers/`: files that some probes load, import or build.
- `meta/`: two prototypes of the planned build system with one small fixture. `build_meta.jai` uses child compilers; run it separately as
  `jai build_meta.jai - all` from inside `meta/`. `build_inproc.jai` starts none; the probe `meta_inproc` runs it. See `meta/README.md`.
- `ROUND.txt`: the probes of the current round, when it doesn't send all of them. The drivers take such names as words: `jai run_all.jai - ws_nested ws_memory`.
- `SHA256SUMS`: the checksum of every other file here, from the committed kit, so a run can check nothing changed
  (`sha256sum -c SHA256SUMS`).
- `.gitattributes` keeps `.jai` files LF (the `string_cr` probe compares bytes); `.gitignore` ignores `.out/` and
  executables.
