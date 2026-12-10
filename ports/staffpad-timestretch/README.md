# staffpad-timestretch for Jai

**License: GNU GPL, version 2 or later.** This is a port, so it carries Audacity's terms, unlike the rest of this repository. Read [what that means for your program](#license) before you import it.

Audacity's high-quality time stretching and pitch shifting, ported to pure Jai: StaffPad's `TimeAndPitch`, with Audacity's formant preservation. It's a real port with no C, no C++, no archive and no foreign library, including the FFT. So it works natively, under `-interp`, and in `#run` at compile time.

Ported from Audacity 3.7.9 (tag `Audacity-3.7.9`, commit `86d74c770974b25188ca2f23bcce47c1181bd08a`). Audacity has shipped this code since 3.4. Against Audacity's own C++, all 60 test cases are bit-identical once the two share `sin`, `cos`, `atan2` and `exp2`: see [Agreement with Audacity](#agreement-with-audacity).

## Quick start

```jai
#import "Basic";
#import "staffpad-timestretch";

main :: () {
    samples := NewArray(44100, float32); // your audio
    defer array_free(samples);

    slower := stretch(samples, 2.0);                 // twice as long, same pitch
    defer array_free(slower);

    higher := stretch(samples, 1.0, pitch = 1.5);    // same length, a fifth up
    defer array_free(higher);
    print("% and % samples\n", slower.count, higher.count);
}
```

1. Copy this folder, `ports/staffpad-timestretch/`, to `modules/` beside your program. It needs nothing else.
2. `jaic main.jai -import_dir path/to/jai-libs/ports -exe main && ./main`, or `-interp` to run it right away.

From here, run the examples and tests:

```sh
jaic examples/hello.jai -import_dir .. -interp
jaic examples/streaming.jai -import_dir .. -o -exe examples/streaming && ./examples/streaming
jaic examples/stretch_wav.jai -import_dir .. -o -exe examples/stretch_wav
./examples/stretch_wav in.wav out.wav 1.5
jacket test
```

Compile-time use is ordinary code. This stretches during compilation, and the program holds only the result:

```jai
#import "Basic";
#import "staffpad-timestretch";

EXTRA_SAMPLES :: #run -> int {
    input := NewArray(10000, float32,, temp);
    return stretch(input, 1.5,, temp).count - input.count;
};

main :: () {
    print("%\n", EXTRA_SAMPLES); // 5000
}
```

## What you need

Jacket and a platform linker, the same as a Jai hello world. The tests need no C++ and no network.

## API

### One call

| Call | Purpose |
|---|---|
| `stretch(samples, ratio, pitch = 1.0, sample_rate = 44100, preserve_formants = false, fft_size = 0, reduce_imaging = true) -> [] float32, error` | Mono. Returns new samples from `context.allocator`, or `error` |
| `stretch(left, right, ratio, ...) -> left, right, error` | Stereo |
| `output_frames(frames, ratio) -> int` | How many frames that makes: `round(frames * ratio)` |

- `ratio` is the change in length: 2 is half speed. Within a millionth of 1, with `pitch` at 1, samples are copied unchanged, as in Audacity.
- `pitch` is a frequency factor: 2 is an octave up. It accepts 0.3 to 4. Upstream tested 0.5 to 2, and warns that output far outside that range can be noisy.
- `ratio * pitch` must stay within `fft_size / 4` of 1 in either direction, because the hop sizes would otherwise reach zero: 1/1024 to 1024 with the default window.
- `sample_rate` picks the window as Audacity does: 4096 samples at 44.1 kHz, and 8192 at 96 kHz. It's half that with `preserve_formants`. `fft_size` overrides this, and must be a power of two from 32 to 2^20.
- `preserve_formants` keeps voices natural when `pitch` isn't 1.
- `reduce_imaging` scrambles the mirror images that pitching down creates near the top of the spectrum.

Output is aligned with the input, since the latency has been trimmed.

### Streaming

`Stretcher` takes blocks of any size and allocates only in `init`, so `push` and `pull` are safe on an audio thread. [examples/streaming.jai](examples/streaming.jai) shows the loop.

| Call | Purpose |
|---|---|
| `init(*s, channels = 1, ratio = 1.0, pitch = 1.0, ...) -> ok, error` | Set up, with the options above |
| `push(*s, left, right = .[]) -> consumed` | Take input until there's output to collect; it may take fewer frames than given |
| `pull(*s, left, right = .[]) -> frames` | Fill what it can. 0 means it needs input, or after `finish`, that it's done |
| `finish(*s)` | No more input: run out the end |
| `set_ratio(*s, ratio, pitch = 1.0) -> ok, error` | Change while streaming |
| `latency_samples(*s) -> int` | Samples taken in before the first output that lines up with the input |
| `reset(*s)` | Start a new stream |
| `deinit(*s)` | Free everything; safe twice, and after a failed `init` |

