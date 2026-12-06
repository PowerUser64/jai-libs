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
