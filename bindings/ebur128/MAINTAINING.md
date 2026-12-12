# Maintaining ebur128

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/ebur128 in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/ebur128). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source | `cc` and `ar` on Linux, Xcode Command Line Tools on macOS, a Visual Studio prompt on Windows |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/ebur128.h` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `jaic tools/make_shared.jai -interp` | Makes the shared library for `#run`, on Linux | Zig, or `cc` with `-- local`, for this machine only |

## How it's built

`tools/build_libs.jai` replaces upstream's CMake. It downloads the release, checks its SHA-256, and compiles the one C file, with the copy of BSD's `<sys/queue.h>` that upstream has for Windows. It copies the header and the license texts into `vendor/`. The archives have 30 to 70 KB.

- **Linux:** the published archives are built on Ubuntu 22.04 and need nothing newer than its glibc. The shared library needs glibc 2.28.
- **The generator** turns the header's `unsigned long` parameters and field into `C_Ulong`, which the generated file defines for each platform. It fails if their number changes.
- **Names:** the archive defines only the 23 `ebur128_...` functions of the C API.

## How it was checked

All audio is made in the tests, from the definitions in EBU's documents.

| Document | Cases | Not here |
|---|---|---|
| EBU Tech 3341, the requirements for loudness meters | 1 to 6 (integrated loudness, gates, 5 channels), 9 and 12 (steady short-term and momentary loudness), 10 and 13 (the loudest moment of a burst), 15 to 19 (true peaks) | 7 and 8, which are recorded programmes, and 20 to 23, which need EBU's files |
| EBU Tech 3342, loudness range | 1 to 4, within 1 LU, with and without `.HISTOGRAM` | 5 and 6, which are recorded programmes |

- **Each case can fail:** it also checks that something wrong scores differently, such as averages without gates, 5 channels without the weights, readings too far apart for a burst, and sample peaks in place of true ones.
- **Expected values** are also computed from the power of the generated sines.
- **The rest:** every sample format against the others, channel roles, several meters as one programme, windows and history, changed parameters, the zero value, a second `close`, every error, `#run`, and four threads at once. The leak check runs on every test.
- **Beside the others:** one program links this with every other binding in the repository, and runs.
