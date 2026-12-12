# staffpad-timestretch: agreement with Audacity

How close this port is to Audacity's C++, where it does something else on purpose, and how fast it is. To use it, see [README.md](README.md). It's ported from Audacity 3.7.9, tag `Audacity-3.7.9`, commit `86d74c770974b25188ca2f23bcce47c1181bd08a`.

## How it works

It's a phase vocoder with locked phases. Each step is windowed with a Hann window and transformed. Peaks of the spectrum advance by the phase that their frequency predicts, and the bins around a peak keep their phase relative to it. Factors that aren't whole numbers come from whole steps whose rounding adds up. To shift the pitch, the input is resampled by a 6-point Lagrange interpolator, and stretched to make up for it. Formant preservation weights the bins by a cepstral envelope.

Upstream also behaves like this, and so does the port:

- Input that isn't stretched gets a gain of 16/17, about -0.5 dB. Only `Time_And_Pitch` shows it, as `Stretcher` copies at a ratio of 1.
- The stereo channels hold a steady phase to each other, but not always the input's.
- `process_pitch_shift` writes behind the read position while it starts up, and that audio comes back when the buffer wraps. So the output buffer has exactly upstream's size.

## The comparison

Audacity's C++ was built by itself on Linux x64, with GCC 16 and glibc 2.44, and compared in 60 cases: tones, chirps, impulses, noise, chords, voices, stereo, silence, inputs shorter than a window, ratios of 0.1 to 16, pitches of 0.5 to 2, five window sizes, blocks of 64 to 1024, `reset`, factors that change on the way, and `processPitchShift`.

| The C++ with | Result |
|---|---|
| This port's `sin`, `cos`, `atan2` and `exp2` | **Bit-identical in all 60 cases** |
| glibc's | The differences below, which come from how glibc rounds those functions |

The port itself gives the same bits on x64, on ARM64, and in the interpreter.

Upstream differs between its own builds in the same way. The second table compares it with its own code for MSVC, built on Linux. Both have the worst case for each signal, against a full scale of 1. The error of the spectrum ignores phases. The output's RMS stays within 0.143%.

**This port and upstream:**

| Signal | Cases | Largest difference | RMS of it | Error of the spectrum |
|---|---:|---:|---:|---:|
| Sine, 220 Hz | 1 | 8.3e-07 | 2.4e-08 | -147 dB |
| Sine, 1 kHz | 7 | 8.6e-04 | 1.5e-04 | -70 dB |
| Sine, 5 kHz | 1 | 2.2e-04 | 8.1e-05 | -139 dB |
| Chirp | 2 | 9.4e-06 | 2.2e-06 | -117 dB |
| Impulses | 3 | 2.4e-03 | 6.2e-05 | -72 dB |
| Noise | 6 | 2.1e-04 | 4.1e-05 | -95 dB |
| Chord | 20 | **1.58** | **0.52** | -60 dB |
| Stereo tones | 7 | 1.3e-03 | 3.2e-04 | -60 dB |
| Stereo noise | 1 | 7.0e-05 | 1.5e-05 | -96 dB |
| Voice, with formants | 5 | 2.4e-02 | 3.6e-03 | **-37 dB** |

**Upstream and its own code for MSVC:**

| Signal | Largest difference | RMS of it | Error of the spectrum |
|---|---:|---:|---:|
| Sine, 220 Hz | 1.2e-05 | 5.2e-06 | -132 dB |
| Sine, 1 kHz | 2.3e-03 | 2.3e-04 | -67 dB |
| Sine, 5 kHz | 6.2e-06 | 1.4e-07 | -136 dB |
| Chirp | 5.9e-05 | 1.4e-05 | -112 dB |
| Impulses | 2.3e-03 | 5.5e-05 | -73 dB |
| Noise | 2.5e-04 | 5.9e-05 | -94 dB |
| Chord | 3.2e-03 | 3.6e-04 | -66 dB |
| Stereo tones | 2.0e-03 | 2.0e-04 | -65 dB |
| Stereo noise | 5.5e-05 | 1.3e-05 | -97 dB |
| Voice, with formants | 2.0e-05 | 2.3e-06 | -93 dB |

