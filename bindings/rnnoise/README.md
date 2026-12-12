# rnnoise for Jai

Bindings for [RNNoise](https://gitlab.xiph.org/xiph/rnnoise) 0.2, Xiph's noise suppressor for speech: a small recurrent neural network that turns noise down in mono 48 kHz audio, 10 ms at a time, and says how likely each 10 ms is to hold a voice. Linked statically, with its model built in. Nothing is downloaded at build or run time.

## Quick start

Get the archive for your platform into `lib/`. It's published on this repository's release `rnnoise-0.2-2` and checked against `tools/prebuilts.sha256`; nothing compiled is committed. From the repository's root:

```sh
jaic build.jai -interp -- libs rnnoise
```

That builds from source if nothing is published for your platform. Two of the examples also use bindings/soxr, which `jaic build.jai -interp -- examples rnnoise` fetches.

```jai
#import "Basic";
#import "rnnoise";

main :: () {
    noisy: [48000] float32;     // one second of your mono 48 kHz audio, in [-1, 1]

    // A whole buffer: the result is lined up with the input.
    clean, error := rnnoise(noisy);
    if error { print("%\n", error); exit(1); }
    defer array_free(clean);

    // Or a stream, in blocks of any size, 1440 samples (30 ms) late.
    d, open_error := open_rnnoise();
    defer close(*d);
    block: [256] float32;
    denoise(*d, block, block);              // in place is fine
    print("voice probability of the latest frame: %\n", d.vad);
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jacket test
(cd examples/resample && jacket run)
(cd examples/denoise_wav && jacket run -- in.wav out.wav)
```

`hello` denoises a synthetic voice buried in noise at 0 dB SNR (it comes out at about 11.5 dB) and prints when RNNoise heard a voice. `resample` runs a 44.1 kHz stream through [bindings/soxr](../soxr/README.md) to 48 kHz, RNNoise and back, a block at a time. `denoise_wav` denoises a 16-bit WAV file at any rate, each channel on its own. There's also a plugin: [libs/audio-plugin/examples/denoise](../../libs/audio-plugin/examples/denoise/README.md).

## Getting it into a project

1. Copy this folder, `bindings/rnnoise/`, with its archive in `lib/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name rnnoise --module bindings/rnnoise`, then `jacket run`.

## What you need

Jacket and the platform's linker. Nothing at run time: the archive is plain C, needing libc and libm (glibc 2.28 or later on Linux), and on Windows the `/MD` CRT. The archive is about 1.5 MB, most of it the model.

## API

Everything from `#import "rnnoise"`. The doc comments in [module.jai](module.jai) have the details, and `jacket doc` renders them.

| | |
|---|---|
| `rnnoise(samples, model = null)` | A whole buffer of mono 48 kHz audio: a `[] float32` as long as the input and lined up with it, error |
| `open_rnnoise(model = null)`, `close(*d)` | A `Rnnoise_Denoiser`, error. `close` is safe twice, and on a zero or failed value |
| `denoise_frame(*d, out, in)` | Exactly 480 samples (10 ms) in and out, `[] float32` or `[] s16`. Returns the voice probability, 0 to 1. Output is 960 samples late |
| `denoise(*d, out, in)` | Blocks of any size, 1440 samples late (`RNNOISE_STREAM_LATENCY`). `d.vad` is the latest frame's voice probability, `d.frames` the frames done |
| `reset(*d)` | Forget the stream so far |
| `make_rnnoise_model(blob)`, `load_rnnoise_model(path)`, `close(*model)` | A custom model from a weights blob, as upstream's `dump_weights_blob` writes. Close it after the denoisers using it |
| `rnnoise_default_model_blob()` | The built-in model as a blob, byte for byte what `dump_weights_blob` writes |
| `rnnoise_simd()` | Which code the network runs here: `"avx2"`, `"sse4.1"` or `"sse2"` on x64, `"neon"` on arm64 |
| `RNNOISE_SAMPLE_RATE`, `RNNOISE_FRAME_SIZE`, `RNNOISE_FRAME_DELAY`, `RNNOISE_STREAM_LATENCY`, `RNNOISE_VERSION` | 48000, 480, 960, 1440, "0.2" |

Things worth knowing:

- **Samples are ordinary floats in [-1, 1].** RNNoise's C API wants floats scaled like 16-bit integers (-32768 to 32767); this module multiplies by 32768 on the way in and divides on the way out, which is exact, so results are bit for bit the C API's. The `[] s16` form of `denoise_frame` converts back as upstream's `rnnoise_demo` does (toward zero), and clamps.
- **Only 48 kHz.** RNNoise has no other rate. Resample first: `examples/resample` does it with bindings/soxr, which this binding doesn't depend on.
- **Mono.** Use one denoiser per channel.
- **The delay.** RNNoise 0.2 looks one frame ahead, so a frame's output is the input of two frames before: 960 samples (20 ms). Upstream's `rnnoise_demo` drops only one frame, a habit from 0.1, so its output files are 10 ms late. The streaming form adds one frame of buffering, for 1440 (30 ms). `rnnoise()` takes the delay out.
- **It's a speech model.** Steady tones, chirps and music are mostly treated as noise and removed (tones come out 70 to 100 dB down in the tests). Voice comes through.
- **Real-time use.** `denoise` and `denoise_frame` allocate nothing and take any block size; `open_rnnoise` allocates (C `malloc`, 32 KB a denoiser, plus 4 KB of buffers in the `Rnnoise_Denoiser` itself). Don't share a denoiser between threads.
- **Memory:** RNNoise mallocs each denoiser's state and each custom model's header, freed by `close`. What this module returns comes from `context.allocator`. A custom model's blob is copied, so the caller's buffer may go.
- **SIMD.** On x64 the archive has RNNoise's run-time dispatch (`--enable-x86-rtcd`, which upstream recommends): AVX2 with FMA, SSE4.1, or SSE2, chosen by CPUID. arm64 uses NEON. The paths round differently, so outputs agree bit for bit only between machines on the same path.
- **Compile time:** there's no shared build, so `#run` can't call RNNoise.
- **The raw API:** `C :: #import "rnnoise/c";`, where `d.handle` is a `*C.DenoiseState`. It adds `rnnoise_jai_simd` and `rnnoise_jai_default_model`, from [tools/rnnoise_jai.c](tools/rnnoise_jai.c).

## Tests

`jacket test` has 18 tests, of which one, on real speech, is skipped unless a recording is at hand; nothing else needs files or a network.

- **Against upstream's own programs** ([tests/oracle.jai](tests/oracle.jai)): [tools/oracle.jai](tools/oracle.jai) builds upstream's `rnnoise_demo` and `dump_weights_blob` with upstream's autotools, runs the demo on the signals in [tests/signals.jai](tests/signals.jai) (a synthetic voice at 5 dB SNR, tones and a chirp at 10 dB, noise alone), and records hashes of its output in `tests/golden/`. The tests run the same 16-bit input through this binding and must match bit for bit, and `rnnoise_default_model_blob()` must equal `weights_blob.bin`. On x64 the output depends on the CPU, not only the code path: RNNoise's SSE and AVX tanh and sigmoid start from `RCPPS`, the approximate reciprocal instruction, whose results differ between Intel and AMD (found when a CI runner disagreed with goldens made on an AMD Ryzen). So x64 golden files are named for the path and a fingerprint of the CPU's `RCPPS`: `avx2-45a86427.txt` is AMD's (made on a Zen 5), and `avx2-cfdcea0d.txt` is Intel's (from CI's macos-x64 runner; a linux-x64 runner with the same fingerprint gave the same hashes). `neon.txt` was made with a cross build under qemu; CI's macos-arm64 and linux-arm64 runners give the same hashes. CI's `oracle` job in rnnoise.yml builds upstream's demo on each Linux and macOS runner and compares there, and there a missing file is a failure, so every Linux and macOS CPU CI meets is checked against upstream.
  **A gap, kept:** a machine with no golden file for its fingerprint skips this comparison, says so, and stays green. Windows has no upstream build to compare with, so a Windows runner with a new CPU compares nothing: its only check of RNNoise's exact output is this file. Before `avx2-cfdcea0d.txt` existed, 2 of the 3 Windows oracle runs on this branch skipped this way. Accepting "either output" would hide a real change, so the file is always chosen by the measured fingerprint.
