# dsp

Signal processing for audio, written in Jai: filters and their design, FFTs, convolution, spectral analysis, mel features, oscillators, delay lines, dynamics and sample formats. Use it in audio plugins and players, or to prepare audio for a speech model. Everything that works on a stream allocates only when it's set up, so it can run on an audio thread.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT: [details](#license) |
| **At run time** | Nothing but the C library. There's no C code to link |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "Math";
#import "dsp";

// Designed at compile time.
LOWPASS :: #run design_butterworth(4, cutoff = 1000, rate = 48000);

main :: () {
    // A tenth of a second of 200 Hz and 5 kHz.
    block: [4800] float32;
    for *block {
        t := it_index / 48000.0;
        it.* = cast(float32) (sin(TAU * 200 * t) + sin(TAU * 5000 * t));
    }

    // Filter it in place: now only the 200 Hz tone is left.
    filter: Sos_Filter(float32);
    init(*filter, LOWPASS);
    process(*filter, block);

    // What the filter does to each tone, in decibels: -0.00001 and -57.1.
    print("200 Hz: %\n", magnitude_db(LOWPASS, 200, 48000));
    print("5 kHz: %\n", magnitude_db(LOWPASS, 5000, 48000));
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/libs -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | Compile with `-import_dir path/to/jai-libs/libs` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=dsp&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `dsp/`, or put `dsp/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name dsp --module libs/dsp --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/dsp/libs` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## Filters

Types that take a sample type, such as `Biquad(T)`, work in `float32` and `float64`. Design is always in `float64`.

| For | Use |
|---|---|
| EQ bands and simple filters (the RBJ cookbook) | `design_rbj`, `rbj_q_from_bandwidth`, `rbj_q_from_slope` |
| Butterworth, Chebyshev I and II, and Bessel, of orders 1 to 16 | `design_butterworth`, `design_chebyshev1`, `design_chebyshev2`, `design_bessel` |
| A biquad from an analog one | `bilinear_biquad` |
| FIR by the window method | `fir_kaiser`, `fir_windowed`, `kaiser_order`, `kaiser_beta`, `kaiser_attenuation` |
| A filter's response | `response_at`, `magnitude_db`, `freqz`, `pole_radius` |
| Running a design | `Biquad` for one section, `Sos_Filter` for up to 16, `Fir_Filter` for any number of taps |
| A cutoff that moves fast | `Svf`, with `set_cutoff`, `set_q`, `set_gain_db` and `set_parameters`, as often as every sample |
| The simplest lowpass, highpass and DC removal | `One_Pole`, `Dc_Blocker` |
| A parameter without zipper noise | `Smoother`, exponential or linear over `time_ms` |
| A whole signal at once, as SciPy does it | `lfilter`, `sosfilt`, `filtfilt` |

**Changing a filter while it runs:** putting new coefficients in at once makes a click. `process_ramped` moves them in a straight line across the block:

```jai,ignore
new_design := design_butterworth(4, new_cutoff, rate = 48000);
process_ramped(*filter, input, output, new_design);
```

| Method, with the knob smoothed over 20 ms | Noise above 8 kHz | Cost |
|---|---|---|
| `Biquad`, `set_coefficients` every 128 samples | -47 to -51 dB | One design a block, 110 ns |
| `Biquad`, `process_ramped` every 128 samples | -93 dB | The same, and 5 additions a sample |
| `Svf`, `set_cutoff` every 128 samples | -43 dB | 25 ns a block |
| `Svf`, `set_cutoff` every sample | -87 dB | 25 ns a sample |

- **Large jumps:** a `Sos_Filter` whose coefficients are stepped far can reach infinity. Ramped, an order-4 Chebyshev that jumps between 20 Hz and 20 kHz every 64 samples still peaks near 300 times its input, and an order-8 one near 100,000 times. For a cutoff that sweeps the whole range, use an `Svf`.
- **Frequencies too high:** if a design fails, as at half the sample rate or above, `process_ramped` keeps a `Sos_Filter` as it was. A `Biquad` would ramp to passing the signal through, so keep the frequency given to `design_rbj` under half the rate.
- **K-weighting** for loudness (ITU-R BS.1770) is two `bilinear_biquad`s: see `tests/golden/k_weighting.jai` [in the repository](https://github.com/PowerUser64/jai-libs/blob/trunk/libs/dsp/tests/golden/k_weighting.jai).

## Spectra and features

```jai,ignore
plan := make_real_fft_plan(float32, 1024);
defer close(*plan);
fft_forward(*plan, frame, bins);   // 1024 samples to 513 bins

reverb: Partitioned_Convolver(float32);
init(*reverb, impulse_response, block_size = 256);
defer close(*reverb);
process(*reverb, input, output);   // Blocks of any size

gate: Stft_Stream(float32);
init(*gate, .{ n_fft = 1024, hop = 256 });
defer close(*gate);
process(*gate, input, output, #code {
    for *gate.bins if abs(it.*) < 0.01 it.* = .{};
});

features := whisper_log_mel(samples_16k);   // 80 bands every 10 ms
defer free_frames(*features);
```

| Area | What there is |
|---|---|
| Complex numbers | `Dsp_Complex(T)`, also as `Complex32` and `Complex64`, with operators, `conjugate`, `abs`, `abs_squared`, `phase`, `complex_exp`, `complex_from_polar` |
| FFT of any size | `Fft_Plan(T)`, `Real_Fft_Plan(T)`, `fft_forward`, `fft_inverse`, or `fft`, `ifft`, `rfft` and `irfft` in one call. `fft_good_size` and `rfft_frequencies` help |
| Windows | `make_window`, `fill_window`: Hann, Hamming, Blackman, Blackman-Harris, flat top, Kaiser, Tukey and rectangular |
| Hilbert transform | `analytic_signal`, `hilbert_transform`, `hilbert_envelope` |
| Convolution | `convolve_direct`, `convolve_fft`, and `Partitioned_Convolver(T)` for streams |
| Correlation | `cross_correlate`, `correlation_lags`, `find_lag` |
| Spectra of a whole signal | `stft`, `istft`, `spectrogram`, `welch_psd`, and `Stft(T)` for one frame at a time |
| Spectra of a stream | `Stft_Stream(T)`: change the bins with `process`, or only read them with `analyze` |
| Oversampling | `Oversampler(T)`, 2 to 16 times: `upsample`, `downsample` |
| Features | `make_mel_filterbank`, `mel_spectrogram`, `power_to_db`, `log_mel`, `mfcc`, `whisper_log_mel` |

Names and results follow NumPy, SciPy and librosa. Plans, windows and mel filterbanks can be made in `#run`.

| Type | Its output is late by |
|---|---|
| `Partitioned_Convolver` | Its block size, or nothing with `zero_latency = true`, which costs 2 more FFTs a call |
| `Stft_Stream` | `stream_latency`, which is `n_fft - 1` |
| `Oversampler` | `oversampler_latency`: 65 samples at 2x and 75.375 at 16x, with the defaults |

**On the official Jai compiler,** its own `Math` has a type called `Complex`. Code for both compilers should write `Dsp_Complex(T)`, `Complex32` or `Complex64`. `Complex(T)` works only on Jacket. The package 0.2.0 has no `Dsp_Complex` yet: there, write `Complex32` or `Complex64`.

## Synthesis and utilities

```jai,ignore
osc: Poly_Blep_Oscillator;   // float32. Poly_Blep_Oscillator(float64) for float64
init(*osc, sample_rate = 48000, frequency = 220, waveform = .SAW);
process(*osc, block);        // or tick(*osc) for one sample

line: Delay_Line;
init(*line, max_delay = 4800);
defer close(*line);
write(*line, x);
y := read_cubic(*line, 1234.5);   // or read, read_linear, read_allpass
```

| Area | What there is |
|---|---|
| Oscillators | `Poly_Blep_Oscillator(T)`: a sine, and a saw, square and triangle with less aliasing |
| Noise | `White_Noise(T)`, which gives the same samples for a seed on every platform, and `Pink_Noise(T)` |
| Delay | `Delay_Line(T)`, with whole-sample, linear, cubic and allpass reads |
| Dynamics | `Envelope_Follower(T)`, by peak or RMS |
| Sample formats | `float_to_int16`, `int16_to_float` and the same for 24 and 32 bits, `pack_int24`, `unpack_int24`, `interleave`, `deinterleave`, and dither with `Tpdf_Dither` |
| Levels | `db_to_amplitude`, `amplitude_to_db` |
| Denormals | `with_denormals_flushed`, `float_mode`, `set_float_mode` |

## Good to know

- **Memory:** `init`, `make_...` and the calls that take a whole signal allocate from `context.allocator`. `process`, `tick` and transforms on a plan don't allocate, lock or print.
- **On the audio thread** you can also redesign a filter: `design_rbj` and the IIR `design_...` procedures don't allocate. Don't call an `Oversampler`'s `init` there: it takes about 1 ms with the defaults, and 160 ms with a passband of 0.999.
- **Threads:** a plan or a convolver has scratch space, so use one per thread.
- **Denormals:** a filter that fades to silence makes numbers that are slow on x64. Wrap the audio callback in `with_denormals_flushed`. It needs compiled code: it doesn't work in `#run` or with `-interp`.
- **Impossible requests:** an `Oversampler`'s `init` returns an error. **An `Stft_Stream`'s stops the program with an assertion,** if its window and hop can't give the input back. For `analyze` alone, `init(*s, options, analysis_only = true)` takes any window, and any hop up to `n_fft`.

## Accuracy and speed

[ACCURACY.md](ACCURACY.md) has all the figures. In short:

| What | Result |
|---|---|
| Filter designs | Within 6e-14 of SciPy's coefficients |
| FFT | Within 1e-12 of NumPy in `float64`, and 1e-5 in `float32` |
| FFT speed | 2.7 to 3.8 times the time of PFFFT in `float32`, and 1.0 to 1.6 times that of pocketfft in `float64`. The code isn't vectorized |
| A `Sos_Filter` | About 1.1 ns per sample and section |
| A 5-second reverb at 48 kHz, in blocks of 64 | About 12% of one core |

## Examples

Run them from this folder, such as `jaic examples/eq.jai -import_dir .. -exe .build/eq && .build/eq`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | The smallest program |
| [eq](examples/eq.jai) | A three-band equalizer, measured against its design |
| [filter_response](examples/filter_response.jai) | Four kinds of filter, as a table and a plot in text |
| [compressor](examples/compressor.jai) | A compressor with a soft knee |
| [oversampled_drive](examples/oversampled_drive.jai) | Distortion with and without aliasing |
| [delay](examples/delay.jai) | A modulated echo |
| [tone](examples/tone.jai) | Oscillators and dither, written to `.build/tone.wav` |
| [spectrum](examples/spectrum.jai) | The frequencies and power of two tones in noise |
| [spectral_gate](examples/spectral_gate.jai) | Noise reduction on a stream |
| [convolve_reverb_ir](examples/convolve_reverb_ir.jai) | A two-second reverb by convolution |
| [analytic_envelope](examples/analytic_envelope.jai) | An envelope, and the delay between two copies of a signal |
| [log_mel](examples/log_mel.jai) | Whisper's log-mel spectrogram, and MFCCs |

## Testing

The tests compare with SciPy, NumPy and librosa, and with exact formulas. They and the examples pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) says how to change the library and make the expected values again. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

This library is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE). Its filter design was written anew from SciPy's source, which is under the BSD-3-Clause license. [NOTICE](NOTICE) has that license and credits the papers and projects behind the other algorithms. No code comes from GPL or LGPL projects.
