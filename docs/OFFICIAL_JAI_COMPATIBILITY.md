# Compatibility with the official Jai compiler

This repository is built and tested with [Jacket](https://github.com/matteopolak/jacket) 0.45.0, an independent
implementation of Jai. The official compiler, by Jonathan Blow's company Thekla, is in closed beta, and we can't run
it. This page records which patterns we may use, which we must not because the official compiler lacks them or
behaves differently, and which are still unknown. The plan for a build system that works on both compilers is in
[BUILD_PLAN.md](BUILD_PLAN.md).

Status of this page: first draft, 2026-12-10, updated with the official compiler's reports up to round 18 (see
"Official compiler probes" under Sources). Much of the repository has been changed to follow it.

## How to read an entry

- **OK**: exists in both compilers, with evidence for the official one.
- **AVOID**: Jacket-only, or the official compiler behaves differently. Each AVOID entry says what to use instead.
- **UNKNOWN**: no public evidence either way. Each one says how it could be settled.

Each claim about the official compiler is marked **verified** (seen in a primary source or in the code of a project
that builds with the official compiler) or **inferred** (reasoned from such sources, not seen directly).

"Repo use" counts come from `grep` over the tracked `.jai` files at trunk `66837d8`, leaving out `libs/shell`
(paused): 1,009 files. Counts are lines / files.

## Sources

