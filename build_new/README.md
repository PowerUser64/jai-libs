# build_new — the new build

`build_new.jai` (at the repository root) is a build for Jai that **never starts a compiler**. It does all of its compiling inside the one compiler run that is already running it, each program in its own workspace. It is written to run the same on **both** the Jacket toolchain and the official Jai compiler — the one that has no `-interp` and no `jacket test`.

```sh
jai  build_new.jai - <command> [library] [word...]     # official compiler
jaic build_new.jai - <command> [library] [word...]     # Jacket
```

`build.jai` is the old build. It is still used by CI and works only on Jacket; it is kept until `build_new.jai` does everything it does, then it takes its name. This folder holds the pieces of the new one.

## Commands

One library a run. A compiler frees none of the memory a program took until it ends, so a run with many programs can outgrow the machine.

| Command | What it does |
| --- | --- |
| `list` | every library: its version, whether this platform's archive is here, and what it needs |
| `libs <library>` | provide its archive, and those of the libraries it needs: keep what's here and good, else download the published one and check it. Words: `offline`, `prebuilt-only` (fail on an archive that wasn't fetched), `base=<url>` (download from there). With `force`, build it from source instead (see below). |
| `shared <library>` | make its shared library for `#run` from the archive that's here. Linux, and maintainers only. Words for its script: `local`, `all` |
| `examples <library>` | build its examples, and run those that need no arguments. Words: as for `libs`, for what an example folder needs |
| `imports <library>` | check that its examples and tests import only what's declared, compiling them and writing nothing |
| `test <library>` | find its `@test` procedures and the programs with an expected output, and run each in a process of its own |
| `rejections <library> [<part>/<parts>]` | try its programs that must not compile. A second step says if they were rejected for the right reason: `check_rejections.jai` |

## How it works

The old build shells out: `jaic … -interp`, `jacket test`, child compilers for examples and tests. The official compiler has none of those. So `build_new` stays inside the run that starts it:

- **One workspace per program.** `compile.jai` makes a workspace of its own (`compiler_create_workspace`), sets an import path, reads the compiler's messages until it is done (`compiler_wait_for_message`), and ends the intercept. Nothing here starts a `jaic` or `jai`.
- **No compiler, ever.** Everything the build needs that has to compile — a fetch tool, a check tool, a library's own `build_libs` script — is compiled in a workspace and run like any other program. What it starts is only the system's downloading and unpacking tools (`curl`, `tar`) and a C compiler.
- **No `exit`, no lost output.** The build never calls `exit`; it prints everything, writes result lines, and ends with a final `DONE` line in `.build/results/<command>-<library>.txt`. CI checks for that line as well as the exit code, because a `#run` in a compiled program can end the whole build with `exit(0)`.
- **The memory cost.** Jacket keeps the memory of every program it compiles for the whole run and doesn't give it back (about 5.5 GB to build 20 libraries at once versus about 1 GB one program at a time). That is why CI runs **one library at a time**, and why `libs` takes a single library name.

## What's in this folder

| File | Role |
| --- | --- |
| `build_new.jai` | the entry point: parses the command, dispatches, writes no executable of its own |
| `compile.jai` | the in-process core: compiles one program inside the current run, in a workspace of its own |
| `archives.jai` | provide an archive: keep the one here, or download and check it |
| `archive_tool.jai` | a compiled tool the build runs: `verify`, `fetch`, and `whole` (check an archive is complete) |
| `source.jai` | build an archive from source, and make a library's shared library (`force` / `shared`) |
| `libraries.jai` | what each library is: its folder, version, and the libraries it needs |
| `owned.jai` / `owned_posix.jai` / `owned_windows.jai` | the build's one way to touch the disk, on the right platform |
| `disk.jai` | the operating-system calls the build needs, behind the platform files |
| `lock.jai` | the `.build` locks that keep one library's run from colliding with another |
| `packages.jai` | what's published for a library — its filename, the folder used, and the marker that says it's installed; version and needs come from `libraries.jai` |
| `examples.jai` | build and run a library's examples |
| `imports.jai` | check imports against what a library declares, from the compiler's messages |
| `tests.jai` / `test_process.jai` | find `@test` procedures and run each in its own process with a timeout |
| `rejections.jai` / `check_rejections.jai` | try programs that must not compile, then check they were rejected for the right reason |
| `install.jai` | move a fetched, unpacked library into place |
| `results.jai` | the result lines and the `DONE` marker |
| `program_header.jai` / `programs.jai` | classify whole-program test files by their `// test:` header into what `test` and `rejections` run |
| `signals.jai` | what to do when the build is interrupted |
| `text.jai` | small text helpers |
| `testing/jai_libs_testing/` | the repository's own test API, in plain Jai (a stand-in for `Extensions/Testing`, which the official compiler can't run) |

## Building from source

Everyone else gets the published archives. `libs <library> force` builds one instead, for a maintainer or a publisher:

1. It compiles the library's `tools/build_libs.jai` in a workspace and runs it on a **copy** of the library in this run's folder, beside copies of what it needs from other libraries. `tools/build_common_new.jai` is there as `tools/build_common.jai` — the scripts' helper, with no Jai compiler to start and no Jacket-only modules.
2. Nothing in the library changes until the script ends well and the archive is there and whole (`archive_tool whole`, which walks its members). Then `lib/<platform>` is swapped for the new one atomically (`.before-build` → new, old deleted).
3. What the script downloaded stays in `.build/downloads`, for the next build and for `offline`.
4. A library whose archive is needed first is built before this one (`// Built first: ` in its script), as a script compiles against just that archive.

`shared <library>` does the same on a copy, then makes the shared library from the archive that's here (Linux, through `tools/make_shared.jai`).

## Not here yet

These are said plainly when asked for:

- **examples in doc comments** — compiled by `jacket test`, which the official compiler doesn't have;
- **tests that start a compiler** — all of `libs/audio-plugin's` examples and plugins;
- **the combined programs** that link several libraries together.

`libs/shell` is paused by the user, and refused.

## Verifying

- `python3 -I tests/source/check.py <jaic> <folder>` — what `libs … force` and `shared …` do when things go wrong. No network, a C compiler is all it needs.
- `python3 -I tests/source/helpers.py` — reads only: that the two build helpers offer the scripts the same names.
- `python3 -I tests/source/compare.py <folder> <library>…` — builds a library from source and compares its archive to the old build's.

## Design

The design and the reason for it are in [`docs/BUILD_PLAN.md`](../docs/BUILD_PLAN.md). It says the build must never start the compiler binary, and that it has to work on both Jacket and the official compiler — whose differences this folder is built to hide.
