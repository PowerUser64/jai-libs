# dsp

Signal processing in pure Jai: FFTs, windows, filter design and streaming filters, convolution, spectral analysis and
features, oscillators, delay lines and sample-format conversion. It needs no C library, so it builds anywhere Jacket
does, with only a linker.

**Status: being written.** This folder is the skeleton; each area is added on its own branch and listed here once it
is merged and has passed CI on all five platforms.

## Quick start

```sh
jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello
```

## Filters

`filter_design.jai`, `filter.jai` and `smooth.jai`. Design is in float64 and works in `#run`; streaming filters run in
float32 or float64 and never allocate.

```jai
#import "dsp";
LOWPASS :: #run design_butterworth(4, cutoff = 1000, rate = 48000);   // A Sos: sections by value, a constant
f: Sos_Filter(float32);
init(*f, LOWPASS);
process(*f, block);                                                   // In place, or process(*f, input, output)

bell := design_rbj(.PEAKING, 2500, 48000, q = 1.4, gain_db = -6);   // One Biquad_Coefficients
s: Svf;  init(*s, .LOWPASS, 800, 48000, q = 4);  set_cutoff(*s, 1200); // Modulate every sample if you like
g: Smoother;  init(*g, time_ms = 20, rate = 48000);  set_target(*g, 0.5);  apply(*g, block);
```

| What | Procedures and types |
|---|---|
| RBJ cookbook biquads: lowpass, highpass, bandpass, notch, allpass, peaking, low and high shelf | `design_rbj`, `rbj_q_from_bandwidth`, `rbj_q_from_slope` |
| Butterworth, Chebyshev I and II, Bessel: lowpass, highpass, bandpass, bandstop, orders 1 to 16 | `design_butterworth`, `design_chebyshev1`, `design_chebyshev2`, `design_bessel` (norm `.PHASE`, `.DELAY`, `.MAGNITUDE`) |
| An analog biquad through the bilinear transform, with prewarping | `bilinear_biquad` |
| FIR by the window method | `fir_kaiser`, `fir_windowed` (any window), `kaiser_order`, `kaiser_beta`, `kaiser_attenuation` |
| Response | `response_at`, `magnitude_db`, `freqz` (SciPy's grid), `pole_radius` |
| Streaming | `Biquad` (transposed direct form II), `Sos_Filter` (up to 16 sections, inline), `Svf` (trapezoidal state-variable, every kind, cutoff modulatable per sample), `One_Pole` (trapezoidal lowpass or highpass), `Dc_Blocker` |
| Smoothing | `Smoother` (`.EXPONENTIAL`, a one-pole with time constant `time_ms`; `.LINEAR`, a ramp of exactly `time_ms`); targets take effect at the next sample |
| Offline, as SciPy | `lfilter`, `sosfilt`, `filtfilt` (for `b, a` and for a `Sos`) |

- **Matches SciPy.** The IIR designs follow SciPy's route (prototype zeros, poles and gain; frequency transform;
  bilinear transform with prewarping; `zpk2sos` pairing), and give the same sections as `butter`, `cheby1`, `cheby2`
  and `bessel` with `output='sos', fs=rate`: over 199 designs in the tests, the largest relative coefficient error is
  6e-14. `fir_kaiser` is `firwin(..., window=('kaiser', beta))`, `kaiser_order` is `kaiserord`.
- **filtfilt** follows SciPy's default padding: an odd extension (`.ODD`; also `.EVEN`, `.CONSTANT`, `.NONE`) of
  `3 * max(a.count, b.count)` samples, or for a cascade `3 * (2 * sections + 1)` less the number of first-order
  sections, and each pass starts from the steady state for its first sample (`lfilter_zi`, `sosfilt_zi`). `pad`
  overrides the length; a signal no longer than the padding is an error, as in SciPy.
- The `Svf` gives exactly the RBJ response with the same arguments (the tests check impulse responses to 1e-10), and
  stays bounded when its cutoff jumps anywhere between 20 Hz and 20 kHz every sample, where a direct-form biquad
  whose coefficients jump the same way blows up.
- K-weighting (ITU-R BS.1770) is two `bilinear_biquad`s: see `tests/golden/k_weighting.jai`. It matches BS.1770's
  published 48 kHz coefficients to 1e-13, and libebur128's integrated loudness of a test signal to 3e-10 LU at
  48 and 44.1 kHz (`tools/check_ebur128.jai`, run in CI).
- Throughput (`jacket bench`, linux-x64, Ryzen AI Max+ 395 shared with other jobs): a `Sos_Filter` of 8 sections takes about 1.1 ns per
  sample per section in float32 and 1.3 in float64; a lone `Biquad` about 2.3 ns per sample, which is the latency of
  its recursion.
- Denormals: filters decaying towards silence produce them, and on x64 they're slow. Flush them to zero around the
  audio callback.

Golden data in `tests/golden/filters.jai` comes from `tools/oracle/filters.py` (SciPy; maintainer-only, needs
`uv venv` and `uv pip install scipy numpy`). Examples: `examples/eq.jai` (a three-band EQ, measured against its
design) and `examples/filter_response.jai` (four filter families as a table and a text plot).

