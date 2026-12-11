# Build system plan: one build.jai for both compilers

A proposal, not yet carried out. Today's build needs Jacket: it runs as `jaic build.jai -interp -- <command>`, and it
starts `jaic` and `jacket` as child processes. The official Jai compiler has no `-interp` mode, treats `--` as its own
options, isn't called `jaic`, and has no `jacket test` (evidence in [OFFICIAL_JAI_COMPATIBILITY.md](OFFICIAL_JAI_COMPATIBILITY.md),
entries 1-11). This page proposes a build that runs as a metaprogram, the way official-compiler projects build, and
works on Jacket today. Decisions for the user are collected at the end.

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

## The proposal

### How it's run

```sh
jai  build.jai - libs zstd sqlite      # official compiler
jaic build.jai - libs zstd sqlite      # Jacket
jaic build.jai                         # everything (no arguments: "all")
```

build.jai becomes a metaprogram. It writes no executable of its own and does its work in `#run`:

```jai
#import "Basic";
#import "Compiler";
#import "Process";
#import "File";
#import "File_Utilities";
#import "String";

#run,stallable build();     // Focus's form; plain `#run build()` also works on Jacket

build :: () {
    set_build_options_dc(.{do_output = false});
    set_working_directory(#filepath);
    arguments := metaprogram_arguments();          // see below
    ... the same commands as today: list, libs, test, examples, integration, demo, all ...
    if failed.count exit(1);
}

main :: () {}  // official how-tos give a build file an empty main; harmless on Jacket

// What follows a lone "-". Jacket gives only those words; a Way to Jai example shows the official list starting
// with the file name and "-", so drop up to and including a "-" if there is one.
metaprogram_arguments :: () -> [] string {
    all := get_build_options().compile_time_command_line;
    for all if it == "-" return array_view(all, it_index + 1);
    return all;
}
```

Every program it builds (tests, examples, tools, combined programs) gets its own workspace:

```jai
build_program :: (source: string, output_folder: string, name: string, import_dirs: [] string,
                  optimized := false, add_test_main := false) -> bool {
    w := compiler_create_workspace(name);
    options := get_build_options(w);
    copy_commonly_propagated_fields(get_build_options(), *options);
    options.output_executable_name = name;
    options.output_path = output_folder;
    paths: [..] string;
    array_add(*paths, ..options.import_path);
    array_add(*paths, ..import_dirs);
    options.import_path = paths;
    if optimized set_optimization(*options, .OPTIMIZED);
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(source, w);
    failed := false;
    while true {
        message := compiler_wait_for_message();
        if message.kind == {
          case .TYPECHECKED; if add_test_main collect_tests(cast(*Message_Typechecked) message);
          case .PHASE;       if add_test_main maybe_add_test_main(cast(*Message_Phase) message, w);
          case .COMPLETE;    failed = (cast(*Message_Complete) message).error_code != .NONE; break;
        }
    }
    compiler_end_intercept(w);
    return !failed;
}
```

Each piece of that is verified on the official compiler in [raylib-jai](https://github.com/ahmedqarmout2/raylib-jai/blob/6dc884af32e40b3f2c32c47c4b3f082a484a2bb8/src/example_compiler.jai)
`src/example_compiler.jai:339-384` (beta 0.3.001; commented out there in favor of a child compiler), Focus's
`first.jai` and The Way to Jai chapter 30 (see the compatibility page, entry 13).

Programs that are built are then run with `run_command(..., timeout_ms = ...)` as today. Nothing runs `jaic`,
`jacket` or `-interp`.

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
  failed compile; Jacket didn't. So problem 2 below holds on both compilers.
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
  them, each compile in a child compiler. Its `all` printed the same result lines on both compilers and matched its
  expected output (same report). A library that doesn't compile didn't hide the others' results, and the parent's compile
  still exited 0. The official compiler reported one file's tests in a different order than Jacket, so build.jai sorts
  them if their order matters.
- **Verified (official compiler probe report round 5, 2026-12-11, linux-x64):**
  - `exit(3)` in `#run` makes the compiler exit 3, so `if failed.count exit(1);` above reports failure (`run_exit_3`);
  - `run_command` in `#run` stops a program at `timeout_ms` and says so, reports the signal that ended one, and captures
    300,000 bytes on each stream (`run_timeout`, `run_signal`, `run_large_output`);
  - an environment variable set in `#run` reaches a child program, so `JAI_LIBS_COMPILER` works (`run_setenv`, question 2);
  - the lock's `mkdir`, `getpid` and `kill(pid, 0)`, and `file_move` on a folder, work in `#run` (`run_lock_calls`,
    `run_file_move`);
  - `@timeout(5)` reaches the metaprogram as `timeout(5)` (`header_note_args`), `set_optimization` works on a workspace
    (`ws_optimized`), and `#library,no_dll` links a static archive (`library_no_dll`);
  - the prototype's `list`, `imports` and `test` work on their own (`meta_*`).
