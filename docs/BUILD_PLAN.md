# Build system plan: one build.jai for both compilers

A proposal, not yet carried out. The goal, as the user stated it:

- the build doesn't use `jaic -interp`;
- **the build never starts the compiler binary at all.** Everything it compiles is compiled inside the one compiler run that
  runs build.jai, each program in a workspace of its own;
- it works on Jacket and on the official Jai compiler, which has no `-interp` and no `jacket test` (evidence in
  [OFFICIAL_JAI_COMPATIBILITY.md](OFFICIAL_JAI_COMPATIBILITY.md), entries 1-11).

It may run the programs it has compiled (tests, examples, the fetch tool) and system tools (`curl`, `tar`, a C compiler).

**Does it work?** Yes, on Jacket, when one run builds one library. A prototype does it with no second compiler process: a trace of every process
it started shows `jaic` once, against 12 times for the older version. 78 real programs of 20 libraries compiled in one run, and their tests
behave as they do from a compiler each. Three things are worse, and one is a
real limit: Jacket keeps memory for every program it has compiled, so a run that compiles everything, or the ORM's 235 expected compile
errors, outgrows GitHub's machines. [What is worse](#what-is-worse-than-a-compiler-per-program) has the numbers.
**It works on the official compiler too:** in round 6 the in-process prototype printed the expected 15 result lines there and exited 1 as expected (probe `meta_inproc`, official compiler probe report round 6, 2026-12-11, linux-x64). That is
the prototype on its small fixture. No real library has been built that way there.

An earlier version of this page recommended a child compiler per program. That is withdrawn.

## Where the build starts the compiler today

### build.jai

| Line | What it starts | Why |
| --- | --- | --- |
| 3-4, 220, 897 | (usage text) `jaic build.jai -interp -- <command>` | how users run it |
| 232 | `jaic tools/build_libs.jai -interp -- force` in the library's folder | build an archive from source |
| 586 | `jaic tools/verify_fetched.jai -exe .build/verify_fetched.bin` | checksum tool, compiled because hashing under the interpreter is slow (581) |
| 601 | `jaic tools/fetch.jai -exe tools/fetch.bin` in the library's folder | fetcher, compiled because unpacking under `-interp` is slow (599) |
| 704 | `jacket test` in the library's folder | tests |
| 717, 721 | `jaic examples/<name>.jai -import_dir .. -exe examples/<name>.bin` | examples |
| 728, 732 | `jacket build <name>.jai -exe .build/<name>.bin` in an example folder | example folders, so their `jacket.toml` import paths apply |
| 905-908 | `jaic tests/integration/all_bindings.jai -import_dir bindings -exe ...`, and the demo | combined programs |

It also runs what it built (589, 602, 718, 729, 908); that stays. It reads its arguments with
`get_command_line_arguments()` (921), which only works under `-interp`.

### Other Jai files

99 code lines in 24 files start `jaic` or `jacket`:

- **Library build scripts** call build.jai back to get a dependency first: `bindings/llama/tools/build_libs.jai:43` and
  `bindings/whisper/tools/build_libs.jai:41` (ggml), `bindings/sherpa-onnx/tools/build_libs.jai:124` and
  `tools/fetch.jai:23` (onnxruntime). `bindings/faust/tools/build_libs.jai:83` runs itself again with `-interp`.
- **Tests that compile programs**: 22 lines in 13 files of `libs/audio-plugin` (plugin builds such as
  `tests/features.jai:432, 714, 748, 784, 793`; compile-failure checks in `tests/param_scale.jai:217`; probes in
  `tests/clap.jai:360`, `tests/vst3.jai:386`), `ports/staffpad-timestretch/examples/plugin/tests/plugin.jai:40`, and
  `bindings/faust/tests/faust_tests.jai:1271` (`-check`).
- **audio-plugin's build module** `libs/audio-plugin/build/module.jai:285` compiles a small helper with `jaic` from inside
  its metaprogram. The rest of that module already builds in-process with a workspace (lines 46-90).
- **Tests of build.jai itself**: `tests/submodule/check.jai` (52 lines), `tests/example_deps/check.jai` (7),
  `tests/packages/check.jai` (2) run `jaic build.jai -interp -- ...` and `jaic main.jai ...` the way a user would.
- **Tools run with `-interp`**: 117 `tools/*.jai` files have a `main` and are run as `jaic tools/<x>.jai -interp`
  (27 `generate.jai`, 25 `fetch.jai`, 24 `build_libs.jai`, 12 `make_shared.jai`, and audio-plugin's
  `fetch_pluginval.jai`, `run_pluginval.jai`, `build_vst3_validator.jai`, `validate.jai` ...).

### CI and docs

- **Workflows:** 33 of the workflow files run `jaic` or `jacket`. 129 lines in 31 workflows use `-interp`: mostly
  `jaic build.jai -interp -- libs <name>`, `_binding.yml`'s `libs`, `examples` and `test` steps (lines 45, 54, 58), and audio-plugin's
  `jaic tools/fetch_pluginval.jai -interp` and the like. `jacket test` runs directly in the audio-plugin and audio-unit
  workflows. 34 lines build examples with Jacket's `-o`.
- **`.github/actions/setup`:** installs Jacket 0.45.0 from the repository's mirror and patches `jaic`/`jacket` with
  `weaken_glibc.py`. Nothing in it assumes `-interp`; it would only need a step that says which compiler is installed.
- **README:** 10 lines with `-interp` (73-140: `jaic build.jai -interp -- libs ...`, the quick start), `jacket.toml` and
  `jacket run` (110), `jacket dep add` in every library README, and 174 `-interp` lines in 39 Markdown files in all
  (docs/JAI_BINDINGS_GUIDE.md 24, docs/MAKING_BINDINGS.md 10).

The search above finds `"jaic"` and `"jacket"` in `.jai` files. It doesn't find these, which `jacket test` does by itself:

- **251 expected compile errors** in `tests/compile_fail/*.jai` (sqlite/orm 235, sqlite 14, blake3 1, ffmpeg 1), each compiled alone and compared with an
  expected message. `compiler_report` gives 192 of the messages I could classify; `#modify` most of the rest.
- **Examples in doc comments**, compiled and run: 283 in the 20 libraries listed below.
- **One program per library**, built from every `tests/*.jai` without a `main`, not one per file: some files use names that
  another defines.

## The design

### How it's run

```sh
jai  build.jai - test zstd sqlite      # official compiler
jaic build.jai - test zstd sqlite      # Jacket
jaic build.jai - rejections sqlite/orm 3/10
jaic build.jai                         # everything (no arguments: "all")
```