The two bold rows aren't errors of the port, as it gives the same bits when the functions are the same:

- **The chord's 1.58:** the first step has no earlier one to find peaks in, so phases build up across every bin from 0 Hz, also through bins with nothing but rounding noise. In those, the last digit can flip a phase by half a turn, and that shifts everything above. At a pitch of 0.5, a tone can come out inverted. It's a constant offset of the phase, and the spectrum still agrees to -60 dB. Upstream can go either way too, depending on its C library.
- **The voice's -37 dB:** the formant code takes the logarithm of each bin's power, so rounding noise in nearly silent bins moves the envelope. Upstream without SIMD in its FFT also moves, by up to 1.4e-02.

C++ libraries differ as well: the standard fixes `mt19937`, but not its distributions. The port follows libstdc++. With libc++, upstream's `reduce_imaging` draws other random values.

**The tests** hold two references for each case: a hash of the exact bits, from the C++ with the same functions, and the RMS of the unchanged C++, within 0.2%. The exact ones need strict IEEE arithmetic without fused multiply-adds, which is what the compiler makes here. They pass on all five platforms.

## Where the port differs

| What | Upstream | This port |
|---|---|---|
| FFT sizes | What PFFFT has, though Audacity uses only powers of two | Powers of two from 32 |
| `sin`, `cos`, `atan2`, `exp2` | The C library's | Its own, in `math.jai`, so that every platform gives the same bits |
| Factors that can't work | No checks | `stretch` and `Stretcher` refuse them. `Time_And_Pitch` doesn't check either |
| Streams | Pulls from a source | `push` and `pull`, with the same results |
| A stretcher that asks for nothing and has nothing, after its step got smaller | Audacity plays silence until the pitch changes again | `Stretcher` feeds it one more sample |
| More output than input times ratio, after a change that lowers the latency | Can't happen, as it counts output | `push` drops that output, so that the stream stays in time with its input |
| Formants, if the pitch was exactly 1 at the start | Never turned on | `set_ratio` turns them on |
| `ShiftTimbreCb` for other uses, the debug logger, tuning files, MSVC's own `sincos` and `atan2` | There | Not ported |

The rows about changes on the way never matter with fixed factors.

## Names of the original class

| `Time_And_Pitch` | Upstream's `TimeAndPitch` |
|---|---|
| `init(*t, fft_size = 4096, channels = 1, max_block_size = 1024, reduce_imaging = true, formant_sample_rate = 0)` | The constructor and `setup` |
| `set_factors(*t, time, pitch)` | `setTimeStretchAndPitchFactor` |
| `samples_to_next_hop(*t)` | `getSamplesToNextHop` |
| `available_output(*t)` | `getNumAvailableOutputSamples` |
| `feed(*t, left, right)` | `feedAudio` |
| `retrieve(*t, left, right)` | `retrieveAudio` |
| `process_pitch_shift(*t, pitch, left, right)` | `processPitchShift` |
| `latency_samples(*t)`, `latency_samples_for_stretch_ratio(*t, stretch)` | `getLatencySamples`, `getLatencySamplesForStretchRatio` |
| `reset(*t)` | `reset` |
| `deinit(*t)` | The destructor |

With a `formant_sample_rate` above 0, `t.shift_formants = true` turns the formant shifter on.

## Speed

How many times faster than real time, with `-o`, on Linux x64 (AMD Ryzen AI MAX+ 395), one thread, the best of 3 for 30 s of audio. The C++ was built with `-O2` and PFFFT's SSE code, and its times include reading and writing the files.

| Job | This port | The C++ |
|---|---:|---:|
| Mono, ratio 1.5 | 93 | 157 |
| Mono, ratio 0.5 | 140 | 229 |
| Mono noise, ratio 2 | 73 | 119 |
| Mono, pitch 1.5 | 141 | 229 |
| Mono, formants, pitch 1.5 | 112 | 194 |
| Stereo, ratio 1.5 | 51 | 94 |
| Stereo, pitch 0.75 | 52 | 99 |

There's no SIMD in the port: `V4` in `fft.jai` stands for PFFFT's SSE registers, as plain code. The 60 cases take about 1 s, and 40 s with `-interp`.
