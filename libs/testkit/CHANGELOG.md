# Changes to testkit

Only what can break a program, newest first. Versions are those of the packages.

## After 0.1.0

These can make a test fail that passed, or the other way round:

- A NaN or an infinity anywhere in a signal, also outside the samples looked at, makes its frequency, amplitude and delay a NaN. **In 0.1.0, `signal_dominant_frequency` gives a made-up frequency for one,** such as 20 Hz for a tone of 1000 Hz with one infinite sample. `signal_peak` gives a NaN if there's one, and 0.1.0 passes over it.
- `is_close` and the checks built on it refuse two numbers whose difference is too large for a `float64`, unless the tolerance allows it. 0.1.0 accepts some, such as the largest `float64` and its negative with `relative = 1.5`.
- `require_close` counts `ulps` in `float32` for two `float32` values, as `expect_close` does. In 0.1.0 it counts them in `float64`, which is far stricter. Two plain numbers, as in `require_close(1.5, 1.25, ...)`, are taken as `float32` too.
- `load_npy` and `parse_npy` give an error for a shape with more values than there can be. 0.1.0 returns no values for some of them, and no error. They also read a file whose header is longer than 255 bytes, which 0.1.0 refuses.
- A folder is never a file with expected results, and `load_floats` fails for one. **In 0.1.0, on Linux, a folder or an empty name passes when the output is empty.**
- The level, peak, offset and signal-to-noise ratio of no samples, and `ns_per_item` of no items, are a NaN. In 0.1.0 they're 0, and the ratio is infinity, so that checks of nothing can pass. The ratio is also a NaN if the energy is too large for a `float64`.
- `signal_dominant_frequency` gives 0 and 0 for silence and for a constant. In 0.1.0 it gives a frequency in the range it was asked for.
- `TESTKIT_UPDATE_GOLDEN` updates if it's `1`, `yes` or `true`, and not if it's `0`, `false` or empty. Any other word fails each check of a file. **In 0.1.0, any other word updates, also `no`.** `Testkit_Golden_Mode` has `UNCLEAR` for it.
- A check of a file that passes no longer deletes `<file>.actual`, and an update deletes it only if it has what was written. An output with a NaN isn't written as an expected result, unless the tolerance has `nans_match`.
- `.npy` files whose shape isn't written as Python does, such as `(2 3)`, are refused.
