# chromaprint for Jai

Bindings for [Chromaprint](https://github.com/acoustid/chromaprint) 1.6.2, the acoustic fingerprinting library behind [AcoustID](https://acoustid.org). It reduces audio to a short list of numbers that barely changes when the same recording is re-encoded, so you can tell whether two files hold the same audio by comparing them. Linked statically, with no FFmpeg, FFTW or Accelerate anywhere.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs chromaprint` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

```jai
#import "Basic";
#import "chromaprint";

main :: () {
    samples: [44100 * 10] s16;      // ten seconds of your 16-bit PCM
    for * samples  it.* = cast(s16) ((it_index / 50 % 2) * 8000);

    fp, error := fingerprint(samples, sample_rate = 44100, channels = 1);
    if error { print("%\n", error); exit(1); }
    defer free_fingerprint(*fp);

    print("encoded: %\n", fp.encoded);                     // base64, what AcoustID takes
    print("% items, hash %\n", fp.raw.count, fp.hash);     // fp.raw is a [] u32
    print("against itself: %\n", similarity(fp.raw, fp.raw));
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jaic examples/compare.jai -import_dir .. -exe examples/compare.bin && ./examples/compare.bin a.wav b.wav
jacket test
```

`hello` needs no arguments: it makes tunes in Jai, and shows that one matches a quieter copy of itself and not a different one. `compare` reads two WAV files with a WAV reader written in the example, so it needs nothing else.

## Getting it into a project

1. Copy this folder, `bindings/chromaprint/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name chromaprint --module bindings/chromaprint`, then `jacket run`.

## What you need

Jacket and the platform's linker, which Jacket uses for every program. That means Xcode Command Line Tools on macOS, MSVC Build Tools on Windows, and `cc`/`ld` on Linux. Nothing else, and nothing at run time, except:

- On Windows the archive is built against the `/MD` CRT, so programs need the Visual C++ runtime `MSVCP140.dll`. This is the normal redistributable.
- On macOS, programs use the system `libc++`, which is always there.

On Linux, the archive contains the few C++ runtime functions it needs, as private symbols, so it depends on neither libstdc++ nor libc++ and can't clash with another C++ library in the same program. It needs only libc and libm, at glibc 2.28 or later.

## API

Everything from `#import "chromaprint"`. The doc comments in [module.jai](module.jai) have the details, and `jacket doc` renders them.

| | |
|---|---|
| `fingerprint(samples, sample_rate, channels, algorithm = .TEST2)` | One call: a `Fingerprint`, error. Audio is interleaved `[] s16` at any rate above 1000 Hz |
| `Fingerprint` | `.encoded` (base64 string), `.raw` (`[] u32`), `.hash`, `.algorithm`. Release with `free_fingerprint(*fp)` |
| `open_fingerprinter(algorithm)`, `close(*f)` | The streaming form's handle. `close` is safe twice, and on a zero or failed value |
| `start(*f, sample_rate, channels)`, `feed(*f, samples)`, `finish(*f)` | Audio in pieces of any size. The same audio gives the same result in one call. `start` may be called again to reuse `f` |
| `take_fingerprint(*f)` | What's ready so far, and forgets it: many small fingerprints from a long stream |
| `encode_fingerprint(raw, algorithm, encoding)` | Raw values to the compressed form, base64 or `.BINARY` |
| `decode_fingerprint(encoded, encoding)` | Back to `raw`, `algorithm`, error |
| `decode_fingerprint_header(encoded, encoding)` | Just the item count and algorithm |
| `hash_fingerprint(raw)` | Chromaprint's 32-bit summary |
| `similarity(a, b, max_offset = 120)` | Fraction of matching bits at the best alignment, and that alignment. **Ours, not upstream's** |
| `bit_error_rate(a, b)` | Fraction of differing bits, unaligned. **Ours** |
| `CHROMAPRINT_MATCH_SCORE` | A starting threshold for `similarity`. **Ours** |
| `duration(samples, sample_rate, channels)`, `duration(f)` | Whole seconds, as AcoustID's lookup asks for |
| `target_sample_rate(f)`, `item_duration(f)`, `item_duration_ms(f)`, `delay(f)`, `delay_ms(f)` | The algorithm's timing |
| `set_silence_threshold(*f, value)` | `.TEST4` only. Fingerprints then won't match AcoustID's |
| `chromaprint_version()` | The wrapped version |

Things worth knowing:

- **Errors** are an `error: string` returned last, empty on success, in temporary storage. Never free them. Too little audio is an error, not an empty result: `.TEST2` needs about 2.7 seconds. `delay_ms(f)` says how long for each algorithm, and `.TEST3` needs just over seven seconds.
- **Memory.** Chromaprint uses `malloc` for its own state, and frees what it gives this module before the call returns. Everything you get is a copy from `context.allocator`, so `,, temp` works on any call. A `Fingerprint` remembers its allocator, so `free_fingerprint` can run under another one.
- **A zero `Fingerprinter` fails clearly**, as does a closed one, or a `feed` with no `start`: you get an error saying so rather than the crash upstream's C API would give. The timing procedures take no error return, so they assert instead.
- **Algorithms.** Fingerprints only compare within one algorithm. `.TEST2` is the default and what AcoustID uses. `.TEST4` is `.TEST2` that skips leading silence. `.TEST1`, `.TEST3` and `.TEST5` are other recipes.
- **Matching without a service.** `similarity` is 1 for identical audio and about 0.5 for unrelated noise. Unrelated music in the same scale can reach about 0.66 by sharing notes, so don't treat 0.6 as meaningful. `CHROMAPRINT_MATCH_SCORE` is 0.75. In the tests, quieter, noisy and downsampled copies score above 0.99, one with three seconds cut off scores 0.96, and different tunes score at most 0.66. All of that is on generated audio, plus one real recording in two forms, so tune it to your own material.
- **AcoustID.** To get what `fpcalc` gives, use `.TEST2` and pass the first 120 seconds only, which is `fpcalc`'s default limit. Send `fp.encoded` and `duration(...)`. This module makes no network calls, so that part is yours.
- **Logging.** Chromaprint logs nothing, being built with `NDEBUG`. KissFFT prints to stderr on an internal failure, which only out-of-memory can cause. This module logs nothing.
- **Threads.** One `Fingerprinter` per thread. Separate ones are independent, as the KissFFT build has none of the FFTW build's restrictions on creating contexts.

### The raw C API

It's private to the module, so that plain imports stay clean. To reach it, import it under a name you choose. It's the same module, so `f.handle` passes straight to it:

```jai
C :: #import "chromaprint/c";
print("%\n", C.chromaprint_get_algorithm(f.handle));
```

### Using it at compile time

With `lib/linux-x64/libchromaprint.so` in place, which comes with the published archive, compile-time code can call everything here. For example, `#run` can fingerprint a built-in sound, and the final program still links the static archive, with no shared library at run time. Without that file, `#run` gives a clear error, and can't silently load a system `libchromaprint`, which may be another version.

`tools/make_shared.jai` makes this file for the host. Only Linux x64 has been run, and only there is the file published. Nothing in this module calls back from C, so the known problem with callbacks into `#run` doesn't arise.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran: all tests and examples, locally on both Jacket 0.44.0 and a source checkout of that time. On Jacket 0.45.0, all tests and examples ran in CI on all five (integration run 48505388574) |
| linux-arm64 | Ran under qemu with a cross-built archive: all tests and examples, on 0.44.0 |
| macos-arm64, macos-x64, windows-x64 | Tests and examples run by CI, with archives built by CI |

## How it was checked

Checked by hand against the same PCM, on linux-x64. Nothing here is committed, because it uses other tools:

- `fpcalc` 1.6.2 as packaged by Arch Linux, which is built with FFmpeg's FFT rather than KissFFT: exactly the same raw fingerprints from generated tunes, white noise and upstream's `test.mp3` decoded with FFmpeg, at 11025, 22050, 44100 and 48000 Hz, mono and stereo. At 8000 Hz the 219 items here equal the first 219 of the 221 `fpcalc` gave, as it resamples low rates beforehand itself.
- Upstream's own CMake build with `FFT_LIB=kissfft`, whose 109 tests pass, through a small C harness: exactly the same encoded string, hash and raw values for all five algorithms, on all the same audio.
- linux-arm64 under qemu gave the same output as linux-x64 for all of that, byte for byte.

What's committed in `chromaprint/tests/`, all with audio generated in the test:

- Upstream's own vectors from `tests/test_api.cpp`, `test_simhash.cpp` and `test_fingerprint_compressor.cpp`. Its recordings aren't committed, so the test using `test_stereo_44100.raw` runs only if `tools/build_libs.jai` has unpacked upstream's source, and says it's skipped otherwise.
- A fingerprint pinned from `fpcalc` and the C harness above. It must match exactly on Linux, and be within 1% of the bits elsewhere until CI has confirmed exact results there.
- Streaming at block sizes from 1 sample up, including ones that split stereo frames, matching one call. Repeat runs, reuse, round trips, errors, allocator behavior, a `malloc` leak check, and `#run`.

Linked with every other binding in this repository in one program, on linux-x64: that program ran and passed, and no global symbol clashes. The archive exports only the 24 `chromaprint_*` functions of the C API on Linux. On other platforms, `kiss_fft*` and `av_resample*`, which other libraries also contain, are renamed at compile time.

## Maintainers

`tools/build_libs.jai` replaces upstream's CMake: it names the sources and compiles them with `compile_c`, so CMake isn't used at all. It downloads the release tarball with a pinned SHA-256, and does nothing if the archive exists, unless given `-- force`.

| Platform | Needs |
|---|---|
| Linux | `cc` with C++ support, `ld`, `objcopy`, `nm`, `ar` |
| macOS | Xcode Command Line Tools |
| Windows | A Visual Studio prompt (`cl`, `lib`) |

The published Linux archives (about 140 KB each) were built with Zig for a glibc 2.28 floor. `tools/build_libs.jai` has a cross-build mode for that; see the top of that file. A plain build with GCC on the host works too, and fails if anything from a C++ runtime is left over.

```sh
jaic tools/build_libs.jai -interp -- force     # the archive
jaic tools/generate.jai -interp                # c/module.jai, from vendor/include/chromaprint.h
jaic tools/make_shared.jai -interp             # the .so for compile-time use, on Linux
```

## License

**What's built here is LGPL 2.1 (or later) as a whole.** That comes from one file, and it's not this binding's choice:

| Part | License | In the archive |
|---|---|---|
| Chromaprint's own code | MIT | Yes |
| KissFFT, bundled by Chromaprint (`src/3rdparty/kissfft`) | BSD-3-Clause | Yes, as the FFT on every platform |
| `src/avresample/resample2.c`, a copy of FFmpeg's resampler | LGPL 2.1 or later | Yes, needed for any rate other than 11025 Hz |
| Functions that the compiler made from the headers of GCC's libstdc++, such as `std::vector`'s | GPL-3.0 with the GCC Runtime Library Exception. Those headers also have notices of Hewlett-Packard and Silicon Graphics: [libstdc++-more-notices.txt](vendor/licenses/libstdc++-more-notices.txt) | On Linux |

Upstream's `LICENSE.md` says the same: its own code is MIT, but as a whole it should be considered LGPL 2.1 because of that file. GitHub reports `NOASSERTION` for this reason. No FFmpeg, FFTW or Accelerate code is linked otherwise, so the FFT adds only KissFFT's terms.

**Static linking matters here.** This binding links statically, so a program you distribute contains LGPL code. The LGPL then asks you to let recipients relink it against a modified version of the library: for example by supplying your program's object files or its source, along with notices for all three licenses above. That's our reading rather than legal advice, so check what it means for your project. A program you don't distribute isn't affected.

The texts are in [vendor/licenses/](vendor/licenses/). This README states no license for the bindings themselves.
