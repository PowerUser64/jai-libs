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
| Spectral | `stft`, `istft` (librosa's framing, centring, `Dsp_Padding` `.ZEROS`/`.REFLECT`, window-square normalization), `Stft(T)` for one frame at a time, `spectrogram`, `welch_psd` (`scipy.signal.welch`: detrend, density or spectrum), `check_cola`, `check_nola`; results are `Dsp_Frames(E)`, one row per frame |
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
