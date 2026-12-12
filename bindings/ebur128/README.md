# ebur128 for Jai

Bindings for [libebur128](https://github.com/jiixyj/libebur128) 1.2.6, which measures loudness to EBU R 128 and ITU-R BS.1770: the integrated loudness of a programme in LUFS, momentary and short-term loudness as audio goes by, the loudness range (LRA), and sample and true peaks. It's what you need to normalize audio to a broadcast or streaming target. Linked statically, and the archive is a single C file's worth of code with no dependencies.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs ebur128` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

```jai
#import "Basic";
#import "Math";
#import "ebur128";

main :: () {
    // Ten seconds of interleaved stereo: your float32, float64, s16 or s32 PCM.
    samples := NewArray(48000 * 10 * 2, float32);
    for *samples  it.* = cast(float32) (0.0708 * sin(TAU64 * 1000 * (it_index / 2) / 48000.0));

    summary, error := measure_loudness(samples, channels = 2, sample_rate = 48000);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    print("integrated: % LUFS\n", summary.integrated);           // -23.0: EBU Tech 3341, case 1
    print("range: % LU\n", summary.range);
    print("true peak: % dBTP\n", peak_to_db(summary.true_peak));
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jaic examples/normalize.jai -import_dir .. -exe examples/normalize.bin && ./examples/normalize.bin
jacket test
```

`hello` measures generated tones in one call and as a level meter would, reading ten times a second. `normalize` measures a programme, applies the gain that brings it to -23 LUFS without passing -1 dBTP, and measures it again. Neither needs arguments or files.

## Getting it into a project

1. Copy this folder, `bindings/ebur128/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name ebur128 --module bindings/ebur128`, then `jacket run`.

## What you need

Jacket and the platform's linker, which Jacket uses for every program: `cc` on Linux, Xcode Command Line Tools on macOS, MSVC Build Tools on Windows. Nothing at run time beyond the C library and, on Linux, libm. The archive is C only, so no C++ runtime is involved anywhere.

## API

Everything from `#import "ebur128"`. The doc comments in [module.jai](module.jai) have the details, and `jacket doc` renders them.

| | |
|---|---|
| `measure_loudness(samples, channels, sample_rate)` | One call: a `Loudness_Summary` (`.integrated`, `.range`, `.sample_peak`, `.true_peak`, `.relative_threshold`), error |
| `open_loudness_meter(channels, sample_rate, mode = LOUDNESS_ALL)`, `close(*meter)` | A meter for audio in pieces. `close` is safe twice, and on a zero or failed value |
| `Loudness_Mode` | `.MOMENTARY`, `.SHORT_TERM`, `.INTEGRATED`, `.RANGE`, `.SAMPLE_PEAK`, `.TRUE_PEAK`, `.HISTOGRAM`. Ask for what you'll read: each costs time and memory |
| `add_frames(*meter, samples)` | Interleaved `[] float32`, `float64`, `s16` or `s32`. Pieces of any whole number of frames |
| `momentary_loudness(meter)`, `short_term_loudness(meter)`, `window_loudness(meter, ms)` | LUFS over the last 400 ms, 3 s, or a window of your choice |
| `integrated_loudness(meter)`, `loudness_range(meter)`, `relative_threshold(meter)` | The programme so far: LUFS, LU, LUFS |
| `integrated_loudness(*a, *b, ...)`, `loudness_range(*a, *b, ...)` | Several meters' audio as one programme |
| `sample_peak(meter, channel)`, `true_peak(meter, channel)` | As a fraction of full scale. Leave out the channel for the highest of all |
| `last_sample_peak(meter, channel)`, `last_true_peak(meter, channel)` | The same, for the last `add_frames` call only |
| `peak_to_db(peak)` | A peak in dBFS or dBTP |
| `for reading: readings(*meter, samples, interval_ms = 100)` | Feeds audio a step at a time, giving `.seconds`, `.momentary` and `.short_term` after each, as a level meter shows them |
| `set_channel(*meter, index, role)` | A channel's role, which sets its weight: `.LEFT`, `.CENTER`, `.LEFT_SURROUND`, `.UNUSED` for an LFE, `.DUAL_MONO`, and the BS.2051 positions |
| `change_parameters(*meter, channels, sample_rate)`, `set_max_window(*meter, ms)`, `set_max_history(*meter, ms)` | Settings for a meter in use |
| `error_text(error)`, `ebur128_version()` | |

Things worth knowing:

- **Errors** are a `Loudness_Error` returned last: branch on `.kind` (`.NONE`, `.NOT_OPEN`, `.INVALID_ARGUMENT`, `.WRONG_MODE`, `.INVALID_CHANNEL`, `.OUT_OF_MEMORY`), and print `error_text(error)`. Messages are in temporary storage or static, and never need freeing. Asking a meter for something it wasn't opened to measure is `.WRONG_MODE`, not a wrong number.
- **Units.** Loudness is in LUFS, ranges in LU, and silence is minus infinity LUFS. Peaks are linear, 1.0 at full scale, as libebur128 gives them; `peak_to_db` converts. Float input is full scale at 1.0, integer input at the type's limit.
- **Modes imply others**, as upstream defines them: every meter has `.MOMENTARY`, `.RANGE` brings `.SHORT_TERM`, and `.TRUE_PEAK` brings `.SAMPLE_PEAK`. `meter.mode` shows what a meter has.
- **Channels.** By default channels 0 to 5 are left, right, centre, unused (the LFE of 5.1), left and right surround; a 4-channel meter is left, right, left and right surround; and a 5-channel one is 5.0 in that order. Anything else needs `set_channel`. A mono file played on two speakers wants `.DUAL_MONO`, which makes it 3 dB louder.
- **Readings.** `for` over `readings` needs a plain `#import "ebur128"` (a local `using` works too). If adding audio fails, the loop ends and `meter.error` says why. `it` is plain values, so it can be kept. EBU R 128 asks for at least 10 readings a second.
- **The zero value fails clearly**, as does a closed meter: every procedure returns `.NOT_OPEN`. If libebur128 runs out of memory in `change_parameters` or `set_max_window`, its state is unusable, so the meter is closed.
- **True peak** comes from oversampling 4x below 96 kHz and 2x below 192 kHz. Upstream says the method may change between versions, so don't compare true peaks across them. A sine switched on abruptly really does overshoot between its first samples, and the meter reports that.
- **Memory.** libebur128 allocates its state with `malloc`, not `context.allocator`, and `close` frees it. Without `.HISTOGRAM`, integrated loudness and range keep every 100 ms block, so a meter left running for days grows; `.HISTOGRAM` or `set_max_history` bounds it.
- **Threads.** One meter per thread; separate meters are independent. Opening a meter writes a few constant tables that all meters share, always with the same values; a test runs four meters on four threads.
- **Logging.** libebur128 prints to stderr in one case, `.DUAL_MONO` on a channel other than a mono meter's first, which this module refuses before it gets there. This module logs nothing.

### The raw C API

It's in `Ebur128_C`, the one name it adds to a plain import. `meter.handle` passes straight to it:

```jai
out: float64;
Ebur128_C.ebur128_loudness_global(meter.handle, *out);
```

`#import "ebur128/c"` also finds these declarations. With Jacket its types are the same ones. With the official compiler they aren't, and `meter.handle` doesn't pass to them, so use `Ebur128_C`.

C's `unsigned long`, used for sample rates and durations, is `Ebur128_C.C_Ulong`: 64 bits on Linux and macOS, 32 on Windows.

### Using it at compile time

With `lib/linux-x64/libebur128.so` in place, which comes with the published archive, compile-time code can call everything here: `#run measure_loudness(...)` works, and the final program still links the static archive, with no shared library at run time. Without that file, `#run` gives a clear error, and can't silently load a system `libebur128`, which may be another version. `tools/make_shared.jai` makes the file for the host. Only linux-x64 has one. Nothing here calls back from C, so the known problem with callbacks into `#run` doesn't arise.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran: all tests and examples, locally on Jacket 0.44.0 and a source checkout of that time, and in CI on Ubuntu 22.04, on Jacket 0.45.0 too (integration run 48505388574) |
| linux-arm64 | Ran: all tests and examples in CI on Ubuntu 22.04, and locally under qemu, where the compile-time test skips itself, as there's no `.so` for arm64 |
| macos-arm64, macos-x64, windows-x64 | Ran in CI: all tests and examples, with archives built there. The compile-time test skips itself |

The archives are 30 to 70 KB each. The Linux ones were built on Ubuntu 22.04 and need nothing newer than its glibc; the `.so` was linked with Zig for a glibc 2.28 floor.

## How it was checked

Everything in `tests/` uses audio generated in the test, from the definitions in EBU's documents; nothing is downloaded and no media is committed.

- **EBU Tech 3341** (loudness meter minimum requirements): cases 1 to 6 (integrated loudness, with the gates and 5-channel weighting), 9 and 12 (short-term and momentary loudness hold steady on a signal stepping between two levels), 10 and 13 (the highest short-term and momentary loudness of a burst, wherever it falls between readings), and 15 to 19 (true peaks of sines whose samples miss their peaks), each within the document's tolerance. Cases 7 and 8 are recorded programmes, and 20 to 23 need EBU's files, so they aren't here.
- **EBU Tech 3342** (loudness range): cases 1 to 4, within 1 LU, with and without `.HISTOGRAM`. Cases 5 and 6 are recorded programmes.
- Each case also checks something wrong scoring differently: ungated averages, a 5-channel mix without the surround weighting, readings too far apart to catch a burst, sample peaks against true peaks.
- Expected values are also computed independently in the tests, from the power of the generated sines.
- Every sample format against the others, channel roles, several meters as one programme, windows and history, changing parameters, the zero value, a second `close`, every error, `#run`, and four threads at once. The test framework's leak check runs on every test.

Linked with every other binding in this repository in one program, on linux-x64: it ran and passed, with no clashing symbols. The archive defines only the 23 `ebur128_*` functions of the C API.

## Maintainers

`tools/build_libs.jai` replaces upstream's CMake: libebur128 is one C file, compiled with `compile_c` together with the copy of BSD's `<sys/queue.h>` that upstream bundles, since Windows has none. It downloads the release tarball with a pinned SHA-256, copies the header and license texts into `vendor/`, and does nothing if the archive exists, unless given `-- force`.

| Platform | Needs |
|---|---|
| Linux | `cc`, `ar` |
| macOS | Xcode Command Line Tools |
| Windows | A Visual Studio prompt (`cl`, `lib`) |

```sh
jaic tools/build_libs.jai -interp -- force     # the archive
jaic tools/generate.jai -interp                # c/module.jai, from vendor/include/ebur128.h
jaic tools/make_shared.jai -interp             # the .so for compile-time use, on Linux
```

The generator rewrites the header's `unsigned long` parameters and field as `C_Ulong`, defined per platform in the generated file, and fails if their number changes. The published archives were built by the `publish-prebuilts` workflow, the Linux ones on Ubuntu 22.04.

## License

libebur128 is under the **MIT License**, copyright (c) 2011 Jan Kokemüller, as its `COPYING` file and the first line of `ebur128.c` say. Upstream also ships two notices in `doc/license/`, both kept in [vendor/licenses/](vendor/licenses/):

| Part | License |
|---|---|
| libebur128 | MIT |
| `R128Scan.txt`: R128Scan by Chris Moeller, portions by Jan Kokemüller, which upstream credits | MIT |
| `queue.h`, BSD's list macros, bundled by upstream and compiled in on every platform | BSD-3-Clause, (c) 1991, 1993 The Regents of the University of California |

All are permissive. A program you distribute with this binding linked in should carry these notices.