- **Quality, against known clean signals** ([tests/quality.jai](tests/quality.jai)): white noise added at a known SNR to a synthetic voice; the output SNR must improve by at least 9, 6 and 2 dB at 0, 5 and 10 dB input SNR (measured 11.7 to 11.9, 7.8 to 8.0 and 3.4 to 3.5 dB, five seeds, on AVX2 and NEON alike); tones and chirps come out at least 25 dB down; silence comes out exactly silent; voice probability stays under 0.05 on average on noise and over 0.9 within the voice's syllables. The file's header gives every measurement and the margins.
- **Streaming and delays** ([tests/streaming.jai](tests/streaming.jai)): blocks of any size give exactly the whole-frame output, a frame later; cross-correlating with the clean voice finds the delays (960, 1440 and 0) independently of the constants.
- **API** ([tests/api.jai](tests/api.jai)): `close` twice and on zero values; bad, truncated and missing models fail with reasons; a model loaded from the built-in blob gives the built-in model's output exactly, and one with changed weights doesn't.
- **Real speech** ([tests/speech.jai](tests/speech.jai)), maintainers only: LibriSpeech utterance 1089-134686-0000 (CC BY 4.0), as sherpa-onnx's `test_wavs/0.wav`, raised to 48 kHz. 80% of its frames read as voice, and at 5 dB SNR it comes out 7.8 dB better. Set `SHERPA_ONNX_MODELS`, or `RNNOISE_SPEECH_WAV` to any 16 kHz mono WAV of speech.

