# dsp: accuracy and speed

How close `dsp` comes to the results it should give, and how fast it is. To use it, see [README.md](README.md). The tests check nearly all of the accuracy figures. Speeds are from one Linux x64 machine (Ryzen AI Max+ 395) that was also doing other work, with `-o`.

## Filters

| What | Compared with | Result |
|---|---|---|
| Butterworth, Chebyshev and Bessel designs | SciPy's `butter`, `cheby1`, `cheby2` and `bessel` with `output='sos'`, 199 designs | Coefficients within 6e-14, relative. The sections and their order are the same |
| `fir_kaiser`, `kaiser_order` | SciPy's `firwin` with a Kaiser window, and `kaiserord` | The same definitions |
| `filtfilt` | SciPy's, with its default padding | The same definition (below) |
| `Svf` | The RBJ response with the same arguments | Impulse responses within 1e-10 |
| `Svf`, its cutoff jumping anywhere between 20 Hz and 20 kHz every sample | | Stays bounded. A biquad whose coefficients jump the same way blows up |
| K-weighting by `bilinear_biquad` | BS.1770's published coefficients at 48 kHz | Within 1e-13 |
| K-weighting by `bilinear_biquad` | libebur128's integrated loudness, at 48 and 44.1 kHz | Within 3e-10 LU |

**`filtfilt`'s padding** is an odd extension (`.ODD`, or `.EVEN`, `.CONSTANT` and `.NONE`) of `3 * max(a.count, b.count)` samples. For a cascade, it's `3 * (2 * sections + 1)` less the number of first-order sections. Each pass starts from the steady state for its first sample. `pad` sets another length. As in SciPy, a signal that isn't longer than the padding is an error.

**Changing a filter while it runs.** A tone of 1 kHz goes through a peaking filter with a Q of 2, whose gain or frequency is smoothed over 20 ms. The figure is the peak that's left above 8 kHz, relative to the tone:

| Method | Peak above 8 kHz | Cost |
|---|---|---|
| `Biquad`, the knob's jump at once, not smoothed | -25 to -32 dB | One design a block, 110 ns |
| `Biquad`, smoothed, `set_coefficients` every 128 samples | -47 to -51 dB | The same |
| `Biquad`, smoothed, `process_ramped` every 128 samples | -93 dB | The same, and 5 additions a sample |
| `Svf`, smoothed, `set_cutoff` every 128 samples | -43 dB | One `set_cutoff`, 25 ns |
| `Svf`, smoothed, `set_cutoff` every sample | -87 dB | 25 ns a sample |

If you ramp, give the smoother the block's rate.

**Speed:** a `Sos_Filter` of 8 sections takes about 1.1 ns per sample and section in `float32`, and 1.3 ns in `float64`. A single `Biquad` takes about 2.3 ns per sample, which is the latency of its recursion.

## Angles and powers

`dsp` has its own `atan2` and `pow`, so that they give the same bits on every platform and in `#run`. Phases use the one. Decibels, the gains and orders of designs, HTK's mel scale and `spectrogram`'s powers use the other.

| Procedure | Largest error found |
|---|---|
| `atan2` | 0.51 units in the last place |
| `pow` | 0.53 units in the last place |

- These were measured over millions of arguments against higher precision. They aren't proved.
- They hold only while the compiler doesn't merge separate multiplications and additions into fused ones. With fused ones, versions in C were off by up to 1.93 units for `atan2`, and 168,317 for `pow` with bases near 1 and large exponents. Only `pow`'s tests have cases that would show it.
- The phase of a filter's response still depends on `sin` and `cos` from `Math`.

## Synthesis and utilities

| What | Result |
|---|---|
| Aliasing of the saw, at 5 kHz and 48 kHz | 34.5 dB less than the naive waveform's below 12 kHz, and 12.7 dB less above |
| Aliasing of the square | 41.8 dB less below 12 kHz, and 11.5 dB above |
| Aliasing of the triangle | 42.1 dB less below 12 kHz, and 10.1 dB above |
| The saw's fundamental | 0.31 dB below the ideal 2/π |
| Pink noise | -3.05 dB an octave from 94 Hz to 12 kHz, each octave within 0.14 dB of the line |
| White noise | 0.03 dB an octave |
| `Delay_Line` | Whole-sample reads are exact, and cubic reads are exact on cubic signals. The delay of linear, cubic and allpass reads at 0 Hz is right to 1e-9 samples |
| `Envelope_Follower` | Reaches 1 - 1/e after the attack time, and falls to 1/e after the release time, to 1e-12 |
| Sample formats | Every 16-bit and 24-bit value survives the way through `float32` |
| Dither | Within one step of plain rounding, with an error of mean 0 and variance 1/4 step² at every offset tried |