- **Verified: `delete_directory_tree` isn't there** (same report, compatibility entry 26). build.jai and
  `tools/build_common.jai` call it 9 times, so the rewrite needs its own: delete the files, then the empty folders.
- **Verified: the official compiler leaves `.build` folders,** one of them outside the folders the prototype names
  (`meta_leftovers`). The repository's `.gitignore` already ignores `.build/`.
- **UNKNOWN: whether output printed before `exit(N)` can be lost** when a program reads the compiler's output through a
  pipe, as CI does. `run_exit_after_output` got exit 1 and no lines, which a compile error in its child source would also
  give. Round 6 asks again.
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
2. **Discovery in build.jai.** For each library, each `tests/*.jai` (from what `jacket.toml`'s `[test] paths` says today)
   that holds `@test` procedures is built in a workspace with the library's import paths. The metaprogram collects the
   `@test` procedures and their notes, and at `TYPECHECKED_ALL_WE_CAN` adds a `main` that lists the tests or runs the one
   named on its command line. This is the pattern of jai-format's `tests/tests.jai` and The Way to Jai 37.2, and probe P1.
   Files without `@test` and without `main` (helpers such as `tests/common.jai`, loaded by others) are skipped.
3. **One process per test**, as `jacket test` does: build.jai runs `<test binary> --run <name>` for each test with a
   timeout (default 120 s; `@timeout(n)` read from the notes), so a crash or `exit` ends one test only. Output is shown
   for failures.
4. **Notes kept:** `@timeout` (8 uses), `@should_fail` (1), `@compile_time` (1, run inside the `#run` of the test build),
   `@bench` (7, built only by a `bench` command). Golden programs: a `tests/*.jai` with a `main` and a `.stdout` beside it
   is built, run, and its output compared (1 today: `libs/realtime/tests/producer_stops_with_full_ring`).
5. **Lost from `jacket test`:** the leak-checking test allocator, snapshots, `@cases`, `@property`, test filters by
   glob, and its dependency store (rebuilding only what changed). None but the allocator is used here; a leak check can
   be added to testkit later.

Tests that compile programs themselves (audio-plugin, staffpad, faust) can't build in-process, since a test program
isn't a metaprogram. Two options, for the user (question 2):

- **Fixtures:** build.jai builds what they need (plugins, probes) before running the tests, in workspaces, and the
  tests only load the results. Fits most of audio-plugin's builds.
- **Compiler handed down:** build.jai sets an environment variable such as `JAI_LIBS_COMPILER` to
  `get_path_of_running_executable()`, and the test runs that compiler with flags both share (`-import_dir`, `-exe`,
  `-output_path`). raylib-jai compiles its examples this way on the official compiler. Needed for tests whose point is a
  compile error (`tests/param_scale.jai:217`), since a failed workspace makes Jacket's whole run fail (P1).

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
  build.jai back for a dependency stop doing so: build.jai already orders `needs`, so ggml and onnxruntime come first.
  faust's self-call becomes a second program or a procedure.

Running `curl` and `tar` adds two requirements; the alternative is to keep `Extensions/Http`/`Archive` in the tool
behind a switch, which makes the tool Jacket-only (question 3).

### File by file

| File | Change |
| --- | --- |
| `build.jai` | `#run` metaprogram as above; arguments from `compile_time_command_line`; `build_program` with workspaces replaces lines 586, 601, 717, 721, 728, 732, 905; tests as above replace 704; source builds (232) build and run `build_libs` as a program; drop `Extensions/Environment` (44) for a `#foreign` `getenv`/`GetEnvironmentVariableW`; drop `Jai_Lexer` (45) and `check_example_imports`/`imported_libraries` (745-873): the import check moves into the workspace message loop (`.IMPORT` and `.FILE` messages, see "The import check"); usage text uses `jai build.jai - ...`. |
| `tools/build_common.jai` | download through `curl`, unpack through `tar`; `is_offline` with the local `getenv`; no `Extensions/*`. |
| 72 lines in 19 files with bare system-library names (e.g. `bindings/box2d/c/link.jai:14-15`) | `"m"` to `"libm"`, `"pthread"` to `"libpthread"`, and so on (compatibility entry 18). |
| `tools/fetch.jai` (new) | the one fetch tool. |
| `bindings/*/tools/fetch.jai` (25) | removed; their `VERSION` repeats the `version` key of `jai-libs.toml` (zstd: both `1.6.0-1`). |
| `bindings/{llama,whisper,sherpa-onnx,faust}/tools/*.jai` | no calls back into build.jai or `jaic`. |
| `bindings/*/tools/{generate,make_shared,...}.jai` | maintainer scripts: either compiled and run (`jai x.jai && ./x`), or end with `#run { set_build_options_dc(.{do_output=false}); main(); }` and read `compile_time_command_line`. One helper in `build_common.jai` returns the arguments either way. |
| `tools/package.jai` | share build.jai's `jai-libs.toml` parser instead of `Extensions/Toml`. |
| `tools/verify_fetched.jai` | unchanged (already portable); built by a workspace. |
| `libs/testkit` | becomes the test API; no `Extensions/*`. |
| 163 test files | `#import "Extensions/Testing"` to `#import "testkit"`. |
| `libs/audio-plugin/build/module.jai:285` | build the LV2 helper in a second workspace instead of `jaic`. |
| audio-plugin, staffpad, faust tests that run `jaic` | fixtures or `JAI_LIBS_COMPILER` (question 2). |
| `tests/submodule/check.jai`, `tests/example_deps/check.jai`, `tests/packages/check.jai` | run `$JAI_LIBS_COMPILER build.jai - ...`; they test the user's command line, so they keep starting a compiler. |
| `bindings/git2/module.jai`, `bindings/tree-sitter/module.jai`, `bindings/sqlite/orm/{extras,filter,compile_check}.jai`, `libs/realtime/atomics.jai`, `libs/dsp/benches/filters.jai` | remove Jacket-only imports and names (compatibility entries 23, 24, 28): these break consumers, not just our build. |
| 46 `jacket.toml` | can stay for Jacket users; today `jacket test` and `jacket build` read them, and the new build.jai gets import paths from `jai-libs.toml` (a new `import_path` key) or a fixed rule (`..` for a library, plus `libs/` when it uses testkit). |
| workflows | `jaic build.jai -interp -- X` to `jaic build.jai - X`; `jacket test` to `jaic build.jai - test <name>`; example builds through build.jai; `-o` dropped (optimization set in the metaprogram). `_binding.yml` and audio-plugin-*.yml carry most of it. |
| `README.md`, docs, library READMEs | commands as `jai build.jai - ...` with a note that Jacket's command is `jaic`; `jacket dep`/`jacket run` kept as a Jacket-only extra. |

### A compatibility check in CI

No one outside the beta can run the official compiler, so CI can't build with it. A cheap guard instead: a job that
fails when a tracked `.jai` file outside an allowlist uses an AVOID pattern from the compatibility page
(`Extensions/`, `-interp`, `"jaic"`, `"jacket"`, `BUILD_OS`, `black_box`, `@Interpolates`, bare system-library names such as
`#system_library "m"` (compatibility entry 18), `#assert(` with a comma, `#align` after a procedure type, `#scope_file` inside a
macro, `#module_parameters` inside `#if`, `initialized =` in a `NewArray` or `New` call (the claimed-differences section, entry 26);
`get_command_line_arguments` inside `#run` code paths can't be grepped and stays a review item). It would be a compiled
Jai tool or a few `grep` lines in `no-binaries.yml`'s style.

## What can't be done compatibly, and the options

1. **Proving it works on the official compiler.** Not possible from here: the compiler isn't public. Options: rely on
   the evidence and the CI guard; or ask a beta user later (the user's call; nothing here contacts anyone).
2. **A failed program fails the whole run, on both compilers** (P1; official: `ws_fail_exit`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002), so build.jai can't both report "3 of 40 failed" and exit 0
   for an expected compile error in-process. Options: accept it (a failed build fails the run anyway); or run
   compile-failure checks through the compiler handed down (`JAI_LIBS_COMPILER`).
3. **`jacket test`'s extras** (per-test leak checks, snapshots, filters, rebuilding only what changed): rebuilt in
   testkit and build.jai only as needed; incremental test builds are lost.
4. **HTTP and unpacking** without Jacket's Extensions need `curl` and `tar` on the machine (all CI runners and current
   desktop OSes have them). Option: keep Jacket's modules behind a switch, Jacket-only.
5. **Jacket's command-line conveniences**: `-o` and `-os`/`-target` cross-compile checks (docs/MAKING_BINDINGS.md:254-256)
   have no shared spelling. Optimization moves into the metaprogram; cross-compile checks stay documented as Jacket-only,
   or move to `Build_Options` fields whose official names are UNKNOWN.
6. **Speed:** workspaces compile one after another in one process, as today's children do; no loss expected, not measured.

## Order of work

1. This page and the compatibility page (done, on `ci/jai-compat`).
2. Library modules users import: remove `Extensions/*` and Jacket-only names (git2, tree-sitter, sqlite/orm, realtime,
   dsp benches). Independent of the build, and the most valuable for consumers.
3. testkit as the test API; switch the 163 imports. Still run by `jacket test`, so CI keeps passing.
4. New build.jai (workspaces, discovery, fetch tool), run side by side with the old one in CI on a branch until both
   agree on every library.
5. Workflows, README and docs move to `jaic build.jai - ...`; the old entry points and per-library fetch scripts go.
6. The CI guard.

## Questions for the user

1. **In-process workspaces or a child compiler?** Workspaces need no compiler path, but a failed workspace fails the
   whole compile on both compilers (verified on the official compiler, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002), so they can't report "3 of 40
   failed" or expect a compile error. A child compiler found with `get_path_of_running_executable()` is what raylib-jai
   does on the official compiler, isolates failures, and is verified on both (the probe driver itself works this way,
   with `<file> -output_path <dir> -exe <name>`, and so does the prototype, tests/official/meta/). Recommendation (mine, for you to overrule): run each program as a
   child compiler; keep workspaces only where the metaprogram must see messages (test discovery), where a failure
   should fail the run anyway.
2. **Tests that compile programs** (audio-plugin, staffpad, faust): fixtures built by build.jai, or the compiler handed
   down in `JAI_LIBS_COMPILER`?
3. **Downloads:** system `curl` and `tar` (portable), or keep Jacket's HTTP and archive modules (Jacket-only)?
4. **Test runner scope:** is one-process-per-test with timeouts enough, or do you want testkit's own leak checking too?
5. **Keep `jacket.toml` files** for Jacket users, or remove them once build.jai no longer reads them?
6. **Order:** start with step 2 (consumer-facing modules), which fixes real breakage for official-compiler users now,
   before the build itself?
