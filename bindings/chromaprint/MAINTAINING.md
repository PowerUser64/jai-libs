# Maintaining chromaprint

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/chromaprint in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/chromaprint). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source | `cc` with C++, `ld`, `objcopy`, `nm` and `ar` on Linux, Xcode Command Line Tools on macOS, a Visual Studio prompt on Windows |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/chromaprint.h` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `jaic tools/make_shared.jai -interp` | Makes the shared library for `#run`, on Linux | Zig, or `cc` with `-- local`, for this machine only |

## How it's built

`tools/build_libs.jai` replaces upstream's CMake. It downloads the release, checks its SHA-256, and compiles the sources with KissFFT as the FFT. No FFmpeg, FFTW or Accelerate is linked.

- **Linux:** the published archives, about 140 KB each, are built with GCC on Ubuntu 22.04, and link with glibc 2.17 too. They hold the few C++ functions that they need, as private names, and the build fails if anything of a C++ runtime is left over. It can also cross-build with Zig. The top of the script says how to build for another platform.
- **Names:** on Linux the archive exports only the 24 `chromaprint_*` functions. Elsewhere, `kiss_fft*` and `av_resample*` are renamed, as other libraries have them too.
- **Windows:** it's built for the `/MD` C runtime.
- **Messages:** it's built with `NDEBUG`, so it prints nothing, except that KissFFT does when memory runs out.

## How it was checked

**By hand,** on linux-x64 with the same audio. None of this is in the repository, as it needs other programs.

| Compared with | Result |
|---|---|
| `fpcalc` 1.6.2 of Arch Linux, which uses FFmpeg's FFT. Generated tunes, noise and upstream's `test.mp3`, at 11025, 22050, 44100 and 48000 Hz, mono and stereo | Exactly the same numbers |
| The same at 8000 Hz | The 219 numbers here are the first 219 of its 221, as it resamples low rates by itself |
| Upstream's own build with KissFFT, for all five algorithms | Exactly the same text, hash and numbers |
| linux-arm64, in QEMU | The same output as linux-x64, byte for byte |

**In the tests,** with audio made there:

- Upstream's values from `test_api.cpp`, `test_simhash.cpp` and `test_fingerprint_compressor.cpp`. Its recordings aren't in the repository, so the test with `test_stereo_44100.raw` runs only after `tools/build_libs.jai` has unpacked the source, and says that it's skipped otherwise.
- A fingerprint from `fpcalc` and upstream's build. In CI it comes out exactly on all five platforms. The test asks for that on Linux and Windows, and allows 1% of the bits on macOS.
- Pieces from 1 sample up, also ones that split stereo frames, against one call. Repeated use, encoding there and back, errors, allocators, leaks and `#run`.

One program links this with every other binding in the repository, without clashes.