The result doesn't depend on how you divide your blocks: it's bit-identical to `stretch`, which is tested.

Channels: one or two, as upstream. Two go through mid and side, with spectral peaks found on the mid channel and both channels locked to them.

### Upstream's interface

`Time_And_Pitch` is the StaffPad class itself, with no latency trimming. `Stretcher` is built on it, and it's in `s.core`.

| Call | Upstream |
|---|---|
| `init(*t, fft_size = 4096, channels = 1, max_block_size = 1024, reduce_imaging = true, formant_sample_rate = 0) -> ok, error` | constructor and `setup` |
| `set_factors(*t, time, pitch)` | `setTimeStretchAndPitchFactor` |
| `samples_to_next_hop(*t)` | `getSamplesToNextHop` |
| `available_output(*t)` | `getNumAvailableOutputSamples` |
| `feed(*t, left, right = .[])` | `feedAudio` |
| `retrieve(*t, left, right = .[])` | `retrieveAudio` |
| `process_pitch_shift(*t, pitch, left, right = .[])` | `processPitchShift` |
| `latency_samples(*t)`, `latency_samples_for_stretch_ratio(*t, stretch)` | `getLatencySamples`, `getLatencySamplesForStretchRatio` |
| `reset(*t)` | `reset` |
| `deinit(*t)` | destructor |

With `formant_sample_rate` above 0, set `t.shift_formants = true` to turn the formant shifter on.

## A pitch-shift plugin

[examples/plugin](examples/plugin/README.md) is a real-time pitch shifter, semitones and cents with formant preservation, as a CLAP, VST3 and Audio Unit plugin, built on [libs/audio-plugin](../../libs/audio-plugin/README.md) from one Jai file. It's GPL like this port, so a build you distribute must come with its source. It reports a latency of 6649 samples at 44.1 and 48 kHz. Its tests compare it sample for sample with `Stretcher`, and CI validates it with clap-validator, pluginval, Steinberg's validator and auval, in this port's workflow.

```sh
jaic examples/plugin/build.jai -import_dir ../../libs
```

## The algorithm

A phase-locked vocoder. Each hop is windowed with a Hann window and transformed. Spectral peaks advance by the phase their frequency predicts, and the bins around each peak keep their phase relation to it, out to the lowest point between peaks. Factors that aren't whole numbers come from integer hops whose rounding errors accumulate. Pitch shifting resamples the input with a 6-point Lagrange interpolator, and stretches to compensate. Formant preservation weights the bins using a cepstral envelope.

Behaviours you may want to know about, all upstream's:

- There's no transient detector. Peak locking keeps clicks coherent, but they spread across a window. The tests only check that a click's energy lands within 512 samples of where it should.
- Unstretched input gets a gain of 16/17, about -0.5 dB, from the normalization curve. Only the `Time_And_Pitch` interface shows this, because `Stretcher` copies at a ratio of 1.
- Stereo channels hold a steady phase relation throughout, but it's not always the input's. The first hop has no earlier frame to find peaks in, so phases build up from bin 0 separately for mid and side.
- Formant correction and phase scrambling apply to the mid channel only.
- `reset` doesn't restart the random generator behind `reduce_imaging`.
- `process_pitch_shift` writes behind the read position while starting up, and that audio comes back when the buffer wraps. So the output buffer size is exactly upstream's.

## Agreement with Audacity

This is measured against Audacity's C++, built as a standalone harness in [tools/oracle](tools/oracle), on Linux x64 with GCC 16 and glibc 2.44. There are 60 cases: sines, chirps, impulse trains, noise, chords, voice-like signals with formants, stereo, silence, inputs shorter than a window, ratios from 0.1 to 16, pitch from 0.5 to 2, four window sizes below the default plus 8192, block sizes from 64 to 1024, `reset`, factor changes partway, and `processPitchShift`.

**With the same elementary functions, the output is bit-identical: 0 samples differ in all 60 cases.** That build links `libm_shim.c`, which gives the C++ the same `sin`, `cos`, `atan2` and `exp2` as `math.jai`.

The port's own results are also bit-identical on x64, on arm64 under qemu, and in the interpreter.

Against the unmodified C++, the only remaining difference is how glibc rounds those functions. Upstream varies in the same way between its own builds: the last three columns compare it with its own MSVC code path, built on Linux.