Jacket (pinned source, commit [`c2da850`](https://github.com/matteopolak/jacket/tree/c2da850608b910feeb6b6e96f6a048a2835ded4a),
the `jacket/` submodule; links below are to that commit, written `J:` + path):

- **J:README.md:20**: "Jacket is unofficial ... built solely from public Jai code and public videos and talks ... it will
  almost certainly differ from Jai in small and large ways."
- **J:docs/extensions/README.md:3**: "`stdlib/Extensions/` holds the modules that only Jacket has."
- **J:docs/tools/cli.md**: jaic's command line. Line 20: `-check` and `-interp`; lines 48-49: a lone `-` starts the
  metaprogram's arguments, `--` the program's, and `--` is an error without `-interp`.
- **J:docs/compiler/audit/surface.tsv** ([README](https://github.com/matteopolak/jacket/blob/c2da850608b910feeb6b6e96f6a048a2835ded4a/docs/compiler/audit/README.md)):
  every language item jaic implements, with the number of files in Jacket's corpus of public Jai repositories that use
  it. The corpus leaves out repositories with a `jacket.toml` and those of people who filed issues on Jacket, so a
  corpus hit is public code written for the official compiler. `none` means no public source was found: the
  audit README says such an item "is documented as jaic's own design". Cited below as **audit row N**.
- **J:docs/sources/citations/*.jsonl**: for each standard-library declaration, the public repositories, streams and
  posts that use or show it. Used here to check that a declaration exists in the official modules.
- **J:docs/compiler/compile-time-limits.md** and **J:crates/jaic-cli-args/src/tuning.rs:45**: the `#run` step budget.
- **J:docs/extensions/testing.md:111**: how `jacket test` finds tests.

Official compiler (public material only):

- **[Way]** *The Way to Jai*, Ivo Balbaert, [github.com/Ivo-Balbaert/The_Way_to_Jai](https://github.com/Ivo-Balbaert/The_Way_to_Jai/tree/7cb2ea307ddb8594c84770c328462090093c5d43)
  (commit `7cb2ea3`, 2026-12-04), a book written against the beta. Its sections can predate the newest beta.
  Chapters cited by file: `book/02B_Compiler_command_line_options.md` ([Way 02B]), `book/30A_Integrated_build_system.md`,
  `book/30B_Manipulating_the_build_process.md`, `book/26A_Metaprogramming.md`, `book/32A_Working_with_processes.md`,
  `book/37A_Testing.md`, `book/08A_Modules_-_Structuring_the_code_of_a_project.md`, `book/03A_Compiling_and_running_your_first_program.md`.
- **[Wiki]** [Jai Community wiki](https://github.com/Jai-Community/Jai-Community-Library/wiki), commit `7b0c486`.
- **[raylib-jai]** [ahmedqarmout2/raylib-jai](https://github.com/ahmedqarmout2/raylib-jai/tree/6dc884af32e40b3f2c32c47c4b3f082a484a2bb8),
  MIT, README.md:5 "Tested with Jai version: beta 0.3.001", on Windows, Linux and macOS. The most recent project seen.
- **[SQLite]** [rezich/SQLite](https://github.com/rezich/SQLite/tree/28311b802c20d6e811bfb4d50af6898010f2704b), last
  real commit "updated for compiler beta 0.1.091" (2024-09-23). It has no license, so it is cited by file and line and
  never copied. Evidence for "existed in beta 0.1.091", not for the current beta.
- **[Focus]** [focus-editor/focus `first.jai`](https://github.com/focus-editor/focus/blob/bfa9e4aa83f074304fddcda7847174597d9b03f1/first.jai),
  a well-known editor built with the official compiler.
- **[jai-format]** [orangelightning219/jai-format `tests/tests.jai`](https://github.com/orangelightning219/jai-format/blob/fd54bd115351fe6895613910915ccfae36fed8d4/tests/tests.jai),
  a test runner written as a metaprogram.
- **[jai-outliner]** [DaseinPhaos/jai-outliner `main.jai`](https://github.com/DaseinPhaos/jai-outliner/blob/37c38f5916d9997a71113bcc45c0cc38e5612857/main.jai).

Probes: small programs run on Jacket 0.45.0 inside the sandbox on 2026-12-10 (P1 to P5, described where used and in
[BUILD_PLAN.md](BUILD_PLAN.md#what-jacket-supports-today)).

Official compiler probes: the kit in [tests/official/](../tests/official/README.md) (113 probes in round 2, each our own
code asking one question), run by a beta user's agent on the official compiler. Cited as **official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002**
(probe `<id>`). Round 2 checked every probe file against the checksums sent and found them unmodified; round 1
(46 probes, same compiler, no integrity check) agreed with it on every probe that hadn't changed, so round 2 is cited.
Round 2's report withholds the version line; the version comes from round 1. The user keeps the report; only behaviour from it is used here (whether a probe compiled, exit codes, the
probes' own output lines, error messages with official text removed). In the entries below, **verified (probe)** means
the probe ran there and printed its answer; **inferred (report)** means it comes from a compiler error message or the
remote agent's own notes. One platform only: linux-x64.

Round 4b (169 probes, the same integrity check, passed) is cited as **official compiler probe report round 4b,
2026-12-10, linux-x64**. Its version line is blank, so no beta number is given for it. It repeated every probe of rounds
2 and 3 and no answer changed, so entries that cite those rounds stand. Only its generated sections are used here, not
the remote agent's notes. The same goes for round 5 (189 probes), cited as **official compiler probe report round 5,
2026-12-11, linux-x64**: no version, no changed answer.

Round 6 had two parts, both with the integrity check passed and no version. The probes (209) are cited as **official compiler probe report round 6, 2026-12-11, linux-x64**; no answer from round 5
changed. The library trial, four real libraries run by the kit in `tests/official/libs/` on branch `ci/official-libs`, is cited as **official compiler library trial report, round 6, 2026-12-11, linux-x64**.
**inferred (type-checked)** means that a program got as far as writing object files there, so the compiler had accepted its
source, but it was never run.

The library trial ran again in rounds 7 and 8, cited the same way, with the integrity check passed and no version. Round 8's probes (11, all about NaN) are cited as **official compiler probe report round 8, 2026-12-11, linux-x64**.

Round 9 had both parts again, with the integrity check passed and no version: 25 libraries, cited as **official compiler library trial report, round 9, 2026-12-12, linux-x64**, and four probes, cited as **official compiler probe report round 9, 2026-12-12, linux-x64**.

Round 10 had both parts, with the integrity check passed and no version: 25 libraries, cited as **official compiler library trial report, round 10, 2026-12-12, linux-x64**, and ten probes, cited as **official compiler probe report round 10, 2026-12-12, linux-x64**.
**The trial's check of itself failed:** three of its own tests had the wrong outcome, because its `expect_near` takes a NaN there (entry 49). So at least 92 of its 627 passed tests say only that they ran: see [OFFICIAL_STATUS.md](OFFICIAL_STATUS.md).
Where an entry says **inferred (round 10)**, the report shows a number or a place, and the cause comes from our code and from runs on Jacket.

Round 11 had both parts, with the integrity check passed and no version: all 37 libraries, cited as **official compiler library trial report, round 11, 2026-12-12, linux-x64**, and 74 probes, cited as **official compiler probe report round 11, 2026-12-12, linux-x64**.
Its check of itself passed. **Inferred (round 11)** means the same as for round 10.

Round 12 had both parts, with the integrity check passed and no version: 11 libraries and the one that will replace shell, cited as **official compiler library trial report, round 12, 2026-12-12, linux-x64**, and 53 probes, cited as **official compiler probe report round 12, 2026-12-12, linux-x64**. Its check of itself passed. **Inferred (round 12)** means the same.

Round 13 had both parts, with the integrity check passed and no version: 22 libraries and the one that will replace shell, cited as **official compiler library trial report, round 13, 2026-12-12, linux-x64**, and 45 probe files, cited as **official compiler probe report round 13, 2026-12-12, linux-x64**. Its check of itself passed. **Inferred (round 13)** means the same.

Round 14 was small, with the integrity check passed and no version: blake3, box2d, audio-plugin, sqlite's ORM and the new shell, cited as **official compiler library trial report, round 14, 2026-12-12, linux-x64**, and one probe, cited as **official compiler probe report round 14, 2026-12-12, linux-x64**. Its check of itself passed.

Round 15 was small too, with the integrity check passed and no version: llvm-faust, faust, dsp, git2 and sqlite's ORM, cited as **official compiler library trial report, round 15, 2026-12-12, linux-x64**, and one probe, which passed, cited as **official compiler probe report round 15, 2026-12-12, linux-x64**. Its check of itself passed.
Three small programs of the trial's own failed: in each, one `#run` fills a global array and another, which gives a constant, reads it and finds it empty. **Inferred (round 15):** nothing makes the second wait for the first, and that compiler took them in another order than that of the text. Don't rely on the order of two `#run`s: let one need the other's result.
That `context.default_allocator` can be taken in `#run`, with `push_allocator`, by setting `context.allocator`, and with `,,`, is verified there (all of them compile and run).

Round 16 had sqlite's ORM and the new shell, and the same probe, which passed. The integrity check passed, and there's no version. It's cited as **official compiler library trial report, round 16, 2026-12-12, linux-x64**. Its check of itself passed.
In rounds 15 and 16, one test file of the ORM, `tests/agree.jai`, was refused with "Undeclared identifier 'n'", in text that a macro inserts with `#insert,scope(call)`. `n` is a variable of the caller's. **Inferred (round 16):** the call is `count_dynamic(db, Plain, sql_condition(Plain, "n = ? or n = ?", n, 5))`, a macro call as an argument of a polymorphic procedure's call. As an argument of a procedure that isn't polymorphic, and on a line of its own, `sql_condition` with variables works there. What exactly is refused isn't shown.

Round 17 was a user's own project with jai-libs as a git submodule, 6 programs and 2 audio plugins, and the same probe, which passed. The integrity check passed, and there's no version. It's cited as **official compiler library trial report, round 17, 2026-12-12, linux-x64**. 8 of its 16 steps passed: the README's first program (zstd), blake3 with absolute paths, Faust with its LLVM from a build file, and a plugin built with `build_plugin`, which is right as CLAP and VST3. The other 8 have three causes, in entries 6 and 60.

Round 18 was round 17's project again, with absolute paths, jai-libs' folders first in its build file, a plugin that names libm, and a third plugin that uses blake3. Beside it: the one download with all libraries, as a folder `modules/` beside a program, with blake3 and zstd as they are in it, and the question which of our 37 names the compiler finds without jai-libs. The probe was the same, and passed. The integrity check passed, and there's no version. It's cited as **official compiler library trial report, round 18, 2026-12-12, linux-x64**.
23 of its 26 steps passed: every program of the project and the README's commands (entry 6), the three plugins, built with `build_plugin` (entry 60): as CLAP each loaded and did what it should, and Trim as VST3 and LV2 opened, processed, and left the signal alone at 0 dB, and blake3 from `modules/`. The 3 that failed are the one download's program with zstd, in the three ways of finding `modules/`. Its zstd is the published package 1.6.0-1, which has `.continue` (entry 103). Trunk's zstd has `._continue`, and has compiled there and passed its tests (round 11).

### What works there

**Verified (official compiler library trial report, round 8, 2026-12-11, linux-x64):** sherpa-onnx, midi, ebur128 and blake3, with the examples and tests that the trial's kit runs, and the bindings generator on the headers of
sherpa-onnx and ebur128: 192 PASS, 1 FAIL (entry 49), 11 SKIP. That is the whole claim: one platform, linux-x64, and four libraries. See [tests/official/libs/](../tests/official/libs/README.md).

## Summary

| # | Pattern | Status | Repo use |
| --- | --- | --- | --- |
| 1 | `jaic file.jai -interp` (run `main` in the interpreter) | AVOID | 102 code lines in `.jai`, 129 lines in 31 workflows, 174 lines in 39 `.md` |
| 2 | Build scripts starting `jaic`/`jacket` as a subprocess | AVOID (as written) | 99 lines in 24 `.jai` files |
| 3 | Program arguments after `--` | AVOID | every `-interp -- ...` command |
| 4 | Metaprogram arguments after a lone `-`, read from `compile_time_command_line` | OK (probe: same as Jacket) | 0 |
| 5 | The compiler is called `jaic` | AVOID (name) | 1,006 lines in 338 files |
| 6 | `-import_dir`, `-exe`, `-output_path`, `-quiet` | OK, but a relative `-import_dir` goes by the source file's folder there, and not by the one where the compiler is started | most commands |
| 7 | `-o`, `-check`, `-os`, `-cpu`, `-target` flags | AVOID | `-o` 34 lines, `-check` 5 |
| 8 | `-release`, `-x64`, `-llvm`, `-no_cwd` flags | AVOID (official-only: Jacket rejects them) | 0 |
| 9 | `jacket test`, `@test` with `Extensions/Testing` | AVOID | `@test` 1,689 / 199; `Extensions/Testing` 163 files |
| 10 | `libs/testkit` | AVOID until ported (imports `Extensions/Testing` and `Extensions/Environment`) | 14 files |
| 11 | `jacket.toml`, `jacket dep`, `jacket build`/`run` | AVOID | 46 `jacket.toml`; `jacket dep` in every library README |
| 12 | `#run` and compile-time execution | OK (probes); no step limit seen on the official compiler | 607 / 225 |
| 13 | Metaprogram with workspaces and a message loop (`Compiler` module) | OK (probes); a failed workspace fails the whole compile on both | 2 files (audio-plugin's build module) |
| 14 | `get_command_line_arguments()` inside `#run` | AVOID (probe: empty on both) | 83 / 80 (all in programs run with `-interp`) |
| 15 | `#module_parameters`, `#import,dir`, `#import,file`, `#load` | OK (probes) | 2 / 29 / 30 / 423 files |
| 16 | `#load,file`/`,dir`/`,string` | AVOID | 0 |
| 17 | `#library`, `#system_library`, `#foreign`, `#library,no_dll` | OK | 178 / 99 / 7,209 / 148 lines |
| 18 | `#system_library,link_always`, `#library,system,link_always` | OK with `lib`-prefixed names (probes: `"libm"`, `"libpthread"`, `"libdl"`, `"librt"`, `"libc++"`); AVOID bare names (`"m"`) | 72 lines / 19 files |
| 19 | Calling a static-only (`no_dll`) library from `#run` | AVOID | blake3's `#if #run shared_build_loads(...)` pattern needs a `.so` |
| 20 | `#bake_arguments`, `#insert`, `#code`, `#must`, `#add_context`, `#caller_location`, `#char`, `xx`, `ifx`, `using,only`, `#type,distinct`, `,,` context arguments | OK (most by probe) | see entry |
| 21 | `#string` here-strings, `#string,cr` | OK (probe: `,cr` gives CRLF on both) | 87 / 60; `,cr` 0 |
| 22 | Notes such as `@Param(min=0,max=100)` read through `type_info` | OK (probe: `=`, `,`, `%` kept) | 216 / 50 |
| 23 | `@Interpolates` | AVOID | 1 (sqlite/orm) |
| 24 | `BUILD_OS`, `BUILD_CPU`, `black_box`, `atomic_*_order`, `#jaic_type`, `s128`, `float128`, `<<<=` | AVOID | `BUILD_OS/CPU` 7 lines (sqlite/orm); `black_box` 8 (dsp benches); `atomic_*_order` 2 (realtime) |
| 25 | `IS_CROSS_COMPILING` | OK (probe) | 1 |
| 26 | Stdlib: `Basic`, `File`, `File_Utilities`, `Process`, `Thread`, `String`, `Sort`, `Hash_Table`, `Compiler`, `POSIX`, `Math`, `Bindings_Generator`, `BuildCpp`, `System` | OK (probes: modules and the parameter names we use), except `New(..., initialized = ...)` and `delete_directory_tree`: AVOID | see entry |
| 27 | `Jai_Lexer` | AVOID outside Jacket-only tooling: names exist, but `eat_token` behaves differently (probe) | 1 (build.jai) |
| 28 | `Extensions/*` (Testing, Environment, Http, Archive, Toml, Json, Regex, SIMD, Deflate); official `Curl` | AVOID | 198 lines / 184 files, 5 of them library modules |
| 29 | `Compiler` API: Jacket-only entries | AVOID | 0 |
| 30 | `Code_Node` APIs (`compiler_get_nodes`, `Code_Procedure_Call`) | OK (names), details inferred | 74 / 5 (sqlite/orm) |
| 31 | `type_info` and `Type_Info_*` | OK | 133 / 22 |
| 32 | `#!` shebang line | OK | 0 |
| 33 | Working directory at compile time | OK if set explicitly | build.jai sets it |
| 34 | Compile-time step budget | Jacket-only limit; none hit on the official compiler in 31 s | — |
| 35 | `align_of`, `offset_of` | AVOID (trial: don't exist) | layout checks: being replaced on `ci/translator` |
| 36 | One module imported in two ways (`#import,file "c/module.jai"` and `#import "library/c"`) | AVOID passing values between them (trial: two modules, with different types) | every binding's raw API |
| 37 | `#import "folder/module"`, a name with a slash | UNKNOWN, probably OK (inferred: type-checked) | raw APIs, `Extensions/Testing` |
| 38 | `ifx` of plain numbers where an unsigned type is wanted | AVOID (trial) | midi (fixed on `ci/official-libs`) |
| 39 | `cast(Type) info` from a `*Type_Info` | AVOID (trial: "Invalid cast.") | not counted |
| 40 | `%%` for a percent sign in a format string | AVOID (probe) | not counted |
| 41 | `#exists(NAME)` of an unknown name | OK (probe: false) | see entry |
| 42 | `#program_export` on a variable; on a struct of C procedures | OK (probes), if it's a variable: a constant's procedures are null | `libs/audio-plugin/clap/export_clap.jai` |
| 43 | `#insert,scope(call) "name"` with no semicolon in the text | AVOID (probe) | sqlite/orm `filter.jai` |
| 44 | Plain `atomic_store` and `atomic_load` as sequentially consistent | AVOID (probe: they aren't) | `libs/realtime` doesn't rely on it |
| 45 | Output printed in `#run` before `exit(N)` | AVOID relying on it (probe: lost) | the build never calls `exit` |
| 46 | Object files' folder, `.build/` | Make it first (probe, trial) | nested workspaces, read-only sources |
| 47 | Taking every procedure noted `@test` for a test of ours | AVOID (trial) | test discovery |
| 48 | Backticks in macros (`` `return ``) | AVOID: deprecated (trial: the compiler's own warning); `return,invoker` is its replacement | none on trunk |
| 49 | Comparisons with a NaN | AVOID `if a == b`, which is taken with a NaN, and `a != b`, `<`, `<=`, `>`, `>=` as values (probes). AVOID `!=`, `<`, `<=`, `>`, `>=` beside `&&` and `\|\|`, and the last four under `!`, but for `x == x && x > 0` (probes). `!(x == y)`, `!(x == x)`, `x == x && x > 0` and `!(x == x && x > 0)` are OK alone as a condition, as a value and as an argument (probes). Beside `&&` and `\|\|`, `x == y` is OK, and so is `!(x == x)` before `&&` and beside `\|\|` (probes) | changed. `!=` beside `&&` and `\|\|` hasn't been searched for |
| 50 | A struct member `name: type_of(name)`, for an argument `name` | AVOID (trial: "circular dependencies") | sherpa-onnx, whisper, llama: changed on `ci/sherpa-official` |
| 51 | Linking a static archive | OK (trial), if it doesn't ask for an executable stack | sherpa-onnx's linux-x64 archive up to 2.0.3-5 did |
| 52 | Enum members written with `=` | AVOID (trial): `NAME :: 1;` | chromaprint, llvm-faust: changed |
| 53 | `float16` | AVOID outside `#if #exists(float16)` (trial: undeclared) | onnxruntime: changed |
| 54 | `.{}` for a fixed array | AVOID (trial) | vst3: changed. A search by type found no other, in all libraries but audio-plugin and shell |
| 55 | An integer that isn't a literal, where a float is wanted | AVOID in comparisons, arguments and struct members (trial); OK in arithmetic | dsp, soloud, box2d: changed |
| 56 | `#modify` on a struct, reached while an overload is tried | AVOID (trial: returning false is an error) | dsp: changed |
| 57 | A type called `Complex` in a library | AVOID (trial: Math has one) | dsp: `Dsp_Complex` |
| 58 | An `#import` without a name inside `#if #exists(NAME)`, or inside an `#if` that asks a `#run` of the same file | AVOID (trials; why is inferred) | realtime and opus's tests: changed |
| 59 | `#elsewhere` data from a library under another name | Failed once (trial: internal compiler error) and works in five probes. The cause isn't known | sodium's tests: changed |
| 60 | C archives that need libgcc | AVOID (trial: undefined `__popcountdi2`) | blake3, box2d, kbtextshape: new archives needed; git2, ffmpeg, faust, llvm-faust: not done |
| 61 | Notes with `@Module_Asm` (module assembly) | AVOID: Jacket's own | `libs/audio-plugin`, behind `#if #exists(BUILD_OS)` |
| 62 | The ending of `output_executable_name` | Differs: the official compiler appends it, for libraries too | `libs/audio-plugin/build/module.jai` |
| 63 | Deleting a folder with what's in it | AVOID: no known way on both, and not needed for writing bundles | `libs/audio-plugin/build/bundle.jai` |
| 64 | A constant made with `ifx`, with a cast around it | AVOID (trial: "not constant"; which of the two it is isn't known) | zstd: changed |
| 65 | An integer constant as an argument that isn't an `s64` | AVOID (trial) | soloud's tests: changed |
| 66 | `String_Builder.initialized` | AVOID (trial: no such member) | kbtextshape's tests: changed |
| 67 | A `float32` constant made a `float64` | AVOID relying on its being rounded (probe: it keeps the literal's value) | staffpad-timestretch: changed |
| 68 | Math's procedures for `float64` | `pow`, and `atan2` with a negative or infinite second number: AVOID. `exp` far from 0, and `sqrt` of infinity and of negative numbers: AVOID (probes). The others are at most a few units off | dsp: its own |
| 69 | `Outer(Inner(T))` as a parameter's type, with `T` given later in the list | AVOID (trial: one call; the cause is inferred) | dsp: changed |
| 70 | `cast(u32) E.A \| cast(u32) E.B`, and what a cast takes in | AVOID (probes, trial): write `(cast(u32) E.A) \| (cast(u32) E.B)` | audio-plugin, git2 |
| 71 | A member with the name of its own type, `CodeModel: CodeModel;` | AVOID (trial: "circular dependencies"); through a second name OK (trial) | llvm-faust has the second name |
| 72 | Parameters of `#foreign` procedures called `Type` or `it` | OK (trial) | llvm-faust, git2 |
| 73 | The import path in `#run` | OK (trial): `-import_dir` folders are in `Build_Options.import_path` | the bindings' `raw.jai` |
| 74 | Forms that audio-plugin depends on | OK (trial) | `libs/audio-plugin`, `bindings/vst3` |
| 75 | What a build and its test programs can do | mostly OK (probes), also looking at several programs in turn | `build_new.jai` |
| 76 | The type of a number with a point | It depends on the number (probes): `0.1` is a `float32`, and `2147483648.0` and `0.12345678` are `float64` | staffpad-timestretch |
| 77 | `sqrt` of infinity, of a negative number and of -0 | AVOID (probes: a NaN, 0 and 0). The C library's, `#asm` and `#intrinsic "llvm.sqrt.f64"` are OK (probes) | dsp `rbj_q_from_slope`: changed |
| 78 | `cast,force` between a float and an integer | AVOID (trial, probes: it converts the number) | dsp: changed. llvm-faust's tests |
| 79 | `NAME :: #ifx ...` outside a procedure | AVOID (trial) | the tests of git2 and shell |
| 80 | `#run` in a procedure's arguments or results | AVOID (trial) | sqlite/orm |
| 81 | A note with a space in it, as `@json(rename="my key")` | AVOID (trial, probe) | sqlite/orm: `@json` and `@default` |
| 82 | A constant that is a null procedure | AVOID (trial, probe) | sqlite's raw module |
| 83 | The smallest `s64` as a number, `-9223372036854775808` | AVOID (trial) | ffmpeg's raw module: changed |
| 84 | Names that aren't ASCII | AVOID (trial) | one of sqlite's tests |
| 85 | `for_expansion` by value, for a struct with parameters | AVOID `(e: Each($a, $b), ...)`; `(e: *$E/Each, ...)` is OK (probes). For a plain struct OK (trial) | sqlite/orm |
| 86 | Registers that an instruction fixes, in `#asm` | They have to be named (trial). And an operand's address mustn't be taken, also not by `print` (probes) | faust: changed, it has none now |
| 87 | `formatFloat`, for a number exactly between two | Differs (trial): 1.25 is "1.3" | audio-plugin |
| 88 | `is_constant`, and telling a constant of 2^63 or more | AVOID (probe: not told) | sqlite/orm |
| 89 | `max(1, x)` with a float `x` | AVOID (trial) | ffmpeg: changed |
| 90 | `cast(string) .[c]` | AVOID (trial) | git2 |
| 91 | `.{b = value}` for a union, and a first value inside one | AVOID (trial: refused; seems to be dropped) | a test of sqlite/orm |
| 92 | `==` between `*Code_Using` and `*Code_Node` | AVOID (trial) | sqlite/orm |
| 93 | `type_of(X)` in a `#assert` or `#run`, in the inserted text that declares `X` from another `#insert` | AVOID (trial, probes; why isn't known) | sqlite/orm |
| 94 | `() -> int` as an argument with another after it | AVOID (trial) | a test of sqlite/orm |
| 95 | `p[k]`, for a pointer to arrays or strings | AVOID: its meaning will change (trial: a warning) | sqlite/orm/json |
| 96 | A `#foreign` procedure that the standard library declares with other types | AVOID (trial) | the new shell's tests |
| 97 | `#load` of a module's files beside an import of what it imports | AVOID (trial; why is inferred) | the new shell's tests |
| 98 | `enum` and `enum_flags` without a type | 8 bytes (probe), and 4 on Jacket: write the type | uniform: changed |
| 99 | `#exists(Enum.MEMBER)` | AVOID (trial) | sqlite/orm |
| 100 | `.NAME` as `Code` | A unary operator with an identifier in it (probe) | sqlite/orm |
| 101 | `member: Distinct = "literal"` | AVOID (trial) | a test of sqlite/orm |
| 102 | The name of an enum without a name; "inf" as a number | Differ (trial, probe) | tests of sqlite/orm and audio-plugin |
| 103 | `continue` or `case` as a name: an enum member, an enum literal `.continue`, `E.case` | AVOID (trials, rounds 9 and 18) | the raw modules of zstd and kbtextshape: `_continue`, `_case`. The published zstd 1.6.0-1 has `.continue` |

## The command line

### 1. `jaic file.jai -interp`: AVOID

- **Jacket:** `-interp` runs `main` in jaic's interpreter and writes no executable (J:docs/tools/cli.md:8-9, J:docs/features.md:8).
  `-- a b` passes arguments to it.
- **Official, verified:** the complete option list in [Way 02B] (it says "Here are the possible options") has no
  interpreter mode. Programs run at compile time only through `#run` ([Way] 26A:168, "The code pieces that should run
  at compile-time are first converted to byte-code, which is then run in an interpreter"). The official way to "run a
  file as a script" is `#run main();` in the file ([Way] 03A:212, together with the `#!` line). No project in the
  sources passes anything like `-interp`.
- **Instead:** a program that is a script calls itself at compile time and asks for no executable:
  ```jai
  #run { set_build_options_dc(.{do_output = false}); main(); }
  ```
  Arguments come from `get_build_options().compile_time_command_line` (entry 4), not `get_command_line_arguments()`
  (entry 14). Long computations should not run this way (entry 34): compile them as a tool and run the tool.
  Probe P4 confirmed Jacket runs such a file with `jaic script.jai - libs zstd` and writes no executable.
- **Repo use:** build.jai's own usage (`jaic build.jai -interp -- <command>`), every `tools/*.jai` script
  (117 tool files have a `main`: 27 `generate.jai`, 25 `fetch.jai`, 24 `build_libs.jai`, 12 `make_shared.jai`, ...),
  102 non-comment lines in 152 `.jai` files that mention it, 129 lines in 31 workflows (for example
  `jaic tools/fetch_pluginval.jai -interp` in audio-plugin-*.yml, `jaic tools/build_libs.jai -interp -- force`),
  the README (10 lines) and docs/JAI_BINDINGS_GUIDE.md (24), MAKING_BINDINGS.md (10).

### 2. Build scripts that start `jaic` or `jacket` as a subprocess: AVOID as written

- **Jacket:** works; jaic is on `PATH`.
- **Official, verified:** the compiler's binary is not called `jaic` ([Way] 03A: the Linux binary ships as `jai-linux`,
  renamed `jai` by the reader; [Wiki] Getting-Started: `jai hello_world.jai`). Running the compiler again as a child is
  done, but by finding the running compiler's own path: [raylib-jai] `src/example_compiler.jai:319-321` calls
  `System.get_path_of_running_executable()` from its metaprogram and passes that to `Process.run_command` with the
  example file and `-import_dir`. The same file, lines 339-384, keeps a commented-out in-process version with
  `compiler_create_workspace`, `copy_commonly_propagated_fields`, `set_build_options`, `compiler_begin_intercept`,
  `add_build_file`, `compiler_wait_for_message` and `Message_Complete.error_code`.
- **Jacket supports both forms (probes P1, P3):** in `#run`, `get_path_of_running_executable()` returns jaic's path,
  and running it with `-version` works; workspaces build and run programs in-process.
- **Official, verified (probes `exe_path_run`, `run_command_run`, and the driver itself):** inside `#run`,
  `get_path_of_running_executable()` gives a file named `jai-linux` (on linux-x64), and `run_command` works with
  `working_directory`, `capture_and_return_output` and `timeout_ms`. The probe driver compiled every probe by running
  that path again with `<file> -output_path <dir> -exe <name>` (official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002).
- **Instead:** build in-process with workspaces (entry 13), or, where isolation is needed, run
  `get_path_of_running_executable()` with only the flags both compilers share (entry 6). Since a failed workspace
  fails the whole compile on both compilers (entry 13), isolation is needed wherever a failure is expected or should
  only be reported. Never hard-code `jaic` or
  `jacket`. See [BUILD_PLAN.md](BUILD_PLAN.md).
- **Repo use:** 99 code lines in 24 files. build.jai: 9 (lines 232, 586, 601, 704, 717, 721, 728, 732, 905).
  tests/submodule/check.jai: 52; tests/example_deps/check.jai: 7; tests/packages/check.jai: 2.
  libs/audio-plugin: 22 lines in 13 files, for example `tests/features.jai:432` and `build/module.jai:285` (the plugin
  build metaprogram compiles a helper with `jaic`). Library build scripts: `bindings/faust/tools/build_libs.jai:83`,
  `bindings/llama/tools/build_libs.jai:43`, `bindings/whisper/tools/build_libs.jai:41`,
  `bindings/sherpa-onnx/tools/build_libs.jai:124` and `tools/fetch.jai:23` (these call `jaic build.jai -interp`).
  `bindings/faust/tests/faust_tests.jai:1271` runs `jaic ... -check`.

### 3. Program arguments after `--`: AVOID

- **Jacket:** `--` starts the program's arguments and is an error without `-interp` (J:docs/tools/cli.md:49).
- **Official, verified:** `--` hands options to the compiler front end itself, such as `-- import_dir <dir>` and
  `-- meta <metaprogram>` ([Way 02B]:16 and 86, and the "`jai -- help`" list of developer options there). So
  `jai build.jai -- libs` would hand `libs` to the compiler.
- **Instead:** a lone `-` (entry 4).
- **Repo use:** every `-interp -- ...` command above; build.jai's header (lines 3-4) and README lines 90-140.

### 4. Arguments after a lone `-`, read from `compile_time_command_line`: OK

- **Official, verified:** "Every argument after `-` is ignored by the compiler itself, and is passed to the user-level
  meta-program" ([Way 02B]:19). [raylib-jai] README.md:79 `jai generate.jai - --compile_all_examples`, and
  `generate.jai:92` reads `Compiler.get_build_options().compile_time_command_line`. [Focus] first.jai:26 the same.
  Audit row 493 (`Build_Options.compile_time_command_line`): 254 corpus files.
- **Jacket, verified by probe P1:** `jaic build.jai - test zstd` gives `compile_time_command_line == ["test", "zstd"]`
  (J:docs/tools/cli.md:48, J:docs/book/build-programs.md:9).
- **Official, verified (probes `ctcl_contents`, `dash_args`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** `jai ctcl_contents.jai ... - alpha beta` gives
  `compile_time_command_line` of exactly `[alpha, beta]`, the same as Jacket. [Way] 30B:328 shows the official list as
  `["30.14_build_inlining.jai", "-", "main8"]`, with the file name and the `-`; that page must be from an older beta.
  Parsing defensively (take what follows a lone `-` if there is one, else the whole list) costs nothing and stays.
- **Repo use:** 0.

### 5. The compiler's name: AVOID `jaic` in anything meant for both

- See entry 2. Commands in docs can name both (`jai build.jai - ...`, or `jaic` with Jacket). Code finds the compiler
  with `get_path_of_running_executable()` when it must.
- **Repo use:** 1,006 lines in 338 tracked files mention `jaic`.

### 6. Flags both share: `-import_dir`, `-exe`, `-output_path`, `-quiet`: OK

- **Official, verified:** [Way 02B] lists `-import_dir arg` (repeatable), `-exe name` ("Set output_executable_name on the
  target workspace"), `-output_path`, `-quiet`, `-no_check`, `-very_debug`, `-add`, `-run`, `-plug`; [Wiki]
  Getting-Started.md:57-59 shows `-import_dir`; [raylib-jai] example_compiler.jai:321 passes `-import_dir`.
- **Jacket, verified by probe P5:** accepts all of these. (`-exe` in Jacket may hold a folder, `-exe build/app`; the
  official `-exe` sets only the name: keep folders in `-output_path`.)
- **A relative `-import_dir` goes by the folder of the source file, verified (official compiler library trial report, round 17, 2026-12-12, linux-x64):** `jai src/dates.jai -import_dir jai-libs/libs` gives "Unable to find a module called 'uniform' in any of the module search directories.", with "Searched path" and `src/jai-libs/libs`.
  It was the same in three programs. With absolute paths one of the same folder compiled. Jacket goes by the folder where it's started. Where the source file is in that folder, both agree: `jai main.jai -import_dir jai-libs/bindings -exe main && ./main` works there, from a git submodule.
  **The program lands beside the source file,** and not in the folder where the compiler is started (the same report, one case). **Instead:** absolute paths, or a build file that makes them from `#filepath`.
- **Repo use:** `-import_dir` and `-exe` in most commands.

- **The folders given with `-import_dir` are searched first, then `modules` beside the source file, then the compiler's own, verified** (the same report, by the list in the messages).
  **A module of ours can have the name of one that's found there.** With an empty folder as import path, `#import "blake3"` isn't refused: what comes is "Undeclared identifier 'to_hex'", for a procedure of our blake3. So something else by that name was found. **Inferred (round 17):** it's one of the compiler's own modules.
  A build file that appended our folders to `Build_Options.import_path` got that other module, and `-import_dir` got ours. **Instead:** put your own folders in front of those that are already in `import_path`.
- **What round 18 showed, verified (official compiler library trial report, round 18, 2026-12-12, linux-x64):**
  - With absolute paths, a source file in a subfolder works: `jai src/main.jai -import_dir "$PWD/jai-libs/bindings" -exe main`, and the program is `src/main`. So does a library's example from the library's folder, `jai examples/hello.jai -import_dir "$PWD/.." -exe hello`, which writes `examples/hello`.
  - `-output_path` with an absolute folder and `-exe checksum` writes the program into that folder.
  - A build file that puts our folders in front of `import_path` gets our modules: the README's `build.jai`, the project's own `tools.jai`, which built checksum, index and the program that tries the plugins, and `build_plugin` for a plugin with blake3, whose hash is right.
  - `modules/` beside the source file is searched: blake3 there is found with no import path, with the folder as `-import_dir`, and with the compiler started in another folder.
  - **Taken names:** of our 37, `blake3` and `ffmpeg` are found with only an empty folder as import path (a program of three lines that imports one compiles). The other 35 are "not found". **Inferred (round 18):** the modules found for `blake3` and `ffmpeg` are among the compiler's own. What's in them wasn't asked.

### 7. `-o`, `-check`, `-os`, `-cpu`: AVOID

- **Official, verified (absence):** not in [Way 02B]'s list. Optimization is `-release` there, or `set_optimization`
  in a metaprogram ([Way] 30A section 30.4.1).
- **Instead:** set optimization in the build metaprogram: `set_optimization(*options, .OPTIMIZED)` exists in both
  (Jacket citations for `Compiler.set_optimization`: corruptmemory/jai-wayland first.jai:257; audio-plugin's build
  module already uses it). For a type check only, build with `output_type = .NO_OUTPUT` (verified on the official compiler by probe
  `ws_no_output`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002).
- **Repo use:** `-o` 34 lines (mostly workflow example builds such as `jaic examples/eq.jai -import_dir .. -o -exe ...`);
  `-check` in `bindings/faust/tests/faust_tests.jai:1271` and in docs/MAKING_BINDINGS.md:254-256 and docs/JAI_BINDINGS_GUIDE.md:920 (cross-compile checks with `-os`/`-target`).

### 8. `-release`, `-x64`, `-llvm`, `-no_cwd`, `-release_debug`: AVOID (official-only)

- **Official, verified:** in [Way 02B].
- **Jacket, verified by probe P5:** each is "unknown option" (exit 2).
- **Instead:** settings go in the metaprogram, where both agree.

## Tests and the project tool

### 9. `jacket test` and `@test` with `Extensions/Testing`: AVOID

- **Jacket:** `jacket test` builds each test file with the plugin `+Extensions/Testing/Discovery`, which collects
  procedures noted `@test` and adds an entry point `__jacket_test_main` (J:docs/extensions/testing.md:111); the module is
  an Extension, so Jacket-only (J:docs/extensions/README.md:3).
- **Official, verified:** no test framework in the standard library: "Unfortunately until now, this didn't make its
  way into a Test module in the standard library" ([Way] 37A:4). The pattern in use is a metaprogram that collects
  procedures by note after type checking and adds code that calls them: [Way] 37A section 37.2; [jai-format]
  tests/tests.jai creates a workspace (line 6), intercepts it (51), reads `Message_Typechecked` (73-74) and procedure
  notes (168-170), and at `.TYPECHECKED_ALL_WE_CAN` (87-88) adds the test calls with `add_build_string` (156).
- **Notes themselves are OK:** a note such as `@test` is plain syntax (audit row 314, entry 22). Only the runner and the
  `Extensions/Testing` API are Jacket's.
- **Instead:** our own discovery in the build metaprogram plus a small repository-owned checks module (BUILD_PLAN.md,
  "Tests without jacket test"). Probe P1 built a file of `@test` procedures with no `main` this way and ran it.
- **Repo use:** `@test` 1,689 lines / 199 files; `#import "Extensions/Testing"` 163 files. The API used is small:
  `expect` 4,453 lines, `expect_equal` 6,167, `expect_near` 339, `require` 718, `require_*` 82, `skip` 74,
  `temp_dir` 71, `fail(t` 59, `log(t,` 24, `run(t,` 20, `cleanup` 9, `expect_null` 20; notes `@timeout` 8,
  `@bench` 7, `@should_fail` 1, `@compile_time` 1. No `@cases`, `@property`, `@only` or snapshots. One golden-output
  test: `libs/realtime/tests/producer_stops_with_full_ring.jai` with its `.stdout`.

### 10. `libs/testkit`: AVOID until ported

- It is pure Jai but imports `Extensions/Testing` and `Extensions/Environment` (`libs/testkit/module.jai:32-33`).
- **Instead:** keep its API, rebase it on the repository's own checks module (entry 9) and a local environment
  helper (entry 28).
- **Repo use:** 23 lines / 14 files.

### 11. `jacket.toml`, `jacket dep`, `jacket build`, `jacket run`: AVOID

- **Jacket:** project and dependency tool (J:docs/tools/dependencies.md:3, J:docs/tools/jacket.md).
- **Official, verified:** the compiler is the whole build system: "In Jai, all you would ever need to compile your
  code is the Jai language and compiler itself" ([Way] 30A intro); no project file appears in any official-compiler
  source above. Jacket's own build-system page, built from public talks, says the same
  (J:docs/language/build-system.md, "No separate build tool is needed").
- **Instead:** import paths set by the build metaprogram (`Build_Options.import_path`, [Way] 30A section 30.4.3C) or
  `-import_dir`. Jacket instructions can stay in READMEs as an extra, beside a plain `jai`/`jaic` command.
- **Repo use:** 46 `jacket.toml` files (each sets `import-path = [".."]` and `[test] paths`), `jacket dep add` in every
  library README, `jacket build` in build.jai:728 and 732, `jacket run` in tests/submodule/check.jai:253.

## Compile-time execution and the metaprogram

### 12. `#run`: OK, with limits

- **Official, verified:** `#run` is central (audit row 140: 2,075 corpus files; [Way] 26A). It can call C through
  dynamic libraries: "It also loads dll's dynamically" ([Way] 26A:168). It can start processes: [Focus] first.jai:4-5
  runs `git rev-parse` in a `#run` constant; [Way] 30B section 30.7 runs the built program with `run_command`.
- **Official, verified (probes, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** `#run` calling a `#foreign` C function (`foreign_libc_run`, `strlen`),
  `#run` running a process with `run_command` (`run_command_run`), `#run` writing, reading and deleting a file
  (`write_file_run`), and our own `#foreign` `getenv` in `#run` (`env_getenv_run`) all worked.
- **Limits:** entry 19 (static libraries) and entry 34 (step budget).
- **Repo use:** 607 lines / 225 files.

### 13. A metaprogram with workspaces and a message loop: OK

- **Official, verified:** `compiler_create_workspace`, `get_build_options`, `set_build_options`, `set_build_options_dc`,
  `add_build_file`, `add_build_string`, `compiler_begin_intercept`, `compiler_wait_for_message`,
  `compiler_end_intercept` (audit rows 409-438: 216 to 531 corpus files each; [Way] 30A and 30B; [Focus] first.jai:18
  `#run,stallable build()`, :33 `set_build_options_dc(.{do_output=false})`, :78 workspace, :101 intercept, :105
  `add_build_file`). `Message_Complete.error_code == .NONE` ([raylib-jai] example_compiler.jai:369, beta 0.3.001; [Way]
  compares with `0`, older). [SQLite] src/Meta.jai shows a library hooking into the user's message loop: a
  `prebuild_step` taking a `Workspace` (lines 1-9, reading `get_build_options(w).output_path`) and a `build_step` taking
  a `*Message` that handles `.TYPECHECKED` (`Message_Typechecked.structs`, lines 11-15) and, at `.PHASE` with
  `.TYPECHECKED_ALL_WE_CAN`, adds generated code with `add_build_string` (lines 85-102) (beta 0.1.091).
- **Jacket, verified by probe P1:** all of the above, including several workspaces one after another, a failed one not
  stopping the next, `Message_Typechecked.procedure_headers[i].expression.notes` and `add_build_string` at
  `TYPECHECKED_ALL_WE_CAN`.
- **Official, verified (probes, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** `ws_build` (create a workspace, `set_build_options`, intercept,
  `add_build_file`, wait for `Message_Complete` with `error_code == .NONE`, executable in `output_path`), `ws_no_output`,
  `copy_fields` (`copy_commonly_propagated_fields`), `do_output_false` (`set_build_options_dc(.{do_output = false})`
  wrote no executable), and `test_discovery` (collect `@test` procedures from `Message_Typechecked.procedure_headers[i].expression.notes`,
  add a `main` with `add_build_string` at `.TYPECHECKED_ALL_WE_CAN`, build and run it) all passed. `#run,stallable` was
  used by each.
- **A failed workspace fails the whole compile on both compilers.** Jacket (probe P1, and `ws_fail_exit`) and the
  official compiler (`ws_fail_exit`, verified) both exit 1 when one workspace fails, even though the metaprogram saw
  `error_code != .NONE` and carried on. So in-process workspaces can't isolate an expected failure or report "3 of 40
  failed" with exit 0 on either compiler. Where that matters, run the compiler again as a child (entry 2), as
  [raylib-jai] does.
- **Difference found (verified, `ws_fail_exit`):** in that failed compile the official compiler still wrote the
  probe's own executable (the default workspace), and it ran; Jacket wrote none.
- **Repo use:** `libs/audio-plugin/build/module.jai:46-90` already builds plugins this way.

### 14. `get_command_line_arguments()` inside `#run`: AVOID

- **Jacket, verified by probe P4:** returns `[]` inside `#run`.
- **Official, verified (probe `ct_args_run`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** also returns an empty list inside `#run`, even with
  `- alpha beta` on the command line. It is no use at compile time on either compiler.
- **Instead:** `compile_time_command_line` (entry 4). Programs that are compiled and then run keep using
  `get_command_line_arguments()`, which is fine.
- **Repo use:** 83 lines / 80 files, nearly all in `tools/*.jai` run with `-interp`.

## Modules, loading and linking

### 15. `#module_parameters`, `#import,dir`, `#import,file`, `#load`: OK

- **Official, verified:** audit rows 123 (165 corpus files), 163 (99), 162 (284), 120 (1,038); [Way] 08A:153-165
  (`#import,file`, `#import,dir`, `#import,string`); [SQLite] module.jai:1-8 declares `#module_parameters` and loads
  files under `#if` on them (lines 12-18).
- **Official, verified (probes `module_parameters`, `import_dir`, `import_file`, `load_relative`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** a module
  imported by name with parameter values; `#import,dir` and `#import,file` relative to the importing file; `#load` of a
  path relative to the loading file.
- **Repo use:** `#module_parameters` 2 files (e.g. `bindings/sqlite/orm/module.jai:52`), `#import,dir` 29, `#import,file`
  30, `#load` 520 lines / 423 files.

### 16. `#load,file`, `#load,dir`, `#load,string`: AVOID

- **Evidence:** audit row 165 is `none`.
- **Repo use:** 0. Keep it that way.

### 17. `#library`, `#system_library`, `#foreign`, `#library,no_dll`: OK

- **Official, verified:** audit rows 118, 154, 108, 173 (345, 194, 732, 108 corpus files). [raylib-jai]
  raylib/module.jai:7-8 `#library,no_dll "lib/raylib/windows/raylib"`; [SQLite] lib/sqlite3.jai:1220 `#library` with a
  path relative to the file. `#c_call` ([SQLite] lib/sqlite3.jai:34).
- **Official, verified (probes, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** `#system_library "libc"` with `#foreign` calls at run time (`env_getenv`,
  `c_call_callback`, which passes a `#c_call` procedure to `qsort`) and in `#run` (`foreign_libc_run`).
- **Official, verified (probe `library_no_dll`, official compiler probe report round 5, 2026-12-11, linux-x64):** `#library,no_dll "libprobe_static"`
  links a static archive beside the source, with no shared library there, and a call into it works.
- **Repo use:** `#library` 178 lines / 29 files, `#library,no_dll` 148 / 29, `#system_library` 99 / 39, `#foreign`
  7,209 / 59, `#c_call` 9,424 / 100.

### 18. `link_always` and library names: OK with `"libm"`, AVOID bare names like `"m"`

- **Official, public sources:** [raylib-jai] raylib/module.jai:2-5 and 12-13 write `#library,system,link_always`, with
  `"libm"` and `"X11"` on Linux (line 12: `libm :: #library,system,link_always "libm";`), on beta 0.3.001. Audit row 172
  (`#library,link_always`): 15 corpus files.
- **Official, verified (probes `link_*`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** every form works with `"libm"`, calling `cos` at run time:
  `#library,system "libm"`, `#library,system,link_always "libm"` (also called from `#run`), `#system_library "libm"`
  and `#system_library,link_always "libm"`. Every form with a bare `"m"` fails to compile, with or without
  `link_always` (`link_lib_system_m`, `link_sys_lib_m`, `library_system_link_always`, `system_library_link_always`), with
  the message "m: Dynamic library load failed. Error code 0, message: m: cannot open shared object file: No such file or
  directory". So the official compiler loads a system library at compile time by the name given, and `"libm"`
  works (inferred from the message: the loader is given the name as written, and `m` names no file). `link_always` itself
  is fine on both directives. Round 1's remote-agent note that `link_always` is unsupported was wrong.
- **Official, verified (probes `libname_*`, official compiler probe report round 4b, 2026-12-10, linux-x64):** `"libpthread"`, `"libdl"`, `"librt"` and
  `"libc++"` work in the same four forms, each with a call at run time (`pthread_self`, `dlsym`, `clock_gettime`,
  `__cxa_demangle`).
- **`"libiconv"` on Linux: fails there in all four forms** (verified), with "libiconv: Dynamic library load failed. Error
  code 0, message: libiconv: cannot open shared object file: No such file or directory". The forms themselves work with
  the other names, so the likely cause is that the machine has no `libiconv` (inferred: glibc has iconv in libc, and
  Jacket's link fails the same way here). The repository doesn't need it on Linux: its one use is
  `bindings/git2/c/link.jai`, for macOS only, and ffmpeg is built with `--disable-iconv`. Code that needs iconv on glibc
  would take it from `"libc"` (not probed).
- **UNKNOWN: macOS names.** `"libobjc"`, and `"libiconv"` and `"libc++"` there, need a macOS run.
- **Jacket, verified (the same probes):** accepts every form, with `"m"` or `"libm"`; `"libiconv"` fails at link time on a
  glibc machine.
- **Instead:** write system libraries with their `lib` prefix: `"libm"`, `"libpthread"`, `"libdl"`, as raylib-jai does.
  The repository's bare names (`"m"`, `"pthread"`: 72 lines / 19 files, e.g. `bindings/box2d/c/link.jai:14-15`) fail
  on the official compiler and need changing. Either directive may stay; `#library,system,link_always` has the public
  precedent.

### 19. Calling a static-only library from `#run`: AVOID

- **Official, verified:** compile-time calls load dynamic libraries ([Way] 26A:168); "Invoking a library routine during
  compilation requires dynamic and static builds of that library" (J:docs/language/linking.md:19, citing a public
  stream). Jacket is the same: the repository already publishes a `.so` for `#run` (build.jai:75).
- **Repo use:** 41 `#if #run` lines, e.g. `bindings/blake3/c/link.jai:32` choosing a `.so` when one loads. That probe
  uses `dlopen` through POSIX at compile time, which is inferred to work on the official compiler.

## Directives and syntax

### 20. Directives in common use: OK

All of these have public corpus use (audit row: corpus files): `#bake_arguments` (83: 113), `#insert` (115: 900), `#code`
(90: 133), `#must` (124: 48), `#add_context` (78: 142), `#caller_location` (88: 297), `#char` (89: 1,888), `xx` (25:
2,493), `ifx` (3: 2,090), `using,only` (185: 108), `#type,distinct` (168: 94), `f(x,, allocator = a)` (284: 415),
`#if OS == ...` (111: 1,813), `#run,stallable` (167: 157). `#bake_arguments` also appears in Jacket's mirror of the
official `BuildCpp` module.

Repo use: `#bake_arguments` 17 / 17, `#insert` 126 / 55, `#code` 756 / 109, `#must` 0, `#add_context` 3 / 3
(`bindings/faust/module.jai:847`), `#caller_location` 76 / 45, `#char` 372 / 105, `xx` 555 / 45, `ifx` 938 / 291,
`using,only` 2 / 2, `#type,distinct` 8 / 3, `#if OS` 900 / 212.

**Official, verified by probe (official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** `#bake_arguments` with a named argument (`bake_arguments`), `#insert` of a
`Code` argument in a `#expand` macro, `#insert #run tprint(...)` and `#insert #run -> string {...}` (`insert_code`),
`#add_context` (`add_context`), `loc := #caller_location` (`caller_location`), `copy_string(x,, temp)` and
`,, allocator = temp` (`context_comma_comma`), `#type,distinct` (`type_distinct`), `#if OS == ...` (`os_cpu`), and
`#run,stallable` (the workspace probes). `#must` and `using,only` were not probed.

Not used and not needed: a static `#if x == { case ... }` switch is `none` in the audit (row 268): avoid it.

### 21. `#string` here-strings and `#string,cr`: OK

- **Official, verified:** audit row 152 (529 corpus files); a tag after a comma, `#string,<language>`, row 310 (51 corpus
  files, e.g. [Focus] first.jai:107). `,cr` specifically: no public source found. Jacket supports it
  (J:crates/jaic-syntax/src/lexer/here.rs:1).
- **Official, verified (probe `string_cr`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** `#string,cr` is accepted and turns each line end into CR LF:
  plain `"ab\ncd\n"`, with `,cr` `"ab\r\ncd\r\n"`. Identical on Jacket.
- **Repo use:** `#string` 87 / 60; `#string,cr` 0.

### 22. Notes such as `@Param(...)`: OK

- **Official, verified:** notes with arguments `@name(args)` (audit row 314, 93 corpus files); notes reach the
  metaprogram ([Way] 30B section 30.13) and `type_info` ([Way] 15A:415-425, `type_info(Person).notes` and member notes).
- **Official, verified (probe `note_text`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** the member note `@Param(name=Gain,min=-60,max=24,unit=%)` comes
  back from `type_info` as exactly `Param(name=Gain,min=-60,max=24,unit=%)`. Notes with spaces were not probed; Jacket
  ends a note at the first space (J:docs/extensions/testing.md), so keep note arguments free of spaces (already true).
- **Official, verified (probe `header_note_args`, official compiler probe report round 5, 2026-12-11, linux-x64):** a procedure's `@test @timeout(5)`
  reaches a metaprogram as the notes `test` and `timeout(5)`.
- **Repo use:** `@Param` 216 lines / 50 files, read in `libs/audio-plugin/params.jai:92` and `:159`, `presets.jai:145`.

### 23. `@Interpolates`: AVOID

- **Evidence:** audit row 194 `none` ("string interpolation holes"), a note the Jacket compiler reads.
- **Repo use:** `bindings/sqlite/orm/extras.jai:80`.
- **Instead:** a procedure that takes the format and arguments explicitly.

### 24. Jacket-only names: AVOID

- **Evidence:** audit `none` rows: `BUILD_OS` (68), `BUILD_CPU` (69), `black_box` (408), `atomic_load_order` and the
  other `atomic_*_order` intrinsics (399-407), `s128` (54), `float128` (47), `long_double`, `<<<=` (197), `>>>=`,
  `LANGUAGE_VERSION_MAJOR` (76), `@Section`, `@Cold`, `@Interrupt`; `#jaic_type` is Jacket's own spelling
  (J:docs/features.md, "exists only as `#jaic_type long_double`").
- **Repo use:** `BUILD_OS`/`BUILD_CPU` 7 lines in `bindings/sqlite/orm/compile_check.jai` (82, 134, 161-164, 186);
  `black_box` 8 lines in `libs/dsp/benches/filters.jai`; `atomic_load_order`/`atomic_store_order` declared with
  `#intrinsic` in `libs/realtime/atomics.jai:16-17`.
- **Instead:** `OS`/`CPU` (in a metaprogram these are the host the metaprogram runs on, which is the same thing
  unless cross-compiling); the `Atomics` module (citations: 27 public code uses); for benchmarks, store results in a
  global.

### 25. `IS_CROSS_COMPILING`: OK

- **Official, verified (probe `is_cross_compiling`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** exists, `false` in a normal build.
- Audit row 71: 2 corpus files (`bricebrosig/jaiguitar modules/GetRect/module.jai:837`). Repo use: 1
  (`bindings/sqlite/orm/compile_check.jai:82`).

## The standard library

### 26. Modules this repository uses: names OK, some signatures inferred

The module names below appear in public official-compiler code or on Jonathan Blow's streams (Jacket's citation
manifests: code / stream-screen counts): `Basic` (523 / 278), `String` (165 / 78), `File` (59 / 136), `File_Utilities`
(50 / 46), `Process` (45 / 18), `Thread` (76 / 23), `Sort` (9 / 6), `Hash_Table` (56 / 37), `Compiler` (295 / 69), `Math`
(376 / 45), `Bindings_Generator` (82 / 17), `Atomics` (27 / 11), `Random` (25 / 4), `System` (23 / 7), `Socket` (59 / 0),
`Pool` (19 / 4), `Flat_Pool` (18 / 2), `Machine_X64` (25 / 6), `Windows_Utf8` (9 / 1), `Wav_File` (12 / 0), `Base64` (11 / 0),
`Program_Print` (5 / 15), `POSIX` (4 / 0). `BuildCpp.build_cpp_static_lib` ([raylib-jai] src/lib_builder.jai:92) and
`System.get_path_of_running_executable` ([raylib-jai] example_compiler.jai:319) are verified in beta 0.3.001.

Every declaration that build.jai and the 108 `tools/*.jai` scripts use (listed with `jaic -check -emit_references`, 223
in all) has a public citation, except named parameters, which the manifests don't list, and the `Extensions/` ones.
Parameter names that matter:

- `run_command(..args, working_directory, capture_and_return_output, print_captured_output, timeout_ms, arg_quoting)`
  returning `(Process_Result, output, error, timeout_reached)`: **verified** ([Way] 32A:10-13).
- `create_process`: **verified** ([Way] 32A section 32.2).
- `visit_files(..., visit_directories, follow_directory_symlinks)`, `read_entire_file(..., log_errors)`,
  `file_open(..., for_writing)`, `make_directory_if_it_does_not_exist(..., recursive)`: names **inferred** from Jacket's
  mirror; not seen in an official source.
- `Message_Complete.error_code` is an enum with `.NONE` in beta 0.3.001 (entry 13), and in beta 0.3.002 (probes).

**Official, verified by probe (official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):**

- `stdlib_modules`: each of `Basic`, `String`, `File`, `File_Utilities`, `Process`, `Thread`, `Sort`, `Hash_Table`,
  `Compiler`, `Math`, `System`, `Atomics`, `Random`, `Bindings_Generator`, `BuildCpp`, `Jai_Lexer` and `POSIX` imports
  on its own and builds.
- `buildcpp`: `build_cpp_static_lib` built a one-function C file into an archive at `#run`.
- `Atomics`: `atomic_add`, `compare_and_swap`, `atomic_load`, `atomic_store`, `atomic_read`, `atomic_write` and
  `atomic_exchange` (probes `atomics_*`).
- Parameter names that were inferred above: `make_directory_if_it_does_not_exist(..., recursive = true)`,
  `read_entire_file(..., log_errors = false)`, `file_open(..., for_writing = true)` with `file_write`/`file_close`,
  `visit_files(..., visit_directories = true, follow_directory_symlinks = false)` with `File_Visit_Info.short_name` and
  `.is_directory` (probes `file_*`); `run_command`'s named parameters and four results (`run_command_run`).
- `POSIX.getenv` agrees with our own `#foreign` `getenv` (`env_getenv`).

**Keyword arguments, verified by probe (official compiler probe report round 4b, 2026-12-10, linux-x64; probes `kw_*`, one per
name the repository passes by keyword).** These work on both compilers:

| Procedure | Keywords |
| --- | --- |
| `run_command` | `working_directory`, `capture_and_return_output`, `timeout_ms` |
| `create_process` | `working_directory`, `capture_and_return_output` |
| `visit_files` | `recursive`, `visit_files`, `visit_directories`, `follow_directory_symlinks` |
| `file_list` | `recursive` |
| `file_open` | `for_writing` |
| `read_entire_file` | `log_errors` |
| `make_directory_if_it_does_not_exist` | `recursive` |
| `formatInt` | `base`, `minimum_digits`, `padding` |
| `formatFloat` | `width`, `trailing_width`, `mode`, `zero_removal` |
| `print`, `write_string` | `to_standard_error` |
| `join` | `separator` |
| `array_resize` | `initialize` |
| `assert` | `loc` |
| `compiler_report` | `mode` |
| `thread_init` | `name` |

These don't:

- **`New(T, initialized = ...)`: AVOID.** Jacket accepts it; the official compiler says "Argument name 'initialized'
  (number 2) is not found in the procedure being called." **Instead:** `New(T, false)`, by position, or a
  plain `New(T)`. Both work on both compilers, and so does `NewArray(1, T, false).data` (verified, probes
  `new_positional_false`, `new_plain`, `new_array_of_one`, official compiler probe report round 5, 2026-12-11, linux-x64). The probes
  show that `New(T, false)` compiles and gives usable memory, not that it skips the initialization there. One use at trunk `03db0b1`:
  `bindings/miniaudio/module.jai:550`, which overwrites the whole value on the next line, so it only saves the
  initialization.
- **`delete_directory_tree(path)`: AVOID.** Jacket has it in `File_Utilities`. The official compiler says "Undeclared
  identifier 'delete_directory_tree'." with `Basic` and `File_Utilities` imported (verified, probe
  `name_delete_directory_tree`, official compiler probe report round 5, 2026-12-11, linux-x64). Whether it has one under another name or in
  another module is UNKNOWN. **Instead:** our own procedure that deletes the files and then the empty folders. `file_delete`
  works on both; deleting an empty folder hasn't been probed. Uses at trunk `e061a85`, without `libs/shell`: 40 in 9 files.
  3 are in `libs/audio-plugin/build/module.jai`, which plugin authors import, 9 in `build.jai` and
  `tools/build_common.jai`, and 28 in tests.
- **`copy_string(s, allocator = a)`: not a difference.** Both compilers reject it (official: "Too many arguments: Wanted 1,
  got 2."). **Instead:** the context form, `copy_string(s,, temp)`, which works on both (`context_comma_comma`; its
  named form `,, allocator = temp` is verified with `tprint`). The repository has no call of the rejected form;
  `bindings/sqlite/tests/callbacks.jai:215` is the context form.

Repo use (`#import` lines): `Basic` 494, `Math` 217, `String` 174, `File` 138, `File_Utilities` 120, `Compiler` 46,
`POSIX` 38, `Process` 31, `Bindings_Generator` 27, `Sort` 14, `Thread` 13, `Atomics` 13, `Windows_Utf8` 9, `Hash_Table` 5.

### 27. `Jai_Lexer`: AVOID outside Jacket-only tooling

- **Official, verified:** [jai-outliner] main.jai:4 `#import "Jai_Lexer";` with no vendored copy; Jacket's citations name
  `Lexer`, `Token`, `Token_Type`, `peek_next_token`, `eat_token`, `set_input_from_string` from public code, and others from
  streams.
- **Official, verified (probes `lexer_*` and `jai_lexer_fields`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** every name build.jai uses exists and
  compiles: `Lexer`, `set_input_from_string`, `peek_next_token`, `eat_token`, `.IDENT`, `.STRING`, `.END_OF_INPUT`, a
  `#` token typed `cast(Token_Type) #char "#"`, `ident_value.name`, `string_value` and `reported_error`. One name per
  probe, each gives the same answer as on Jacket (`lexer_peek` and `lexer_eat` report type value 256 on both; their
  inputs are identifiers, and `lexer_token_ident` shows that is `.IDENT`). The difference: `jai_lexer_fields`, which
  lexes `#import "Basic";` token by token, stops with "stopped during eat_token after the string and the semicolon"
  (program exit 1) on the official compiler and passes on Jacket. Which of those two `eat_token` calls fails, and why,
  is not known.
- **So:** AVOID `Jai_Lexer` outside Jacket-only tooling. build.jai, its one user, replaces it with an import check
  that reads the compiler's own `.IMPORT` and `.FILE` messages in the workspaces it builds anyway (BUILD_PLAN.md, "The
  import check"). Verified on the official compiler (round-3 probes `ws_import_*`, official compiler probe report round 3, 2026-12-10, linux-x64, beta 0.3.002): the messages arrive
  with those fields, imports under `#if false` are left out, and a failing workspace still reports them. Differences:
  no import message for the main program, an empty `enclosing_import` on the main program's files, and `module_type`
  `FILE` where Jacket says `.USER`; the check doesn't depend on any of them.
- **Repo use:** build.jai:45 only.

### 28. `Extensions/*`: AVOID

- **Evidence:** "`stdlib/Extensions/` holds the modules that only Jacket has" (J:docs/extensions/README.md:3). No
  `Extensions.` declaration has a public citation.
- **Repo use:** 198 lines / 184 files. By module: `Testing` 163, `Environment` 26, `Json` 3, `Toml` 1, `SIMD` 1,
  `Regex` 1, `Http` 1, `Deflate` 1, `Archive` 1. **Five are library modules that users import**, so they break
  consumers on the official compiler today:
  - `bindings/git2/module.jai:2938, 2943` (`Environment`);
  - `bindings/tree-sitter/module.jai:31` (`Regex`);
  - `bindings/sqlite/orm/extras.jai:169, 192, 202` (`Json`) and `bindings/sqlite/orm/filter.jai`;
  - `libs/testkit/module.jai:32-33` (`Environment`, `Testing`).
  The rest are tests and tools: `tools/build_common.jai` (`Http`, `Archive`, `Environment`), `tools/package.jai`
  (`Toml`), build.jai:44 (`Environment`), `bindings/ffmpeg/tests/archive_features.jai` (`Deflate`),
  `bindings/sqlite/vector/tests/dispatch.jai` (`SIMD`).
- **Instead:**
  - Environment variables: declare `getenv` (libc) and `GetEnvironmentVariableW` (kernel32) with `#foreign` in a small
    repository file. Verified on the official compiler at run time and in `#run` (probes `env_getenv`,
    `env_getenv_run`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002; Linux only). No official environment-variable procedure in `Basic` was looked for.
  - HTTP and archives: run the system's `curl` and `tar` (both ship with Windows 10 and later, macOS and Linux runners)
    from a compiled tool, and check SHA-256 with our own `tools/sha256.jai`, which needs only `Basic`. The official
    distribution has a module named `Curl` (inferred, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002: probe `curl_module` failed to compile, and the
    error and the agent's note say the module was found but loading the C library behind it failed, because that
    machine lacks OpenSSL 1.1). It ties a compile to particular system libraries, so AVOID it; system `curl` stands.
  - TOML for `jai-libs.toml`: build.jai already parses its own subset (lines 148-190); `tools/package.jai` should share
    that parser.
  - Regex, Json, SIMD, Deflate: write the small part needed, or move that feature behind a module parameter that is
    off by default.

### 29. Jacket-only `Compiler` API: AVOID

- **Evidence:** audit `none` rows 417-428 and nearby: `add_build_string_scoped_by_code`,
  `add_build_string_scoped_by_message`, `compiler_set_memory_breakpoint`, `get_runtime_info`, `developer_debug`,
  `jaic_build_settings`, `jaic_build_settings_applied`, `__jaic_syntax_*`; build options `append_executable_filename_extension`,
  `disable_redzone`, `llvm_options.target_system_cpu`; and `Extensions/Build_Profile`.
- **Repo use:** 0.

### 30. `Code_Node` APIs: names OK, details inferred

- **Official, verified:** `compiler_get_nodes` (audit row 429, 131 corpus files), `Code_Procedure_Header.notes` ([jai-format]
  tests.jai:168-170), `Message_Typechecked` ([SQLite] Meta.jai:14-15).
- **Inferred:** individual member names such as `Code_Literal` value fields.
- **Repo use:** 74 lines / 5 files, all in `bindings/sqlite/orm/` (e.g. `compile_check.jai:340-357`).

### 31. `type_info` and `Type_Info_*`: OK

- **Official, verified:** audit row 35 (399 corpus files); [Way] 15A:415-425, 26A section 26.1.
- **Repo use:** 133 lines / 22 files.

### 32. The `#!` line: OK

- **Official, verified:** [Way] 03A:212 `#! /path/to/jai/bin/jai` on Linux, with `#run main()`.
- **Jacket, verified:** the lexer skips a leading `#!` (J:crates/jaic-syntax/src/lexer/scan.rs:262), and probe P5 built a
  file starting `#!/usr/bin/env jaic`.
- **Repo use:** 0. (A `#!` line names one compiler binary, so it can't serve both.)

### 33. Working directory at compile time: OK if set explicitly

- **Official, verified:** the default metaprogram changes the working directory at start-up, and `-no_cwd` turns that
  off ([Way 02B]:91, "the policy around working directories is new and is still being worked out"). [raylib-jai]
  generate.jai:74 calls `set_working_directory(#filepath)` itself.
- **Jacket, verified by probe P1:** started from `/tmp`, the metaprogram's working directory was the build file's folder.
- **Instead:** always `set_working_directory(#filepath)` first, as build.jai:912 does, and build paths from `#filepath`.

### 34. Compile-time step budget: Jacket-only limit

- **Jacket:** each top-level compile-time run may take 1,000,000,000 interpreter steps by default, then fails
  (J:crates/jaic-cli-args/src/tuning.rs:45, J:docs/compiler/compile-time-limits.md); `-run_budget 0` lifts it, but that
  flag is Jacket's. `-interp` programs are not bounded.
- **Measured:** reading every manifest and lexing every example and module file, as build.jai does, takes 16.5 million
  steps (about 4 s) in a `#run`: 1.6% of the budget.
- **Official, verified (probe `ct_limit`, official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002):** a child compile running a counting loop in `#run` stopped itself
  after 30 s at 250,000,000 iterations and exited 0: no limit was hit in that time. Jacket stops the same loop at
  about 10^9 iterations (19 s). So the official interpreter ran this loop about 6 times slower than Jacket's, and a
  limit beyond 31 s is not ruled out.
- **So:** heavy work belongs in compiled tools on both (as build.jai:581 and 599 already say for hashing and
  unpacking). build.jai's own scanning (16.5 million Jacket steps) should still be seconds there, inferred from the
  rate above.

### 35. `align_of` and `offset_of`: AVOID

- **Official, verified (official compiler library trial report, round 6, 2026-12-11, linux-x64):** "Undeclared identifier 'align_of'." and "Undeclared identifier 'offset_of'." They were the only
  errors in the raw modules of sherpa-onnx, ebur128 and blake3.
- **Instead:** `type_info`: a member's `offset_in_bytes`, and for an alignment, the offset of a member that follows a single byte. `tools/translate` (branch
  `ci/translator`) writes the bindings' layout checks that way. Reading `type_info(T).members` in `#run` is what the official generator's own checks do, and
  those compile there (same report). The helper's other parts are questions of round 7.

### 36. The same module imported in two ways: AVOID passing values between them

- **Official, verified (official compiler library trial report, round 6, 2026-12-11, linux-x64):** a library with `C :: #import,file "c/module.jai"` and a program with `Raw :: #import "trial_lib/c"`, both the
  same file, have different types: "Type mismatch. Type wanted: *Handle (...c/module.jai:1); type given: *Handle (...c/module.jai:1)." (question
  `same_module_twice`.) `#import,dir "../c"` from a test gave the same error in sherpa-onnx and blake3.
- **Jacket:** one module, and `docs/MAKING_BINDINGS.md` tells users to rely on that.
- **Instead:** import the raw module by name if the import path leads to the same folder, and by file otherwise. **Verified (official compiler library trial report, round 9, 2026-12-12, linux-x64; questions `raw_find_*`, and blake3's and ggml's tests).** Every binding's
  `raw.jai` does that, on the official compiler only: Jacket goes by file. The comparison of folders, and `raw.jai` as a whole, work there. **Verified (official compiler library trial report, round 10, 2026-12-12, linux-x64; questions `raw_*`):** a handle passes when the import path is relative, when a folder `modules` beside the program has the library, and through a link. Importing by folder works alone, and beside a copy, another version or a file `c.jai` on the import path. The one arrangement given up fails as expected: both by folder, with that folder on the import path (`raw_by_folder_and_on_the_path`). Of the other forms, by name alone stops a program that imports the binding by its folder, and `#import,dir "c"` is another module than the one by name. See [RAW_MODULES.md](RAW_MODULES.md).
- **Verified (round 7, question `raw_module_alias`):** another name for the same constant, `Sherpa_C :: C;`, is the same module.
- **It stopped most of sqlite in round 12, verified (official compiler library trial report, round 12, 2026-12-12, linux-x64):** "Type wanted: *sqlite3 (sqlite/c/module.jai:521); type given: *sqlite3 (sqlite/c/module.jai:521)". **Inferred (round 12):** what ran had `Sqlite_C :: #import,file "c/module.jai";` beside a `C` that goes by name there. It's `Sqlite_C :: C;` now, and all of sqlite's own tests pass (official compiler library trial report, round 13, 2026-12-12, linux-x64).

### 37. Module names with a slash: UNKNOWN, probably OK

- **Official, inferred (type-checked; official compiler library trial report, round 6, 2026-12-11, linux-x64):** the programs with `#import "Trial_Outer/Inner"` and `#import "Extensions/Testing"`, both on the import path, had no
  error but "Unable to open output file" for their object files. In `same_module_twice` the import `"trial_lib/c"` was found, since the error
  names a type from it. The kit's lines saying that such imports don't work were wrong: it took the missing folder for a missing module.
- **To settle:** questions `import_slash` and `import_testing` of round 7, which run.

### 38. `ifx` of plain numbers: AVOID where an unsigned type is wanted

- **Official, verified (official compiler library trial report, round 6, 2026-12-11, linux-x64):** `w0 |= (u32 expression) | (ifx yes then 2 else 0)`: "Number signedness mismatch. Type wanted: u32; type given: s64."
- **Jacket:** gives the `ifx` the other side's type.
- **Instead:** `ifx yes then cast(u32) 2 else 0`.
- **Official, verified (official compiler library trial report, round 7, 2026-12-11, linux-x64):** `type: u32 = ifx yes then 0x2 else 0x1;` gives the same error, and so does `return ifx yes then 2 else 0;` from a procedure that returns `u8`. (Round 6 named no such line, as the compiler stopped at its first error.) With the `cast`, midi passes all its tests (round 8).
- **Official, verified (official compiler library trial report, round 10, 2026-12-12, linux-x64):** the same with a float: `sign: float64 = ifx inverse then 1 else -1;` gives "Number mismatch. Type wanted: float64; type given: s64." Set it with an `if`: `sign: float64 = -1; if inverse sign = 1;` (dsp's tests, round 11).

### 39. `cast(Type) info`, from a `*Type_Info`: AVOID

- **Official, verified (official compiler library trial report, round 6, 2026-12-11, linux-x64):** "Invalid cast." The other way, `cast(*Type_Info) T`, gave no error in the same file.
- **Instead:** UNKNOWN. Round 7's probe `type_from_type_info` tries `(cast(*Type) *info).*`. Where only the name is wanted, read it from the `Type_Info_*`.

### 40. `%%` in format strings: AVOID

- **Official, verified (a fault of probe `ws_memory`, official compiler probe report round 6, 2026-12-11, linux-x64):** each `%` takes an argument: "The format string requires 3 arguments, but 1 argument is given."
- **Instead:** pass the sign as an argument (`tprint("100% of it", "%")`). Round 7's probe `print_percent` asks about `\%`.
- **`%0` is nothing, verified (official compiler probe report round 12, 2026-12-12, linux-x64; probe `percent_zero`):** `tprint("%0%", "ab", "cd")` is "abcd". It keeps two arguments apart.

### 41. `#exists` of an unknown name: OK

- **Official, verified (probe `exists_builtin`, official compiler probe report round 6, 2026-12-11, linux-x64):** `#if #exists(NAME)` at file scope is false for a name nothing declares, and
  `BUILD_OS` doesn't exist there. So library code can choose between a Jacket-only name and another.
- **Related, verified (probes `static_if_two_names`, `import_in_procedure`, same report):** `#if` with `a, b := f();` on one line works, and an `#import` of a
  missing module in a polymorphic procedure nobody calls is left alone. Jacket rejects the latter.

### 42. Exporting data with `#program_export`: OK for a plain variable

- **Official, verified (probe `exported_data_symbol`, official compiler probe report round 6, 2026-12-11, linux-x64):** a shared library's `#program_export` variable is found with `dlsym` and holds its value.
- **Jacket:** accepts the directive on a variable and ignores it; `libs/audio-plugin/exported_data.jai` uses module assembly instead.
- **Official, verified (official compiler probe report round 7, 2026-12-11, linux-x64; probes `exported_struct_*`):** a variable that holds a struct of `#c_call` procedures is found and its procedures work, also when a procedure
  fills it in. With a constant (`::`), the struct is found and its procedures are null.
- **Both:** `#if #exists(BUILD_OS)` with module assembly on Jacket, and a variable otherwise (`libs/audio-plugin/clap/export_clap.jai`; a host loaded such a library there in round 11).

### 43. `#insert,scope(call)` of text with no semicolon: AVOID

- **Official, verified (probes `insert_scope_call_string` and `insert_scope_call_exists`, official compiler probe report round 6, 2026-12-11, linux-x64):** `(#insert,scope(call) "least")` and `#if #insert,scope(call) "#exists(least)"`
  give "Semicolon expected after expression."
- **Instead:** UNKNOWN. Round 7 tries a semicolon in the text, with and without parentheses, a whole statement, and the scope of `#scope_caller`.
- **Repo use:** `bindings/sqlite/orm/filter.jai`, the ORM's filters.

### 44. Plain atomics aren't sequentially consistent: AVOID relying on it

- **Official, verified (probe `atomics_store_buffering`, official compiler probe report round 6, 2026-12-11, linux-x64):** two threads that each `atomic_store` their own variable and then `atomic_load` the other's both read 0 in some
  rounds. On Jacket that wasn't seen.
- **Not shown:** whether they are release and acquire. `atomics_message_passing` saw no stale value in 300,000 rounds, on x64, which proves nothing.

### 45. `exit` in `#run` loses output: AVOID relying on it

- **Official, verified (probes `exit_*`, official compiler probe report round 6, 2026-12-11, linux-x64):** the exit code arrives (7), but of one printed line none does, and of 5000 lines 4840. The end is
  lost. Jacket loses none. So round 5's `run_exit_after_output` was this too, or partly.
- **Instead:** write results to a file, and end with a reported error: 200 lines printed before `compiler_report` all arrived, and the compiler exited 1 (`ws_report_fails`).
- **Also verified (same report):** `exit(0)` as the last act makes the compiler exit 0 after a failed workspace, but the line printed before it was lost (`ws_fail_exit_0`). `exit(0)` in a `#run`
  inside a workspace ends the whole compiler with exit code 0 (`ws_child_exit`). Both as on Jacket but for the lost line.

### 46. `.build/`, the object files' folder: make it first

- **Official, verified (official compiler library trial report, round 6, 2026-12-11, linux-x64 and probe `ws_nested`, official compiler probe report round 6, 2026-12-11, linux-x64):** object files go to `.build/` beside the program's source, or for text a metaprogram added, beside the file that added
  it. Where that folder isn't there and can't be made, the compile fails after type checking: "Unable to open output file ... for LLVM code generation". For a workspace inside a
  workspace it is `.build/.build/`, which isn't made even where it could be.
- **Instead:** make the folder first, and keep sources where it can be made. Or set `Build_Options.intermediate_path` to a folder that's there. **Verified (official compiler probe report round 10, 2026-12-12, linux-x64; probe `ws_intermediate_path`):** the program is built and runs,
  and there's no `.build` beside the source.

### 47. Finding tests by the note alone: AVOID

- **Official, verified (official compiler library trial report, round 6, 2026-12-11, linux-x64):** a module of the standard library has a procedure noted `@test`. Where a test file imports that module, discovery by note takes it
  for one of the file's tests; where it isn't in scope, the generated `main` doesn't compile.
- **Instead:** keep only procedures of the file being tested. The trial's kit compares names with the file's text. Round 7's probes `header_file_by_load` and `header_file_by_location` ask for
  the file of a procedure header.
- **Official, verified (official compiler probe report round 10, 2026-12-12, linux-x64; probe `header_filename`):** `get_filename` of a procedure header in `Message_Typechecked` tells the procedures of our file from those of other modules.

### 48. Backticks in macros: AVOID, deprecated

- **Official, verified (official compiler library trial report, round 6, 2026-12-11, linux-x64):** the compiler warns: "Backticked return is deprecated and will be removed soon. Please use return,invoker instead. For details, see the CHANGELOG for beta 0.3.001."
- **Official, inferred (type-checked; same report):** `return,invoker`, the five-parameter `for_expansion` with `#scope_bind` and `#insert,scope(body_scope)`, `#scope_caller`,
  and a local macro that uses its procedure's variables had no error. Round 7 runs them.
- **`defer` in a macro, for the caller's block, verified (official compiler probe report round 12, 2026-12-12, linux-x64; probes `defer_scope_caller` and `defer_backtick`):** `defer,scope(caller)` and `` `defer `` both run at the end of the caller's block.

### 49. Comparisons with a NaN: AVOID `if a == b`, and `a != b`, `<`, `<=`, `>`, `>=` as values or beside `&&` and `||`

**Official, verified** where it says which round. Round 11's probes `nan_form_*` (official compiler probe report round 11, 2026-12-12, linux-x64) asked each form with the NaN on the left, on the right and on both sides, for `float32` and `float64`, unoptimized and optimized. Those four gave the same
answers. With numbers alone every answer was right. Round 12's (official compiler probe report round 12, 2026-12-12, linux-x64) asked the forms beside `&&` and `||` in the same way, with `yes` and `no` as variables. Round 13's (official compiler probe report round 13, 2026-12-12, linux-x64) asked a few more.

| Form | Alone as a condition: `if`, `while`, `ifx`, `if ... return` | As a value or an argument | Evidence |
| --- | --- | --- | --- |
| `x == y`, `x == x` | **wrong: true** | right: false | round 11 |
| `x != y` | right: true | **wrong: false** | round 11 |
| `x < y` | right: false | **wrong: true** | round 11 |
| `x <= y`, `x > y`, `x >= y` | right: false | **wrong: true** | rounds 9 and 8 |
| `!(x == y)`, `!(x == x)` | right: true | right: true | round 11 |
| `x == x && x > 0` | right: false | right: false | round 11 |
| `!(x == x && x > 0)` | right: true | right: true | round 11; soxr's `set_io_ratio` (trial, round 10) |
| `<`, `<=`, `>`, `>=` beside `&&` or `\|\|`, with no `x == x &&` before it, or under `!` | **wrong: true**, so `if !(x > 0)` isn't taken | not asked by itself | round 9 |
| `x == y` beside `&&` or `\|\|`, first or last | right: false | right: false | round 12 |
| `x != y` beside `&&` or `\|\|`, first or last | **wrong: false**, though it's right alone | **wrong: false** | round 12 |
| `no \|\| !(x == x)` | right: true | right: true | round 12 |
| `yes && x == x && y == y && x < y` | right: false | right: false | round 12 |
| `!(x == x) && yes`, `!(x == x) \|\| !(y == y)`, `x == y \|\| !(x == x) \|\| no` | right | right | round 13 |
| `!(x == x) \|\| x > y`, `!(x == x) \|\| x <= y`, also after `yes &&` | **wrong: true** where only `y` is a NaN | **wrong: true** there too | round 13 |

- In `#run` all the forms that were asked are right (round 8: each as a value, `if x != x`, and `!(x == x)`).
- `d := x - x; return d == d;`, inlined in optimized code, is false for a NaN and for both infinities, and true for numbers (round 11, probe `nan_is_number_optimized`).
- **Jacket:** right everywhere.
- **Instead:**
  - To look for a NaN: `!(x == x)`, alone as a condition, as a value, before `&&`, or beside `||`. (After `&&` it was only asked as `yes && (!(x == x) || ...)`.) It only helps the number it names: in `!(x == x) || x > y` a NaN in `y` still goes wrong, so ask for both, `!(x == x) || !(y == y)`.
  - To refuse one: `if !(x == x && x > 0) return error;`.
  - For `if a == b`, where one could be a NaN: `same := a == b;` and then `if same`. Both halves are shown: `a == b` is right as a value, and the probes read their values with `if value`.
  - For `differs := a != b`: `differs := !(a == b)`. For `if a != b && c`: make `!(a == b)` a value first.
  - In a test, `expect(a < b)` hands over a value, so a NaN passes it. Write `assert_that(a, less_than(b))`, or `at_most`, `greater_than`, `at_least`.
- **In a test, whatever the compiler:** `if error > limit expect(false);` isn't taken for a NaN. And `worst = max(worst, error)`, or `min`, can lose one: on the official compiler `max(nan, 1)` is 1 and `max(1, nan)` is a NaN, and the same for `min` and for `float32` (verified, official compiler probe report round 13, 2026-12-12, linux-x64; probes `max_min_with_nan_*`). So a NaN is lost with the next number. Jacket's loses one too. `tests/nan` finds both and the ones above, in CI, and testkit has `max_or_nan` and `min_or_nan`.
- **What this explains:** round 10's trial let a NaN through in `expect_near`, with `if got == want near = true;`. Round 11's looks at the bits, and its check of itself passes.

### 50. A struct member with the name of the argument in its type: AVOID

- **Official, verified (official compiler library trial report, round 7, 2026-12-11, linux-x64):** in a procedure with an argument `on_chunk`, a local struct with the member `on_chunk: type_of(on_chunk)`: "The program contains circular dependencies." The name is the member's own.
- **Official, verified (official compiler library trial report, round 8, 2026-12-11, linux-x64):** with the member called `call`, it compiles and links.
- **Jacket:** takes the argument.

### 51. Linking static archives: OK, if none asks for an executable stack

- **Official, verified (official compiler probe report round 2, 2026-12-10, linux-x64):** it links with lld, giving it `crt1.o`, `crti.o`, `crtn.o` and `libc.so`, and not `crtbegin.o`, `crtend.o` or libgcc.
- **Official, verified (official compiler library trial report, round 7, 2026-12-11, linux-x64):** "requires an executable stack, but -z execstack is not specified", for an archive whose object has an executable `.note.GNU-stack`.
- **Official, verified (official compiler library trial report, round 8, 2026-12-11, linux-x64):** with that mark cleared, sherpa-onnx links and runs, with the C++ runtime and ONNX Runtime inside its archive.
- **Instead:** pass `-z noexecstack` to `ld -r`, after checking that no input needs an executable stack. `.github/exec-stack/check.py` fails for an archive that asks for one.

### 52 to 60. What round 9's libraries showed

All **verified (official compiler library trial report, round 9, 2026-12-12, linux-x64)** by the compiler's message, unless it says otherwise. The forms to use instead come from code that has compiled there, except where marked. **The changed libraries ran there in round 10 (official compiler library trial report, round 10, 2026-12-12, linux-x64):** chromaprint (52), onnxruntime (53), vst3 (54), box2d (55), realtime (58) and sodium (59) type-check
and pass their tests. dsp (55 to 57) compiles but for what's in 69 and one line of its tests. soloud's `tests/render.jai` compiled in round 11, with a change (65). With `__popcountdi2` in their own archives, blake3, box2d and kbtextshape link (60). kbtextshape's published archive never got as far as linking there. It asks for the same procedure, so we infer that it doesn't link.

- **52. Enum members with `=`.** `TEST1 = 0;` in an enum: "Loose data assignments are not currently supported at global scope." Write `TEST1 :: 0;`.
- **53. `float16`:** "Undeclared identifier 'float16'."
- **54. `.{}` for a fixed array:** "Unary struct literals only cast to array views (ie. "[]"), not fixed-size or dynamic arrays." Declare a variable and return that.
- **55. Integers where a float is wanted.** `n > RATE / 2` with an `s64` and a `float32`, an integer constant as a `float32` argument, and `.{ xx it * 3, 0 }` for a Vector2: "Number mismatch." In `+ - * /` with a float,
  on either side, an integer is fine: opus, rnnoise and ebur128 do it and pass.
- **56. `#modify` and overloads.** `operator - :: (a: $T, b: Complex(T))` tried with two complex numbers makes `Complex(Complex(float64))`, whose `#modify` returns false: an error, not a rejected overload. With `(a: T, b: Complex($T))` that type is never made (it compiles there in round 10).
- **57. `Complex`:** "Redeclaration of 'Complex'", for a program that imports Math and dsp.
- **58. `#if #exists(BUILD_OS) { ... } else { #import "Atomics"; ... }`** in a module: "blocked by an inserter that could not complete", and then `Type` and `Allocator` are undeclared. **Inferred:** an import that adds names could add the
  one that `#exists` asks about. An import under a name, in the same place, is fine (question `raw_compiler_passes_type`).
  - **The same with a `#run`, verified (official compiler library trial report, round 11, 2026-12-12, linux-x64):** `HAS_FFMPEG :: #run file_exists(tprint(...));` and then `#if HAS_FFMPEG { #import "ffmpeg"; ... }` in one file gives "The program contains circular dependencies", from the `#run` to the `#if` and back (opus's `tests/with_ffmpeg.jai`).
    **Inferred (round 11):** the names in the `#run` could come from that import. **Instead:** work out the constant in a module of its own, and import that under a name. opus's test does, and passes: **verified (official compiler library trial report, round 12, 2026-12-12, linux-x64)**.
- **59.** With `sodium_lib :: C.sodium_lib;`, data declared `#elsewhere sodium_lib "symbol"`: "Internal compiler error: library_ident on this procedure did not resolve to a library!" **The cause isn't known.** It isn't the second name alone, nor an `#if` or `ifx` around the library:
  five probes with those, one shaped like sodium's test, compile and read the data (verified, official compiler probe report round 12, 2026-12-12, linux-x64; probes `library_data_*`). sodium's test was changed to declare the library in the same file, and passes.
- **60. libgcc isn't linked.** GCC calls `__popcountdi2` for `__builtin_popcountll`, so programs with blake3 or box2d don't link. With our own definition added to the archive they do. `libm` isn't linked either, unless it's named. **In a shared library nothing complains while it's built:** a plugin with code that Faust had compiled ahead of time was built, and then couldn't be loaded, with "undefined symbol: tanf" (official compiler library trial report, round 17, 2026-12-12, linux-x64). **Inferred (round 17):** that code needs libm, and nothing named it (entry 18 has the form).
  **Verified (official compiler library trial report, round 18, 2026-12-12, linux-x64):** with libm named (entry 18), the same plugin was built, names `libm.so.6`, loads, and gives what the formula gives (0 of 512 samples differ).
  With round 17's file, which doesn't name libm, the compiler ended with 0 and `build_plugin` wrote the plugin without a word about `tanf`. The three plugins of the project, whose RUNPATH was printed, each name `$ORIGIN`. The RUNPATH of the one from round 17's file wasn't shown.
  **Inferred (round 18):** it names `$ORIGIN` too, and `build_plugin`'s check (`libs/audio-plugin/build/symbols.jai`) says nothing when a library names folders of its own, so it didn't look. Whether that plugin loads wasn't asked.

### 61. Module assembly: AVOID

- **Evidence:** audit row 189, `@Module_Asm`, is `none`. `libs/audio-plugin` uses it for exported data (entry 42), and on macOS for the metadata of an Objective-C class.
- **Instead:** for data, entry 42. For the class, the same text goes through the system's assembler, and the linker gets the object with `set_build_options_dc(.{append_linker_arguments = ...})`, which public code for the
  official compiler uses (audit: several corpus files). UNKNOWN whether it works for this: it needs a Mac.

### 62. The name of what's built: differs

- **Official, inferred (public code):** the CLAP plugins of a 2026 workshop, [jatinchowdhury18/ccrma-clap-workshop-2026](https://github.com/jatinchowdhury18/ccrma-clap-workshop-2026), set `output_executable_name` to a name with no
  ending and then rename `<name>.so`, `.dylib` or `.dll`. The probes `exported_*` gave names with an ending and looked under several, so they don't say which came out.
- **Jacket:** appends `.dll` on Windows, and nothing elsewhere.
- **Instead:** choose with `#if #exists(BUILD_OS)`, as `libs/audio-plugin/build/module.jai` does.

### 63. Writing a folder anew: overwrite its files

- `delete_directory_tree` isn't there (entry 26), and a wrong path given to such a procedure costs more than it's worth. `libs/audio-plugin/build/bundle.jai` writes a bundle's files one by one over what was there. It deletes only
  the single file it's about to write, and goes through no link.

### 64 to 76. What round 10 showed

All **verified (official compiler library trial report, round 10, 2026-12-12, linux-x64)** by the compiler's message or a passed question, unless it says otherwise. What to write instead ran there in round 11 (official compiler library trial report, round 11, 2026-12-12, linux-x64) for 64 (`ZSTD_HASHLOG_MAX: s32 : 30;`), 65 (`cast(u32) RATE`), 66, 69, 70 and 76, for 70 with a change to audio-plugin that isn't merged.

- **64. A constant made with `ifx` and a cast.** `ZSTD_HASHLOG_MAX :: cast(s32) (ifx ZSTD_WINDOWLOG_MAX < 30 then ZSTD_WINDOWLOG_MAX else 30);` gives "Declaration claims to be constant, but uses an expression that is not constant." The report doesn't show whether it's the `ifx` or the cast
  around it. Written as the number, `ZSTD_HASHLOG_MAX: s32 : 30;`, it compiles, and all of zstd passes (round 11).
- **65. Integer constants as arguments.** With `RATE :: 44100;`, `wav_bytes(pcm, 1, RATE)`, whose third parameter is a `u32`, gives "Number signedness mismatch. Type wanted: u32; type given: s64." The report names one of four such calls. Entry 55 has the same with a `float32`.
  With `cast(u32) RATE` in all four, soloud's tests compile and pass (round 11). A constant with a type should do too.
- **66. `String_Builder`:** "'initialized' is not a member of String_Builder." Keep a variable of one's own for it, as kbtextshape's tests do: they pass (round 11).
- **67. A `float32` constant made a `float64` keeps its literal's value.** **Verified (official compiler probe report round 11, 2026-12-12, linux-x64; probe `math_float32_constants`):** for `cast(float64) (cast(float32) 0.1)`, for `N: float32 : 0.1` and `N :: cast(float32) 0.1` cast to `float64`, for `x: float64 = N`, and for
  a `float64` times `N`, as constants, in the program and in `#run`. Through a variable, `v: float32 = 0.1` or `v := N`, it's the rounded `float32`. Jacket, and C++, round in every case.
  - **Instead:** write the rounded number, `: float64 : 6.283185482025146484375`. With that, staffpad-timestretch's 60 outputs are Audacity's, bit for bit (official compiler library trial report, round 11, 2026-12-12, linux-x64). In round 10, 56 weren't.
  - **tools/translate** has no rule for it, and could: see the list after 88.
- **68. How exact Math's procedures are.** **Verified (official compiler probe report round 11, 2026-12-12, linux-x64; probes `math_*`)**, for the arguments that were asked (8 to 39 for each procedure), in units in the last place from the nearest number:

  | Procedure | `float32` | `float64` |
  | --- | --- | --- |
  | `acos`, `asin`, `atan`, `log` | the nearest each time | at most 1 off |
  | `sin`, `cos` | the nearest each time | at most 1 off, and 7 where the result is nearly 0 |
  | `tan` | the nearest each time | at most 1 off, 7 near a multiple of pi and 11 near pi/2 |
  | `atan2` | the nearest each time | right where the second number is positive and finite. **Where it's negative, -0 beside a 0, or infinite with a first number that's infinite too, up to 209,012,990 off**, 1.5e-8 to 3e-8 of the value. A pi of 3.1415927, with 8 digits, gives every result (inferred) |
  | `pow` | the nearest each time | 28 of 39 the nearest, and **up to 63,240 off**: `pow(10, 3)` is 56,541 off |
  | `exp` | the nearest each time, also from -103 to 88.7 (round 12) | at most 1 off from -87 to 88, and at 89, 100, -88 and -100 too. **From 200 on it's infinity, and from -200 on 0**, where the right answers go on to 709.78 and -745. It begins somewhere between 100 and 200 (round 12) |
  | `sqrt` | the nearest, for positive numbers | at most 1 off: 2 and 0.5 aren't the nearest. For others see 77 |

  What round 12 adds is from official compiler probe report round 12, 2026-12-12, linux-x64, probes `math_exp_ends_*`.

  `log(0)` is minus infinity, as it should be. `sqrt` and `log` of a NaN are a NaN (official compiler probe report round 13, 2026-12-12, linux-x64; probes `math_of_nan_*`). Jacket's are the C library's. dsp has a `pow` and an `atan2` of its own: with them one of its 146 tests fails there, by one unit, which is `sqrt`'s (inferred, round 11).
- **69. A type inside a type, with its parameter given later.** `inverse_of_frames :: (frames: Dsp_Frames(Dsp_Complex(T)), options: Stft_Options, length: int, $T: Type)`, called with a `Dsp_Frames(Complex64)` and `float64`: "Type mismatch. Type wanted: Dsp_Frames; type given: Dsp_Complex(T=float64)".
  In round 9 a call of `frames: Dsp_Frames(Dsp_Complex($T))` didn't compile either, and that report has no message.
  - **Inferred:** a parameter of type `Outer(Inner(T))` isn't matched with an argument whose type has another polymorphic struct inside.
  - **Instead:** give the procedure the struct's parts, as `data: [] Dsp_Complex($T), frame_count: int, width: int`. dsp does, and its `istft` type-checks and passes its tests there (round 11).
- **70. What a cast takes in.** `flags := cast(u32) E.A | cast(u32) E.B` gives "Type mismatch. Type wanted: transport_flags; type given: u32. ... in binary operator | (left type: transport_flags; right type: u32)". **That it's refused is verified (official compiler probe report round 11, 2026-12-12, linux-x64; probes `joined_flags_*`)**, also after `return` and
  `flags |=`, and in git2's `module.jai` (official compiler library trial report, round 11, 2026-12-12, linux-x64).
  - **Why:** the cast takes in everything up to the end, `cast(u32) (E.A | cast(u32) E.B)`, and an enum with a `u32` is refused. Jacket reads it the same way, and allows the two together.
  - **Instead, verified (same report):** `(cast(u32) E.A) | (cast(u32) E.B)`, or `flags |= cast(u32) E.A;` one at a time.
  - **How far it reaches:**

    | After `cast(T) a` | | Evidence |
    | --- | --- | --- |
    | `\| b`, `& b`, `^ b`, `>> b`, `<< b` | taken into the cast | verified (official compiler probe report round 12, 2026-12-12, linux-x64; probe `cast_reach`, with `cast,trunc(u8)` for all but `<<`). `<<` also in round 11 (probe `cast_before_shift`), and the same on Jacket |
    | `% b`, `+ b`, `- b`, `* b`, `/ b` | not taken in | verified (the same probe) |
    | comparisons | UNKNOWN | put the cast in brackets |
- **71. A member with its type's name.** `CodeModel: CodeModel;` gives "The program contains circular dependencies", for the declaration of `CodeModel` (question `member_named_as_its_type`). With `CodeModel_Type :: CodeModel;` and `CodeModel: CodeModel_Type;` it works (question `member_of_an_alias`, which ran).
- **72. `Type` and `it`** as names of parameters of `#foreign` procedures are fine (question `foreign_parameter_names`, which ran).
- **73. The import path in `#run`.** `get_build_options().import_path` holds both folders given with `-import_dir`, as absolute paths (question `import_path_in_run`). Jacket 0.45.0 shows neither.
- **74. audio-plugin's forms.** These ran and passed: atomics in a `#c_call` procedure without a context, a macro that pushes a context and inserts the caller's code in it, a `#load` in inserted text, members made from text in a polymorphic struct, `stmxcsr` and `ldmxcsr` in
  inline assembly and as intrinsics, `#exists` of a struct's own names, and arrays and strings inside structs that `#run` returns (questions `atomics_without_context`, `code_in_pushed_context`, `insert_load`, `methods_from_text`, `mxcsr_asm`, `mxcsr_intrinsic`,
  `plugin_struct_members`, `run_returns_nested`).
- **75. For a build. Verified (official compiler probe report round 10, 2026-12-12, linux-x64):**
  - In `#run`, declared with `#foreign`: `openat` and the other calls that name something in an open folder, and `flock`, work (`run_openat`). So do `readlink`, `realpath`, `symlink` and `unlink` (`run_links`).
  - A workspace can write to an open folder named as `/proc/<pid>/fd/<n>` (`ws_output_to_open_folder`).
  - In a compiled program, not in `#run`:
    - It can lead a process group, and a group can be ended with what it started (`process_group`).
    - It can call `run_command` from four threads at once (`thread_run_command`: 4 of 4 right in about a second).
    - An allocator of our own sees a test's allocations, and `context.stack_trace` names the line (`tracking_allocator`).
    - `return,invoker` through two macros ends the right procedure (`return_invoker_nested`).
  - **Starting four programs with `create_process` in `#run`, and looking at each in turn, works. Verified (official compiler probe report round 12, 2026-12-12, linux-x64; probe `run_parallel`):** all four ended well with all their output, together in 1055 ms, and `kill_process` ended one that runs on.
    **Keep the first answer of `get_process_result` that says it ended.** In rounds 10 and 11 the probe asked again after that, and none was seen to end: "Calling waitpid() ... No child processes", thousands of times.
  - **More that works in `#run`. Verified (official compiler probe report round 13, 2026-12-12, linux-x64):** reading the C library's `environ`, declared with `#elsewhere` (`environ_in_run`), and starting programs with `posix_spawn` and waiting with `waitpid`, ten one after another (`spawn_in_run`, and with the new build's own files, `spawn_in_run_build`). SIGCHLD has its default there.
  - In a compiled program, the new build's own test runner works from 8 threads: `posix_spawn` into a new group, a time limit, large output on both streams, and ending a group that a test left behind (round 11, probe `test_runner_process`). It ran twice: once 31 of 31 tests ended as they should, in 4.9 s, and once 29. The two others were tests that
    `abort`, and they hit the probe's own time limit of 10 s. Inferred: the system was still storing their core dumps. A null pointer ends a program with exit code 1 and a message, and not by a signal.
    In round 12 (official compiler probe report round 12, 2026-12-12, linux-x64) 31 of 31 ended as they should: in 1055 ms from 8 threads, and in 6279 ms one after another.

- **76. The type of a number with a point.** **Verified (official compiler probe report round 11, 2026-12-12, linux-x64; probes `math_literals*`):** `type_of` says `float32` for `0.1`, `8388608.0`, `1.0e10`, `1.0e-12` and `1.0/5`, and `float64` for `0.12345678`, `3.14159265358979`, `16777216.0`, `16777217.0`, `1000000000.0`, `2147483648.0` and
  `4294967296.0`. An `ifx` of `1.0` and `-1.0` is a `float32`, and one of `1` and `-1` an `s64`. What decides it isn't known: `16777216.0` and `1.0e10` fit a `float32` exactly, and only the second is one.
  - Where a `float64` is wanted, or beside a `float64`, all of them keep their full value.
  - So `value: float32 = (cast(float32) n) / 2147483648.0;` gives "Loss of information (trying to fit 64 bits into 32 bits)" (trial, round 10; `/ 4294967296.0` in round 9). Divide twice by exact numbers: `/ 65536 / 32768`, which compiles there (official compiler library trial report, round 11, 2026-12-12, linux-x64).
  - And `x := y + (ifx even then 0.01 else -0.01)`, with a `float64` `y`, adds a `float32`'s 0.01. **Inferred (round 11)** from a test of testkit's that is off by just that much.

### 77 to 88. What round 11 showed

All **verified (official compiler library trial report, round 11, 2026-12-12, linux-x64)** by the compiler's message, unless it says otherwise. What to write instead hasn't run there, unless it says so.

- **77. `sqrt` outside the positive numbers.** **Verified (official compiler probe report round 11, 2026-12-12, linux-x64; probes `math_sqrt_float32` and `math_sqrt_float64`):** `sqrt(infinity)` is a NaN, `sqrt(-1)` is 0, and `sqrt(-0.0)` is 0 with the other sign. C gives infinity, a NaN and -0. A NaN comes out as a NaN. Both sizes do it.
  **Instead, verified (official compiler probe report round 12, 2026-12-12, linux-x64; probes `root_by_*`):** the compiler backend's root, `root :: (x: float64) -> float64 #intrinsic "llvm.sqrt.f64";` (or `f32`), the C library's `sqrt`, or `sqrtsd` in `#asm`. All three gave the nearest number for each of 17 to 20 arguments, and were right for infinity, a NaN, -1 and -0.
  The report doesn't say which of the compiler's backends they used, and `llvm.sqrt` is LLVM's name, so it may not work with the other one. The C library's and `#asm` don't depend on that.
  Or ask for the sign and for infinity before the call. Code that finds a negative number by its root being a NaN finds nothing there. The libraries but shell were searched. One relied on it, dsp's `rbj_q_from_slope`: with a slope that isn't possible,
  `design_rbj` would return a filter that rings for ever, and no error (inferred, and seen on Jacket with such a `sqrt`). It's changed, and its test passes there (official compiler library trial report, round 12, 2026-12-12, linux-x64).
- **78. `cast,force` between a float and an integer.** `cast,force(u32) f`, of a `float32` that a compiled procedure returned for 0.1, is 0, where its bits would be 0x3DCCCCCD (llvm-faust's `tests/builders.jai:300`: "got 0, expected 1036831949"). `cast,force(u64)` of -0.0 isn't 0x8000000000000000 either (line 173).
  **It converts the number, as a plain cast does, in both directions. Verified (official compiler probe report round 12, 2026-12-12, linux-x64; probes `cast_force_float`, `cast_force_u64_to_float64`, `cast_force_u32_to_float32`):** 2.5 gives 2, -0.0 gives 0, and none of 12 integers gave the float with its bits. On Jacket it takes the bits. **Instead:** `(cast(*u32) *f).*`, with `f` in a variable: OK there (probes `nan_*`). dsp's `signbit` and llvm-faust's tests had it. `signbit` is changed that way, and no filter was wrong, as the designs use both roots.
- **79. `#ifx` outside a procedure.** `NAME :: #ifx OS == .WINDOWS then "git.exe" else "git";`: "Internal compiler error: '#ifx' is not yet supported in non-imperative scopes." **Instead:** `#if OS == .WINDOWS NAME :: "git.exe"; else NAME :: "git";`, which the libraries have in many places that compile there.
- **80. `#run` among arguments or results.** `id_of :: (row: $T) -> Orm_Id(T, #run orm_key_type(T))`: "#run and #assert are not currently supported inside argument or return blocks. We may enable this in the future if implementation details allow."
  - **Instead, verified (official compiler probe report round 12, 2026-12-12, linux-x64):** a constant of a struct, `-> Id(T, Key_Of(T).Key)` with `Key_Of :: struct(T: Type) { Key :: #run key_type(T); }` (probe `return_type_struct_constant`). Or a parameter that `#modify` sets, `$Key: Type = s64` and `-> Id(T, Key)` (`return_type_modify`; with `$Key` in the results, `return_type_modify_return`).
    Or the `#run` inside the result's own struct, `Id :: struct(T: Type) { K :: #run key_type(T); ... }` (`result_type_inside_struct`).
  - **Not** `-> Id(T, key_type(T))`: "At the end of compilation, this procedure is still polymorphic" (`result_type_by_macro_call`).
- **81. Notes with a space.** `@json(rename="my key")`: "Newline in string constant!", on the line after. `@default('a default')`: "Semicolon expected after expression", at `default'`. The probe `note_quoted_text` says the first too. **Inferred (round 11):** a note ends at the first space, also inside quotes
  and brackets, and what follows is read as code. Nothing complained of `@default('x')`, which has none.
  A tab ends one too (official compiler probe report round 12, 2026-12-12, linux-x64; probe `note_with_a_tab`). **Instead, verified (same report, probe `note_without_spaces`):** `\u0020` for the space, for code of ours to read: the note holds those six characters. A note may hold commas in quotes, brackets in brackets and single quotes, and a member may have two notes.
- **82. A null procedure as a constant.** `STATIC :: cast(destructor_type) null;`: "Declaration claims to be constant, but uses an expression that is not constant." (Also the probe `constant_procedure_minus_one`.) The address -1, `cast(destructor_type) cast(*void) -1`, stands a line later in both, and has no answer.
  **Instead, verified (official compiler library trial report, round 12, 2026-12-12, linux-x64):** a procedure that returns it, `STATIC :: () -> destructor_type { return null; }`, and the same for -1. sqlite's raw module type-checks with both, and the 21 tests of `basics.jai` pass. A null pointer that isn't a procedure, `NOTHING :: cast(*void) null;`, can be a constant (official compiler probe report round 13, 2026-12-12, linux-x64; probe `null_pointer_constant`).
- **83. The smallest `s64`.** `cast(s64) (-9223372036854775808)`: "the bounds check failed. Number must be in [-9223372036854775808, 9223372036854775807], but it was 9223372036854775808". **Inferred (round 11):** the number is checked before the minus. **Instead, verified (official compiler probe report round 12, 2026-12-12, linux-x64; probes `lowest_s64_*`):** `cast(s64) (-9223372036854775807 - 1)`, or `cast,no_check(s64) 0x8000_0000_0000_0000`. ffmpeg's raw module compiles with such a change (official compiler library trial report, round 12, 2026-12-12, linux-x64).
- **84. Names that aren't ASCII.** `Row :: struct { 名前: string; }`: "Unable to parse a statement here." In strings and comments they're fine.
- **85. `for_expansion` for a struct with parameters.** **Verified (official compiler probe report round 11, 2026-12-12, linux-x64; probe `code_struct_parameter`):** with `(e: Each($where, $call), ...)`, "Mismatching levels of indirection. Type wanted: Each(...); type given: *Each(...)". For a struct without parameters, by value is fine: tree-sitter, midi, uniform
  and lv2 have it, and pass.
  **Instead, verified (official compiler probe report round 12, 2026-12-12, linux-x64):** `(e: *$E/Each, ...)`, `(e: $E/Each, ...)` or `(e: *Each, ...)` (probes `code_struct_pointer`, `code_struct_value` and `code_struct_pointer_plain`).
- **86. Registers in `#asm`.** `#asm { xgetbv high, low, index; }`: "Form 'gpr, gpr, gpr' was provided, but expected 'gpr.d, gpr.a, gpr.c'." Jacket chooses them by itself.
  - **With the registers named it compiles. Verified (official compiler probe report round 12, 2026-12-12, linux-x64; probes `xgetbv_pinned_xsave`, `xgetbv_pinned`, `xgetbv_declared`).** faust's `target.jai` compiles with that (official compiler library trial report, round 12, 2026-12-12, linux-x64).
    What XGETBV gives isn't known. The three probes printed 0 and 0, which it can't give, as bit 0 of XCR0 is always 1. But the compiler says of the variable for the result: "This variable cannot be used as a register operand, because its address gets taken, which means it also has storage on the stack", for example by `print`, and the probes do print it.
    So the 0 may be the probes' own doing (inferred, round 12). What faust had then only computed with its two variables. It has no `#asm` now: it asks LLVM, and uses AVX2 there (official compiler library trial report, round 13, 2026-12-12, linux-x64).
  - **Keep a variable that's an operand in `#asm` away from `print` and `*`** (from the same message). Or write the result through a pointer, as `root_by_asm_float64` does, which gives the right numbers.
- **87. Rounding a tie in text.** audio-plugin's `param_to_text` of 1.25, with one digit, is "1.3 x". C's `printf` and Jacket give 1.2, the even one. **Inferred (round 11):** it's `formatFloat`.
- **88. Telling a constant that's too large.** **Verified (official compiler probe report round 11, 2026-12-12, linux-x64; probe `constant_too_large`):** `is_constant(#insert,scope(call) text)` tells constants from variables, but a constant of 2^63 isn't seen to be one that an `s64` can't hold, by the way the ORM looks for it.
  Nor by three other ways (official compiler probe report round 12, 2026-12-12, linux-x64; probes `constant_too_large_float`, `_half` and `_greater`: each says it fits), and `type_of` says `s64` (`constant_too_large_type`). No way to tell is known. So sqlite's ORM refuses constants below zero there as well, on purpose, and takes them in a variable.

**These were asked for the ORM, and are OK (same report, probes):** `note_on_struct_options`, `constant_array_indexed`, `inserted_hex_escape`, `initializer_in_run`, `u64_arithmetic`, `type_info_union`, `type_info_enum_internal`, `poly_kind_from_run`, `poly_local_struct`, `nodes_members`, `nodes_filter`,
`nodes_text`, `nodes_caller`, `nodes_subscript`, `code_default_constant`, `report_at_place`, `temporary_storage_of_its_own`, `table_api`, `table_type_info`, `polymorph_alias` and `custom_allocator_modes`. Not OK: `poly_recursive_insert`, as `INFO :: #run cast(*Type_Info) T;` followed by `#if INFO.type == .STRUCT`
gives "Condition of #if is not constant". Ask for the kind itself in the `#run`, as `poly_kind_from_run` does.

### 89 to 97. What round 12 showed

All **verified (official compiler library trial report, round 12, 2026-12-12, linux-x64)** by the compiler's message, unless it says otherwise. What to write instead hasn't run there, unless it says so.

- **89. `max` of a whole number and a float.** `max(1, margin * 2)`, with a `float64`: "Procedure call did not match any of the possible overloads", for `(s64/literal, float64)` (ffmpeg's `module.jai:815`). **Instead:** the float first, `max(margin * 2, 1)`: verified (official compiler library trial report, round 13, 2026-12-12, linux-x64), ffmpeg compiles with it and passes its tests. `min` is probably the same (inferred). With two integers, `max(1, n)` is fine: chromaprint and ebur128 have it, and pass.
- **90. A string from an array literal.** `cast(string) .[c]`: "Attempt to match a unary '.' literal, that is not a struct, to a struct type." (git2's `module.jai:4815`). **Instead:** give the literal its type, `cast(string) u8.[c]`: verified (official compiler probe report round 13, 2026-12-12, linux-x64; probe `string_from_byte_array`). Or append the byte itself.
- **91. A struct literal for a union.** `live: union { a: int; b: string; } = .{b = "a literal"};`: "Struct literals cannot be used to provide values for untagged unions." (a test of sqlite's ORM). **Instead, verified (official compiler probe report round 13, 2026-12-12, linux-x64):** set the member in the struct, `u: union { a: int; b: string; }; u.a = 5;` (probe `union_member_set`), or take the value from `#run` (`union_value_from_run`). The line before it, `.{a = 5}` for such a union, wasn't complained of.
  **A first value written inside the union seems to be dropped, without a message:** with `u: union { a: int = 5; b: string; };` in a struct, a test of sqlite's ORM got 0 where it expected 5 (official compiler library trial report, round 14, 2026-12-12, linux-x64). **Inferred (round 14):** it's the compiler, and not the ORM. Don't rely on it: set the member in the struct, as above.
- **92. Comparing two kinds of code nodes.** `using_node == node`: "Type wanted: *Code_Using; type given: *Code_Node" (sqlite/orm). **Instead:** `cast(*Code_Node) using_node == node`: verified (official compiler probe report round 13, 2026-12-12, linux-x64; probe `code_using_compared`).
- **93. `type_of` of a variable from the same inserted text.** Text with `HOLE_1 := (#insert,scope(call) "...");` and then `#assert type_of(HOLE_1) != void ...;`: "Identifier 'HOLE_1' is used before its declaration." The same with `P0` and a `#run` that asks `type_of(P0)`. `HOLE_0`, with the same two lines before it, wasn't complained of.
  **Verified (official compiler probe report round 13, 2026-12-12, linux-x64; probes `inserted_type_*`):** of three values in one text, `a * 2`, `name` and the call `next(*calls)`, only the last goes wrong, for `#assert type_of(H) ...` and `#run f(type_info(type_of(H)))` right behind the declaration, and for the type as a constant first, `T :: type_of((#insert ...))`. Why isn't known.
  **Instead, all verified there:** the `#assert`s behind all the declarations (`_all_at_the_end`), `#if type_of(H) == void` (`_if`), the `#run` in a block of its own, `{ #run ...; }` (`_in_a_block`), or a polymorphic procedure that takes the variable's address and has the `#run` or a `#modify` (`_run_inside`, `_modify`).
- **94. A procedure type as an argument, with another after it.** `check(t, () -> int, "...")`: "In the Type slot of a declaration, we need a constant Type, but we got an expression of type 'string'" (a test of sqlite's ORM). **Inferred (round 12):** `() -> int, "..."` is read as a procedure with two results. **Instead, verified (official compiler probe report round 13, 2026-12-12, linux-x64):** `#type () -> int` (probe `procedure_type_by_directive`), or a name for the type (`procedure_type_by_name`). Brackets don't help: "This procedure is missing its body" (`procedure_type_in_parentheses`).
- **95. Indexing a pointer to arrays or strings.** A warning, not an error: "Subscripting pointers to collections of arrays or strings will change meaning soon", for `items[count] = item;`. It names `(p + k).*` as what to write (sqlite/orm/json's `read.jai:143`).
- **96. Declaring a C procedure that the standard library declares too.** `child_fcntl_get :: (fd: s32, command: s32) -> s32 #foreign child_libc "fcntl";`: "Redeclaration of a procedure that is marked #elsewhere (or #foreign) but its type does not match the original declaration's type." (shell's tests, not on trunk). The original isn't in our files. Declare it with the same types as C does.
- **97. A module's files loaded beside an import of the same module.** "Two overloaded definitions of the same procedure can't have identical argument lists", and a call of String's `contains` that "matches 2 possible overloads" (shell's tests, not on trunk). **Inferred (round 12):** the program loads the library's `module.jai` with `#load`, which imports String, and imports String itself. **Instead:** import the library, or leave out the second import.

### 98 to 102. What round 13 showed

All **verified (official compiler library trial report, round 13, 2026-12-12, linux-x64)** by the compiler's message or by a failed test, unless it says otherwise.

- **98. An enum without a type has 8 bytes.** **Verified (official compiler probe report round 13, 2026-12-12, linux-x64; probe `enum_sizes`):** `enum` and `enum_flags` without a type are 8 bytes there, and with `u32` 4. In a struct they take and align to 8. On Jacket they're 4. **Instead:** always write the type, `enum u32`, in what C sees and in what there are many of.
  uniform kept twice the memory for a pattern there, for one such enum. With `enum_flags u32` its test passes.
- **99. `#exists` of an enum's member.** `#exists(Status.BANNED)`: "In #exists, attempt to dereference something that exists but is not dereferenceable. The type of the non-dereferenceable expression is: Status" (sqlite/orm). **Instead:** ask for the enum alone, `#exists(Status)`. Verified (official compiler library trial report, round 14, 2026-12-12, linux-x64): the ORM does, and the tests with `Status.BANNED` in a filter pass.
- **100. `.NAME` in the syntax tree.** **Verified (same probe report; probe `nodes_dot_name`):** `.shade`, given for a `Code` parameter, is a unary operator (46, the dot) with an identifier in it, and `it.shade` a binary one. So code that collects names from a tree finds one in `.shade`: sqlite's ORM took `.LEFT` for an unknown name.
- **101. A distinct string in a struct, with a literal.** With `Email :: #type,distinct string;`, `mail: Email = "a b";` gives "Non-imperative declarations can only be initialized to constant values." (a test of sqlite's ORM). What to write instead isn't known.
- **102. Small differences in the standard library.** An enum without a name is printed as "(anonymous enum)" (a test of sqlite's ORM). And audio-plugin's `text_to_param` doesn't take "inf" for a number: `string_to_float64` reads neither "inf", "-inf", "infinity" nor "nan" there, and "1e999" is infinity. **Verified (official compiler probe report round 14, 2026-12-12, linux-x64; probe `string_to_float64_words`).** Jacket's reads "inf" and "nan". audio-plugin reads the words itself on `ci/plugin-refusals`, and that passes.

**For `tools/translate`, later.** Which of these it could find, and from what. "The tree" is what Jacket's compiler hands a metaprogram, and was looked at for a file with each form. "The text" is the tokens that the translator walks, with the kind of each brace.

| Form | Seen in |
| --- | --- |
| `cast(T) A \| B`, `cast(T) a << n` (70) | the tree: a cast whose expression is that operator. The text says whether brackets were written |
| `&`, `^`, `>>` after a cast (70) | the same: they're taken in, and `%`, `+`, `-`, `*`, `/` aren't |
| `x != y` beside `&&` or `\|\|`, for floats (49) | the tree: the types of both sides, and what the comparison is in |
| `#ifx` outside a procedure (79) | the text. The tree has the constant as an `if` |
| `#run` among arguments or results (80) | the text. The tree wasn't asked |
| A note with a space (81) | the text, and the tree: the notes of a struct's members hold it |
| `cast,force` between a float and an integer (78) | the tree: the cast's flag and both types. The text can't know the types |
| A number below -2^63 + 1 (83) | the text |
| A `float32` constant made a `float64` (67) | the tree should show it, by the constant's type. That wasn't tried |
| An `enum` without a type (98) | the text. `official-forms` finds it (P14) |
| `x == y` alone as a condition, for floats (49) | the tree: the types of both sides, and the condition of an `if` |

### 103. What round 18 showed

- **103. A word of the language as a name.** Jacket takes `continue` and `case` as the names of enum members, and after a dot. The official compiler doesn't.
  - **The member, verified (official compiler library trial report, round 9, 2026-12-12, linux-x64):** `continue :: cast(u32) (0);` in zstd's `ZSTD_EndDirective`: "This looks like you are trying to declare a variable using :, but the text to the left of the : is a reserved word that cannot be used for a variable name."
    `case :: cast(u32) (1702060387);` in kbtextshape's feature tags: "Saw a 'case' statement inside a block not belonging to 'if == {...}'".
  - **The enum literal, verified (official compiler library trial report, round 18, 2026-12-12, linux-x64):** `return stream(c, data, out, .continue);` in the published zstd 1.6.0-1 (`module.jai:311`): "Error in unary expression.", with the mark under the dot. It was the only message, in three steps. The declaration in that package's raw module is the one of round 9.
  - **Inferred (round 18):** `.case`, `E.continue`, and `d == .continue` (the same package's `module.jai:671`) are refused too. Only `.continue` as an argument was shown. Other words of the language (`interface`, `context` and so on) haven't been tried as names: audio-plugin's `au/module.jai`, which is compiled only for macOS, has a member `interface`.
  - **Instead:** another name. The raw modules have `_continue` and `_case` (`tools/reserved_names.jai`, used by the generators; `tools/check_generated.jai` refuses such a name in a raw module), and C's own names, `.ZSTD_e_continue` and `.KBTS_FEATURE_TAG_case`, are there as well. zstd's `._continue` compiled there and its tests passed (official compiler library trial report, round 11, 2026-12-12, linux-x64: its `module.jai` is trunk's).
  - **Packages:** zstd 1.6.0-1, and the one download made with it, have `.continue` and don't compile there. kbtextshape 2.33-2 has `_case`.
  - `official-forms` refuses `continue` and `case` after a dot, and before `:`, `::`, `:=` or `=`: members, parameters, variables, `using case: T`, `S.{continue = 1}` and `g(continue = 1)` (P15). `tools/translate` reports the members, and the uses after a dot (`RESERVED_NAME`).

## A list of claimed differences, checked

The user brought a list of differences between Jacket and the official compiler (beta 0.3.001) that another project
reported while porting. Each testable item has a pair of probes in tests/official (`diff_*`): the form the list says
Jacket accepts, and the form it says the official compiler wants. Results from Jacket 0.45.0 (sandbox) and the
official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002. Error text in quotes is the official compiler's message about our probe's code.

| Item | Claim | Jacket | Official | Verdict |
| --- | --- | --- | --- | --- |
| 1.1 | `#assert(expr, "msg")` Jacket only; official `#assert expr "msg"` | both forms | only `#assert expr "msg"`: "Comma-separated expressions in an impermissible place." | **Real difference** |
| 1.2 | `#assert` with a message not allowed at module level on the official compiler | accepts | accepts (module level and in a procedure) | **Claim wrong** |
| 2.1 | `return f();` doesn't forward several values on the official compiler | forwards | "Not enough return values: Wanted 2, got 1." | **Real difference** |
| 3.1 | one return value: official `#modify` must return `false, msg` / `true`; Jacket also takes just the message | rejects just a message (wants `bool`) | rejects it: "Type mismatch. Type wanted: bool; type given: string." | **Not a difference** (both reject); `false, msg` / `true` works on both, and both report our message when it rejects a call |
| 3.2 | several return values: both take just the message | rejects | rejects (same message) | **Claim wrong**: neither takes it |
| 4.1 | `..Any` on a `#c_call` procedure Jacket only | accepts a Jai-bodied one; rejects spreading an array into it | rejects both: "#c_call procedures cannot take varargs unless they are #foreign or #elsewhere (for now)." | **Real difference** for a Jai-bodied `#c_call`; `#foreign` with `..Any` (C's `snprintf`) works on both |
| 5.1 | `#align` on a procedure-typed struct field Jacket only | accepts | "Invalid directive in procedure header." | **Real difference** |
| 5.2, 13.2 | `#scope_file` inside `#expand` / `for_expansion` Jacket only | accepts | "Attempt to use a scope directive in an inappropriate place. Scope directives can only be used at toplevel." | **Real difference** |
| 6.1 | `name :: { x: int = 5; }` at file scope Jacket only | rejects | rejects: "'}' expected." | **Not a difference** |
| 6.2 | runtime `if` at file scope Jacket only | rejects | "Attempt to use a non-static 'if' inside a data scope." | **Not a difference** |
| 7.1 | `z: u64 := value` Jacket only | rejects (parse error) | "Expected an expression after ':'." | **Not a difference** |
| 7.2 | `*state` reads through a pointer on Jacket | rejects: `*state` is an address, as in any Jai | "Mismatching levels of indirection. Type wanted: u64; type given: **u64" | **Not a difference**; `state.*` and `state[0]` work on both |
| 8.1 | constants from non-constant expressions more lenient on Jacket; `#elsewhere` data may fail | rejects; `#elsewhere` works | "Declaration claims to be constant, but uses an expression that is not constant."; `#elsewhere` works | **Not a difference** |
| 9.1 | `#module_parameters` inside `#if` Jacket only | accepts | "#module_parameters can only be used in the toplevel scope of a module. Currently, this directive cannot be placed inside #if, a macro, or anywhere else weird." | **Real difference** |
| 11.1 | `abs`, `max`, `clamp`, `exp` available without `Math` on Jacket | `abs`, `exp` need `Math`; `max`, `clamp` don't | the same: "Undeclared identifier 'abs'." / "'exp'." | **Not a difference**: `max` and `clamp` come with `Basic` on both, `abs` and `exp` need `Math` on both |
| 13.3 | `NewArray(count, T, initialized = false)` Jacket only; positional works | accepts | "Argument name 'initialized' (number 3) is not found in the procedure being called." | **Real difference**; positional works on both |

Not testable by a probe: 10.1 (`Test.parent`: `Test` is from Jacket's `Extensions/Testing`, entry 9), 11.2 (extension
modules), 12.1 (`-interp` is Jacket-only, entry 1; `-exe` works on both, the probe driver passes it to every probe),
12.2 (command names, entries 5 and 9), 13.1 (`@test`, entry 9).

What this means for the repository: avoid the Jacket forms of the real differences in code meant for both compilers
(`#assert(expr, "msg")`, `return f();` forwarding several values, `..Any` on a Jai-bodied `#c_call`, `#align` on
procedure-typed fields, `#scope_file` inside macros, `#module_parameters` inside `#if`, `NewArray`'s `initialized` by
name). A grep for them belongs in the CI guard (BUILD_PLAN.md).

## What remains UNKNOWN, and how to settle it

Answered by the probe reports (official compiler probe report round 2, 2026-12-10, linux-x64, beta 0.3.002): the failed-workspace exit (13: exits 1, as Jacket), `compile_time_command_line`
(4: only the words after `-`), `#string,cr` (21: CR LF), note text (22: kept), an environment variable through
`#foreign` (28: works), `get_command_line_arguments()` in `#run` (14: empty), compile-time limits (34: none within
30 s), the `Curl` module (28: exists, AVOID), library names with `link_always` (18: `"libm"` works, `"m"` fails), and
`Jai_Lexer` (27: names exist, `eat_token` differs), and the import and file messages the import check reads (27,
round 3: sent, with the differences listed there). Round 4b answered more library names (18) and the keyword arguments
(26). Round 5 answered what replaces `New(T, initialized = false)` (26), `#library,no_dll` (17) and `exit(3)` in `#run` (the
compiler exits 3). Round 6 answered output before `exit` (45: lost), `#exists` of an unknown name (41), an `#import` in a procedure nobody calls (41), a plain exported
variable (42), an empty folder's deletion (our own `#foreign` `rmdir` works in `#run`, probe `run_rmdir`), and that a build in one compiler process works (BUILD_PLAN.md).

| Question | How to settle |
| --- | --- |
| Why `Jai_Lexer`'s `eat_token` fails on `#import "Basic";` (27) | Not needed if build.jai drops `Jai_Lexer`. |
| `#insert,scope(call)` with text (43) | Round 7 probes `insert_scope_call_*` and `insert_scope_exists_*` (not yet run there). |
| A `Type` from a `*Type_Info` (39); `\%` (40) | Round 7 probes `type_from_type_info`, `print_percent`. |
| Whether comparisons are taken into a cast (70) | Not asked yet. |
| Where between 100 and 200 `exp` gives up (68) | Not asked yet. |
| The address -1 as a constant procedure (82) | Not asked yet. |
| What XGETBV gives (86) | The probes again, with the result written through a pointer or only computed with. They're written, and haven't run there. |
| Why `type_of` fails in inserted text (93), and `#elsewhere` data once did (59) | Not known. |
| Whether `atomic_store` and `atomic_load` are release and acquire | Round 6 probes `atomics_*` can show that they aren't, not that they are. |
| A way to delete a folder that isn't empty (26) | Only the name `delete_directory_tree` was probed, which isn't there. An empty one: our own `rmdir`. |
| Other platforms (Windows, macOS): library names there, everything else | A report from each; every round was linux-x64 only. |
| `#must`, `using,only` | Not probed yet. |

Only someone in the beta can run the official compiler. Nothing here contacts anyone: a future contributor with beta
access could run the build and report back. Until then, CI can only check that we don't use what this page marks
AVOID (see BUILD_PLAN.md, "A compatibility check in CI").
