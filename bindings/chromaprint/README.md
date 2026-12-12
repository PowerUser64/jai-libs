# chromaprint

Jai bindings for [Chromaprint](https://github.com/acoustid/chromaprint) 1.6.2, the audio fingerprinting library behind [AcoustID](https://acoustid.org). A fingerprint is a short list of numbers that hardly changes when the same recording is compressed again, so you can tell whether two files hold the same recording. It doesn't recognize a tune that somebody else plays.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | **LGPL-2.1-or-later** as built, which asks something of programs that you distribute: [details](#license) |
| **At run time** | On Linux the C library (glibc 2.17 or later), on macOS the system's libc++, on Windows the Visual C++ runtime (`MSVCP140.dll`) |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "chromaprint";

main :: () {
    samples: [44100 * 10] s16;   // Ten seconds of your audio.
    for *samples it.* = cast(s16) ((it_index / 50 % 2) * 8000);

    fp, error := fingerprint(samples, sample_rate = 44100, channels = 1);
    if error { print("%\n", error); exit(1); }
    defer free_fingerprint(*fp);

    print("for AcoustID: %\n", fp.encoded);
    print("% numbers, hash %\n", fp.raw.count, fp.hash);
    print("compared with itself: %\n", similarity(fp.raw, fp.raw));   // 1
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs chromaprint` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=chromaprint&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `chromaprint/`, or put `chromaprint/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name chromaprint --module bindings/chromaprint --min-release-age 0`, then `jaic modules/chromaprint/build.jai -interp -- libs chromaprint`. Then `jacket run`, or compile with `-import_dir modules/chromaprint/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these. Audio is interleaved `[] s16`, at any rate above 1000 Hz.

| Call | What it does |
|---|---|
| `fingerprint(samples, sample_rate, channels, algorithm = .TEST2)`, `free_fingerprint(*fp)` | Gives a `Fingerprint`: `encoded` as text, `raw` as a `[] u32`, `hash` and `algorithm` |
| `similarity(a, b, max_offset = 120)` | How alike two `raw` ones are at the best place, from 0 to 1, and where that is |
| `bit_error_rate(a, b)` | The part of the bits that differ, without moving them |
| `CHROMAPRINT_MATCH_SCORE` | 0.75, a first threshold for `similarity` |
| `encode_fingerprint(raw, algorithm, encoding)`, `decode_fingerprint(encoded, encoding)`, `decode_fingerprint_header` | Between `raw` and text, or `.BINARY` |
| `hash_fingerprint(raw)` | 32 bits for the whole |
| `duration(samples, sample_rate, channels)` | Whole seconds, as AcoustID asks for |
| `chromaprint_version()` | `"1.6.2"` |

For audio in pieces:

| Call | What it does |
|---|---|
| `open_fingerprinter(algorithm)`, `close(*f)` | A `Fingerprinter` |
| `start(*f, sample_rate, channels)`, `feed(*f, samples)`, `finish(*f)` | The same result as in one call. `start` can begin again |
| `take_fingerprint(*f)` | What's ready so far, and forgets it, for a long stream |
| `item_duration(f)`, `delay(f)`, `target_sample_rate(f)`, `duration(f)`, and `..._ms` | Timing |
| `set_silence_threshold(*f, value)` | Only for `.TEST4`. AcoustID doesn't match the result |

`similarity`, `bit_error_rate` and the threshold are this binding's, and not Chromaprint's.

## Good to know

- **The threshold** comes from generated audio and one real recording, so try it on your own. Copies that are quieter, noisy or at a lower rate score above 0.99 there. Different tunes score up to 0.66, and unrelated noise about 0.5.
- **Short audio** is an error. `.TEST2` needs about 2.7 seconds, and `.TEST3` just over 7. `delay_ms(f)` says how much.
- **Algorithms:** only fingerprints of the same one can be compared. `.TEST2` is AcoustID's. `.TEST4` is the same, but skips silence at the start.
- **AcoustID:** use `.TEST2`, and only the first 120 seconds, as its program `fpcalc` does. Send `fp.encoded` and the duration. This module uses no network, so sending is up to you.
- **Errors** are an `error: string` that comes last, empty if all is well. Never free them. A `Fingerprinter` that's zero, closed or not started gives an error, and the timing calls assert.
- **Memory:** results come from `context.allocator`. Chromaprint's own state comes from `malloc`, and `close` frees it. Closing twice is safe.
- **Threads:** use a `Fingerprinter` from one thread at a time. Separate ones can run on separate threads.

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | A tune matches a quieter copy of itself, and not another one |
| [compare](examples/compare.jai) | Two WAV files: `.build/compare a.wav b.wav` |

## The raw C API

It's in `chromaprint/c`, and a fingerprinter's `handle` passes straight to it:

```jai,ignore
C :: #import "chromaprint/c";
print("%\n", C.chromaprint_get_algorithm(f.handle));
```

## Using it at compile time

On Linux x64, `#run` can call everything here. It needs `lib/linux-x64/libchromaprint.so`, which comes with the compiled library. Without it, such a call gives an error: a `libchromaprint` of the system's is never loaded instead.

## Testing

The tests use Chromaprint's own expected values, and a fingerprint from its program `fpcalc`, which comes out exactly on all five platforms. They and the examples pass in CI on all five platforms, except that the compile-time test runs only on Linux x64. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source.

## License

**What's built here is under the LGPL, version 2.1 or later, and it's linked statically, so a program that you distribute contains LGPL code.** Chromaprint's own code is under the MIT License, but it needs a copy of FFmpeg's resampler, and upstream also says that the whole should be considered LGPL 2.1.

The LGPL then asks you to let the people who get the program link it again with a changed library, for example by giving them your program's object files or its source. It also asks for the notices below. That's our reading, and not legal advice. A program that you don't distribute isn't affected.

| Part | License | File in [vendor/licenses/](vendor/licenses/) |
|---|---|---|
| Chromaprint | MIT | `chromaprint-LICENSE.md` |
| `resample2.c`, from FFmpeg | LGPL-2.1-or-later | `resample2-notice.txt`, `LGPL-2.1.txt` |
| KissFFT | BSD-3-Clause | `kissfft-COPYING`, `kissfft-BSD-3-Clause` |
| On Linux: functions from the headers of GCC's libstdc++ | GPL-3.0 with the GCC Runtime Library Exception, and older notices of Hewlett-Packard and Silicon Graphics | `libstdc++-more-notices.txt`. Packages up to 1.6.2-1 don't have this file |

Chromaprint's exact source is on the [same release](https://github.com/PowerUser64/jai-libs/releases?q=chromaprint&expanded=true) as the packages, as `chromaprint-<version>-source.tar.gz`. The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