PolyBLEP over two samples is weakest near half the sample rate, where the aliases of the first harmonics past it land.

**RMS with `rms_window_ms`:** once settled, a sine's reading is within the ripple that the window leaves, whatever the attack and release. With a = 1 / sqrt(1 + (4π f w)²), for a frequency f and a window of w seconds, that's RMS · sqrt(1 ± a). For a sine with a peak of 0.5, whose RMS is 0.3536:

| Frequency | Window | Attack and release | Reading |
|---|---|---|---|
| 997 Hz | 50 ms | | 0.3536 ± 0.0003 |
| 100 Hz | 10 ms | | 0.340 to 0.367 |
| 997 Hz | None | 5 and 100 ms | 0.47: without a window, a fast attack reads too high |

## Transforms and features

| What | Compared with | Result |
|---|---|---|
| FFT, `float64`, sizes up to 128 | The definition | Within 1e-13 of the peak |
| FFT, `float64` | NumPy | Within 1e-12 |
| FFT, `float32` | The same | Within 1e-5 |
| Windows | SciPy | Within 1e-14 |
| `stft`, `istft` | librosa | Within 1e-12, and 1e-11 at the edges of an `istft` that isn't centred |
| `welch_psd` | SciPy | Within 1e-10 |
| Mel filterbanks | librosa | Within 1e-9 |
| `mfcc` | librosa, whose mel filterbank is in `float32` | Within 1e-4 |
| `whisper_log_mel` | Whisper's definition | Within 1e-4 |

**FFT speed,** in ns for one forward transform, the best of 30 runs. PFFFT (SSE) and pocketfft (C, `float64` only) were built with `gcc -O2`.

| Size | dsp, complex f32 | PFFFT | dsp, real f32 | PFFFT |
|---:|---:|---:|---:|---:|
| 64 | 233 | 86 | 174 | 48 |
| 256 | 961 | 322 | 535 | 141 |
| 1024 | 4662 | 1428 | 2511 | 711 |
| 4096 | 22004 | 6777 | 10910 | 3002 |
| 16384 | 88308 | 28837 | 48001 | 14094 |
| 65536 | 414896 | 149516 | 219887 | 61693 |

| Size | dsp, complex f64 | pocketfft | dsp, real f64 | pocketfft |
|---:|---:|---:|---:|---:|
| 64 | 234 | 166 | 149 | 96 |
| 256 | 938 | 823 | 543 | 462 |
| 1024 | 4370 | 3478 | 2754 | 2015 |
| 4096 | 20048 | 15825 | 10591 | 8995 |
| 16384 | 88099 | 73491 | 47003 | 44905 |
| 65536 | 427125 | 371430 | 225593 | 216620 |

The code isn't vectorized. Versions with `Extensions/SIMD` weren't faster here.

**Streams,** on one core that was busy with other work too:

| Job | Share of the core |
|---|---|
| `Partitioned_Convolver`, `float32`, a 5-second response at 48 kHz, blocks of 64 | About 12%. The costliest block takes 10.6% of its time |
| The same with a partition of 1024 and calls of 64 | One call in 16 takes 10.6% of its time. Calling with less than a partition makes such bursts |
| `Stft_Stream`, 1024 with a hop of 256 | 0.2% |

## Oversampling

Each stage's filter is designed, measured, and designed again until it attenuates by `attenuation_db`. Kaiser's formulas alone fall short by up to 10 dB on wide transitions. The tests check every image of every tone in the passband, for factors of 2 to 16, passbands of 0.5 to 0.95, and 60 to 140 dB in `float64` or 60 to 110 dB in `float32`.

| Limit of `init` | `float32` | `float64` |
|---|---|---|
| The most `attenuation_db` | 110 | 280 |

At 280 dB, a 2x stage had -281.8 dB by a separate calculation in 80 bits. Passband ripple is as small as the images. `init` takes about 1 ms with the defaults, and 160 ms with a passband of 0.999, so it isn't for the audio thread.

`Oversampler(float32)` with the defaults (100 dB, and 0.9 of half the sample rate), up and down:

| Factor | Time per input sample | Late by, in samples |
|---:|---:|---:|
| 2 | 35 ns | 65 |
| 4 | 53 ns | 71.5 |
| 8 | 81 ns | 74.25 |
| 16 | 132 ns | 75.375 |

A tanh on a tone of 7 kHz at 48 kHz leaves inharmonic energy at -23 dB without oversampling, and under -80 dB with 4x. A stage matches SciPy's `upfirdn` with the same filter to 1e-13.
