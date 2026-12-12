# A trial of real libraries on the official Jai compiler

The probes in `tests/official/` (branch `ci/probes-5`) ask one question each. This kit takes a few of the project's libraries as they are, and
reports how far each gets on the compiler that runs it: whether its module type-checks, whether its examples compile, link and
run, and whether each of its tests passes. It needs no network and no Jacket.

| Library | Why it's here |
| --- | --- |
| `sherpa-onnx` | The one wanted most: 189 C procedures, 116 C structs, a large static archive with a C++ runtime inside, and real speech models |
| `midi` | Pure Jai: no C, so a failure is the language or the standard library |
| `ebur128` | A small C binding with enums, macros over `for`, and polymorphic procedures with `#modify` |
| `blake3` | The smallest C binding |
| `sqlite` | One large C file, and an ORM that does most of its work while compiling: type info and notes into code, filters from syntax trees, a JSON reader and writer |
| `audio-plugin` | Plugins for audio programs: shared libraries, exported data, calls from C on any thread. With it `dsp`, `font`, `clap`, `vst3` and `lv2` |

The first four ran on the official compiler in rounds 6, 7 and 8 (below). sqlite hasn't run there yet. The plugin stage ran there in round 11, from the kit of ci/round-11. What has changed since has run on Jacket only.

## Put the kit together

```sh
bash tests/official/libs/assemble.sh <commit> <new folder>     # about 48 MB: 15 MB archive, 30 MB models
```

The same commit gives the same files. What isn't in the repository is downloaded and checked against checksums the commit pins.
`--no-models` leaves out the models (17 MB in all then), and `--streaming` adds the streaming recognizer (44 MB more, which lets 4 more tests run).
`licenses/NOTICE.txt` says where each part comes from and under which terms.

The kit's one compiled file is `archives/sherpa-onnx-linux-x64.tar.gz`, the static archive this project publishes, with at most one byte changed (below): building
sherpa-onnx and ONNX Runtime there isn't practical. `ebur128`, `blake3` and `sqlite` are built on the spot from upstream's C files with the
compiler's own `BuildCpp` module, which needs a C compiler. BLAKE3 is built without its SIMD versions, and SQLite without the vec1 extension, so nothing
here searches vectors.

`assemble.sh` leaves out the questions that have been answered, and clears the executable-stack mark in sherpa-onnx's archive if the published one has
it: that changes one byte, which it checks, and `archives/FROM.txt` says so. The probes that go with it come from `../assemble_round.sh`.

## Run it

```sh
jai run_libs.jai                      # everything; Jacket's compiler is called jaic
jai run_libs.jai - midi blake3        # only these libraries
jai run_libs.jai - audio-plugin       # only the questions and the plugin stage
jai run_libs.jai - keep               # keep the programs built
```

It works at compile time, starts the running compiler again for each thing it compiles, and starts each test in a process of its
own. The compile of `run_libs.jai` itself succeeds whatever the results are. It writes only under `.out/`: delete that before a second run.

Other programs it starts: what it builds, `tar` (to unpack the archive), and through `BuildCpp` and `Bindings_Generator` the C
compiler and whatever tools those use.

## What each line means

`PASS`, `FAIL` and `SKIP` are results, `INFO` is a fact. `UNASKED` means that something else went wrong first, such as a folder the compiler
couldn't write to, so the question has no answer: it's a `FAIL` only if the compiler named an error in the question's own source, or a module it can't find. The lines hold only this project's own text: names and places in its own
files, names of C symbols, exit codes, and what its tests say. The compiler's messages go to `.out/messages/`, one file per
failure, and may quote the official library: redact them before showing them to anyone who may not see it.

**questions.** Each file in `questions/` is something the libraries depend on that nothing public, and no probe, has shown to work on the
official compiler. The comment at the top of each says which library needs it.

**kit.** The tests use Jacket's `Extensions/Testing`. `testing/module.jai` is a small module of our own with the same procedures,
put on the import path under that name. Two lines say how it was found:

- `#import "Extensions/Testing"` finds ours: the test files run unchanged.
- The compiler names that import as the one it can't find, or finds another module there: that one line is replaced with `#import "jai_libs_testing"`, in copies.
  Any other failure of the question leaves the test files as they are.

Only procedures that the test file itself declares are taken for tests: the official standard library has a procedure noted `@test` too.

The kit then checks itself: 15 tests that end in each way a test can, 13 of them failures, and a file with a type error. If `kit
check` fails, ignore the results after it.

The official compiler keeps object files in `.build/` beside a program's source, and fails where it can't make that folder. So every program is
compiled from a place under `.out/` where the kit has made it.

