# soxr

Jai bindings for [libsoxr](https://sourceforge.net/projects/soxr/) 0.1.3, the SoX Resampler. It converts audio between sample rates in high quality, in one call or as a stream, also at a speed that changes while it plays.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | **LGPL-2.1-or-later**, which asks something of programs that you distribute: [details](#license) |
| **At run time** | Nothing but the C library (on Linux, glibc 2.28 or later). soxr is linked into your program |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "Math";
#import "soxr";

main :: () {
    tone: [44100] float32;   // One second of 1 kHz at 44.1 kHz.
    for *tone it.* = cast(float32) (0.5 * sin(TAU64 * 1000 * it_index / 44100.0));

    out, error := resample(tone, 44100, 48000);
    if error { print("%\n", error); exit(1); }
    defer array_free(out);
    print("% samples at 48 kHz\n", out.count);   // 48000
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs soxr` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=soxr&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `soxr/`, or put `soxr/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name soxr --module bindings/soxr --min-release-age 0`, then `jaic modules/soxr/build.jai -interp -- libs soxr`. Then `jacket run`, or compile with `-import_dir modules/soxr/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these. Samples are `float32`, `float64`, `s32` or `s16`, either interleaved in one slice or planar, with a slice for each channel. Floats run from -1 to 1, and integers over their full range.

| Call | What it does |
|---|---|
| `resample(input, input_rate, output_rate, channels = 1, quality = .HIGH, phase = .LINEAR)` | Converts interleaved audio in one call |
| `resample(channels, input_rate, output_rate, quality, phase)` | The same for planar audio, a `[] [] T`. For two arrays, write `([] float32).[left, right]`. The result is one allocation |
| `open_resampler(input_rate, output_rate, channels = 1, options)`, `close(*r)` | A stream |
| `process(*r, input, output)` | Converts the next piece. Into a `[] T`, it fills what fits and says how much it used. Onto a `*[..] T`, it appends everything |
| `flush(*r, output)` | Gets the rest at the end. With a `[] T`, call it until nothing comes |
| `reset(*r)` | Makes it ready for another stream |
| `open_variable_resampler(max_io_ratio, channels = 1, options)` | A stream whose speed can change |
| `set_io_ratio(*r, io_ratio, glide_frames = 0)` | Sets its speed, in input frames for each output frame, at once or gliding |
| `delay(r)`, `clips(r)`, `engine(r)` | Frames that it still holds, samples that were clipped, and the method that soxr chose |
| `soxr_version()` | `"0.1.3"` |

For planar streams, set `planar` in the options. `process` and `flush` then take and fill a slice for each channel, and count frames.

| Setting | Values |
|---|---|
| `quality` | `.QUICK`, `.LOW`, `.MEDIUM`, `.BITS_16`, `.HIGH` (20 bits, the default), `.BITS_24`, `.VERY_HIGH` (28 bits), `.BITS_32` |
| `phase` | `.LINEAR` (the default), `.INTERMEDIATE`, `.MINIMUM` |
| Others in `Soxr_Options` | `steep`, the types of the input and output, `gain`, `dither`, `planar` |

## Good to know

- **Counts** of interleaved audio are samples: a stereo slice of 200 has 100 frames. A slice that doesn't divide into the channels is an error.
- **Lengths:** a whole stream gives `frames * output_rate / input_rate` frames, rounded, in time with the input under the default phase. Pieces of any size give exactly the samples of one call.
- **Dither:** a stream's output in `s16` gets dither that's different each time. For results that repeat, set `dither = false`. `resample` has none.
- **Audio threads:** `process` and `flush` into buffers allocate nothing in this module, so they can run there. With more than 32 planar channels they use temporary storage. Open the resampler beforehand, as that designs a filter and allocates.
- **Memory:** `resample`, and `process` and `flush` onto arrays, use `context.allocator`. soxr's own state comes from `malloc`, and `close` frees it. Closing twice is safe.
- **Errors** are an `error: string` that comes last, empty if all is well. Never free them. A resampler that's zero or closed gives an error too. After `flush`, `process` fails until you `reset`.
- **Threads:** use a resampler from one thread at a time. Separate ones can run on separate threads.
- **Variable speed** has a method of its own, whatever the quality says. The ratio starts at 1 and can be anything above 0 up to `max_io_ratio`. The tests cover 0.5 to 3.7.
- **Environment:** soxr reads a few variables, such as `SOXR_USE_SIMD=0`, which turns SIMD off.

## Limits

| Not available | Why |
|---|---|
| `#run` | There's no shared library, so compile-time code can't call it |
| Several threads for one stream | soxr is built without OpenMP |
| SIMD for 64-bit filters on ARM64 | soxr has none |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | A tone, converted in one call and as a stream |
| [realtime](examples/realtime.jai) | Blocks of 256 frames, while the speed glides to half and back |

## The raw C API

It's in `soxr/c`, and a resampler's `handle` passes straight to it:

```jai,ignore
C :: #import "soxr/c";
print("%\n", C.soxr_delay(r.handle));
```

## Testing

The tests compare the output with ideal tones at the new rate, for several qualities and sample types. They and the examples pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source.

## License

**libsoxr is under the LGPL, version 2.1 or later, and it's linked statically, so a program that you distribute contains LGPL code.** The LGPL then asks you to let the people who get it link it again with a changed soxr, for example by giving them your program's object files or its source. It also asks for the notices below. That's our reading, and not legal advice. A program that you don't distribute isn't affected.

| Part | License | File in [vendor/licenses/](vendor/licenses/) |
|---|---|---|
| libsoxr | LGPL-2.1-or-later | `soxr-LICENCE`, `LGPL-2.1.txt` |
| PFFFT, by Julien Pommier after FFTPACK | BSD-style: keep its notice with source and programs | `pffft-LICENSE` |
| Takuya Ooura's FFT and Bessel function | Use, copy, change and distribute for any purpose | `ooura-NOTICE` |

soxr's exact source is on the [same release](https://github.com/PowerUser64/jai-libs/releases?q=soxr&expanded=true) as the packages, as `soxr-<version>-source.tar.gz`. The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
