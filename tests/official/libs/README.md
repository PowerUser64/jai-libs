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

**Nothing here has run on the official compiler yet.** The results below are Jacket's.

## Put the kit together

```sh
bash tests/official/libs/assemble.sh <commit> <new folder>     # about 48 MB: 15 MB archive, 30 MB models
```

The same commit gives the same files. What isn't in the repository is downloaded and checked against checksums the commit pins.
`--no-models` leaves out the models (17 MB in all then), and `--streaming` adds the streaming recognizer (44 MB more, which lets 4 more tests run).
`licenses/NOTICE.txt` says where each part comes from and under which terms.

The kit's one compiled file is `archives/sherpa-onnx-linux-x64.tar.gz`, the static archive this project publishes: building
sherpa-onnx and ONNX Runtime there isn't practical. `ebur128` and `blake3` are built on the spot from upstream's C files with the
compiler's own `BuildCpp` module, which needs a C compiler. BLAKE3 is built without its SIMD versions.

## Run it

```sh
jai run_libs.jai                      # everything; Jacket's compiler is called jaic
jai run_libs.jai - midi blake3        # only these libraries
jai run_libs.jai - keep               # keep the programs built
```

It works at compile time, starts the running compiler again for each thing it compiles, and starts each test in a process of its
own. The compile of `run_libs.jai` itself succeeds whatever the results are. It writes only under `.out/`: delete that before a second run.

Other programs it starts: what it builds, `tar` (to unpack the archive), and through `BuildCpp` and `Bindings_Generator` the C
compiler and whatever tools those use.

## What each line means

`PASS`, `FAIL` and `SKIP` are results, `INFO` is a fact. The lines hold only this project's own text: names and places in its own
files, names of C symbols, exit codes, and what its tests say. The compiler's messages go to `.out/messages/`, one file per
failure, and may quote the official library: redact them before showing them to anyone who may not see it.

**questions.** Each file in `questions/` is something the libraries depend on that nothing public, and no probe, has shown to work on the
official compiler. The comment at the top of each says which library needs it.

**kit.** The tests use Jacket's `Extensions/Testing`. `testing/module.jai` is a small module of our own with the same procedures,
put on the import path under that name. Two lines say how it was found:

- `#import "Extensions/Testing"` finds ours: the test files run unchanged.
- It doesn't: that one line is replaced with `#import "jai_libs_testing"`, in copies. Likewise `#import "library/c"` becomes `#import,dir "../c"` where a
  module name with a slash isn't found.

The kit then checks itself: 15 tests that end in each way a test can, 13 of them failures, and a file with a type error. If `kit
check` fails, ignore the results after it.

**Each library**, in this order:

| Step | A FAIL means |
| --- | --- |
| `archive` | The static archive couldn't be unpacked, or BuildCpp couldn't build it. |
| `module x/c`, `module x` | The raw C API, then the library, doesn't type-check. Nothing is linked. "It can be imported, but not every procedure type-checks" means that programs not using the broken part could still work. |
| `module x without link.jai's compile-time checks` | (sherpa-onnx) The same with `c/link.jai`, which runs code while compiling, replaced by one `#library` line. If these pass where those above fail, that file is the problem, and the later steps use the replacement. |
| `example` | It didn't compile, didn't link, or didn't run: the line says which. For linking, it names undefined symbols. |
| `tests/file.jai` | The file didn't compile. |
| `tests/file.jai: test` | That test failed: the place and the first failed check, or how its process ended. |

sherpa-onnx's stages are these lines: 1 is `module`; 2 is `example hello`, with `question glibc_version` and `archive`; 3 is `tests/basic.jai` and
`tests/api.jai`; 4 is `example transcribe_file`, `example vad` and `tests/models.jai`; 5 is the other examples. Its layout checks are the 606 `#assert`s in
`c/module.jai`, with sizes and offsets from a C compiler: a wrong layout is a `module sherpa-onnx/c` failure, at a line with an `#assert`.

## The generator stage

Last, the compiler's own `Bindings_Generator` on two of our headers, sherpa-onnx's and ebur128's, to learn how it differs from Jacket's:

1. `generator option`: a small header, with one option set at a time, and whether the output shows its effect. A failure to load the module's native
   library is told apart from a failure in our code.
2. `our tools/generate.jai`: the script the project uses, unchanged. Then the same with only the options that passed. Each is tried in `#run`, and
   if that fails, as a compiled program.
3. Whether what they made type-checks, and whether it agrees with our committed `c/module.jai`: struct sizes, alignments, field
   offsets and types, enum members, procedure types and constants, read from both with `type_info` by `generator/compare.jai`. Each
   difference is a line. Parameter names, linked C symbols, comments and order can't be compared that way.

The generated files are in `.out/generated/<library>/`, and are never printed. A line says if one names a folder of the machine.

## Results on Jacket

Jacket 0.45.0, Linux x64, 2026-12-11, in a sandbox without network. The release and a source build gave the same lines, in about 40 s.

| | PASS | FAIL | SKIP |
| --- | --- | --- | --- |
| questions | 15 | 0 | 0 |
| kit | 2 | 0 | 0 |
| sherpa-onnx | 50 | 0 | 10 |
| midi | 42 | 0 | 0 |
| ebur128 | 43 | 0 | 1 |
| blake3 | 30 | 0 | 0 |
| generator | 20 | 0 | 0 |

Tests run, against `jacket test` for the same library:

| | `jacket test` | Here | Difference |
| --- | --- | --- | --- |
| sherpa-onnx | 53 | 48 | 5 examples from doc comments, which only Jacket runs. 10 of the 48 skip for want of a model |
| midi | 46 | 38 | 8 from doc comments |
| ebur128 | 49 | 40 | 9 from doc comments. One of the 40 skips: the kit has no shared library for calls in `#run` |
| blake3 | 37 | 26 | 9 from doc comments, 1 that expects a compile error with Jacket's wording, and 1 that needs the shared library |

Jacket's runner also fails a test that leaks memory. This one doesn't look.
