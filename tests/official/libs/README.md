# A trial of real libraries on the official Jai compiler

The probes in `tests/official/` ask one question each. This kit takes the project's libraries as they are, and reports how far each gets on the
compiler that runs it: whether its module type-checks, whether its examples compile, link and run, and whether each of its tests passes. It
needs no network and no Jacket.

`libraries.txt` names the libraries of the present round, round 9, the most wanted first. Rounds 6 to 8 had sherpa-onnx, midi, ebur128 and blake3, and
the bindings generator: see their commits, below.

## Put the kit together

```sh
bash tests/official/libs/assemble.sh <commit> <new folder>     # about 122 MB: 75 MB of it Whisper's model, 34 MB archives
bash tests/official/assemble_round.sh <commit> <new folder>    # the probes in ROUND.txt
```

The same commit gives the same files. What isn't in the repository is downloaded and checked against checksums the commit pins. `--no-models` leaves the
model out. `licenses/NOTICE.txt`, which the script writes, says where each part comes from and under which terms.

The compiled files are the static archives this project publishes, each packed on its own with neutral headers. The script stops if one asks for an
executable stack.

## Run it

```sh
jai run_libs.jai - base         # the questions and the kit's check of itself; Jacket's compiler is called jaic
jai run_libs.jai - zstd         # one library
```

It works at compile time, starts the running compiler again for each thing it compiles, and starts each test in a process of its own. It writes only
under `.out/`: delete that before a second run. A request's `run_libs.sh` gives each library a folder, a process and a time limit of its own.

Other programs it starts: what it builds, `tar`, and, if an archive doesn't link for want of a symbol that a C compiler's own link adds, `ar` and the C compiler that `BuildCpp` uses.

No sound is played and no audio device is opened: miniaudio and soloud run on their null devices, and tests and examples that could open a real one are left out or only compiled.

## What each line means

`PASS`, `FAIL` and `SKIP` are results, `INFO` is a fact. `UNASKED` means that something else went wrong first, so the question has no answer. The lines hold only this
project's own text: names and places in its own files, names of C symbols, exit codes, and what its tests say. The compiler's messages go to
`.out/messages/`, one file per failure, and may quote the official library: redact them before showing them to anyone who may not see it.

**kit.** The tests use Jacket's `Extensions/Testing`. `testing/module.jai` is a small module of our own with the procedures they call, put on the import path under that
name, which the official compiler finds (rounds 7 and 8). `stubs/` does the same for `Extensions/Environment`, and for `Extensions/Regex`, which tree-sitter's module imports: that
one refuses every pattern, so what uses `#match?` fails. The kit then checks itself, with 15 tests that end in each way a test can.

**Each library**, in this order:

| Step | A FAIL means |
| --- | --- |
| `archive` | The static archive couldn't be unpacked. |
| `module x/c`, `module x` | The raw C API, then the library, doesn't type-check. Nothing is linked. "It can be imported, but not every procedure type-checks" means that programs not using the broken part could still work. |
| `x examples/y` | It didn't compile, didn't link, or didn't run: the line says which. For linking, it names undefined symbols. If one is in `csrc/crt_extras.c`, that's added to the staged archive, and the later steps use it. |
| `x tests` | The files of `tests/` are one program, as Jacket has them. If that doesn't compile, each file is tried with only the ones it needs. |
| `x tests: name` | That test failed: the place and the first failed check, or how its process ended. |

**The raw module.** A binding imports its raw module by file, and tells users to write `#import "zstd/c"`, which the official compiler takes for another module with other types (round 6).
The kit's copies are written with `C :: #import "zstd/c";` in the library too. Where a program that uses the raw module then doesn't compile, it's tried with a public name for it. The line `raw module` at the end of each
library says what worked. blake3 and ggml are also tried with `#import,dir "c"`, and with a search of the import path. The questions `raw_*` ask the same of libraries of a few lines, and whether each form still works where the library is imported
by its folder: `file`, `name`, `dir`, `dot` (`./c`), `absolute`, `find` and `compiler` are the forms. No library's committed code was changed for this.

Not run: examples in doc comments, tests that must end by an assertion (`@should_fail`), checks for leaks, and tests that need more than one library of the project's.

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

Tests run, against `jacket test` for the same library:

| | `jacket test` | Here | Difference |
| --- | --- | --- | --- |
| sherpa-onnx | 53 | 48 | 5 examples from doc comments, which only Jacket runs. 10 of the 48 skip for want of a model |
| midi | 46 | 38 | 8 from doc comments |
| ebur128 | 49 | 40 | 9 from doc comments. One of the 40 skips: the kit has no shared library for calls in `#run` |
| blake3 | 37 | 26 | 9 from doc comments, 1 that expects a compile error with Jacket's wording, and 1 that needs the shared library |

Jacket's runner also fails a test that leaks memory. This one doesn't look.