| Signal | Cases | Max diff | RMS diff | Spectrum error | Upstream vs its MSVC path: max | RMS | Spectrum error |
|---|---|---|---|---|---|---|---|
| Sine, 220 Hz | 1 | 8.3e-07 | 2.4e-08 | -147 dB | 1.2e-05 | 5.2e-06 | -132 dB |
| Sine, 1 kHz | 7 | 8.6e-04 | 1.5e-04 | -70 dB | 2.3e-03 | 2.3e-04 | -67 dB |
| Sine, 5 kHz | 1 | 2.2e-04 | 8.1e-05 | -139 dB | 6.2e-06 | 1.4e-07 | -136 dB |
| Chirp | 2 | 9.4e-06 | 2.2e-06 | -117 dB | 5.9e-05 | 1.4e-05 | -112 dB |
| Impulse train | 3 | 2.4e-03 | 6.2e-05 | -72 dB | 2.3e-03 | 5.5e-05 | -73 dB |
| Noise | 6 | 2.1e-04 | 4.1e-05 | -95 dB | 2.5e-04 | 5.9e-05 | -94 dB |
| Chord | 20 | **1.58** | **0.52** | -60 dB | 3.2e-03 | 3.6e-04 | -66 dB |
| Stereo tones | 7 | 1.3e-03 | 3.2e-04 | -60 dB | 2.0e-03 | 2.0e-04 | -65 dB |
| Stereo noise | 1 | 7.0e-05 | 1.5e-05 | -96 dB | 5.5e-05 | 1.3e-05 | -97 dB |
| Voice, with formants | 5 | 2.4e-02 | 3.6e-03 | **-37 dB** | 2.0e-05 | 2.3e-06 | -93 dB |

Max and RMS are worst per signal, in sample values against a full scale of 1. Spectrum error is the worst case's error in magnitude spectra relative to the signal, so it ignores phase. Output RMS stays within 0.143%.

Two entries stand out, and neither is a porting error, because the port matches the C++ bit for bit with shared functions:

- **The chord's 1.58.** On the first hop there's no earlier frame to find peaks in, so phases build up across every bin from DC, through bins holding nothing but rounding noise. Where a noise bin's phase step sits near ±pi, one unit in the last place can flip it, which shifts everything above it by `2 pi * alpha`. At pitch 0.5, `alpha` is 0.5, so a partial comes out inverted. It's a constant phase offset, and the magnitudes still agree to -60 dB. Upstream can land either way, depending on its C library.
- **The voice's -37 dB.** The formant path takes a logarithm of each bin's power, so rounding noise in near-silent bins moves the envelope. Upstream built without SIMD in its FFT also moves by up to 1.4e-02 here.

So the tests use two kinds of reference, in [tests/oracle.jai](tests/oracle.jai):

- **A hash of the exact bits**, from the C++ with shared functions. The tolerance is zero, because that's what was measured on every target run.
- **The RMS of the unmodified C++**, within 0.2%, just above the worst measured 0.143%.

C++ standard libraries also disagree: the standard fixes `mt19937` but not its distributions. This port follows libstdc++. With libc++, for example, `std::uniform_int_distribution` draws different values, so upstream's imaging reduction differs by platform.

`tools/compare.jai` prints the table for every case, and `tools/make_golden.jai` regenerates the test values. To run them, you need a clone of Audacity at the pinned tag:

```sh
jaic tools/oracle/build.jai -interp -- AUDACITY_CHECKOUT ORACLE_DIR
jaic tools/compare.jai -import_dir .. -o -exe .build/compare && .build/compare ORACLE_DIR WORK_DIR
jaic tools/make_golden.jai -import_dir .. -exe .build/make_golden && .build/make_golden ORACLE_DIR WORK_DIR
```

The C++ and those tools are for maintainers. Nothing else here uses them.

## Where this differs from upstream