build.jai does its work in `#run,stallable`, writes no executable of its own, and reads its words from
`compile_time_command_line`. [tests/official/meta/build_inproc.jai](../tests/official/meta/build_inproc.jai) is a working
miniature: its `compile_program` is the procedure to grow into build.jai.

1. **One workspace per program:** `compiler_create_workspace`, its own `Build_Options` with a new `import_path` array, a message loop until
   `.COMPLETE`, `compiler_end_intercept`. The same loop does the import check and finds the `@test` procedures.
2. **Tests:** every `tests/*.jai` of a library goes into one workspace, with a small support text added first. Once everything has type-checked, a `main` is added
   that runs the test named on its command line. One compile finds the tests and builds the program. The build
   then runs it once per test.
3. **Set the working folder before each workspace.** It belongs to the whole process: a `#run` in one program that changes it
   changes it for the next (measured). A compiler started on a file runs in that file's folder; a workspace doesn't.
4. **One library per run in CI,** as the workflows already do. `all` is for a developer's machine with memory to spare.

### Reporting results

- The metaprogram sees each failure and goes on, so it can say "3 of 40 failed", with names. The compiler then exits 1.
- **The build never calls `exit`.** It prints everything, writes the same result lines and a last `DONE` line to `.build/results.txt`, and
  if something failed at run time, its last act is `compiler_report` with an error. The official compiler
  loses output printed before `exit(N)` (verified, probes `exit_*`, round 6: of one line none arrives, of 5000 lines 4840). A reported error doesn't cut a process off: on both compilers all 200 lines
  printed before it arrive and the compiler exits 1 (verified, `ws_report_fails`, round 6).
- **CI must check for the `DONE` line as well as the exit code.** If a `#run` in any program being compiled calls `exit(0)`, the whole build ends there with exit
  code 0 (on both compilers; probe `ws_child_exit`, round 6). build.jai removes `results.txt` first, so an early end leaves no `DONE`.

### Expected compile errors

A run in which a program was rightly rejected exits 1, because some workspace failed. Options:

| Option | For | Against |
| --- | --- | --- |
| **A `rejections` command** that always fails, and a small program that reads its output | Works with what is verified on both compilers. Its output names each file and shows the compiler's own messages | Two steps in CI |
| `exit(0)` as the metaprogram's last act | One step. **On both compilers it makes the compiler exit 0 after a failed workspace** (verified, `ws_fail_exit_0`, round 6) | On the official compiler the output printed before it is lost, so the results must come from a file |
| Write the checks as ordinary procedures that return the message, and test those | No failed compile at all; the quickest tests | Doesn't test that the check is wired in. The ORM reports from inside its walk over `#code`, so it needs rewriting |
| `#exists`, or `#modify` that picks another overload | None needed for "this name isn't there" (4 of the tests) | Can't see which message was given |