**Each library**, in this order:

| Step | A FAIL means |
| --- | --- |
| `archive` | The static archive couldn't be unpacked, or BuildCpp couldn't build it. |
| `module x/c`, `module x` | The raw C API, then the library, doesn't type-check. Nothing is linked. "It can be imported, but not every procedure type-checks" means that programs not using the broken part could still work. |
| `module x without link.jai's compile-time checks` | (sherpa-onnx) The same with `c/link.jai`, which runs code while compiling, replaced by one `#library` line. |
| `x/c: it can be imported without ...` | After a raw module failed: the first copy that compiles, without its layout checks, without `c/link.jai`'s compile-time checks, or without both. The later steps use that copy. |
| `example` | It didn't compile, didn't link, or didn't run: the line says which. For linking, it names undefined symbols. If an archive doesn't link, `csrc/crt_extras.c` is added to the staged copy, with what a C compiler's own link supplies (`__dso_handle`, `atexit`, `__popcountdi2`), and the later steps use that. |
| `step` | (the ORM) That small program didn't compile, didn't run, or found something wrong, which it says. |
| `tests/file.jai` | The file didn't compile. |
| `tests/file.jai: test` | That test failed: the place and the first failed check, or how its process ended. |

sherpa-onnx's stages are these lines: 1 is `module`; 2 is `example hello`, with `question glibc_version` and `archive`; 3 is `tests/basic.jai` and
`tests/api.jai`; 4 is `example transcribe_file`, `example vad` and `tests/models.jai`; 5 is the other examples. Its layout checks are the `check_layout` lines in `c/module.jai`, with sizes, alignments and offsets from a C compiler: a wrong layout is a
`module sherpa-onnx/c` failure, at `check_layout`.

## The plugin stage

`plugin.jai`, for Linux x64. It opens no window and plays no sound. Each step works without the ones before it where it can, and the order is from small to large:

| Line | What it does | A FAIL means |
| --- | --- | --- |
| `question ...` | Eight language forms that the plugins depend on and no probe has shown to work: the comment at the top of each says where they're used | That form. Read these first: a later failure may be one of them |
| `module x` | Type-checks `dsp`, `font`, `clap`, `vst3`, `lv2` and audio-plugin's own modules, each alone | As for the libraries above. Polymorphic procedures aren't checked before something uses them |
| `tests/core.jai` | The gain plugin inside one program, with no shared library | The core: the `@Param` note, the block's walk, the contexts for calls from C, the CPU's floating-point mode |
| `library clap`, `vst3`, `lv2` | Builds a shared library with that format alone, straight from the source, and reads from the file what it exports | It didn't compile, link, or export the entry points. The `INFO` line counts what else it exports, without naming it |
| `tests/entry.jai` | Loads those with `dlopen` and calls the entry points as a C host does. Nothing of audio-plugin is in that program | The library itself |
| `build_plugin` | Runs the example's own `build.jai`, for `Gain.clap`, `Gain.vst3` and `Gain.lv2` in one library, and reads what they export | Building bundles. If linking failed, it tries again without the list of what to export that `build_plugin` gives the linker there, to tell the two apart |
| `build_plugin, named "Gain 1.0"` | The same plugin under a name with a dot in it | Something takes the dot for the start of the library's ending, and a file's own text names a file that isn't there |
| `tests/clap.jai`, `vst3.jai`, `lv2.jai` | The library's own test host loads each, checks the parameter, and that a ramp comes out at half its level at -6.0206 dB, from the right sample on (in LV2, from the right run on), and that the state is saved as the documented bytes and loaded again | The adapter, or the test host |

If `build_plugin` fails, the last step uses bundles put together from the libraries of the step before, and an `INFO` line says so.

**What's known about linking a shared library there.** Rounds 6 and 7 built four, of a few lines each, loaded them with `dlopen`, and called what they export. The reports don't show the linker's command, which they left out, so these aren't known:

- which start files it gets. Programs get `crt1.o`, `crti.o` and `crtn.o` (round 2). Here the plugins pass, and pluginval takes the VST3, with `crti.o` and `crtn.o`, and with none. With `crt1.o` too, a library
  asks for a `main`, and loads only in a program that lets others see its own. The kit's programs do, as that compiler links with `-export-dynamic`, and pluginval doesn't. So the lines `needs no main` look for it.
- which names besides the exported ones other libraries can see. The official Runtime_Support marks `__jai_runtime_init` and `__jai_runtime_fini` for export. If all of a library's procedures could be seen, a host written in Jai could lend its own to the plugin.
- whether the list of what to export, `--version-script`, reaches lld as it's written. Other linker arguments do, in public code.

