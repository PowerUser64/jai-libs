# ebur128

Jai bindings for [libebur128](https://github.com/jiixyj/libebur128) 1.2.6, which measures loudness by EBU R 128 and ITU-R BS.1770: integrated loudness in LUFS, momentary and short-term loudness, loudness range, and sample and true peaks. Use it to bring audio to a broadcaster's or streaming service's level, or to build a loudness meter.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT, with a BSD-3-Clause part: [details](#license) |
| **At run time** | Nothing but the C library. libebur128 is linked into your program |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "Math";
#import "ebur128";

main :: () {
    // Ten seconds of interleaved stereo.
    samples := NewArray(48000 * 10 * 2, float32);
    for *samples {
        t := (it_index / 2) / 48000.0;
        it.* = cast(float32) (0.0708 * sin(TAU64 * 1000 * t));
    }

    summary, error := measure_loudness(samples, channels = 2, sample_rate = 48000);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    print("integrated: % LUFS\n", summary.integrated);   // about -23
    print("range: % LU\n", summary.range);
    print("true peak: % dBTP\n", peak_to_db(summary.true_peak));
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs ebur128` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=ebur128&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `ebur128/`, or put `ebur128/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name ebur128 --module bindings/ebur128 --min-release-age 0`, then `jaic modules/ebur128/build.jai -interp -- libs ebur128`. Then `jacket run`, or compile with `-import_dir modules/ebur128/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these. Samples are interleaved `[] float32`, `float64`, `s16` or `s32`.

| Call | What it does |
|---|---|
| `measure_loudness(samples, channels, sample_rate)` | Everything in one call: `integrated`, `range`, `sample_peak`, `true_peak` and `relative_threshold` |
| `open_loudness_meter(channels, sample_rate, mode = LOUDNESS_ALL)`, `close(*meter)` | A meter for audio that comes in pieces |
| `add_frames(*meter, samples)` | Gives it the next piece |
| `for readings(*meter, samples, interval_ms = 100)` | Adds audio a step at a time, and gives `seconds`, `momentary` and `short_term` after each |
| `momentary_loudness(meter)`, `short_term_loudness(meter)`, `window_loudness(meter, ms)` | Loudness of the last 400 ms, 3 s, or a time that you choose |
| `integrated_loudness(meter)`, `loudness_range(meter)`, `relative_threshold(meter)` | Of everything so far. The first two also take several meters, as one programme |
| `sample_peak(meter, channel)`, `true_peak(meter, channel)` | The peak so far. Without a channel, the highest of all |
| `last_sample_peak(meter, channel)`, `last_true_peak(meter, channel)` | The peak in the last `add_frames` |
| `set_channel(*meter, index, role)` | What a channel is, which sets its weight |
| `change_parameters(*meter, channels, sample_rate)`, `set_max_window(*meter, ms)`, `set_max_history(*meter, ms)` | Settings of a running meter |
| `peak_to_db(peak)`, `error_text(error)`, `ebur128_version()` | |

`Loudness_Mode` says what a meter measures. Ask only for what you'll read, as each costs time and memory:

| Mode | For |
|---|---|
| `.MOMENTARY` | Momentary loudness. Every meter has it |
| `.SHORT_TERM`, `.INTEGRATED` | Short-term and integrated loudness |
| `.RANGE` | Loudness range. It brings `.SHORT_TERM` along |
| `.SAMPLE_PEAK`, `.TRUE_PEAK` | Peaks. The second brings the first along |
| `.HISTOGRAM` | Integrated loudness and range in a fixed amount of memory |

## Good to know

- **Units:** loudness is in LUFS, and silence is minus infinity. Peaks are fractions of full scale, which `peak_to_db` converts. Full scale is 1.0 for floats, and the type's limit for integers.
- **Channels:** set their roles with `set_channel` unless they're in one of the orders below. A mono file that's played on two speakers needs `.DUAL_MONO`, which makes it 3 dB louder.
- **Long runs:** without `.HISTOGRAM`, a meter for integrated loudness or range keeps every 100 ms, so its memory grows for as long as it runs. `.HISTOGRAM` or `set_max_history` limits it.
- **Errors** come last, as a `Loudness_Error`. Branch on its `kind` and print `error_text(error)`. Never free them. Asking for something that the meter wasn't opened for is `.WRONG_MODE`, not a wrong number. A meter that's zero or closed gives `.NOT_OPEN`.
- **Out of memory:** if `change_parameters` or `set_max_window` runs out of it, the meter is closed, since it can't be used any more.
- **Memory:** the meter's comes from `malloc`, and `close` frees it. Closing twice is safe.
- **Threads:** use a meter from one thread at a time. Separate ones can run on separate threads.
- **`for` over `readings`** needs a plain `#import "ebur128"`. If adding audio fails, the loop ends, and `meter.error` says why. EBU R 128 asks for at least 10 readings a second.

| Channels | Default roles, in order |
|---|---|
| 1 to 3, and 6 or more | Left, right, center, unused (the LFE of 5.1), left surround, right surround. Any others are unused, so they don't count |
| 4 | Left, right, left surround, right surround |
| 5 | Left, right, center, left surround, right surround |

## Limits

- **True peaks** come from oversampling 4 times below 96 kHz, and 2 times below 192 kHz. Upstream says that the method may change between versions, so don't compare them across versions.
- **`#run`** works only on Linux x64.

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | Tones measured in one call, and as a level meter does |
| [normalize](examples/normalize.jai) | A programme brought to -23 LUFS without passing -1 dBTP |

## The raw C API

It's in `Ebur128_C`, and a meter's `handle` passes straight to it:

```jai,ignore
out: float64;
Ebur128_C.ebur128_loudness_global(meter.handle, *out);
```

`#import "ebur128/c"` is the same module, if you import the binding by its name. If you import it by its folder, use `Ebur128_C`. The package 1.2.6-1 has only `#import "ebur128/c"`, and not the name `Ebur128_C`. C's `unsigned long` is `Ebur128_C.C_Ulong`: 32 bits on Windows, 64 elsewhere.

## Using it at compile time

On Linux x64, `#run measure_loudness(...)` and everything else here works. It needs `lib/linux-x64/libebur128.so`, which comes with the compiled library. Without it, such a call gives an error: a `libebur128` of the system's is never loaded instead.

## Testing

The tests follow EBU's own test cases, Tech 3341 and Tech 3342, within their tolerances, but for those that need EBU's recordings. They and the examples pass in CI on all five platforms, except that the compile-time test runs only on Linux x64. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source.

## License

A program that you distribute must come with these notices, which are in [vendor/licenses/](vendor/licenses/):

| Part | License | File |
|---|---|---|
| libebur128, (c) 2011 Jan Kokemüller | MIT | `libebur128-COPYING` |
| R128Scan by Chris Moeller, which upstream credits | MIT | `R128Scan.txt` |
| `queue.h`, (c) 1991, 1993 The Regents of the University of California | BSD-3-Clause | `queue.h-BSD-3-Clause` |

The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