**Recommendation:** the `rejections` command for what must be a compile error, and move checks into ordinary procedures where the code already separates
checking from reporting (audio-plugin's `collect_params` and presets are the best candidates). `ws_fail_exit_0` answered 0, but output doesn't survive `exit` on the official compiler, so the second step stays.

How `rejections` proves the *reason*: the metaprogram only learns that a workspace failed. The compiler has a message kind `ERROR`, but Jacket's module gives no struct
with its text. So the expected text stays in each file's first line, as now, and a program that build.jai compiled reads the log:

```sh
jaic build.jai - rejections sqlite > rejections.log 2>&1 || true
.build/check_rejections rejections.log     # fails unless every file was rejected with its own message, and the DONE line is there
```

Checked on a real log: all 201 of the first 203 files that were rejected had printed their message (3 needed their `\"` unescaped first). **The other two compiled, though they must not** (`migration_bad_name`,
`migration_repeated_number`). That is a fault in Jacket, not in the design: an error reported by the `#run` of an *unused* constant is lost in an intercepted workspace,
with no message and exit code 0. The same file compiled as a main program, or in a workspace nobody intercepts, fails as it should (probe
`ws_unused_constant`; on the official compiler the metaprogram does see that failure, round 6). Until it's fixed, those tests must use the constant. A library error of that kind in an ordinary test or example would also be missed.

The expected text must be our own message and not the compiler's wording or column, or it can't match on both compilers.

### Every place that starts a compiler, and what replaces it

| Where | Lines | In-process answer |
| --- | --- | --- |
| `build.jai` | 9 | `compile_program`: tools (586, 601), tests (704), examples (717-732), combined programs (905). Source builds (232) compile `tools/build_libs.jai` in a workspace and run it. |
| `bindings/{llama,whisper}/tools/build_libs.jai`, `bindings/sherpa-onnx/tools/{build_libs,fetch}.jai` | 4 | Deleted. build.jai provides `needs` (ggml, onnxruntime) first; the script only checks the archive is there. |
| `bindings/faust/tools/build_libs.jai:83` | 1 | It starts **llvm-faust's** `build_libs`, not itself as this page said before. `needs = ["llvm-faust"]`, as above; its `work=`, `platform=`, `libstdcxx=` options go to both. |
| Tests that build plugins while running: audio-plugin `clap:61`, `au:39`, `features:714, 748, 784, 793`, `presets:696`, `standalone/tests:37`, `denoise:42`, `faust_jit:65`; staffpad `plugin.jai:40` | 11 | **Fixtures:** the library's `jai-libs.toml` names the plugin scripts, build.jai compiles each in a workspace before running the tests, and the tests load the results. The scripts call `build_plugin`, which opens a workspace of its own, so this is a workspace inside a workspace: 17 of audio-plugin's scripts ran that way in one run on Jacket (probe `ws_nested` asks about the official compiler). If that fails there, build.jai imports the build module and calls `build_plugin` itself. A fixture's old output is removed first, so a test can't pass on a stale plugin. |
| Helper programs a test runs: `clap:360`, `vst3:386` | 2 | Fixtures too, with `compile_program`. |
| `libs/audio-plugin/build/module.jai:285` (the LV2 helper) | 1 | A second workspace in the metaprogram that is already running. |
| Expected compile errors: `features:432` (3 cases), `param_scale:217` (7), `presets:280` | 3 | `rejections`. `param_scale` generates its sources, which become committed files. Their messages are our own, so many can move to ordinary tests of the checking procedures. |
| `bindings/faust/tests/faust_tests.jai:1271` | 1 | The case that must compile is an ordinary test; the ones that must not are `rejections`. |
| Maintainer tools: `lv2_c_host/run.jai` (4 plugins), `faust_aot_check/run.jai`, `tools/faust_aot.jai` (2) | 7 | Build commands: `lv2-host` and `faust-aot` build the programs in workspaces and run them. |
| `tests/build_plugin` (was `tests/build_plugin/tests/build_plugin.jai`, run by `jacket test`) | 2 | **Done:** `tests/build_plugin/check.jai` is a metaprogram that compiles each author's build script in a workspace, and the macOS type check as one with `os_target = .MACOS` and `.NO_OUTPUT`. Refusals are in the compiler's output only, so a second program that it compiles reads that. It fails if a file there names a compiler or starts a process but where it may. |
| `tests/packages/check.jai` | 2 | Can be in-process: it compiles one program per unpacked package. A `packages` command. |
| `tests/submodule/check.jai`, `tests/example_deps/check.jai` | 59 | These test the **user's own command line**: they kill builds half way, hold locks from another process and run with no network. That needs a real `jaic build.jai - ...` process. They are programs CI runs, not part of the build, with the compiler's path as an argument. Decision 2. |
| `.github/official-forms/check.jai:770` | - | Not a call: the folder name `jacket`. |
| `libs/shell` | - | Left out of this survey, as asked. |

### What is worse than a compiler per program

Jacket 0.45.0 release, Linux x64, 2026-12-11, in the sandbox, on a machine others were using (load 8 to 18 on 32 cores). The tools are in
[tests/build_inproc/](../tests/build_inproc/). 20 libraries, plus sqlite's two nested modules: blake3, zstd, sodium, sqlite, box2d, opus, miniaudio, ebur128, soxr, rnnoise, taglib, tree-sitter,
kbtextshape, soloud, chromaprint, midi, font, realtime, testkit, dsp. 22 test programs and 56 examples; their `@test`s were built with
Jacket's own discovery plugin, in the workspace.

| | In one compiler run | One compiler each |
| --- | --- | --- |
| 78 programs, three runs each, alternating | 20.3 to 21.3 s | 16.6 to 19.4 s |
| Peak memory | **5.5 GB** | 1.0 GB |
| Failed to compile | 0 | 0 |

Every test program built both ways gave the same result when run (22 of 22 the same counts and exit codes). Run as one process each, 6 of them fail or crash, the same way from either build (miniaudio, opus, taglib, testkit, sqlite and
its ORM). `jacket test` gives every test its own process and temporary folder, which is probably why it doesn't; I didn't run each test that way here. A run on the source toolchain also compiled 78 of 78.

**Memory is kept, per program, and doesn't come back.** The same program compiled over and over in one run:

| Program | Alone in its own compiler | Each further time, in one run |
| --- | --- | --- |
| blake3 `hello` | 339 MB | about 20 MB |
| blake3's tests | about 600 MB | about 20 MB |
| dsp's tests | about 800 MB | about 110 MB |
| the ORM's tests | 1,040 MB | about 370 MB |
| one rejected ORM file | 274 MB | about 85 to 95 MB |

- It is growth, not one large program. What each rejected ORM file adds is more than an example adds but less than the ORM's own tests do. An error isn't the cause: sqlite's 14 other rejections
  added 40 MB each.
- **Asking for fewer messages doesn't help** (every `Intercept_Flags.SKIP_*`), nor does `compiler_destroy_workspace`, which in Jacket only cancels a workspace that hasn't been compiled. Jacket's source keeps the syntax trees that
  compile-time code asks for (`records`, `jaic/src/build/state.rs`) for the whole run, which fits the ORM, whose checks walk `#code`. That cause is inferred, not proven.
- **It also gets slower.** The first ORM rejections took under 0.3 s each, the 200th 1.0 s. In its own compiler, each takes 0.1 s. 250 of them take 24 s that way; in one run, the first 203 took 123 s and 32 GB, when a memory guard stopped it.

**GitHub's machines** (its page "GitHub-hosted runners", public repositories, read 2026-12-11; this repository is public):

| Runner | Memory |
| --- | --- |
| `ubuntu-22.04`, `ubuntu-24.04`, `ubuntu-22.04-arm`, `ubuntu-24.04-arm`, `windows-2025` | 16 GB |
| `macos-15-intel` | 14 GB |
| `macos-15` | **7 GB** |

| One run that builds | Peak | Fits |
| --- | --- | --- |
| one library (dsp 1.2 GB, sqlite with both modules 1.6 GB, font and box2d 0.8 GB, blake3 0.7 GB) | up to 1.6 GB | everywhere |
| audio-plugin's test program, 0.8 GB, or 17 of its plugins, 1.6 GB | up to 1.6 GB | everywhere |
| the 20 libraries above | 5.5 GB | not safely on `macos-15` |
| the whole repository: about 160 programs (41 test folders, 102 examples, 17 plugins) at 64 MB, extrapolated | about 11 GB, more with the large archives' libraries | not on `macos-15`, barely elsewhere |
| all 235 ORM rejections, extrapolated | about 40 GB | nowhere |
| 8, 16 or 17 ORM rejections | 1.2, 1.8, 2.0 GB | everywhere |

So the bound is the number of programs per run: **one library per run, and the ORM's rejections in ten parts** (`rejections sqlite/orm 3/10`). CI starts each part; the build doesn't.
Peaks were measured on linux-x64 only: macOS and Windows are assumed similar. Not measured: the libraries with large archives (faust, llvm-faust, ggml, llama, whisper, sherpa-onnx, onnxruntime, ffmpeg, git2).

**One program's compile-time code can end the whole build.** Asked with one program before and one after it, on both toolchains:

| In a program's `#run` | With a compiler each | In one run |
| --- | --- | --- |
| failed `assert`, null pointer | that one fails | that one fails; the next one builds; exit 1 |
| crash in a C library | that one fails | **everything stops**, exit 121 |
| `exit(7)` | that one fails | **everything stops**, exit 7 |
| `exit(0)` | looks like a success | **everything stops, exit 0**: hence the `DONE` line |
| endless loop | that one fails at Jacket's step limit | **everything stops** at the same limit (after 3 s), because the limit is shared. No limit is known on the official compiler, so CI's own job timeout ends it |

The results before it are already printed and the rest of that library's results are lost. Real libraries do none of this on purpose; binding a C library that `#run` calls (blake3, sqlite) is where a crash could come from.

**Jacket's step limit is one budget for the whole run:** 1,000,000,000 steps, shared by the metaprogram and every workspace's compile-time code. The 78 programs used 11 million, about 1%. With a compiler each, each has a
whole budget.

**Doesn't leak between workspaces** (measured on both toolchains): import paths, options, module parameters, a module of the same name in another folder, globals changed at compile time. **Does leak:** the working folder, and by the same reasoning environment variables (not tried).

Also lost: a time limit on a single compile, compiling several programs at once, and a broken library's error messages staying apart (they appear between our lines, in the order things are compiled).

### What Jacket supports today

Probes run on Jacket 0.45.0 in the sandbox, 2026-12-10:

- **P1 (workspaces):** `jaic build.jai - test zstd`, started from another folder. The metaprogram saw
  `compile_time_command_line == ["test", "zstd"]` and a working directory of the build file's folder. It built
  `hello.jai` (importing a module from an added import path) in a workspace and ran it; built a file of `@test`
  procedures with no `main`, collected the names from `Message_Typechecked.procedure_headers[i].expression.notes`, added
  a `main` calling them with `add_build_string` at `TYPECHECKED_ALL_WE_CAN`, and ran it; and built a broken file, which
  reported `error_code != .NONE`. With the broken file first, the later workspaces still built. **But jaic exited 1**
  whenever any workspace failed, even though the metaprogram handled it. `exit(3)` inside `#run` made jaic exit 3.
- **P2 (budget):** build.jai's own scanning (reading every `jai-libs.toml`, and lexing every example and module file with
  `Jai_Lexer`, which the plan replaces) took 16.5 million interpreter steps, 4 s, in a `#run`: 1.6% of Jacket's default budget of 10^9 steps per run.
