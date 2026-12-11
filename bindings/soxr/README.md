# soxr for Jai

Bindings for [libsoxr](https://sourceforge.net/projects/soxr/) 0.1.3, the SoX Resampler: high-quality sample-rate conversion, from quick cubic interpolation up to 32-bit precision, at fixed or smoothly varying ratios. Linked statically, built without OpenMP or FFmpeg, so there's nothing else to install.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs soxr` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

```jai
#import "Basic";
#import "Math";
#import "soxr";

main :: () {
    tone: [44100] float32;                                   // one second of 1 kHz at 44.1 kHz
    for *tone it.* = cast(float32) (0.5 * sin(TAU64 * 1000 * it_index / 44100.0));

    out, error := resample(tone, 44100, 48000);              // [] float32, from context.allocator
    if error { print("%\n", error); exit(1); }
    defer array_free(out);
    print("% samples at 48 kHz\n", out.count);               // 48000
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jaic examples/realtime.jai -import_dir .. -exe examples/realtime.bin && ./examples/realtime.bin
jacket test
```

`hello` converts a tone in one call and as a stream, and checks both against the ideal tone. `realtime` feeds a stereo tone in 256-frame blocks through fixed buffers, gliding the playback speed down to half and back with the variable-rate resampler.

## Getting it into a project

1. Copy this folder, `bindings/soxr/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name soxr --module bindings/soxr`, then `jacket run`.

## What you need

Jacket and the platform's linker, which Jacket uses for every program: Xcode Command Line Tools on macOS, MSVC Build Tools on Windows, and `cc`/`ld` on Linux. Nothing else. The archive is C only and needs libc and libm, at glibc 2.28 or later on Linux, and the `/MD` CRT on Windows.

## API

Everything from `#import "soxr"`. The doc comments in [module.jai](module.jai) have the details, and `jacket doc` renders them.

| | |
|---|---|
| `resample(input, input_rate, output_rate, channels = 1, quality = .HIGH, phase = .LINEAR)` | One call: all the output, `[] T` of the input's type, and an error |
| `resample(channels: [] [] T, input_rate, output_rate, quality, phase)` | The same for planar audio, one slice per channel: `[] [] T` back, one allocation, freed with `array_free` |
| `open_resampler(input_rate, output_rate, channels = 1, options)`, `close(*r)` | A stream at a fixed ratio. `Soxr_Options` holds the quality, phase, `steep`, the input and output types, `gain`, `dither` and `planar` |
| `open_variable_resampler(max_io_ratio, channels = 1, options)` | A stream whose ratio can change while it runs |
| `process(*r, input, output: [] O)` | As much as fits in a fixed buffer: the part written, and how much input was used. Allocates nothing |
| `process(*r, input, *output: [..] O)` | All of the input, appending what comes out |
| `flush(*r, output)` | The end of the stream: what soxr still holds, into a buffer (call until empty) or appended to an array |
| `process(*r, input: [] [] I, output: [] [] O)`, `process(*r, input, output: [] [..] O)`, `flush(*r, output)` | The same for a resampler opened with `planar`: a slice per channel in, and a buffer or an array per channel out. The buffer forms return frame counts per channel |
| `reset(*r)` | Ready for a new stream with the same settings |
| `set_io_ratio(*r, io_ratio, glide_frames = 0)` | Variable rate only: input frames per output frame, at once or gliding over that many output frames |
| `delay(r)`, `clips(r)`, `engine(r)` | Frames still held, samples clipped to fit an integer type, and the engine soxr chose |
| `Soxr_Quality` | `.QUICK`, `.LOW`, `.MEDIUM`, `.BITS_16`, `.HIGH` (20 bits, the default), `.BITS_24`, `.VERY_HIGH` (28 bits), `.BITS_32` |
| `Soxr_Phase` | `.LINEAR` (the default), `.INTERMEDIATE`, `.MINIMUM` |
| `Soxr_Data_Type` | `.FLOAT32`, `.FLOAT64`, `.INT32`, `.INT16`: what `float32`, `float64`, `s32` and `s16` slices hold |
| `soxr_version()` | `"0.1.3"` |

Things worth knowing:

- **Samples are interleaved**, in slices of `float32`, `float64`, `s32` or `s16`. Any other element type is a compile-time error. Counts are samples, so a stereo slice of 200 holds 100 frames, and a slice that doesn't divide into the channels is an error.
- **Or planar**: one slice per channel, all the same length, as soxr's split-channel layout. The one-shot `resample` takes `[] [] T`, so write `([] float32).[left, right]` for two arrays. A stream is planar when opened with `Soxr_Options.planar`, in and out, and its `process` and `flush` then take a slice of channels; giving one layout to a resampler of the other is an error. Counts are frames. Both layouts give the same samples, bit for bit. Up to 32 channels, the planar buffer forms allocate nothing; above, the list of channel pointers soxr takes goes in temporary storage.
- **Types:** floats run from -1 to 1, integers at full scale. A resampler can convert between them, such as `s16` in and `float32` out. `resample` keeps the input's type.
- **Lengths:** a whole stream gives `frames * output_rate / input_rate` frames, rounded to the nearest, aligned in time with the input under the default linear phase. Pieces of any size give exactly the same samples as one call.
- **Errors** are an `error: string` returned last, empty on success, in temporary storage. Never free them. soxr's own messages come through as they are, after the procedure's name, such as `soxr.set_io_ratio: ...`. Rates that aren't positive and finite, channel counts below 1 and mismatched slice types are caught here before soxr sees them.
- **Memory.** soxr allocates its filters and buffers with `malloc`, not `context.allocator`, and frees them in `close`. `resample` and the appending forms of `process` and `flush` use `context.allocator`; the buffer forms use only your buffers.
- **A zero `Soxr_Resampler` fails clearly**, as does a closed one: every call returns an error saying so, and `delay`, `clips` and `engine` give 0 or "". `close` is safe twice. After `flush`, `process` fails until `reset`.
- **Real time.** The buffer forms of `process` and `flush` allocate nothing in this module, so they suit an audio thread. Opening a resampler designs its filter and allocates; do it beforehand.
- **Dither.** By default, output to `s16` gets TPDF dither, seeded from the time, so such output isn't repeatable; set `dither = false` for repeatable results. `resample` turns it off.
- **Variable rate.** soxr uses its own engine for this, `vr32`, whatever the quality options say. The ratio starts at 1 and may be anything above 0 up to `max_io_ratio`; the tests cover 0.5 to 3.7.
- **Logging.** This build has soxr's trace off, so it writes nothing to stderr, and this module logs nothing. soxr does read a few environment variables, such as `SOXR_USE_SIMD=0` to turn SIMD off, as upstream documents.
- **Threads.** One resampler per thread; separate ones are independent. soxr's OpenMP support isn't built, so each runs on the calling thread.
- **Names.** Everything public that could clash is prefixed (`Soxr_Resampler`, `soxr_version`), so this imports alongside the ffmpeg binding and its `Ffmpeg_Resampler`. `process`, `flush`, `reset`, `delay` and `close` are overloads on `*Soxr_Resampler`.

### The raw C API

It's private to the module, so that plain imports stay clean. To reach it, import it under a name you choose. It's the same module, so `r.handle` passes straight to it:

```jai
C :: #import "soxr/c";
print("%\n", C.soxr_delay(r.handle));
```

Compile-time code (`#run`) can't call soxr: there is no shared build, and the library is always linked statically.

## How it's built

`tools/build_libs.jai` replaces upstream's CMake: it writes `soxr-config.h` itself and compiles the C files directly. Per platform:

| Platform | Engines | SIMD |
|---|---|---|
| linux-x64, macos-x64, windows-x64 | `cr32`, `cr32s`, `cr64`, `cr64s`, `vr32` | SSE for 32-bit filters (always present on x64). AVX for 64-bit ones, used only when CPUID says the CPU and OS have it, so the archive runs on CPUs without AVX |
| linux-arm64, macos-arm64 | `cr32s`, `cr64`, `vr32` | NEON for 32-bit filters. Upstream's NEON code only recognizes 32-bit ARM, so the script builds a copy of the sources in which those checks also accept AArch64; the intrinsics it uses are the same there. 64-bit filters are scalar, as soxr has no NEON code for them |

The FFT is soxr's bundled PFFFT for the SIMD engines and its own Ooura FFT for the scalar ones. No FFmpeg (AVFFT), no OpenMP, no libsamplerate-style API.

**Symbols.** PFFFT's functions are all `static` in soxr's copy, and every other internal name already starts with `_soxr_`, so nothing in the archive can meet another library's PFFFT or FFT. On Linux and macOS the archive is one relocatable object exporting only the 18 `soxr_*` functions of the C API; on Windows it's plain objects.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran: all tests and examples, locally on both Jacket 0.44.0 and a source checkout of that time, also with SIMD turned off at run time (`SOXR_USE_SIMD=0`, where only the engine-name test differs, as it should). Also in CI, on Jacket 0.45.0 too (integration run 48505388574) |
| linux-arm64 | Ran under qemu, and in CI on an arm64 runner: all tests and examples |
| macos-arm64, macos-x64, windows-x64 | Ran in CI: all tests and examples, with archives built there |

## How it was checked

The tests in `tests/` generate all their audio, and check against what's known independently of soxr:

- **Signals** (`signal.jai`): a 1 kHz sine at 44.1 → 48 kHz, 48 → 44.1 kHz, 2x, 1/3 and 44.1 → 8 kHz, for four recipes and three sample types, fitted against the analytic sine at the new rate: frequency by zero crossings within 0.01 Hz, amplitude within the passband ripple, phase 0 (soxr compensates its linear-phase delay), and what's left over below -110 dB at 20 bits and -150 dB at 28 bits. A tone at 10 kHz into 16 kHz, above the new Nyquist frequency, must be suppressed by about 6 dB per bit of each recipe's precision, and `.QUICK` must suppress it far less than `.VERY_HIGH` (it doesn't suppress it at all). A tone at 97% of Nyquist must pass a steep `.HIGH` filter, whose passband soxr's source sets at about 99%, and be attenuated by a normal one. Minimum and intermediate phase must shift a sine where linear doesn't.
- **Planar** (`planar.jai`): for each sample type, recipes and phases, 1 to 40 channels, one-shot, streamed in odd pieces through fixed buffers and by appending, and at a gliding variable rate, the planar output equals the interleaved output for the same input, sample for sample. A 1 kHz tone on the left and 3 kHz on the right, 44.1 → 48 kHz, each fit the analytic sine at the new rate: amplitude within the passband ripple, phase 0, residual below -110 dB, no crosstalk. Every layout, channel-count and length mismatch is an error.
- **Streams** (`streaming.jai`): output lengths for many lengths, ratios and channel counts; pieces of odd sizes, in and out, giving exactly the one-shot samples for every sample type; `delay` matching what `flush` gives; `reset`; type scaling at full scale; clipping; gain; channels staying apart.
- **Variable rate** (`variable_rate.jai`): a 1 kHz tone at ratios from 0.5 to 3.7 comes out at that many kHz, and a glide moves between the two.
- **API** (`api.jai`): errors, a zero value, a second `close`, the enums against the header, and soxr's by-value structs, which checks the `unsigned long` fields on each platform.

Linked with every other binding in this repository in one program, on linux-x64: no symbol clashes.

## Maintainers

`tools/build_libs.jai` downloads the 0.1.3 tag from GitHub's mirror (identical to the tag in upstream's git, whose release is only offered as `.tar.xz`) with a pinned SHA-256. It does nothing if the archive exists, unless given `-- force`.

| Platform | Needs |
|---|---|
| Linux | `cc`, `ld`, `objcopy`, `nm`, `ar` |
| macOS | Xcode Command Line Tools |
| Windows | A Visual Studio prompt (`cl`, `lib`) |

The published archives were built and tested on each platform by the `publish-prebuilts` workflow: from 160 KB (macos-arm64) to 360 KB (linux-x64), and 630 KB for Windows. Linux's were built on Ubuntu 22.04 and name no `__isoc23_*` symbols. To build locally for a lower glibc floor, put a `cc` running `zig cc -target x86_64-linux-gnu.2.28` first on PATH; `tools/build_libs.jai` also has a cross-build mode, described at its top.

```sh
jaic tools/build_libs.jai -interp -- force     # the archive
jaic tools/generate.jai -interp                # c/module.jai, from vendor/include/soxr.h
```

## License

**libsoxr is LGPL 2.1 or later**, as its `LICENCE` file and every one of its own source files say. The archive also contains two pieces under permissive terms:

| Part | License | In the archive |
|---|---|---|
| libsoxr | LGPL 2.1 or later | Yes |
| PFFFT, bundled by soxr (`src/pffft.c`), by Julien Pommier after FFTPACK | BSD-like (FFTPACKv5's license): keep its notice in source and binary distributions | Yes, on every platform |
| Takuya Ooura's FFT and Bessel function (`src/fft4g.c`, `src/dbesi0.c`) | Use, copy, modify and distribute for any purpose | Yes |

**Static linking matters here.** This binding links statically, so a program you distribute contains LGPL code. The LGPL then asks you to let recipients relink it against a modified version of soxr: for example by supplying your program's object files or its source, along with the notices above. That's our reading rather than legal advice, so check what it means for your project. A program you don't distribute isn't affected.

The texts are in [vendor/licenses/](vendor/licenses/). This README states no license for the bindings themselves.