**sqlite** is four modules, each with a heading of its own, in the order in which they build on each other:

1. `sqlite`: the archive, the raw module, the binding, its examples and tests.
2. `sqlite/orm/json`: the ORM's JSON code, with its tests. It needs no database.
3. `sqlite/orm`: first the whole module, then 15 programs in `steps/sqlite_orm/`, from the simplest on, then the ORM's own example and tests. Steps 1 to 5 use no filter and no
   JSON, 6 is a `@json` member, 7 to 14 are filters and what else reads syntax trees, and 15 is a value written into raw SQL. The `query_holes` programs compare every case of those with the output Jacket gives. If
   the whole module doesn't type-check, the steps show how much of it works. If `#code` can't be read there, steps 1 to 6 still pass.
4. `sqlite/vector`: only whether it type-checks.

Left out are the tests that expect a compile error with Jacket's wording, those that need vec1, and the two files only Jacket can compile: `json/tests/compare.jai`, which runs beside Jacket's own
JSON module, and `tests/raw_module_by_path.jai`.

## The generator stage

Last, the compiler's own `Bindings_Generator` on two of our headers, sherpa-onnx's and ebur128's, to learn how it differs from Jacket's:

1. `generator option`: a small header, with one option set at a time, and whether the output shows its effect. A failure to load the module's native
   library is told apart from a failure in our code.
2. `our tools/generate.jai`: the script the project uses, unchanged. Then the same with only the options that passed. Each is tried in `#run`, and
   if that fails, as a compiled program.
3. `<library> on the generated module`: the library with that module in place of our committed `c/module.jai`. It type-checks, `hello` runs, and for
   sherpa-onnx a clip is transcribed. So if our raw module fails, this still shows whether the rest of the library works.
4. Whether what they made type-checks, and whether it agrees with our committed `c/module.jai`: struct sizes, alignments, field
   offsets and types, enum members, procedure types and constants, read from both with `type_info` by `generator/compare.jai`. Each
   difference is a line. Parameter names, linked C symbols, comments and order can't be compared that way.

The generated files are in `.out/generated/<library>/`, and are never printed. A line says if one names a folder of the machine.

## Results

### Official compiler, round 8

2026-12-11, linux-x64, kit 5e15280, every file unmodified, no version reported: 192 PASS, 1 FAIL, 11 SKIP, in 37 s.

| | PASS | FAIL | SKIP |
| --- | --- | --- | --- |
| questions and kit | 3 | 0 | 0 |
| sherpa-onnx | 50 | 0 | 10 |
| midi | 42 | 0 | 0 |
| ebur128 | 42 | 1 | 1 |
| blake3 | 30 | 0 | 0 |
| generator | 25 | 0 | 0 |

**sherpa-onnx works there:** it transcribes a recording exactly, finds the speech in one, and passes the tests that need no model or only those two. The 10 skips
need models the kit doesn't have: streaming recognition, keywords, speaker identification and text to speech compile and link there, and haven't
run. The archive was the published one with its executable-stack mark cleared.

The failure is ebur128's `case_12_momentary_is_steady`. The value was NaN, as it should be (its bits were printed), and `x != x`, passed to a procedure, was false. The test
now says `!(x == x)`, which the probes found right there. That has run on Jacket only.

**What this covers:** linux-x64, these four libraries, and this kit's examples and tests. It says nothing about other platforms, the other libraries, or what
only Jacket's runner does, such as examples in doc comments and leak checks.

### Official compiler, round 7

2026-12-11, linux-x64, kit 37cc3e2, every file unmodified, no version reported: 157 PASS, 16 FAIL, 1 SKIP. All four raw modules type-check, and
so does all of sherpa-onnx that isn't polymorphic. blake3 passed everything. What failed:

| What failed | Why | Since then |
| --- | --- | --- |
| sherpa-onnx: linking, so every program | lld refuses an archive that asks for an executable stack. 39 of ONNX Runtime's assembly files lack the `.note.GNU-stack` section that says they need none | The mark is cleared: one byte |
| sherpa-onnx: `example tts`, `tests/models.jai` | A struct inside `generate` had the member `on_chunk: type_of(on_chunk)`, which is the member itself there: "circular dependencies" | The member has another name |
| midi: `ump.jai` line 103 | `type: u32 = ifx x then 0x2 else 0x1`: an `ifx` of two plain numbers is an `s64` | `cast(u32)` on the first |
| ebur128: `case_12_momentary_is_steady` | `x != x` was false for what should be NaN. **The cause isn't known** | The test prints the value's bits, and the `nan_*` probes separate the causes |