- **P3 (names):** in `#run`, `get_path_of_running_executable()` returned jaic's path, and running it with `-version`
  worked. `copy_commonly_propagated_fields`, `BuildCpp.build_cpp_static_lib` and `#library,system,link_always` (called at
  `#run`) all work.
- **P4 (scripts):** a file ending `#run { set_build_options_dc(.{do_output = false}); main(); }` ran with
  `jaic script.jai - libs zstd`, wrote no executable, and saw the words in `compile_time_command_line`;
  `get_command_line_arguments()` was empty.
- **P5 (flags):** `-import_dir`, `-exe`, `-output_path`, `-quiet`, `-no_check`, `-very_debug`, `-o` accepted;
  `-release`, `-release_debug`, `-x64`, `-llvm`, `-no_cwd` rejected as unknown. `--` without `-interp` is an error that
  says to use a lone `-`. A file starting with `#!` builds.

So Jacket supports the whole model now; nothing waits on Jacket.

### What the official compiler showed

From the official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002 (the kit in [tests/official/](../tests/official/README.md); "verified" means the probe ran there
and printed its answer, "inferred" means it comes from an error message or the remote agent's notes):

- **Verified, as Jacket:** `jai x.jai ... - alpha beta` gives `compile_time_command_line == ["alpha", "beta"]`
  (`ctcl_contents`, `dash_args`), and `get_command_line_arguments()` is empty in `#run` (`ct_args_run`).
  `get_path_of_running_executable()` in `#run` names the compiler (`jai-linux`), and the probe driver used it to compile
  every probe with `<file> -output_path <dir> -exe <name>`. `set_build_options_dc(.{do_output = false})`, workspaces with
  `add_build_file` and `Message_Complete.error_code == .NONE`, `output_type = .NO_OUTPUT`,
  `copy_commonly_propagated_fields`, the `@test` discovery pattern (collect notes from `Message_Typechecked`, add `main`
  at `.TYPECHECKED_ALL_WE_CAN`, build and run), `BuildCpp.build_cpp_static_lib` at `#run`, `#foreign` libc calls and our
  own `getenv` in `#run`, `run_command` in `#run`, file writes in `#run`, and the 17 standard modules we import all work.
- **Verified: a failed workspace fails the whole compile there too** (`ws_fail_exit`: exit 1, although the metaprogram
  saw the failure and carried on). The official compiler also still wrote the default workspace's executable in that
  failed compile; Jacket didn't. The metaprogram still sees each failure, the later
  workspaces still build, and it can print "3 of 40 failed" before the compiler exits 1.
- **Verified: no compile-time step limit was hit** in 30 s (250 million loop iterations; `ct_limit`). Jacket stops the
  same loop at 10^9 iterations, which it reaches in 19 s, so the official interpreter ran that loop about 6 times slower.
  Heavy work stays in compiled tools.
- **Inferred: the `Curl` module exists but needs OpenSSL 1.1** at compile time on that machine (`curl_module` failed to
  compile). The plan's system `curl` stands.
- **Verified: system libraries need their `lib` prefix there.** `"libm"` works with `#library,system`,
  `#system_library` and `,link_always`, at run time and from `#run`; a bare `"m"` fails to compile on the official
  compiler, which loads the library at compile time by that name (compatibility entry 18). The 72 bare-name lines
  change to `"libm"`, `"libpthread"` and so on. `"libpthread"`, `"libdl"`, `"librt"` and `"libc++"` are verified too
  (official compiler probe report round 4b, 2026-12-10, linux-x64).
- **Verified: the keyword arguments the build uses** (`run_command`, `create_process`, `visit_files`, `file_list`,
  `file_open`, `read_entire_file`, `make_directory_if_it_does_not_exist`; same report, probes `kw_*`). The build can
  keep passing them by name. The one keyword the repository uses that fails is `New(..., initialized = ...)`
  (compatibility entry 26), which the build doesn't use.
- **Verified: the prototype works there.** [tests/official/meta/](../tests/official/meta/README.md) is this plan's core
  on a made-up fixture: list the libraries, check imports from the compiler's messages, find tests by note, build and run
  them. That version, `build_meta.jai`, runs each compile in a child compiler; `build_inproc.jai`, without one, matched its expected lines there too (round 6). Its `all` printed the same result lines on both compilers and matched its
  expected output (same report). A library that doesn't compile didn't hide the others' results, and the parent's compile
  still exited 0. The official compiler reported one file's tests in a different order than Jacket, so build.jai sorts
  them if their order matters.
- **Verified (official compiler probe report round 5, 2026-12-11, linux-x64):**
  - `exit(3)` in `#run` makes the compiler exit 3 (`run_exit_3`). The build doesn't use it: see "Reporting results";
  - `run_command` in `#run` stops a program at `timeout_ms` and says so, reports the signal that ended one, and captures
    300,000 bytes on each stream (`run_timeout`, `run_signal`, `run_large_output`);
  - an environment variable set in `#run` reaches a child program, (`run_setenv`);
  - the lock's `mkdir`, `getpid` and `kill(pid, 0)`, and `file_move` on a folder, work in `#run` (`run_lock_calls`,
    `run_file_move`);
  - `@timeout(5)` reaches the metaprogram as `timeout(5)` (`header_note_args`), `set_optimization` works on a workspace
    (`ws_optimized`), and `#library,no_dll` links a static archive (`library_no_dll`);
  - the prototype's `list`, `imports` and `test` work on their own (`meta_*`).
- **Verified: `delete_directory_tree` isn't there** (same report, compatibility entry 26). build.jai and
  `tools/build_common.jai` call it 9 times, so the rewrite needs its own: see "Deleting".