- **FFT sizes:** powers of two only, from 32, because only PFFFT's radix 2 and 4 are ported. Audacity only uses powers of two. PFFFT's radix 3 and 5, complex transform and convolution aren't ported.
- **Elementary functions:** Jai implementations of `sin`, `cos`, `atan2` and `exp2` replace the C library's. They give every target the same bits, at the cost of the rounding differences above.
- **Input validation:** `stretch` and `Stretcher` reject ratios that would give a hop of zero, and pitches under 0.3, where one feed makes more hops than the output buffer holds. Upstream has no limits. `Time_And_Pitch` doesn't either, as upstream.
- **Streaming form:** upstream's wrapper pulls from a source. `Stretcher` is push and pull, assembling the same feeds so that its results match the wrapper's. When the source ends, it feeds zeros, as Audacity's source does.
- **Stuck stretcher:** lowering the hop size partway can leave upstream asking for nothing with nothing to give, and Audacity then plays silence until the pitch next changes. `Stretcher` feeds one more sample instead. This needs a change of factors while streaming, so it never affects a fixed ratio.
- **Running ahead:** a change of factors that lowers the stretcher's latency can leave it with more output than input times ratio. Upstream's wrapper pulls by output count, so it never meets this; `Stretcher` counts input, and its `push` (which waits for output to be pulled) and `pull` (which gives no more than the count) then both refused forever. `push` now drops that output, which keeps the stream aligned with its input. Found by the pitch-shift plugin under fast automation; `streaming_survives_fast_pitch_changes` tests it. Fixed factors never meet it, so every reference case is unchanged.
- **Late formants:** upstream's wrapper never enables formant preservation if the pitch was exactly 1 when it started. `set_ratio` does. Otherwise it's as upstream.
- **Not ported:** the `ShiftTimbreCb` callback as a general hook, as the formant shifter is built in; the debug logger and tuning files; and the MSVC-only SSE `sincos` and `atan2` path.

## Performance

Native `-o` build, Linux x64, AMD Ryzen AI MAX+ 395, 30 s of audio, best of 3, one thread. The reference is the C++ at `-O2` with PFFFT's SSE, and its timings include reading and writing the files.

| Job | Jai | Reference |
|---|---|---|
| Mono, ratio 1.5 | 93 x real time | 157 x |
| Mono, ratio 0.5 | 140 x | 229 x |
| Mono noise, ratio 2 | 73 x | 119 x |
| Mono, pitch 1.5 | 141 x | 229 x |
| Mono, formants, pitch 1.5 | 112 x | 194 x |
| Stereo, ratio 1.5 | 51 x | 94 x |
| Stereo, pitch 0.75 | 52 x | 99 x |

That's about 60% of the reference's speed. `V4` in [fft.jai](fft.jai) stands in for PFFFT's SSE registers as plain code, with no CPU-specific paths, and the elementary functions go through float64. With 40 to 140 times real time, I didn't add SIMD. `-o` already removes bounds checks, so `#no_abc` wouldn't change this build. `tools/bench.jai` measures it. Under `-interp`, a 60-case run takes about 40 s, against about 1 s natively.

## Platforms

| Platform | Status |
|---|---|
| Linux x64, native | All tests and examples ran locally on the v0.44.0 release and on a source checkout of that time; on Jacket 0.45.0, in CI (integration run 48505388574) |
| Linux x64, `-interp` and `#run` | All tests run in the interpreter; one test stretches in `#run` and checks the same bits at run time |
| Linux arm64 | All tests run under qemu, on the release toolchain; a compile check passes on the checkout |
| Windows x64, macOS arm64, macOS x64 | Tests and examples run by CI. The reference C++ comparison itself ran on x64 only |

The bit-exact tests assume strict IEEE arithmetic with no fused multiply-add, which is what LLVM generates here. They pass on all five platforms in CI (integration run 48505388574).

## License

**GNU General Public License, version 2 or later** ([LICENSE](LICENSE)), with attribution and the FFT's BSD-style terms in [NOTICE](NOTICE). This is my reading rather than legal advice.

Audacity as a whole is GPLv3, and its `LICENSE.txt` makes "GPL version 2 or (at your option) any later version" the default for files without other terms. The StaffPad files have no license header of their own, and I found no StaffPad-specific terms in that folder. `FormantShifter` and `MathApprox.h` say `GPL-2.0-or-later`. PFFFT, based on FFTPACK, is BSD-style. A port is a derivative work, so all of that carries over.

What it means for a program that imports this module:

- **It compiles into your program.** There's no dynamic linking to separate them, so the program is a combined work.
- **If you distribute that program**, the whole of it must be offered under GPL-compatible terms, with complete corresponding source, and your recipients get the same rights. You can't ship it as a closed-source product.
- **If you don't distribute it**, including when you run it yourself or keep it within your organization, the GPL asks nothing of you.
- **Audio you process isn't covered.** The GPL doesn't reach a program's output in general, so stretched audio remains yours.
- **Using it only in `#run`**, so that none of this code ends up in the binary, looks like merely running a GPL program as a tool. Ask a lawyer if you're relying on that for a closed-source product.
- **Other licenses:** MIT, BSD, zlib and the like combine freely. Apache-2.0 needs GPLv3, which "or later" allows. Anything proprietary doesn't.

This module stands alone: no other binding here depends on it, and it isn't part of `tests/integration/all_bindings.jai` or `tests/demo/demo.jai`, so those stay free of these terms. The plugin in [examples/plugin](examples/plugin/README.md) imports it, and so is GPL too; it lives inside this folder for that reason, and nothing outside imports the plugin.
