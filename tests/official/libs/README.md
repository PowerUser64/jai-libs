# A trial of real libraries on the official Jai compiler

The probes in `tests/official/` ask one question each. This kit takes the project's libraries as they are, and reports how far each gets on the
compiler that runs it: whether its module type-checks, whether its examples compile, link and run, and whether each of its tests passes. It
needs no network and no Jacket.

The present round, round 11, has all of the repository's libraries. `libraries.txt` names them, the most wanted first, with the other libraries that each needs. A module inside a library can have
a line of its own, as `bindings/sqlite/orm` has: it's tried in a process of its own.

| List | What it says |
| --- | --- |
| `libraries.txt` | What's tried, in which order, and what each needs of the others |
| `left_out.txt` | Each test file and example that isn't tried, with the reason. A `+` marks folders that tests use |
| `chosen_tests.txt` | Which tests run, for libraries where not all do, and why the others don't. git2 and shell have a list of the tests that run: one that's new there isn't run before somebody has looked at it |
| `sources.txt` | Libraries that come from another commit than the kit's, as their branches aren't merged |
| `rebuilt_archives.txt` | Archives that aren't published |

**Nothing is missing silently.** `assemble.sh` stops if a library folder has neither an entry nor a reason. It also writes `INVENTORY.txt`, all files of the repository's `tests/`, `examples/` and `benches/` folders, and the kit's check of
itself fails if one is neither tried nor in `left_out.txt`. The report has a SKIP line for each thing left out, and for each test noted `@should_fail` or `@compile_time`, which only Jacket's runner can run.

## Put the kit together

```sh
bash tests/official/libs/assemble.sh [--rebuilt <folder>] <commit> <new folder>     # about 366 MB: 154 MB of it models, 135 MB the archives of faust and llvm-faust
bash tests/official/assemble_round.sh <commit> <new folder>    # the probes in ROUND.txt
```

The same commit gives the same files. What isn't in the repository is downloaded and checked against checksums the commit pins. `--no-models` leaves the
model out. `licenses/NOTICE.txt`, which the script writes, says where each part comes from and under which terms.

The compiled files are the static archives this project publishes, each packed on its own with neutral headers. The script stops if one asks for an
executable stack. `rebuilt_archives.txt` names those that aren't published yet, with their checksums and how they were built. They come from the folder given with
`--rebuilt`, and `archives/FROM.txt` and `licenses/NOTICE.txt` say NOT PUBLISHED beside each. Empty that file when they're published.

## Run it

```sh
jai run_libs.jai - base         # the questions and the kit's check of itself; Jacket's compiler is called jaic
jai run_libs.jai - zstd         # one library
jai run_libs.jai - audio-plugin # the plugin stage
```

It works at compile time, starts the running compiler again for each thing it compiles, and starts each test in a process of its own. It writes only
under `.out/`: delete that before a second run. A request's `run_libs.sh` gives each library a folder, a process and a time limit of its own.

Other programs it starts: what it builds, `tar`, and, if an archive doesn't link for want of a symbol that a C compiler's own link adds, `ar` and the C compiler that `BuildCpp` uses.

Programs that the kit builds get a `HOME` and a `TMPDIR` in `.out/`. shell's tests start `/bin/sh` and nothing else (`extra/shell/` has some of the kit's own). git2's start nothing and use no network.

No sound is played and no audio device is opened: miniaudio and soloud run on their null devices, and tests and examples that could open a real one are left out or only compiled.

## What each line means

`PASS`, `FAIL` and `SKIP` are results, `INFO` is a fact. `USED` follows a test's `PASS` and names the checks it went through (`expect`, `expect_equal`, `expect_near`, `assert_that`). `UNASKED` means that something else went wrong first, so the question has no answer. The lines hold only this
project's own text: names and places in its own files, names of C symbols, exit codes, and what its tests say. The compiler's messages go to
`.out/messages/`, one file per failure, and may quote the official library: redact them before showing them to anyone who may not see it.