- **Verified: the official compiler leaves `.build` folders,** one of them outside the folders the prototype names
  (`meta_leftovers`). The repository's `.gitignore` already ignores `.build/`.
- **Verified (official compiler probe report round 6, 2026-12-11, linux-x64):**
  - the build that starts no compiler works (`meta_inproc`), and what it printed arrived through a pipe;
  - output printed before `exit(N)` is lost (`exit_*`): see "Reporting results";
  - module parameters and compile-time globals start fresh in each workspace, an import path doesn't carry over, and a changed working folder does (`ws_shared_state`),
    as on Jacket. So the build sets the working folder before each program;
  - our own `#foreign` `rmdir` removes an empty folder and refuses a full one (`run_rmdir`).
- **Verified: a workspace inside a workspace needs its folders made** (`ws_nested`, same report). The inner one's object files go to `.build/.build/`, which the official compiler doesn't
  make, and the compile fails. The build makes the folders before it compiles anything. Round 7 asks whether that is enough, and whether `intermediate_path` can be set instead.
- **Verified: the note `@test` alone isn't enough to find tests** (compatibility entry 47): the official standard library has a procedure with it. See "Tests without `jacket test`".
- **Verified: `Jai_Lexer` differs** (an `eat_token` call fails on `#import "Basic";`, compatibility entry 27). build.jai
  stops using it: the import check becomes part of the metaprogram (next section).
- **Checked: a third-party list of differences** (compatibility page, "A list of claimed differences, checked"). The
  real ones (`#assert(expr, "msg")`, `return f();` forwarding several values, `..Any` on a Jai-bodied `#c_call`, `#align`
  on procedure-typed fields, `#scope_file` inside macros, `#module_parameters` inside `#if`, `NewArray`'s `initialized`
  by name) join the CI guard below.

### The import check, from the compiler's own messages

Today build.jai checks that each library and example imports only what its `jai-libs.toml` declares by lexing source
files with `Jai_Lexer` (`check_example_imports` and `imported_libraries`, build.jai:745-873). That is replaced, and no
text scan takes its place: the user decided the check is done by the metaprogram, from what the compiler reports.

- **What it watches.** Every program build.jai compiles (each test file, example and combined program) is compiled in a
  workspace with `compiler_begin_intercept` anyway. The message loop also handles two kinds it ignores today:
  - `.IMPORT`, a `Message_Import` per module imported, with `module_name`, `fully_pathed_filename` (the module's
    file) and `module_type` (`.USER`, `.MAIN_PROGRAM`, ...);
  - `.FILE`, a `Message_File` per file read, with `fully_pathed_filename`, `enclosing_import` (the `Message_Import` of
    the module the file belongs to) and `from_a_string`.

  These names are from Jacket's `Compiler` module (`stdlib/Compiler/contract-records.jai`), which cites public
  official-compiler code for them, such as The Way to Jai's `30.5_compiler_intercept.jai`.
- **Verified on the official compiler (linux-x64; probes `ws_import_messages`, `ws_import_if_branch`,
  `ws_import_failed_compile`, official compiler probe report round 3, 2026-12-10, linux-x64, beta 0.3.002) and on Jacket:** both send `.IMPORT` and `.FILE` messages with those fields, leave
  out imports under `#if false`, and send them for a workspace that then fails. Three differences, so the check relies
  only on what both give:
  - the official compiler sends **no import message for the main program**; Jacket sends one (`module_type
    .MAIN_PROGRAM`);
  - the main program's own files (the file added with `add_build_file` and what it `#load`s) have an **empty
    `enclosing_import`** there; Jacket points them at its `main` import;
  - **`module_type` differs**: a module found on the import path reads `FILE` on the official compiler and `.USER` on
    Jacket.

  So the check uses `module_name` and `fully_pathed_filename` from `.IMPORT` messages, and `enclosing_import` from
  `.FILE` messages, treating an empty one as the main program (on Jacket, also one whose `module_type` is
  `.MAIN_PROGRAM`). It never needs the main program's import message or the `module_type` label.
- **What it compares.** Each import's `fully_pathed_filename` names the library it comes from, by folder (`bindings/<name>/`
  or `libs/<name>/`, today's `library_at`). The compiler has already resolved the import, so the old rules about
  `modules/` folders searched first (`found_before_libraries`) go away. A program may bring in only:
  - a test or a file directly in `examples/`: its library, what that library `needs`, and the test helpers;
  - an example folder with its own `jai-libs.toml`: what that file lists.

  A library that imports something undeclared is caught by its own tests and examples, since they may only bring in its
  `needs`. The messages don't say which file imported which module, so a failure names the program and the library it
  pulled in, not the importing line. `Message_File.enclosing_import` places each loaded file in its module, so a
  library that `#load`s another library's file shows up too; a file with an empty `enclosing_import` belongs to the
  main program.
