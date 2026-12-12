# testkit

Shared helpers for this repository's tests, in pure Jai. It builds on the stdlib's `Extensions/Testing` and is used
beside it: `expect`, `skip`, `run`, snapshots and `@bench` stay as they are, and testkit adds what the tests here kept
writing for themselves.

```jai
#import "Basic";
#import "Extensions/Testing";
#import "testkit";

resampling_keeps_the_pitch :: (t: *Test) {
    dir := test_dir(t);                                  // first: see "Test folders" below
    out := resample_something(tprint("%/in.wav", dir));
    expect_close(signal_dominant_frequency(out, 48000), 1000, .{ absolute = 0.01 });
    expect_all_close(out, reference, .{ absolute = 1.0e-6, relative = 1.0e-5 });
    expect_golden_floats("golden/out.f32", out, .{ ulps = 4 });
} @test
```

To use it from a library's tests, add `../../libs` to `import-path` in that library's `jacket.toml` (bindings and ports
already have `..`), and `libs/testkit/**` to the paths of its workflow, so a change here retests it.

## What's in it

**Approximate comparison** (`approx.jai`). `Testkit_Tolerance` has `absolute`, `relative` (of `want`; added to
`absolute`, as NumPy's `allclose`) and `ulps` (counted in the element type), plus `nans_match`. Exact equality always
passes, so equal infinities match; NaN matches nothing unless `nans_match`. `expect_close` and `require_close` check one
float; `expect_all_close` and `require_all_close` check slices, and a failure says how many elements were beyond
tolerance, and the worst one's index, values, absolute and relative error and ULPs. `compare_close` returns the same
facts as a `Testkit_Closeness` without reporting; `ulp_distance` and `is_close` are the pieces. `max_or_nan` and
`min_or_nan` are for `worst = max_or_nan(worst, error)`: with `max`, a NaN in the middle is lost, and the check passes.

**Golden files** (`golden.jai`). `expect_golden_text` (line endings ignored, line diff on failure),
`expect_golden_bytes`, and `expect_golden_floats` (raw little-endian float32 or float64, as NumPy's `tofile` writes,
compared under a tolerance). Relative paths are relative to the test file. A missing or different golden fails and
leaves the output in `<golden>.actual` beside it. A maintainer regenerates with `TESTKIT_UPDATE_GOLDEN=1 jacket test`,
which rewrites only goldens that fail (float goldens still within tolerance are left alone). When `CI` is set too, the
update is refused and the check fails, so CI never accepts its own output. The `check_golden_*` procedures do the same
without reporting, for tests of your own.

**Oracle data** (`files.jai`). `load_floats` / `save_floats` for raw float files, and `load_npy` / `parse_npy` for
NumPy `.npy` files (versions 1 to 3, little-endian `<f4` or `<f8`, C order), converted to the type asked for. So a
maintainer-only Python script can `numpy.save` its results and the tests read them with no Python.

**Test folders** (`files.jai`). Jacket 0.44.0 and 0.45.0 make the name `temp_dir(t)` returns in temporary storage and then
resets it before the test runs, so the name is overwritten by the test's first `tprint`. `test_dir(t)` copies the name
out once, and later calls (and `temp_dir(t)` itself) return the copy; `test_path(t, name)` joins a name to it. Call
either first in the test; if something already overwrote the name, the test fails and says so, rather than writing
into a garbage path.

**Skips** (`files.jai`). `skip_unless_exists(t, path, what, how_to_get)`, `skip_unless_model`, `skip_unless_archive`
and `value := env_or_skip(t, "VARIABLE", what)` skip the rest of the test with one standard message,
`needs <what> at <path>, which isn't there; <how to get it>`, built by `missing_message`. `env_or(name, fallback)`
reads a folder override such as `SHERPA_ONNX_MODELS`.

**Signal measurements** (`signal.jai`), for audio tests, on slices of any number type:

| | |
|---|---|
| `signal_dominant_frequency(x, rate, low, high)` | the strongest tone and its amplitude: every DFT bin evaluated directly (Goertzel) on a Hann-windowed, mean-removed signal, then refined to the spectral peak by golden-section search; well under 0.01 Hz for a steady tone |
| `signal_zero_crossing_frequency(x, rate)` | from upward zero crossings placed by linear interpolation |
| `signal_rms`, `signal_peak`, `signal_rms_db`, `signal_peak_db`, `level_db` | levels, in dB relative to 1 |
| `signal_dc_offset` | the mean |
| `signal_delay(reference, delayed, max_lag)` | the lag by cross-correlation, refined to a fraction of a sample, and the normalized correlation |
| `signal_snr_db(got, reference)` | reference energy over the energy of the difference |
| `float_census`, `expect_all_finite`, `expect_no_denormals` | NaNs, infinities and denormals, by their bits |
| `signal_sine`, `signal_channel` | a test tone; one channel of interleaved audio |

A NaN in a signal makes each measurement of it a NaN (of a delay, `fractional` and `correlation`), so that no check of one passes.

These are written from their definitions, in float64, with no FFT and no code from `libs/dsp`, so **the tests of
`libs/dsp` can use them as an independent oracle**. They favour clarity over speed: the dominant frequency costs
samples times bins (it uses the middle 8192 samples of a longer signal), the delay samples times lags.

**Timing** (`timing.jai`). `time_runs(n, proc, data)` gives the minimum, median and maximum of n runs in nanoseconds;
`ns_per_item` divides. For a test that compares timings itself; `jacket bench` and `@bench` remain the way to report
benchmarks.

Names: types start with `Testkit_`, signal measurements with `signal_`, so testkit imports plainly beside `Math`, dsp
and the bindings.

## Used by

- `bindings/soxr/tests`: `signal_zero_crossing_frequency`, `signal_rms`, `signal_peak` and `level_db` replace the
  tests' own copies.
- `bindings/taglib/tests`: `test_dir` replaces the `copy_string(temp_dir(t))` workaround.

Other tests with their own copies of these helpers (soloud, sherpa-onnx, faust, git2, ebur128, ffmpeg, onnxruntime,
audio-plugin) can move over later.

## Tests

`jacket test` here: closed-form values for every helper (ULPs worked out from IEEE 754 bits, a sine's RMS, a pure
delay, a known error energy), each mode of each golden check including a mismatched golden and an update refused in
CI, `.npy` files built byte by byte from NumPy's format description, and committed goldens made by hand. Every helper
has a mutation that the tests catch: a golden check that passes a mismatch, an update allowed in CI, a tolerance
measured against `got`, a missed length difference, an unrefined frequency, a lost delay fraction, zero counted as a
denormal, the folder name not copied.

## License

MIT, as the rest of this repository. Written here; nothing is taken from other code.