**kit.** The tests use Jacket's `Extensions/Testing`. `testing/module.jai` is a small module of our own with the procedures they call, put on the import path under that
name, which the official compiler finds (rounds 7 and 8). `stubs/` does the same for `Extensions/Environment`. The kit then checks itself, with tests that end in each way a test can.

**NaN.** On the official compiler an ordered comparison with a NaN is true, except as the whole condition of an `if`, `while` or `ifx` (rounds 8 and 9), and `if a == b` is most likely true too (round 10, below). So the testing
module looks at a float's bits, with integers, before it compares. `expect(error < 0.01)` still can't fail with a NaN there, so the libraries' tests say `assert_that(error, less_than(0.01))`, which Jacket's module has too. `nan_blind.jai` finds
tests that a NaN would pass. It can't see a NaN that's lost before it gets to a check, as in `max`.

**If the kit's check of itself fails,** it names each of its tests that came out wrong, and the checks of the testing module that they're about. The report then counts, for each library, the passes that went through such a check: those are in
doubt, and the others aren't. Their names are in `RESULTS.txt`, by the `USED` lines.

**Each library**, in this order:

| Step | A FAIL means |
| --- | --- |
| `archive` | The static archive couldn't be unpacked. |
| `module x/c`, `module x` | The raw C API, then the library, doesn't type-check. Nothing is linked. "It can be imported, but not every procedure type-checks" means that programs not using the broken part could still work. |
| `x examples/y` | It didn't compile, didn't link, or didn't run: the line says which. For linking, it names undefined symbols. If one is in `csrc/crt_extras.c`, that's added to the staged archive, and the later steps use it. |
| `x tests` | The files of `tests/` are one program, as Jacket has them. If that doesn't compile, each file is tried with only the ones it needs. |
| `x step name`, `x/path` | One of the ORM's steps, from the simplest on, or a program that must print certain lines. |
| `x tests: name` | That test failed: the place and the first failed check, or how its process ended. If it ended with no result, all that it wrote is in the report, the last 50 lines at least. |

**The raw module.** A program that writes `#import "zstd/c"` has to get the module that the library uses, or their types differ on the official compiler. There each binding's `raw.jai` imports it by name if the import path leads to the
binding's own folder, and by file otherwise. On Jacket it always goes by file, where that's the same module. The kit runs it as committed. The line `raw module` at the end of each library counts the programs that use it. The questions
`raw_*` have the same file in a library of a few lines, which `assemble.sh` compares with the bindings' own: whether a handle passes to the program's own import, with a relative import path, with a folder `modules` beside the program, and
through a link; and the library imported by its folder, alone and with a copy, another version or a file `c.jai` on the import path. `raw_by_folder_and_on_the_path` is expected to fail there, and says what the choice costs
([RAW_MODULES.md](../../../docs/RAW_MODULES.md)). `import_path_in_run` says whether `#run` sees the folders of `-import_dir`: if not, the library can't go by name. It does (round 10), and all of these passed there but the one expected to fail. `member_named_as_its_type` isn't asked any more: round 10 gave its answer, "circular dependencies", so a member can't have the name of its type there. Round 9 tried a form like this one, which didn't compare folders.

**Time.** A test gets 60 seconds, and 15 in the plugin stage. After two tests of a program that don't end, the rest of that program is skipped. A request's `run_libs.sh` limits each library as a whole: 180 seconds, 300 for audio-plugin, and none is started after 1300.

Not run: examples in doc comments, tests that must end by an assertion (`@should_fail`), checks for leaks, and tests that need more than one library of the project's.

## The plugin stage

`plugin.jai`, for Linux x64. It opens no window and plays no sound. Each step works without the ones before it where it can, and the order is from small to large:

