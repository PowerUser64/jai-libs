# build_meta: a prototype build system for both Jai compilers

A small prototype of the build system that [docs/BUILD_PLAN.md](../../../docs/BUILD_PLAN.md) proposes for jai-libs:
one metaprogram, `build_meta.jai`, that does its work at compile time and runs the same way on Jacket and on the official
Jai compiler. It works on a tiny made-up set of libraries in `fixture/`, so its output can be compared line by line
between the two compilers.

Everything in this folder is the project's own code and text. It uses only `Basic`, `Compiler`, `File`,
`File_Utilities`, `Process` and `System` from the standard library, and the fixture imports only `Basic`. Its output
never contains standard-library names, paths or messages.

## Run it

From inside this folder (use the full path of your compiler if it isn't on `PATH`):

```sh
jai build_meta.jai - all          # list, imports, then test for every library, compared with fixture/expected.txt
jai build_meta.jai                # the same as "- all"
jai build_meta.jai - list         # one line per library
jai build_meta.jai - imports      # the import check for every library
jai build_meta.jai - test alpha   # one library's tests (alpha, beta, gamma or delta)
```

Jacket's compiler is called `jaic`: `jaic build_meta.jai - all`. Words for the metaprogram go after a lone `-`; the
tool writes no executable of its own.

**Exit code:** `all` exits 0 when its result lines match `fixture/expected.txt` exactly, and 1 otherwise. `list`,
`imports` and `test` print their lines and exit 0 (1 for `test` with an unknown library). An unknown command prints a
usage line and exits 2.

## What it does, and what it starts

| Command | What happens |
| --- | --- |
| `list` | Finds each `fixture/<folder>/jai-libs.toml`, reads the small part of TOML it uses (`name`, `version`, `needs = [...]`, comments) and prints one `LIB` line per library. Nothing is compiled. |
| `imports` | For each library, starts the running compiler again on this file (`- worker-imports <library>`). That child compiles each `examples/*.jai` of the library in a workspace with no output, with `fixture/` on the import path, and watches the compiler's import and file messages. Each imported module or loaded file is mapped to a fixture library by the folder it lives in. The parent compares those libraries with the library itself plus its `needs` (and theirs, and so on). |
| `test <library>` | Starts a child compiler (`- worker-tests <library>`) that compiles the library's `tests/*.jai` in a workspace with no output and collects the procedures noted `@test` from the compiler's type-checked messages: no text scanning. The parent then writes `.out/<library>/runner/runner.jai`, which `#load`s the test files and calls the test named on its command line; builds it by running the compiler as a child (`runner.jai -import_dir <fixture> -output_path <dir> -exe runner`); and runs the runner once per test with a 20 s timeout. A test fails through the fixture's own assert helper, `fixture/checks/module.jai` (`check`, `check_equal`, `check_text`), which records the first failed check and prints the result line when the test returns. |
| `all` | `list`, `imports`, then `test` for every library, then the comparison with `fixture/expected.txt` and a summary line. |

Why child compilers: a workspace that fails to compile makes the whole compile exit 1 on both compilers, even when the
metaprogram handles the failure (probe `ws_fail_exit`). Every compile of fixture code therefore happens in a child
compiler, one per library and step, so a library that doesn't compile (`delta`, on purpose) still lets the others
report, and the parent's own compile never fails.

**Programs started:** the running compiler (found with `get_path_of_running_executable()`), two or three times per
library, and the generated test runners. Nothing else; no network.

**Where it writes:** only `.out/` in this folder: `.out/<library>/worker-imports/` and `worker-tests/` (the children's
output folders, normally empty), and `.out/<library>/runner/` (the generated `runner.jai` and its executable). The official
compiler also makes `.build` folders of its own: inside those, and one outside `.out/` (probe `meta_leftovers`, round 5). Delete
`.out/` and `.build/` to clean up.

## The version without child compilers

`build_inproc.jai` has the same commands, fixture and result lines, and **never starts a compiler**. It is what the build plan now
proposes. Everything is compiled in workspaces of the one compiler run, and the only programs it starts are the test programs it
built.

```sh
jai build_inproc.jai - all        # also: list, imports, test <library>
```

- **The exit code of `all` is 1 even when everything matches,** because `delta` fails to compile on purpose and a failed workspace fails the compile. So the
  verdict is the summary line ("matches fixture/expected.txt: yes"), which is also the last line of `.out/inproc/results.txt`. On a mismatch
  it prints `MISSING` and `UNEXPECTED` lines, says `no`, and reports an error of its own; the exit code is 1 again.
  With a library that compiles, such as `test alpha`, the exit code is 0, even though one of its tests fails on purpose, as in `build_meta.jai`.
- It never calls `exit`, since output printed before it may be lost (round 6's `exit_*` probes ask). A run fails by `compiler_report`.
- The compiler's own messages about `delta` appear between our lines. `build_meta.jai` hides them in a child.
- Tests are found and built in one compile: a support text is added first, and a `main` once everything has type-checked. Tests run in name order.
- It writes only `.out/inproc/`.

Run on Jacket 0.45.0, Linux x64, 2026-12-11, release toolchain and source build: `all` matched `fixture/expected.txt` on both (7 PASS, 4 FAIL, 4 LIB), in about 1.2 s. A
trace of every process started (`strace -f -e trace=execve`) shows `jaic` once, the system linker and the 6 test runs; the same trace of `build_meta.jai` shows `jaic` 12
times. Changing an expected line gave `MISSING`, `UNEXPECTED` and `no`. It has not run on the official compiler.

## The fixture

| Library | `needs` | What it shows |
| --- | --- | --- |
| `alpha` | (none) | A clean library. Of its three tests, `deliberately_wrong_sum` fails on purpose; `not_a_test` has no `@test` note and must never run. |
| `beta` | `alpha` | Imports alpha and declares it: the import check passes. Two passing tests. |
| `gamma` | (none) | Imports alpha **without declaring it**: the import check must fail. Its one test passes. |
| `delta` | (none) | Its module has a type error on purpose, so its example and tests don't compile. Shows that one broken library doesn't hide the others' results. |

`fixture/checks/` is the test helper, not a library (it has no `jai-libs.toml`). `fixture/expected.txt` holds the
lines `all` must print.

## What each line means

| Line | Meaning |
| --- | --- |
| `=== ... ===` | A header or summary; not compared. The summary of `all` says whether the result lines matched `fixture/expected.txt`, and how long it took. |
| `LIB <name> <version> needs <a,b or ->` | One library from `list`. |
| `FAIL list <folder>: <problem>` | Its `jai-libs.toml` couldn't be read, or names a library that isn't in the fixture. |
| `PASS imports <library>` | Every example compiled and brought in only the library itself and what it declares. |
| `FAIL imports <library>: imports <x> without declaring it` | An example (through the library or directly) imported fixture library `<x>`, which isn't in `needs`. |
| `FAIL imports <library>: loads a file of <x> without declaring it` | The same, through `#load` of a file in `<x>`'s folder by the main program. |
| `FAIL imports <library>: fixture/<library>/examples/<file> did not compile` | That example failed to compile (the imports it brought in before failing are still checked). |
| `FAIL imports <library>: the import check stopped early (child compile exit N)` | The child compiler ended without its final line: something this tool didn't expect. |
| `PASS test <library>.<test>` | The test ran and every check passed. |
| `FAIL test <library>.<test>: <message>` | The first check that failed, in the test's own words; or `timed out after 20 s`, `ended (exit N) without a result`, `ended by signal N without a result`. |
| `FAIL test <library>: fixture/<library>/tests did not compile` | Discovery's compile failed, so no test ran. |
| `FAIL test <library>: ...` | Also: no test files, no `@test` procedures, the generated runner didn't build, or discovery stopped early. |
| `MISSING <line>` / `UNEXPECTED <line>` | (`all` only) A line in `fixture/expected.txt` that wasn't printed, or a result line that isn't in it. |

Lines that start with `@@meta ` are how a child talks to the parent; they are read from the child's output and never
printed.

## Results

### Jacket

Jacket 0.45.0, Linux x64, 2026-12-10, in a sandbox; the release toolchain and a source build of 0.45.0 printed the same
lines. From this folder:

```
$ jaic build_meta.jai - list
=== build_meta list: 4 libraries in fixture/ ===
LIB alpha 0.1.0 needs -
LIB beta 0.2.0 needs alpha
LIB delta 0.1.0 needs -
LIB gamma 0.1.0 needs -
=== list done: 0 PASS, 0 FAIL in 2 ms ===
[exit 0]
$ jaic build_meta.jai - imports
=== build_meta imports: 4 libraries ===
PASS imports alpha
PASS imports beta
FAIL imports delta: fixture/delta/examples/broken.jai did not compile
FAIL imports gamma: imports alpha without declaring it
=== imports done: 2 PASS, 2 FAIL in 869 ms ===
[exit 0]
$ jaic build_meta.jai - test alpha
=== build_meta test alpha ===
PASS test alpha.adds_small_numbers
PASS test alpha.greets_by_name
FAIL test alpha.deliberately_wrong_sum: 2 + 2 is 4, expected 5
=== test done: 2 PASS, 1 FAIL in 270 ms ===
[exit 0]
$ jaic build_meta.jai - test delta
=== build_meta test delta ===
FAIL test delta: fixture/delta/tests did not compile
=== test done: 0 PASS, 1 FAIL in 148 ms ===
[exit 0]
$ jaic build_meta.jai - all
=== build_meta all: 4 libraries, OS=LINUX CPU=X64 ===
LIB alpha 0.1.0 needs -
LIB beta 0.2.0 needs alpha
LIB delta 0.1.0 needs -
LIB gamma 0.1.0 needs -
PASS imports alpha
PASS imports beta
FAIL imports delta: fixture/delta/examples/broken.jai did not compile
FAIL imports gamma: imports alpha without declaring it
PASS test alpha.adds_small_numbers
PASS test alpha.greets_by_name
FAIL test alpha.deliberately_wrong_sum: 2 + 2 is 4, expected 5
PASS test beta.doubles_a_sum
PASS test beta.doubles_zero
FAIL test delta: fixture/delta/tests did not compile
PASS test gamma.triples_seven
=== all done: 7 PASS, 4 FAIL, 4 LIB lines; matches fixture/expected.txt: yes (0 missing, 0 unexpected); 1538 ms ===
[exit 0]
```

(`[exit N]` is the shell's exit code, added by the script that ran the commands.) The 4 FAIL lines are all expected:
`all` exits 0 because they match `fixture/expected.txt`. Changing one expected line made `all` print a `MISSING` and an
`UNEXPECTED` line and exit 1; run from another folder (`jaic /path/to/build_meta.jai - all`), it printed the same
lines.

### Official compiler

Official compiler probe report round 4b, 2026-12-10, linux-x64, integrity check passed, no version reported. Only `all`
was run. It matched `fixture/expected.txt`, and the compiler exited 0:

```
$ jai build_meta.jai - all
=== build_meta all: 4 libraries, OS=LINUX CPU=X64 ===
LIB alpha 0.1.0 needs -
LIB beta 0.2.0 needs alpha
LIB delta 0.1.0 needs -
LIB gamma 0.1.0 needs -
PASS imports alpha
PASS imports beta
FAIL imports delta: fixture/delta/examples/broken.jai did not compile
FAIL imports gamma: imports alpha without declaring it
PASS test alpha.adds_small_numbers
PASS test alpha.greets_by_name
FAIL test alpha.deliberately_wrong_sum: 2 + 2 is 4, expected 5
PASS test beta.doubles_zero
PASS test beta.doubles_a_sum
FAIL test delta: fixture/delta/tests did not compile
PASS test gamma.triples_seven
=== all done: 7 PASS, 4 FAIL, 4 LIB lines; matches fixture/expected.txt: yes (0 missing, 0 unexpected); 1684 ms ===
```

The result lines are the same as Jacket's, but **beta's two tests came in the other order**: the official compiler
reported `doubles_zero` before `doubles_a_sum`, which is first in the file. The comparison ignores order. A build that
wants a stable order has to sort the tests itself.

## What the building blocks rest on

Verified on the official compiler by the probe kit in `..` (linux-x64, beta 0.3.002): `#run` with
`set_build_options_dc(.{do_output = false})`; words after a lone `-` in `compile_time_command_line`; workspaces with
`compiler_begin_intercept` and the message loop; `.IMPORT` and `.FILE` messages (only `module_name`,
`fully_pathed_filename` and `enclosing_import` are read; an empty enclosing import is the main program; the official
compiler sends no import message for the main program, and `module_type` isn't read); `@test` discovery from
`Message_Typechecked` with a `main` added at `.TYPECHECKED_ALL_WE_CAN`; `output_type = .NO_OUTPUT`;
`get_path_of_running_executable()` and a child compiler with `<file> -import_dir/-output_path/-exe ... - <words>`;
`run_command` in `#run` with `working_directory`, `capture_and_return_output` and `timeout_ms`; file writes and deletes
in `#run`; `visit_files` with `visit_directories` and `follow_directory_symlinks`.

Verified by the official run of `all` above (each is used on the way to lines that matched):

- `visit_files` called inside `#run`.
- A `.NO_OUTPUT` workspace with an added `main` (each part verified separately).
- A generated file that `#load`s `../../../fixture/...` and imports a module (`checks`) that the loaded file imports too.

Verified since (official compiler probe report round 5, 2026-12-11, linux-x64), by probes in `..`:

- `list`, `imports`, `test alpha` and `test delta` run on their own, each with the expected lines and exit 0 (`meta_list`,
  `meta_imports`, `meta_test`, `meta_test_broken`).
- `exit(3)` inside `#run` makes the compiler exit 3 (`run_exit_3`).
- What `all` leaves behind (`meta_leftovers`): the 3 runners and their sources in `.out/`, no executable from delta's failed
  compiles, and the compiler's `.build` folders.

Not known yet: whether everything printed before `exit(N)` reaches a program reading the compiler's output through a pipe
(`run_exit_after_output` was ambiguous).

Keyword arguments to standard procedures are used only where the probes verified those names (`run_command`,
`visit_files`); everything else is positional.

## What to look for in the official output

Written before round 4b's run, which showed every line expected here; kept for later runs.

- **The `FAIL imports gamma` line**: it shows the compiler's import messages reached the check. `PASS imports gamma`
  would mean alpha's import wasn't seen or wasn't mapped to its folder (a different `fully_pathed_filename` spelling).
- **`PASS imports alpha` and `beta`**: a `FAIL ... imports alpha/beta` there would mean a file was mapped to the wrong
  library, or a `#load` was classed wrongly (`enclosing_import`).
- **delta's two FAIL lines, with every other library's lines still present**: that's the isolation by child compiler.
  A missing block of lines, or `stopped early`, would mean a child's output was lost when its compile failed.
- **The test lines**: names found by discovery, and `deliberately_wrong_sum`'s message. `ended (exit N) without a result`
  would point at the generated runner or at running it.
- **The summary line and the exit code**: `matches fixture/expected.txt: yes` with exit 0. If the lines match but the exit
  code isn't 0, or a mismatch exits 0, `exit()` inside `#run` behaves differently.
- **Leftover files:** whether `.out/delta/worker-imports/` or `worker-tests/` holds an executable after the run (the
  official compiler wrote the default workspace's executable in a failed compile in probe `ws_fail_exit`).
