# Maintaining soxr

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/soxr in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/soxr). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source | `cc`, `ld`, `objcopy`, `nm` and `ar` on Linux, Xcode Command Line Tools on macOS, a Visual Studio prompt on Windows |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/soxr.h` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |

## How it's built

`tools/build_libs.jai` replaces upstream's CMake. It downloads the 0.1.3 tag from GitHub's mirror, which is identical to the tag in upstream's git, and checks its SHA-256. It writes `soxr-config.h` and compiles the C files. FFmpeg's FFT, OpenMP, and the interface like libsamplerate's are left out, and soxr's trace is off, so it prints nothing.

| Platform | Engines | SIMD |
|---|---|---|
| x64 | `cr32`, `cr32s`, `cr64`, `cr64s`, `vr32` | SSE for 32-bit filters. AVX for 64-bit ones, only where the processor and the system have it |
| ARM64 | `cr32s`, `cr64`, `vr32` | NEON for 32-bit filters. soxr has none for 64-bit ones |

- **NEON on ARM64:** upstream's code looks only for 32-bit ARM. The script builds a copy whose checks also accept AArch64, where the intrinsics are the same.
- **FFT:** soxr's own copy of PFFFT for the engines with SIMD, and its Ooura FFT for the others.
- **Names:** PFFFT's functions are `static`, and all other internal names begin with `_soxr_`, so nothing can clash. On Linux and macOS the archive is one object that exports only the 18 functions of the C API.
- **Sizes:** 160 KB (macos-arm64) to 630 KB (windows-x64).
- **glibc:** the published archives are built on Ubuntu 22.04 and name no `__isoc23_...` functions. For an older glibc, put a `cc` that runs `zig cc -target x86_64-linux-gnu.2.28` first on the `PATH`. The script can also build for another platform: see its top.

## How it was checked

All audio is made in the tests.

**Signals** (`signal.jai`): a 1 kHz sine through five pairs of rates, four qualities and three sample types, compared with the ideal sine at the new rate.

| What | Must be |
|---|---|
| Frequency | Within 0.01 Hz |
| Level | Within the passband's ripple |
| Phase | 0 with `.LINEAR`. The other phases must shift it |
| What's left over | Below -110 dB at 20 bits, and -150 dB at 28 bits |
| A tone above half the new rate | Gone by about 6 dB for each bit of the quality. `.QUICK` must do far worse than `.VERY_HIGH` |
| A tone at 97% of half the new rate | Passed by a steep filter, and weakened by a normal one |

| Other tests | What they check |
|---|---|
| `planar.jai` | Planar output is the same as interleaved, sample for sample, with 1 to 40 channels, in one call, in odd pieces and at a gliding speed. There's no crosstalk, and every mismatch is an error |
| `streaming.jai` | Lengths for many rates and channels, odd pieces against one call, `delay` against what `flush` gives, `reset`, scaling, clipping and gain |
| `variable_rate.jai` | A 1 kHz tone at ratios of 0.5 to 3.7 has that many kHz, and a glide moves between two |
| `api.jai` | Errors, a zero value, a second `close`, enums against the header, and structs passed by value, which checks `unsigned long` on each platform |

The tests also pass on linux-x64 with `SOXR_USE_SIMD=0`, except the one about the engine's name, which has to differ. One program links this with every other binding in the repository, without clashes.