| Line | What it does | A FAIL means |
| --- | --- | --- |
| `question ...` | Eight language forms that the plugins depend on and no probe has shown to work: the comment at the top of each says where they're used | That form. Read these first: a later failure may be one of them |
| `module x` | Type-checks `dsp`, `font`, `clap`, `vst3`, `lv2` and audio-plugin's own modules, each alone | As for the libraries above. Polymorphic procedures aren't checked before something uses them |
| `its own tests/core.jai`, `runtime_params.jai`, `gui.jai` | The library's own tests of its core and of its drawing, into memory | That part of the library |
| `tests/core.jai` | The gain plugin inside one program, with no shared library | The core: the `@Param` note, the block's walk, the contexts for calls from C, the CPU's floating-point mode |
| `library clap`, `vst3`, `lv2` | Builds a shared library with that format alone, straight from the source, and reads from the file what it exports | It didn't compile, link, or export the entry points. The `INFO` line counts what else it exports, without naming it |
| `tests/entry.jai` | Loads those with `dlopen` and calls the entry points as a C host does. Nothing of audio-plugin is in that program | The library itself |
| `build_plugin` | Runs the example's own `build.jai`, for `Gain.clap`, `Gain.vst3` and `Gain.lv2` in one library, and reads what they export | Building bundles. If linking failed, it tries again without the list of what to export that `build_plugin` gives the linker there, to tell the two apart |
| `build_plugin, named "Gain 1.0"` | The same plugin under a name with a dot in it | Something takes the dot for the start of the library's ending, and a file's own text names a file that isn't there |
| `tests/clap.jai`, `vst3.jai`, `lv2.jai` | The library's own test host loads each, checks the parameter, and that a ramp comes out at half its level at -6.0206 dB, from the right sample on (in LV2, from the right run on), and that the state is saved as the documented bytes and loaded again | The adapter, or the test host |

| `a_nan_changes_nothing` in each of the three | The host sends a NaN for the parameter, at -12 dB | The last guard, `if !(x == x) return`, lets it through. The value is compared as bits |
| `tests/clap_steps.jai` and `clap.jai`, each `library that exports all` and `library from build_plugin` | The same calls as a CLAP host's, one step further in each test, with nothing of audio-plugin in the program, and then with the test host. The first library is as the compiler links it, the second exports the entry points only | Two `INFO` lines have all four counts side by side. If only clap.jai with the first library fails, a program that holds audio-plugin lends its own procedures to the library. Otherwise the last `step:` line on standard error names the call that didn't return |

If `build_plugin` fails, the last step uses bundles put together from the libraries of the step before, and an `INFO` line says so.

**What's known about linking a shared library there.** Rounds 6 and 7 built four, of a few lines each, loaded them with `dlopen`, and called what they export. The reports don't show the linker's command, which they left out, so these aren't known:

- which start files it gets. Programs get `crt1.o`, `crti.o` and `crtn.o` (round 2). Here the plugins pass, and pluginval takes the VST3, with `crti.o` and `crtn.o`, and with none. With `crt1.o` too, a library
  asks for a `main`, and loads only in a program that lets others see its own. The kit's programs do, as that compiler links with `-export-dynamic`, and pluginval doesn't. So the lines `needs no main` look for it.
- which names besides the exported ones other libraries can see. The official Runtime_Support marks `__jai_runtime_init` and `__jai_runtime_fini` for export. If all of a library's procedures could be seen, a host written in Jai could lend its own to the plugin.
- whether the list of what to export, `--version-script`, reaches lld as it's written. Other linker arguments do, in public code.

## Results

### Official compiler, round 10

2026-12-12, linux-x64, kit 2845347, every file unmodified, no version reported, 184 s: 778 PASS, 41 FAIL, 21 SKIP, 1 UNASKED.

