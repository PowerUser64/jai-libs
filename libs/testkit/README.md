# testkit

Helpers for tests that compare numbers, files and audio, used beside Jacket's `Extensions/Testing`. This repository's own tests are written with it. Use it for tolerances that report the worst value, files with expected results, data from NumPy, and measurements of signals. Names can still change: [CHANGELOG.md](CHANGELOG.md) has each change that can break a program.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT: [details](#license) |
| **At run time** | Nothing but the C library. There's no C code to link |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai,ignore
#import "Basic";
#import "Extensions/Testing";
#import "testkit";

resampling_keeps_the_pitch :: (t: *Test) {
    dir := test_dir(t);   // First: see "Good to know".
    out := resample_something(tprint("%/in.wav", dir));
    frequency := signal_dominant_frequency(out, 48000);
    expect_close(frequency, 1000, .{ absolute = 0.01 });
    expect_all_close(out, reference, .{ absolute = 1.0e-6, relative = 1.0e-5 });
    expect_golden_floats("golden/out.f32", out, .{ ulps = 4 });
} @test
```

Run it with `jacket test`.

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | Compile with `-import_dir path/to/jai-libs/libs` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=testkit&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `testkit/`, or put `testkit/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name testkit --module libs/testkit --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/testkit/libs` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

Each file documents what's in it.

| For | File | Calls |
|---|---|---|
| Numbers that are nearly equal | [approx.jai](approx.jai) | `expect_close`, `expect_all_close`, and `require_...`, which end the test. `compare_close`, `is_close` and `ulp_distance` report nothing |
| The worst of many errors | [approx.jai](approx.jai) | `max_or_nan`, `min_or_nan`: `worst = max_or_nan(worst, error)` |
| Files with expected results | [golden.jai](golden.jai) | `expect_golden_text`, `expect_golden_bytes`, `expect_golden_floats`, and `check_golden_...`, which report nothing |
| Data from other programs | [files.jai](files.jai) | `load_floats`, `save_floats`, and `load_npy`, `parse_npy` for NumPy's files |
| A folder for the test | [files.jai](files.jai) | `test_dir`, `test_path` |
| Skipping without a file or variable | [files.jai](files.jai) | `skip_unless_exists`, `env_or_skip`, `env_or`. `skip_unless_model` and `skip_unless_archive` are for this repository's own tests: they say "the model" and "the archive", as its libraries have them |
| Timing | [timing.jai](timing.jai) | `time_runs`, `ns_per_item` |

| Measuring a signal, in [signal.jai](signal.jai) | What it gives |
|---|---|
| `signal_dominant_frequency(x, rate, low, high)` | The strongest tone and its amplitude: see [how exact](#good-to-know) |
| `signal_zero_crossing_frequency(x, rate)` | The frequency, from where it crosses zero |
| `signal_rms`, `signal_peak`, `signal_rms_db`, `signal_peak_db`, `level_db`, `signal_dc_offset` | Levels, in decibels relative to 1, and the mean |
| `signal_delay(reference, delayed, max_lag)` | The delay, to a fraction of a sample, and how alike they are |
| `signal_snr_db(got, reference)` | The reference's energy over the error's |
| `float_census`, `expect_all_finite`, `expect_no_denormals` | NaNs, infinities and denormals |
| `signal_sine`, `signal_channel` | A test tone, and one channel of interleaved audio |

`Testkit_Tolerance` has these, and the first two are added, as NumPy's `allclose` does:

| Field | Allows |
|---|---|
| `absolute` | A difference |
| `relative` | A difference, as a part of the expected value |
| `ulps` | So many steps of the number's own type |
| `nans_match` | A NaN where a NaN is expected. Otherwise a NaN matches nothing |

## Good to know

- **NaNs:** use `max_or_nan`, not `max`, to keep the worst error. `max` can lose a NaN, and then the check passes. The package 0.1.0 doesn't have `max_or_nan` and `min_or_nan` yet. A NaN anywhere in a signal makes each measurement of it a NaN. `samples` of a delay is a whole number and can't be one, so check `correlation` too.
- **How exact a frequency is:** `signal_dominant_frequency` was less than 0.01 Hz off for each of 856 steady tones with more than 20 periods in the samples looked at, the middle 8192 by default, and as far below half the sample rate. With fewer periods it gets worse. In a check with tones of all kinds, 158 of 620 were more than 0.01 Hz or 1 % of the amplitude off: 20 Hz in 1024 samples at 48 kHz, which isn't half a period, gave 23.4.
- **Check the amplitude too.** If there's no tone in the range that you give, the frequency is that of whatever is strongest there. Silence gives 0 for both.
- **Plain numbers:** in `expect_close(16777217, 16777216, .{})` both are taken as `float32`, where they're equal. Give one a type, as in `cast(float64) 16777217`. It's the same for `is_close` and `require_close`, and for named constants.
- **Infinities:** one is close only to the same one. In a signal it makes the level infinite, and the frequency, amplitude and delay a NaN. The package 0.1.0 gives a made-up frequency instead.
- **Nothing to compare:** two slices without elements are close, and `expect_all_finite` and `expect_no_denormals` pass without elements. If there must be some, check the count too. The level, offset and signal-to-noise ratio of no samples is a NaN, which fails `expect_close`, `expect_near` and `assert_that`. Slices of different lengths always fail.
- **A delay** means nothing if its `correlation` is low or a NaN. With silence it's 0. Check both.
- **Call `test_dir(t)` first in a test.** Jacket 0.44.0 and 0.45.0 give the name of the test's folder in temporary storage that the first `tprint` overwrites. If that has happened, the test fails and says so.
- **Expected results that differ** fail the test and leave the output beside the file, as `<file>.actual`. **A file of yours with that name is overwritten then.** It stays when the check passes. `TESTKIT_UPDATE_GOLDEN=1 jacket test` replaces the expected results that fail, and deletes `<file>.actual` if it has just what was written. `yes` and `true` do the same. `0`, `false` or nothing only checks, and any other word fails every such check. **Look at what changed before you keep it.** When `CI` is set too, that's refused.
- **Speed:** the measurements are simple, not fast. Finding a frequency takes the samples times the bins, over at most 8192 samples.

## Testing

The tests compare the helpers with values worked out by hand, and make every check fail a test and say why, with NaNs, infinities, and arrays that are empty or of different lengths. They pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) has more.

## License

This library is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE). Nothing is taken from other code.