- **What it costs.** Nothing extra: these are the compiles the build does anyway for tests and examples.
- **Platforms.** An `#import` inside `#if OS == ...` is compiled, and reported, only on that OS (`ws_import_if_branch`,
  verified on both: an import under `#if false` isn't reported). Each platform's CI run checks its own branches; together the
  five platforms cover them.
- **Failed compiles.** Imports and loads are reported before type-checking ends, so a program that then fails still
  shows what it imported (`ws_import_failed_compile`, verified on both compilers).
- **What it can't see.** Files a library has but no program compiles (dead files) aren't checked; today's scan reads
  every `.jai` file in the module. The import check reports them only once something loads them.

### Tests without `jacket test`

Keep the `@test` notes; drop the runner and `Extensions/Testing`:

1. **Checks module.** Grow `libs/testkit` into the repository's test API, in plain Jai: a `Test` struct and the calls
   the tests use (entry 9 of the compatibility page has the counts): `expect`, `expect_equal`, `expect_near`,
   `expect_null`, `require`, the `require_*` forms, `skip`, `fail`, `log`, `run` (subtests), `cleanup`, `temp_dir`.
   `expect_equal`'s messages need the most work (strings, arrays, structs); `type_info` covers that in both compilers.
   Then replace `#import "Extensions/Testing"` with `#import "testkit"` in 163 files: mechanical.
2. **Discovery in build.jai.** Every `tests/*.jai` of a library that has no `main` goes into one workspace, as `jacket test` does. Files with no `@test` are included: others use their names.
   The message loop collects the `@test` procedures **of those files only** (compatibility entry 47) and adds the `main`. They are sorted, since the official compiler reports them in another order.
3. **One process per test**, as `jacket test` does: build.jai runs `<test program> --run <name>` for each test with a
   timeout (default 120 s; `@timeout(n)` read from the notes) and its own temporary folder, so a crash or `exit` ends one test only. Output is shown
   for failures.
4. **Notes kept:** `@timeout` (8 uses), `@should_fail` (1), `@compile_time` (1, run inside the `#run` of the test build),
   `@bench` (7, built only by a `bench` command). Golden programs: a program with a `main` and a `.stdout` beside it
   is built, run, and its output compared (9 today: 6 in `libs/realtime`, 3 in sqlite).
5. **Doc examples** (283 in the 20 libraries above) are compiled by `jacket test` and would be lost. Decision 4.
6. **Lost from `jacket test`:** the leak-checking test allocator, snapshots, `@cases`, `@property`, test filters by
   glob, and its dependency store (rebuilding only what changed). None but the allocator is used here; a leak check can
   be added to testkit later.

### Archives: downloads, SHA-256 and unpacking

Keep the work in a compiled tool, as today, but build the tool in a workspace and make it portable:

- **One fetch tool**, `tools/fetch.jai`, built once per run into `.build/` by build.jai and run per library
  (`fetch <library folder> <version>`), replacing the 25 near-identical `bindings/*/tools/fetch.jai`. It reads the
  library's `jai-libs.toml` and `tools/prebuilts.sha256` as today's `fetch_prebuilt` does.
- **Download:** run the system `curl` (`curl --fail --location --retry 2 -o <part> <url>`), present on the GitHub
  runners and on Windows 10 and later, macOS and Linux. This replaces `Extensions/Http`.
- **Check:** `tools/sha256.jai` (pure Jai, needs `Basic`) over the downloaded file, before anything is unpacked, as now.
- **Unpack:** run the system `tar` (`tar -xf`, which reads `.tar.gz` everywhere and `.zip` with Windows' bsdtar) into a
  folder to one side, then check every unpacked path (no `..`, no absolute paths, no links leading out), and every file's
  SHA-256 against the per-file list, before moving files in. This replaces `Extensions/Archive`. The path checks and the
  move-in order of today's `fetch_prebuilt` stay.
- **Offline, locks, recovery after a killed build:** unchanged; that code is ordinary Jai and runs in the metaprogram.
  The lock code calls `kill`, `getpid` and friends through `POSIX` and `kernel32`, which run at `#run` on both (the
  official interpreter loads dynamic libraries; libc and kernel32 are dynamic).
- **Building from source:** each `tools/build_libs.jai` gets built in a workspace and run as a program (its arguments
  then come from `get_command_line_arguments()`, which is right for a compiled program). The four scripts that call
  build.jai back for a dependency stop doing so: build.jai already orders `needs`, so ggml, onnxruntime and llvm-faust come first.

Running `curl` and `tar` adds two requirements, which the user has accepted for `curl`.

### Generating bindings

The user's decisions: generated bindings stay in git, and the generator runs as part of the build. Jacket's generator writes them, a translator turns its output into Jai
that the official compiler accepts too, and that translated text is the reference copy. The translator is a module being built on `ci/translator`; the build only calls it.

**What a user needs:** nothing. They compile the committed `c/module.jai`, with no generator, libclang, C compiler or source download.

**Providing a library** (`libs`, and everything that comes after it) then also keeps its bindings current, for someone working on this repository:

1. Compare the checksums recorded in `c/generated.sha256`: the headers read, `tools/generate.jai` and what it loads, the translator's version, and the committed output files. (Its options are
   in `generate.jai`.) All the same: nothing runs. This costs hashing a few files, in the compiled tool.
2. Something differs, or the words are `generate <library>`: compile `tools/generate.jai` in a workspace and run it, writing to `.build/generate/<library>/new/`.
3. Translate. Anything the translator couldn't change fails the step, with its list.
4. Compile the result, in a copy of the library. A wrapper imports its `c/module.jai` relative to itself, so an import path can't swap it, and `link.jai` refuses to compile without the archive. So the build copies
   the library's `.jai` files and this platform's archive to `.build/generate/<library>/<library>/`, puts the new file in, and compiles two kinds of program. The library's tests and examples show that the wrapper still fits. They aren't enough: from an
   imported module the compiler checks only what a program uses, so zstd's example still built with a wrong variable and a wrong constant added to its `c/module.jai`. So the build also compiles the
   module as a program's **own** file (`#load "c/module.jai"; main :: () {}`, no output), where everything is checked and both mistakes were errors. The largest archive, faust's, is 264 MB. A failure stops here, exits 1 like any failed compile, and leaves the committed file alone.
5. Only then write the new file and the new checksums, if the text changed. The change shows in `git diff`.

If the archive, `llvm-nm` or libclang is missing, a normal build says "using the committed bindings: <what is missing>" and goes on; an explicit `generate` fails. `generate <library> check` does
steps 2 to 4, compares, writes nothing outside `.build/` and fails on any difference. `generate` by itself does every library.

**Where the reference is made: Jacket on linux-x64.** On any other platform or compiler, step 5 never happens, not even for a changed header; it only compares. This is the one addition to the decision, and it's needed because the
output describes the machine it ran on: for example, ffmpeg's `AVIOContext` has other offsets on Windows, which its script patches by hand. Everyone else is told the bindings are out of date.

**Hand-written files are never overwritten.** The build writes only files that a list in `generate.jai` names and that begin with the generator's marker line. `bindings/audio-unit/c/module.jai` is
hand-written, has no `generate.jai`, and so is never a target. `link.jai` and `c_extra.jai` beside some modules are hand-written too.

**CI, the drift check** (part 5, step 6):

- linux-x64, Jacket: `generate <library> check`. Any difference in text fails. This is the reference.
- The other four platforms, Jacket: types, layouts and values, not text. A small program that build.jai generates from the committed module asserts each struct's size and member offsets, and each enum
  and constant, against a fresh generation there. Differences allowed per platform are listed in the library.
- The official compiler: the same comparison, with its own generator, when someone has run it. Never in CI.

**Running the generator.** It can't run in the build's own `#run` on Jacket: 20 of the 27 scripts failed there. The ones I looked at failed as soon as libclang's callback logged a warning ("cannot suspend compile-time body dependency ... across a native callback"), and the others because their archive wasn't here.
As a compiled program that the build runs, 18 of 27 worked, in 0.04 to 0.16 s each. The other 9 stopped because their archive (faust, ffmpeg, ggml, git2, llama, llvm-faust, onnxruntime, sherpa-onnx, whisper) wasn't here. So: a
compiled program, on both compilers.

**What the 27 scripts have in common** (`bindings/*/tools/generate.jai`):

| | Which |
| --- | --- |
| Reads | headers committed under `vendor/include`. **No script needs a source download.** vst3 and lv2 also write an input file under `.build/` |
| Needs the built archive, for its symbol names through `llvm-nm` | 24: all but clap, lv2 and vst3. So `generate` comes after the archive, and a first build from source can't come from new headers alone |
| Native library | libclang. Jacket's toolchain brings it (`native-libs/<platform>/libclang.so`) |
| Imports | `Basic`, `Bindings_Generator`, and mostly `File` and `String`; clap and lv2 also `File_Utilities` |
| Options, all scripts | `source_files`, `include_paths`, `generate_library_declarations = false`; `footer` in all but clap, lv2 and vst3 |
| `strip_prefixes` | blake3, box2d, kbtextshape, llvm-faust, miniaudio, sherpa-onnx, sqlite, vst3 |
| `visitor` | ffmpeg, kbtextshape, llama, llvm-faust, opus, sodium, sqlite |
| `try_to_preserve_comments` | faust, ggml, git2, llama, llvm-faust, onnxruntime, opus, sherpa-onnx, sodium, sqlite, whisper |
| `generate_compile_time_struct_checks` | ggml, git2, llama, onnxruntime, opus, sodium, sqlite, whisper |
| `extra_clang_arguments` | onnxruntime, sherpa-onnx, zstd |
| `strip_flags` / `alias_original_enum_names` | clap, lv2 / lv2, vst3 |
| Writes `c/module.jai` as it comes | blake3, chromaprint, llvm-faust, miniaudio, opus, sherpa-onnx, taglib |
| Edits the text afterwards | the other 20. vst3 (236 lines), lv2, clap and ffmpeg do the most. They stop when the text they expect to replace is gone, which is what catches a changed generator |
| More than one output | kbtextshape, with `enums.jai` |

Each script gets an output folder as an argument in place of its fixed `c/module.jai`. Some edits repeat what the translator does, such as dropping `#align` on
procedure-typed fields (ffmpeg, clap): those go once it does them. Jacket adds a line `// Generator command: "<program>"` when the script is a compiled program; the comparison leaves it out.

**To fix before the build can rely on it.** From `md/part5/PLAN.md` step 6 and the quality audit, with what I measured here on Jacket 0.45.0 (lines added and removed, against the
committed file):

| State | Libraries |
| --- | --- |
| Generated file doesn't compile | ffmpeg (`AV_NOPTS_VALUE` lost; 97 declarations changed), llvm-faust (old enum names gone in 41 enums) |
| Differs; compiled with its tests here | clap +524 -2, lv2 +279 -3, zstd +191 -44, kbtextshape +82 -14, tree-sitter +61 -30, box2d +41 -21, soxr +25 -19, sodium +21 -18, vst3 +13 -12, ebur128 +8, sqlite +6 -27 |
| Differs, by the audit; archive not here | ggml, git2, llama, onnxruntime, whisper |
| Same as committed (but for the command line) | blake3, chromaprint, miniaudio, opus, rnnoise, soloud, taglib |
| Not listed by the audit, not run here | faust, sherpa-onnx |

**Two committed files already hold a declaration that doesn't compile** when it's used. The check in step 4 found them among the 18 modules whose archives were here: zstd (`c/module.jai:111`, unknown `S32_MAX`) and box2d
(`c/module.jai:404`, a struct literal with too few values). Each stops at its first error, so there may be more. They need fixing in their `generate.jai` before that check can be switched on.

The differing ones need reading, not only compiling: typed and untyped constants swap in zstd, sodium and git2, which changes inferred types, and box2d's committed callbacks are typed as pointers to procedures.

**Round 8 finished that trial** (official compiler library trial report, round 8, 2026-12-11, linux-x64): all 25 generator steps passed. Both `tools/generate.jai` scripts ran unchanged there, what they made agrees with the committed modules on every fact the kit compares, and
sherpa-onnx with the generated module transcribed a clip.

**What the round 6 trial showed** (official compiler library trial report, round 6, 2026-12-11, linux-x64; `ci/official-libs`), for sherpa-onnx and ebur128:

- The official module loads and runs inside `#run`, with no library of ours to install. Both `tools/generate.jai` scripts, as they were before `tools/translate`, ran unchanged.
- `libraries` with `identifier`, `generate_library_declarations`, `include_paths`, `strip_prefixes`, `try_to_preserve_comments`, `extra_clang_arguments`, `footer` and `add_generator_command` are accepted, and the files
  show their effect. It reads symbols from a static archive.
- **The facts agree.** Its modules, compared on Jacket with the committed ones through `type_info`, have the same 1267 facts for sherpa-onnx and 139 for ebur128: sizes, offsets, types, enum members, procedure types. Each library passes all its
  tests on Jacket with the official module in place of the committed one.
- **The text differs:** blank lines and aligned names, no `#c_call` beside `#foreign`, layout checks as a loop over `type_info(T).members` in one `#run`. So text can't be compared between the generators.
- It writes the command line, with the machine's folders, at the top of the file. **The scripts need `add_generator_command = false`,** which works on both.
- **In `#run`, Jacket's generator fails for ebur128** when it logs something from a C callback, and works as a compiled program. The official one works in `#run`.
- Not tried: `visitor`, and the scripts of the other bindings.

### Deleting

The official compiler has no `delete_directory_tree`, and a wrong deletion once cost the user real files. So the build hardly deletes, and can't be aimed:

- A file the build wrote is overwritten or removed by name. A download is unpacked in a new, numbered folder under `.build/` and moved into place.
- One procedure clears a folder, for what must go (a fixture's old output, an unpacked archive, the lock and the "before-build" folder). It takes **no path**: only a library found in the repository and one of a
  fixed list of kinds. It puts the path together itself, from `#filepath`.
- It refuses, and says so, if any part of that path is a link or has `..`, or if anything inside is a link. It never follows one. It deletes the files it finds, then the empty folders from the deepest up, with
  our own `#foreign` `rmdir` (probe `run_rmdir`), which can't remove a folder with something in it.
- Its tests follow AGENTS.md. The decision "may this be cleared?" is a separate procedure that deletes nothing, and only that is given bad input. Real deletion is tested on folders the test has made in the sandbox.

### File by file

| File | Change |
| --- | --- |
| `build.jai` | `#run` metaprogram as above. `compile_program` replaces lines 586, 601, 717, 721, 728, 732, 905; discovery replaces 704; source builds (232) build and run `build_libs` as a program; new `rejections`, `generate`, `packages` commands and fixtures. Drop `Extensions/Environment` (44) for a `#foreign` `getenv`/`GetEnvironmentVariableW`; drop `Jai_Lexer` (45) and `check_example_imports`/`imported_libraries` (745-873): the import check moves into the workspace message loop. Its 7 `delete_directory_tree` calls become the procedure above. |
| `tools/build_common.jai` | download through `curl`, unpack through `tar`; `is_offline` with the local `getenv`; no `Extensions/*`. |
| `tools/check_rejections.jai` (new) | reads a `rejections` log, compares it with each file's first line. |
| `tools/fetch.jai` (new) | the one fetch tool. |
| `bindings/*/tools/fetch.jai` (25) | removed; their `VERSION` repeats the `version` key of `jai-libs.toml` (zstd: both `1.6.0-1`). |
| `bindings/{llama,whisper,sherpa-onnx,faust}/tools/*.jai` | no calls back into build.jai or `jaic`; `needs` says it. |
| `bindings/*/tools/generate.jai` (27) | take an output folder; compiled and run by the build. |
| `bindings/*/tools/{make_shared,...}.jai` | compiled by the build in a workspace and run as programs. |
| `tools/package.jai` | share build.jai's `jai-libs.toml` parser instead of `Extensions/Toml`. |
| `tools/verify_fetched.jai` | unchanged (already portable); built by a workspace. |
| `libs/testkit` | becomes the test API; no `Extensions/*`. |
| 163 test files | `#import "Extensions/Testing"` to `#import "testkit"`. |
| 251 `compile_fail` files | first line keeps our own message only, without the compiler's wording, line and column; constants that only exist to be rejected are used. |
| `libs/audio-plugin/build/module.jai:285` | build the LV2 helper in a second workspace instead of `jaic`. |
| audio-plugin, staffpad, faust tests that run `jaic` | fixtures and `rejections`. |
| `tests/build_plugin` | done: a metaprogram with workspaces (`<compiler> tests/build_plugin/check.jai -`, then the program it compiles reads the output). |
| `tests/submodule/check.jai`, `tests/example_deps/check.jai` | programs CI runs, with the compiler's path as an argument. |
| `bindings/git2/module.jai`, `bindings/tree-sitter/module.jai`, `bindings/sqlite/orm/{extras,filter,compile_check}.jai`, `libs/realtime/atomics.jai`, `libs/dsp/benches/filters.jai` | remove Jacket-only imports and names (compatibility entries 23, 24, 28): these break consumers, not just our build. |
| 46 `jacket.toml` | can stay for Jacket users; the new build.jai gets import paths from `jai-libs.toml` (a new `import_path` key) or a fixed rule (`..` for a library, plus `libs/` when it uses testkit). |
| workflows | `jaic build.jai -interp -- X` to `jaic build.jai - X`, followed by a check for the `DONE` line; `jacket test` to `jaic build.jai - test <name>`; example builds through build.jai; `-o` dropped (optimization set in the metaprogram). `_binding.yml` and audio-plugin-*.yml carry most of it. |
| `README.md`, docs, library READMEs | commands as `jai build.jai - ...` with a note that Jacket's command is `jaic`; `jacket dep`/`jacket run` kept as a Jacket-only extra. |

### A compatibility check in CI

No one outside the beta can run the official compiler, so CI can't build with it. `.github/official-forms/` on trunk already fails on forms the official compiler rejects. Once the build is ported it also
refuses `-interp`, `"jaic"`, `"jacket"`, `get_path_of_running_executable` and `Extensions/` outside an allowlist (the two user-command tests, Jacket-only tools in `tests/official` and `tests/build_inproc`).

## What can't be done compatibly, and the options

1. **Proving it works on the official compiler.** Not from here: the compiler isn't public. The prototype passed as a probe (`meta_inproc`, round 6); the real build needs a round of its own.
2. **Exiting 0 after an expected compile error,** without losing the output: `exit(0)` works there too, but the lines printed before it are lost. See "Expected compile errors". *Reporting* "3 of 40 failed" works on both.
3. **`jacket test`'s extras** (per-test leak checks, snapshots, filters, rebuilding only what changed): rebuilt in
   testkit and build.jai only as needed; incremental test builds are lost.
4. **Unpacking** without Jacket's Extensions needs `tar` on the machine (all CI runners and current desktop OSes have it).
5. **Jacket's command-line conveniences**: `-o` and `-os`/`-target` cross-compile checks (docs/MAKING_BINDINGS.md:254-256)
   have no shared spelling. Optimization moves into the metaprogram; cross-compile checks stay documented as Jacket-only,
   or move to `Build_Options` fields whose official names are UNKNOWN.
6. **Memory on the official compiler** is unknown (probe `ws_memory`, asked again in round 7). If it keeps as much as Jacket, the same rule holds: one library per run.

## Order of work

1. This page, the prototype and the probes (done, on `ci/build-inproc`). Round 6 ran them on the official compiler, and round 7 asks what it left open.
2. Library modules users import: remove `Extensions/*` and Jacket-only names (git2, tree-sitter, sqlite/orm, realtime,
   dsp benches). Independent of the build, and the most valuable for consumers.
3. **The build's core:** `list`, `libs` with the one fetch tool, `examples`, the import check, results and the `DONE` line, deleting. Beside the old build.jai on a branch, both run in CI until they agree.
4. **`generate`,** straight after, since the user wants it early and it needs only the core. First the translator (`ci/translator`), then the generators above in three groups: the 7 that agree already, which prove the command; the 16 that differ,
   read one by one, with a drift check each; ffmpeg and llvm-faust. Automatic regeneration is switched on per library once its check passes.
5. testkit as the test API; switch the 163 imports. Still run by `jacket test`, so CI keeps passing.
6. `test` with discovery, fixtures for audio-plugin and staffpad, `rejections` and its reader. `jacket test` stays in CI beside it until both give the same tests and results for every library.
7. Workflows, README and docs move to `jaic build.jai - ...`; the old entry points and per-library fetch scripts go.
8. The CI guard.

## Decisions for the user

1. **Expected compile errors:** the `rejections` command with a program that reads its log (recommended); wait for `exit(0)` to be probed; or rewrite the checks as ordinary procedures only.
2. **`tests/submodule` and `tests/example_deps`:** may they keep starting a compiler, as programs CI runs that act as a user (recommended)? Otherwise about 40 cases move into workflow steps, and those that kill a build half way can't be kept as they are.
3. **One library per compiler run as the rule,** with the ORM's 235 rejections in ten parts that CI starts (recommended). The alternative is fewer of them: many test one rule in several spellings.
4. **Examples in doc comments:** write a small extractor in build.jai, as later work, and keep `jacket test` in CI for them until then (recommended); or stop compiling them.
5. **Regenerating writes the committed file only on linux-x64 with Jacket** (recommended); elsewhere it only compares.
6. **Test runner scope:** is one-process-per-test with timeouts enough (recommended to start with), or do you want testkit's own leak checking too?
7. **Keep `jacket.toml` files** for Jacket users (recommended), or remove them once build.jai no longer reads them?