## Platforms

| Platform | Status |
|---|---|
| linux-x64, linux-arm64, macos-arm64, macos-x64, windows-x64 | Tests and examples run by CI on Jacket 0.45.0, against archives built there. On Linux and macOS, rnnoise.yml's `oracle` job also compares with upstream's demo built on the same machine, bit for bit |
| windows-x64 | No upstream build: only the committed golden data, see the gap under [Tests](#tests) |
| linux-x64 | Also run locally on both 0.45.0 toolchains, and in one program with every other binding, including opus |

The archives are published by the `publish-prebuilts` workflow (mode `release`) to this repository's release `rnnoise-0.2-2`.

## Maintainers

```sh
jaic tools/fetch.jai -interp                 # the published archive for this machine, into lib/<platform>/
jaic tools/build_libs.jai -interp            # the archive for this machine, into lib/<platform>/
jaic tools/generate.jai -interp              # c/module.jai from vendor/include/
jaic tools/oracle.jai -interp                # golden data from upstream's rnnoise_demo (Linux or macOS, needs sh and make)
```

`build_libs.jai` compiles upstream's sources itself: no autotools, CMake or Python. Its header lists everything it does, and the three places it departs from upstream:

- **`os_support.h`.** RNNoise 0.2's `src/vec_neon.h` includes `os_support.h`, which isn't in the release or in RNNoise's git (it's from Opus), so the 0.2 tarball doesn't build for arm64 at all. [tools/include/os_support.h](tools/include/os_support.h) supplies the one macro used, `OPUS_CLEAR`, as RNNoise's own `RNN_CLEAR`. The oracle uses it too.
- **A fix in `rnnoise_model_from_buffer`,** which leaves the model's `file` field uninitialized, so `rnnoise_model_free` passes garbage to `fclose`. The build compiles a copy of `denoise.c` with `model->file = NULL;` added.
- **Names.** Every internal global is renamed `rnnoise_private_*`, and on Linux and macOS only the API stays global, so nothing clashes with Opus or another copy of RNNoise.

Floating-point contraction is off (`-ffp-contract=off`, `/fp:precise`), in the archive and the oracle. Upstream's default build with GCC 16 (`-O2`, which lets GCC fuse multiplies and adds) gives 16-bit output differing from this by one step in 1 to 4 samples per case on AVX2 (7 of 94560 samples over the three cases); with contraction off on both, they match exactly. MSVC defines none of GCC's `__SSE2__`-style macros that RNNoise tests, so the script defines them (and `__FMA__` for the AVX2 file, which `/arch:AVX2` allows): without `__FMA__`, the AVX2 code would emulate fused multiply-adds and round differently from the other compilers.

**The model.** Since 0.2, RNNoise's git holds no weights: `autogen.sh` downloads `https://media.xiph.org/rnnoise/models/rnnoise_data-<model_version>.tar.gz` (model_version `0b50c45`, SHA-256 `4ac81c5c0884ec4bd5907026aaae16209b7b76cd9d7f71af582094a2f98f4b43`). The release tarball, `rnnoise-0.2.tar.gz` (SHA-256 `90fce4b00b9ff24c08dbfe31b82ffd43bae383d85c5535676d28b0a2b11c0d37`, from GitHub's v0.2 release), was made after that step, so it contains `src/rnnoise_data.c`: the same weights, less the float copies of the int8 layers that configure's default leaves out. `build_libs.jai` downloads only the release tarball and checks its SHA-256.

## License

RNNoise is BSD-3-Clause: copyright Jean-Marc Valin, Amazon, Mozilla, the Xiph.Org Foundation and Mark Borgerding (the KISS FFT); see [vendor/licenses/rnnoise-COPYING](vendor/licenses/rnnoise-COPYING). Some files have others' copyright lines, with the same terms, and those are in [rnnoise-more-copyrights.txt](vendor/licenses/rnnoise-more-copyrights.txt). Both must go with binaries built with it. The model's weights carry no license of their own: they are in the release tarball, which `COPYING` covers, and upstream's README says they were trained only on the public datasets it lists (speech from OpenSLR and others, noise from DEMAND and Xiph's own). The binding's own code, including `tools/rnnoise_jai.c` and `tools/include/os_support.h`, is MIT, as the rest of this repository.