**The kit's check of itself failed, so 778 isn't a count of what works.** `expect_near` takes a NaN there, because `if got == want` is taken for one (inferred: with that put in, Jacket gives the report's line word for word). 86 of the 627 passed
tests compare a number with it, or in one case in another way that misses a NaN. They only show that the test ran. The other 692 passes don't depend on it.

| | PASS | of them, can't have seen a NaN | FAIL | SKIP |
| --- | --- | --- | --- | --- |
| base | 21 | 0 | 2 (and 1 UNASKED) | 0 |
| onnxruntime | 35 | 3 | 0 | 1 |
| blake3 | 30 | 0 | 0 | 0 |
| ggml | 15 | 0 | 0 | 0 |
| whisper | 22 | 0 | 0 | 0 |
| llama | 19 | 0 | 0 | 13 |
| zstd | 1 | 0 | 9 | 0 |
| sodium | 44 | 0 | 0 | 1 |
| opus | 34 | 7 | 0 | 1 |
| soxr | 37 | 2 | 0 | 0 |
| rnnoise | 17 | 0 | 0 | 1 |
| miniaudio | 27 | 0 | 0 | 1 |
| soloud | 29 | 0 | 1 | 0 |
| taglib | 31 | 0 | 0 | 0 |
| box2d | 55 | 25 | 0 | 0 |
| chromaprint | 45 | 0 | 0 | 1 |
| kbtextshape | 10 | 0 | 1 | 0 |
| dsp | 115 | 20 | 10 | 0 |
| font | 24 | 0 | 0 | 0 |
| realtime | 33 | 0 | 0 | 0 |
| lv2 | 11 | 0 | 0 | 0 |
| vst3 | 22 | 0 | 0 | 0 |
| clap | 10 | 0 | 0 | 0 |
| audio-plugin | 24 | 0 | 16 | 1 |
| staffpad-timestretch | 24 | 0 | 2 | 0 |
| ebur128 | 43 | 29 | 0 | 1 |

| What failed | Why | Shown by the report, or inferred |
| --- | --- | --- |
| The kit's check: 3 of its tests | `if a == b` is taken for a NaN | The count and the first name are shown. The cause is inferred |
| Question `raw_by_folder_and_on_the_path` | The arrangement given up, as expected | Shown |
| Question `member_named_as_its_type` (UNASKED) | "circular dependencies" at its own declaration: the form isn't accepted | Shown |
| zstd: 9 lines | c/module.jai:76, a constant made with `ifx` | Shown |
| soloud tests/render.jai | An integer constant given for a `u32` | Shown |
| kbtextshape tests/api.jai | `String_Builder` has no `initialized` | Shown |
| dsp: the module and tests/spectral.jai, and audio-plugin: 5 modules and its copy of dsp's line | spectral.jai:322 and 326, `Dsp_Frames(Complex64)` for `Dsp_Frames(Dsp_Complex(T))` | Shown |
| dsp tests/fft.jai | `sign: float64 = ifx inverse then 1 else -1` | Shown |
| dsp: features, k_weighting, levels, noise, automation | `pow` is less exact | Inferred |
| dsp: freqz, rbj | `atan2` is less exact for a negative second number | Inferred |
| audio-plugin: host/module.jai:434 | `cast(u32) E.A \| cast(u32) E.B` | The place is shown |
| audio-plugin: the VST3 library, `build_plugin` twice, and `vst3_entry_points_work` | vst3/module.jai:1051, the same form | The place is shown. The last of them follows |
| audio-plugin tests/clap.jai: 5 tests | Not known: "its program gave no result (exit 1)" | Only that is shown |
| staffpad-timestretch examples/stretch_wav | `float32 / 2147483648.0` is a float64 | Shown |
| staffpad-timestretch tests: the reference | A `float32` constant cast to `float64` isn't rounded | Inferred: with it, Jacket gives the 19 hashes that are shown |

blake3, box2d and kbtextshape linked with the archives that aren't published, without `csrc/crt_extras.c`.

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

### Jacket, round 11's kit

0.45.0, Linux x64, 2026-12-11, in a sandbox without network, in 340 s: 2092 PASS, 0 FAIL, 241 SKIP, 0 UNASKED. The same when it's linked with lld as the official compiler links, with libm given. With libm only where a module names it, 55
programs of dsp, font, midi, testkit, staffpad-timestretch, audio-plugin and realtime don't link, as Jacket's own Math takes sin, cos, floor and others from libm. All bindings do: that run found that sqlite needed libm and didn't name it.

Most of the skips are by choice, each with its reason: in git2, shell and audio-plugin above all. The numbers are of the kit from the branch that has audio-plugin's changes too (9181a5b, not published).

| | PASS | FAIL | SKIP |
| --- | --- | --- | --- |
| base | 23 | 0 | 0 |
| llvm-faust | 54 | 0 | 1 |
| faust | 71 | 0 | 3 |
| onnxruntime | 36 | 0 | 1 |
| blake3 | 30 | 0 | 1 |
| ggml | 15 | 0 | 0 |
| whisper | 22 | 0 | 0 |
| llama | 19 | 0 | 13 |
| zstd | 34 | 0 | 1 |
| sodium | 44 | 0 | 1 |
| opus | 37 | 0 | 1 |
| soxr | 37 | 0 | 0 |
| rnnoise | 19 | 0 | 2 |
| miniaudio | 27 | 0 | 1 |
| soloud | 74 | 0 | 1 |
| taglib | 31 | 0 | 0 |
| box2d | 55 | 0 | 0 |
| chromaprint | 45 | 0 | 1 |
| kbtextshape | 23 | 0 | 0 |
| dsp | 159 | 0 | 1 |
| font | 24 | 0 | 0 |
| realtime | 33 | 0 | 1 |
| lv2 | 11 | 0 | 0 |
| vst3 | 23 | 0 | 1 |
| clap | 10 | 0 | 0 |
| audio-plugin | 104 | 0 | 32 |
| staffpad-timestretch | 26 | 0 | 1 |
| ebur128 | 43 | 0 | 1 |
| uniform | 46 | 0 | 0 |
| tree-sitter | 32 | 0 | 1 |
| midi | 42 | 0 | 1 |
| testkit | 42 | 0 | 2 |
| audio-unit | 5 | 0 | 0 |
| sherpa-onnx | 52 | 0 | 6 |
| ffmpeg | 120 | 0 | 2 |
| git2 | 87 | 0 | 101 |
| sqlite | 87 | 0 | 3 |
| sqlite/vector | 16 | 0 | 2 |
| sqlite/orm/json | 39 | 0 | 1 |
| sqlite/orm | 334 | 0 | 6 |
| shell | 61 | 0 | 52 |

### Jacket, round 10's kit

0.45.0, Linux x64, 2026-12-11, in a sandbox without network, in about 2 minutes: 934 PASS, 0 FAIL, 22 SKIP, 0 UNASKED. 13 of the skips want a model for llama, and the others
a shared library, a recording, test vectors or a real audio device. On Jacket, what's said above about NaN and about the raw module's two ways makes no difference, so this shows only that the kit works.
A plugin that hangs in every test takes 162 seconds.

| | PASS | FAIL | SKIP |
| --- | --- | --- | --- |
| base | 23 | 0 | 0 |
| onnxruntime | 36 | 0 | 1 |
| blake3 | 30 | 0 | 0 |
| ggml | 15 | 0 | 0 |
| whisper | 22 | 0 | 0 |
| llama | 19 | 0 | 13 |
| zstd | 34 | 0 | 1 |
| sodium | 44 | 0 | 1 |
| opus | 34 | 0 | 1 |
| soxr | 37 | 0 | 0 |
| rnnoise | 17 | 0 | 1 |
| miniaudio | 27 | 0 | 1 |
| soloud | 74 | 0 | 1 |
| taglib | 31 | 0 | 0 |
| box2d | 55 | 0 | 0 |
| chromaprint | 45 | 0 | 1 |
| kbtextshape | 23 | 0 | 0 |
| dsp | 146 | 0 | 0 |
| font | 24 | 0 | 0 |
| realtime | 33 | 0 | 0 |
| lv2 | 11 | 0 | 0 |
| vst3 | 22 | 0 | 0 |
| clap | 10 | 0 | 0 |
| audio-plugin | 53 | 0 | 0 |
| staffpad-timestretch | 26 | 0 | 0 |
| ebur128 | 43 | 0 | 1 |

### Jacket, round 8's kit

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