## Design

- One module, `#import "dsp"`, with one file per area. Every exported name is safe to import plainly beside the
  stdlib's `Math` and `Extensions/SIMD` and the other libraries here: types are distinctive (`Fft_Plan`, `Biquad`),
  enums and errors start with `Dsp_`, and free procedures carry a domain word (`fft_forward`, `design_butterworth`).
- Polymorphic over `float32` and `float64`. Filter design is done in `float64`.
- Real-time contract: `init`, `make_*` and one-shot helpers allocate from `context.allocator` and say so; `process` and
  `tick` never allocate, lock or print.
- Tests check closed-form results, and golden data generated once by a maintainer-only Python script (SciPy, NumPy,
  librosa) under `tools/oracle/`. Consumers and CI never need Python.

## Synthesis and utilities

Files `oscillator.jai`, `noise.jai`, `delay.jai`, `dynamics.jai`, `convert.jai`, `levels.jai` and `float_mode.jai`.
Every `tick` and `process` here is allocation-free; only `init` on a [Delay_Line] allocates (from `context.allocator`,
freed by `close`).

```jai,ignore
osc: Poly_Blep_Oscillator;                      // float32 samples; Poly_Blep_Oscillator(float64) for float64
init(*osc, sample_rate = 48000, frequency = 220, waveform = .SAW);
process(*osc, block);                           // or tick(*osc) per sample; set_frequency lands on the next sample

line: Delay_Line; init(*line, max_delay = 4800); defer close(*line);
write(*line, x);  y := read_cubic(*line, 1234.5);   // read, read_linear, read_cubic, read_allpass

dither: Tpdf_Dither; init(*dither, seed = 1);
float_to_int16_dithered(samples, pcm, *dither);
```

| Area | What |
|---|---|
| Oscillators | `Poly_Blep_Oscillator(T)`: sine, and saw, square (with pulse width) and triangle band-limited by PolyBLEP / PolyBLAMP. Phase in `float64`, `reset(*osc, phase)`, frequency changes on their sample. |
| Noise | `White_Noise(T)` (SplitMix64, seedable, the same samples on every platform), `Pink_Noise(T)` (Kellett's filter). |
| Delay | `Delay_Line(T)`: whole-sample, linear, cubic (3rd-order Lagrange) and first-order allpass reads, any delay per sample. |
| Dynamics | `Envelope_Follower(T)`: `.PEAK` or `.RMS`, attack and release time constants. |
| Formats | `interleave`, `deinterleave`; `float_to_int16/24/32`, `int16/24/32_to_float` (scale 2^(bits-1), rounding, clipping, NaN to 0); `pack_int24`/`unpack_int24`; `Tpdf_Dither` and `float_to_int16_dithered`, `float_to_int24_dithered`. |
| Levels | `db_to_amplitude`, `amplitude_to_db`, for `float32` or `float64`. |
| Denormals | `float_mode`, `set_float_mode`, `FLUSH_TO_ZERO_FLAGS` (FTZ+DAZ on x64, FZ on arm64), `with_denormals_flushed(#code {...})`. LLVM intrinsics: compiled code only, not `#run` or `-interp`. |

`libs/audio-plugin` imports dsp and re-exports the decibel helpers and the floating-point mode, which used to live
there, so plugin code is unchanged.

Measured, in `tests/` (each check has a mutation it catches):

- PolyBLEP's alias power against the naive waveform, at 5 kHz and 48 kHz with a plain 960-point DFT: saw 12.7 dB less
  above Nyquist/2 (12 kHz) and 34.5 dB less below it; square 11.5 and 41.8 dB; triangle 10.1 and 42.1 dB. Two-sample
  PolyBLEP is weakest exactly where the aliases of harmonics just past Nyquist land, near Nyquist, so the reduction
  above Nyquist/2 is smaller than the 20 dB the survey guessed. The saw's fundamental is 0.31 dB below the ideal 2/π.
  `tools/oracle/poly_blep_aliasing.py` (Python, no packages) repeats the saw's figure independently.
- Pink noise: -3.05 dB an octave from 94 Hz to 12 kHz (Hann-windowed DFT power averaged over 100 segments), each octave
  within 0.14 dB of the fitted line; white noise 0.03 dB an octave.
- Delay: whole-sample delays exact; cubic exact on cubic signals; DC group delay of linear, cubic and allpass reads
  equal to the delay asked for within 1e-9 samples; cubic at a half sample linear in phase at 10 kHz.
- Followers: a step reaches 1 - 1/e after the attack time and falls to 1/e after the release time, to 1e-12.
- Formats: every int16 and every int24 round trip through `float32` unchanged; TPDF dither within one step of plain
  rounding, error mean 0 and variance 1/4 step² at every DC offset tried.

Examples: `examples/tone.jai` writes `.build/tone.wav` (16-bit stereo, dithered, read back with the stdlib's
`Wav_File`); `examples/delay.jai` prints a modulated feedback echo's decay.

## License

MIT, as the rest of this repository. Algorithms come from papers and permissively licensed references, credited in
NOTICE. Nothing is taken from GPL or LGPL code.
