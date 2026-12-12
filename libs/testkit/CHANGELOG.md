# Changes to testkit

Only what can break a program, newest first. Versions are those of the packages.

## After 0.1.0

These can make a test fail that passed, or the other way round:

- A NaN or an infinity in a signal makes its frequency, amplitude and delay a NaN. **In 0.1.0, `signal_dominant_frequency` gives a made-up frequency for one,** such as 20 Hz for a tone of 1000 Hz with one infinite sample. `signal_peak` gives a NaN if there's one, and 0.1.0 passes over it.
- `is_close` and the checks built on it refuse two numbers whose difference is too large for a `float64`, unless the tolerance allows it. 0.1.0 accepts some, such as the largest `float64` and its negative with `relative = 1.5`.
- `require_close` counts `ulps` in `float32` for two `float32` values, as `expect_close` does. In 0.1.0 it counts them in `float64`, which is far stricter. Two plain numbers, as in `require_close(1.5, 1.25, ...)`, are taken as `float32` too.
- `load_npy` and `parse_npy` give an error for a shape with more values than there can be. 0.1.0 returns no values for some of them, and no error. They also read a file whose header is longer than 255 bytes, which 0.1.0 refuses.