Round 2's report shows how that compiler links: lld with `crt1.o`, `crti.o`, `crtn.o` and `libc.so`, and without `crtbegin.o`, `crtend.o` or libgcc. The same
command here gives the same error with the published archive. With the mark cleared, sherpa-onnx's programs link and run: lld itself
defines `__dso_handle`, and `libc.so` names `libc_nonshared.a`, which has `atexit`.

### Official compiler, round 6

2026-12-11, linux-x64, kit 11f431b, every file unmodified, no version reported: 33 PASS, 57 FAIL. A few causes were behind the failures:

| What failed | Why | Since then |
| --- | --- | --- |
| sherpa-onnx, ebur128, blake3: the raw modules, so everything | `align_of` and `offset_of` don't exist there | The checks use `type_info` (`tools/translate`) |
| `tests/api.jai` in sherpa-onnx and blake3 | The raw module imported from a test, beside the library's own `#import,file "c/module.jai"`, is a second module with types of its own. The tests' copies wrote `#import,dir "../c"`, and the question `same_module_twice`, with `#import "trial_lib/c"`, gave the same error | Each library offers its raw module as `Sherpa_C`, `Ebur128_C` and `Blake3_C` |
| midi: `ump.jai` line 291 | `u32 \| (ifx x then 2 else 0)`: the `ifx` is an `s64` | `cast(u32)` in it |
| The kit's own check, and midi's `messages` and `notes` tests | Discovery took a procedure noted `@test` in the standard library for one of the file's | See "kit" above |
| 13 of 16 questions | No `.build/` folder could be made beside them. **They have no answer yet** | See "kit" above |
| "`#import "Extensions/Testing"` doesn't find ours" and "`#import "library/c"` doesn't work" | **Both lines were wrong.** Those questions failed for the missing folder, after their imports had been type-checked. The kit then changed imports in copies of the tests for nothing | A fallback is chosen only for an error that names the import |
| The generator's 4 comparisons | `cast(Type) info` is invalid there, in `generator/compare.jai` | Written differently |

What worked: midi's 3 examples and its 10 tests of `smf.jai`; building both C archives with BuildCpp; unpacking the sherpa-onnx archive; and the
generator stage except the comparisons. Both `tools/generate.jai` scripts ran unchanged in `#run`, and the files they made show the effect of every option they set. The
modules they made were brought back and compared on Jacket: they agree with our committed ones on every fact, 1267 for sherpa-onnx and 139 for
ebur128. With them in place of ours, both libraries pass all their tests on Jacket. A script that doesn't set `add_generator_command = false`
gets the command line, with its folders, at the top of the file. (The lines `PASS generator option` for options that only leave something out could not
fail in that kit: a second attempt with an empty program counted. The files brought back are the evidence.)

### Jacket

0.45.0, Linux x64, 2026-12-11, in a sandbox without network, in about 30 s: 193 PASS, 0 FAIL, 11 SKIP, 0 UNASKED. (It was 216 with the questions
that `assemble.sh` now leaves out.)

| | PASS | FAIL | SKIP |
| --- | --- | --- | --- |
| questions | 1 | 0 | 0 |
| kit | 2 | 0 | 0 |
| sherpa-onnx | 50 | 0 | 10 |
| midi | 42 | 0 | 0 |
| ebur128 | 43 | 0 | 1 |
| blake3 | 30 | 0 | 0 |
| generator | 25 | 0 | 0 |

The plugin stage came after that run. With it, the kit without models gives 244 PASS, 0 FAIL, 20 SKIP on the release. The questions and the stage also pass on the source build, and linked with lld as above: 8 questions and 53 lines of the stage are
new, and what needs a model skips. Broken on purpose, a gain 0.1% too high fails its sound tests, LV2 without its state one, an entry point under another name 7 lines, and with `build_plugin` broken the rest still runs.

Tests run, against `jacket test` for the same library:

| | `jacket test` | Here | Difference |
| --- | --- | --- | --- |
| sherpa-onnx | 53 | 48 | 5 examples from doc comments, which only Jacket runs. 10 of the 48 skip for want of a model |
| midi | 46 | 38 | 8 from doc comments |
| ebur128 | 49 | 40 | 9 from doc comments. One of the 40 skips: the kit has no shared library for calls in `#run` |
| blake3 | 37 | 26 | 9 from doc comments, 1 that expects a compile error with Jacket's wording, and 1 that needs the shared library |

Jacket's runner also fails a test that leaks memory. This one doesn't look.
