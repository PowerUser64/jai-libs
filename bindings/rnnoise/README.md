# rnnoise

Jai bindings for [RNNoise](https://gitlab.xiph.org/xiph/rnnoise) 0.2, which takes noise out of recorded speech with a small neural network. It works on whole recordings and on live audio, and says how likely each 10 ms is to hold a voice. Its model is built in.

It's made for voices: **music and steady tones are mostly removed as noise.**

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | BSD-3-Clause: [details](#license) |
| **At run time** | Nothing but the C library (on Linux, glibc 2.17 or later). RNNoise is linked into your program |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "rnnoise";

main :: () {
    noisy: [48000] float32;   // One second of your audio: 48 kHz, mono, from -1 to 1.

    // A whole recording. The result is in time with the input.
    clean, error := rnnoise(noisy);
    if error { print("%\n", error); exit(1); }
    defer array_free(clean);

    // Or a stream, in blocks of any size. The output is 30 ms late.
    d, open_error := open_rnnoise();
    defer close(*d);
    if open_error { print("%\n", open_error); exit(1); }
    block: [256] float32;
    denoise(*d, block, block);   // In place is fine.
    print("how likely the latest 10 ms is a voice: %\n", d.vad);
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs rnnoise` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=rnnoise&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `rnnoise/`, or put `rnnoise/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name rnnoise --module bindings/rnnoise --min-release-age 0`, then `jaic modules/rnnoise/build.jai -interp -- libs rnnoise`. Then `jacket run`, or compile with `-import_dir modules/rnnoise/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these.

| Call | What it does |
|---|---|
| `rnnoise(samples, model = null)` | A whole recording. The result is as long as the input and in time with it |
| `open_rnnoise(model = null)`, `close(*d)`, `reset(*d)` | A stream |
| `denoise(*d, out, in)` | Blocks of any size. The output is 1440 samples (30 ms) late |
| `denoise_frame(*d, out, in)` | Exactly 480 samples, as `float32` or `s16`. Gives how likely it is a voice, from 0 to 1. The output is 960 samples (20 ms) late |
| `d.vad`, `d.frames` | How likely the latest frame is a voice, and how many frames there were |
| `make_rnnoise_model(blob)`, `load_rnnoise_model(path)`, `close(*model)` | A model of your own, as upstream's `dump_weights_blob` writes it |
| `rnnoise_default_model_blob()` | The built-in model in that form |
| `rnnoise_simd()` | The code that's used here: `"avx2"`, `"sse4.1"`, `"sse2"` or `"neon"` |
| `RNNOISE_SAMPLE_RATE`, `RNNOISE_FRAME_SIZE`, `RNNOISE_FRAME_DELAY`, `RNNOISE_STREAM_LATENCY` | 48000, 480, 960, 1440 |

## Good to know

- **Only 48 kHz, mono.** Convert other rates with [soxr](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/soxr), as the example `resample` does, and use a denoiser for each channel.
- **Audio threads:** `denoise` and `denoise_frame` allocate nothing. Open the denoiser beforehand.
- **Threads:** use a denoiser from one thread at a time.
- **Memory:** results come from `context.allocator`. RNNoise's own state, 32 KB for a denoiser, comes from `malloc`, and `close` frees it. Closing twice is safe. Close a model after the denoisers that use it.
- **Different processors** can give slightly different samples, as RNNoise itself does: Intel and AMD ones, too.

## Limits

- **`#run`** can't call it.

## Examples

| Example | What it shows | From this folder |
|---|---|---|
| [hello](examples/hello.jai) | A made-up voice in noise, and when it's heard | `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello` |
| [resample](examples/resample/) | A stream at 44.1 kHz. It needs soxr | `cd examples/resample && jacket run` |
| [denoise_wav](examples/denoise_wav/) | A 16-bit WAV file at any rate. It needs soxr | `cd examples/denoise_wav && jacket run -- in.wav out.wav` |

There's also [an audio plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin/examples/denoise). In a clone, `jaic build.jai -interp -- examples rnnoise` gets soxr for the examples.

## The raw C API

`C :: #import "rnnoise/c"`. A denoiser's `handle` is a `*C.DenoiseState`. Its floats are scaled like 16-bit integers, from -32768 to 32767.

## Testing

The output is the same, bit for bit, as that of RNNoise's own program on Linux and macOS, where it's compared in CI on each machine. On synthetic voices in noise, the noise must go down by a given amount. The tests and examples pass in CI on all five platforms.

**What isn't always tested:** on Windows, the exact output is compared only on processors whose results are recorded. On others, that test is skipped, and says so. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source.

## License

RNNoise is under the BSD-3-Clause license: copyright Jean-Marc Valin, Amazon, Mozilla, the Xiph.Org Foundation and Mark Borgerding. **A program that you distribute must come with both** [rnnoise-COPYING](vendor/licenses/rnnoise-COPYING) **and** [rnnoise-more-copyrights.txt](vendor/licenses/rnnoise-more-copyrights.txt), which has the copyright lines of more authors with the same terms. **Packages up to 0.2-1 don't have the second.**

The model has no license of its own. It's part of RNNoise's release, which `COPYING` covers, and upstream says that it was trained only on the public recordings that it lists. The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
