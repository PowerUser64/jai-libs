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

## FFTs, spectra and features

Files `complex.jai`, `fft.jai`, `window.jai`, `hilbert.jai`, `convolve.jai`, `correlate.jai`, `spectral.jai` and
`features.jai`. Conventions are NumPy's, SciPy's and librosa's, and the tests check against them.
Examples: `examples/spectrum.jai` (windowed FFT and Welch), `examples/convolve_reverb_ir.jai` (partitioned
convolution of a two-second response), `examples/log_mel.jai` (Whisper's log-mel and MFCCs) and
`examples/analytic_envelope.jai` (Hilbert envelope and lag finding), built as in the quick start.

```jai
#import "dsp";
plan := make_real_fft_plan(float32, 1024); defer close(*plan);   // twiddles and scratch allocated here
fft_forward(*plan, frame, bins);       // 1024 reals -> 513 bins (numpy.fft.rfft layout), no allocation

reverb: Partitioned_Convolver(float32); init(*reverb, impulse_response, block_size = 256); defer close(*reverb);
process(*reverb, input, output);       // any block size; output is the convolution 256 samples late

features := whisper_log_mel(samples_16k); defer free_frames(*features);   // 80 bands every 10 ms, as Whisper
```

| Area | What there is |
|---|---|
| Complex numbers | `Complex(T)` with operators, `conjugate`, `abs`, `abs_squared`, `phase`, `complex_exp`, `complex_from_polar`; aliases `Complex32`, `Complex64` |
| FFT | `Fft_Plan(T)` (complex) and `Real_Fft_Plan(T)`, float32 or float64, any size from 1: radix 4, 2, 3, 5 and a general odd radix up to 31 (Stockham, no bit reversal), Bluestein's algorithm beyond; `fft_forward`, `fft_inverse` (in place or not), `Fft_Norm` `.BACKWARD`/`.ORTHO`/`.FORWARD`; one-shot `fft`, `ifft`, `rfft`, `irfft`; `fft_good_size`, `rfft_frequencies` |
| Windows | `make_window`, `fill_window`: `Dsp_Window` `.RECTANGULAR`, `.HANN`, `.HAMMING`, `.BLACKMAN`, `.BLACKMAN_HARRIS`, `.FLAT_TOP`, `.KAISER` (β), `.TUKEY` (α); periodic or symmetric, as `scipy.signal.get_window` |
| Hilbert | `analytic_signal` (planned, or one-shot as `scipy.signal.hilbert`), `hilbert_transform`, `hilbert_envelope` |
| Convolution | `convolve_direct`, `convolve_fft` with `Dsp_Convolve_Mode` `.FULL`/`.SAME`/`.VALID`; `Partitioned_Convolver(T)`: uniformly partitioned overlap-save with a frequency-domain delay line, latency = block size |
| Correlation | `cross_correlate` (`scipy.signal.correlate`), `correlation_lags`, `find_lag` (integer and parabola-refined lag) |
| Spectral | `stft`, `istft` (librosa's framing, centring, `Dsp_Stft_Padding` `.ZEROS`/`.REFLECT`, window-square normalization), `Stft(T)` for one frame at a time, `spectrogram`, `welch_psd` (`scipy.signal.welch`: detrend, density or spectrum), `check_cola`, `check_nola`; results are `Dsp_Frames(E)`, one row per frame |
| Features | `Mel_Filterbank(T)` from `make_mel_filterbank` (Slaney or HTK scale, Slaney or no norm, as `librosa.filters.mel`), `apply_mel_filterbank`, `hz_to_mel`, `mel_to_hz`, `mel_spectrogram`, `power_to_db`, `log_mel`, `mfcc` (orthonormal DCT-II, lifter), `mfcc_from_log_mel`, `whisper_log_mel` |

**Real time.** `make_*` and `init` allocate from `context.allocator`; transforms on a plan, `analytic_signal` on a
plan, `Partitioned_Convolver`'s `process`, `Stft`'s `transform_frame`/`inverse_frame` and `apply_mel_filterbank`
allocate nothing and take no locks. A plan or convolver has scratch space, so use one per thread. The one-shot
procedures (`fft`, `convolve_fft`, `stft`, `welch_psd`, `mfcc`, ...) allocate their results, and say so.

**Compile time.** Plans, windows and mel filterbanks can be made in `#run` and kept as constants
(`BANK :: #run make_mel_filterbank(float32, 16000, 400, 80);`); the tests do so.

**`Complex` and `Math`.** The stdlib's `Math` exports a `Complex` too (a `Vector2`). In a file that imports `Math`
before `dsp`, plain `Complex` means Math's: write `Complex32`/`Complex64`, or `dsp.Complex(T)`, or import `dsp` first.

**Accuracy** (checked by the tests): float64 transforms match an O(n²) DFT to 1e-13 of the peak for every size up to
128 and NumPy to 1e-12; float32 to 1e-5. Windows match SciPy to 1e-14, STFT/ISTFT librosa to 1e-12 (1e-11 at the edges of an uncentred ISTFT, where the window-square sum is near 1e-4), Welch SciPy to
1e-10, mel filterbanks librosa to 1e-9, MFCCs librosa to 1e-4 (librosa's own mel bank is float32), Whisper's log-mel
to 1e-4.

**Speed.** Measured on one core of an x86-64 machine shared with other jobs (best of 30 runs, `-o`, ns per forward
transform), against C PFFFT (SSE) and pocketfft (C, float64 only) built with `gcc -O2`:

| n | dsp complex f32 | PFFFT complex f32 | dsp real f32 | PFFFT real f32 | dsp complex f64 | pocketfft complex f64 | dsp real f64 | pocketfft real f64 |
|---|---|---|---|---|---|---|---|---|
| 64 | 233 | 86 | 174 | 48 | 234 | 166 | 149 | 96 |
| 256 | 961 | 322 | 535 | 141 | 938 | 823 | 543 | 462 |
| 1024 | 4662 | 1428 | 2511 | 711 | 4370 | 3478 | 2754 | 2015 |
| 4096 | 22004 | 6777 | 10910 | 3002 | 20048 | 15825 | 10591 | 8995 |
| 16384 | 88308 | 28837 | 48001 | 14094 | 88099 | 73491 | 47003 | 44905 |
| 65536 | 414896 | 149516 | 219887 | 61693 | 427125 | 371430 | 225593 | 216620 |

The transforms are scalar code. Vectorizing them with `Extensions/SIMD` (interleaved complex in `f32x4`/`f64x2`, and
split real/imaginary loops for LLVM's vectorizer) didn't run faster here, so the library keeps the scalar path. float64
is 1.0 to 1.4 times pocketfft's time; float32 is 2.7 to 3.6 times PFFFT's, short of the 2x the design aimed for. `tools/bench/` has both benchmarks.

### Regenerating the golden data

`tests/golden/fft_spectral.txt` comes from `tools/oracle/fft_spectral.py` (NumPy, SciPy, librosa). Maintainers only:

```sh
uv venv /path/to/scratch/venv
VIRTUAL_ENV=/path/to/scratch/venv uv pip install numpy scipy librosa
/path/to/scratch/venv/bin/python -I tools/oracle/fft_spectral.py tests/golden/fft_spectral.txt
```

The committed file was made with NumPy 2.5, SciPy 1.18 and librosa 1.0.

## License

MIT, as the rest of this repository. Algorithms come from papers and permissively licensed references, credited in
NOTICE. Nothing is taken from GPL or LGPL code.
