# Denoise

An audio plugin that takes noise out of a voice, with [RNNoise](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/rnnoise) 0.2, as CLAP, VST3 and, on macOS, Audio Unit. It's an example of [audio-plugin](../../README.md), in one file, [denoise.jai](denoise.jai).

It's made for speech: **music and steady tones are mostly removed as noise.**

| Parameter | Range | What it does |
|---|---|---|
| Mix | 0 to 100%, at first 100% | How much of the cleaned sound is heard. The rest is the input, in time with it |

## Build

From `libs/audio-plugin`, in a clone of [jai-libs](https://github.com/PowerUser64/jai-libs), with Jacket and a linker:

```sh
jaic ../../build.jai -interp -- libs rnnoise         # once: downloads the compiled RNNoise
jaic examples/denoise/build.jai -import_dir ..       # Denoise.clap, Denoise.vst3, and Denoise.component on macOS
```

## Good to know

- **It works only at 48 kHz,** as RNNoise does. At any other rate it passes the sound through unchanged, and reports no latency. To use it at 44.1 kHz, convert around it, as [this example](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/rnnoise/examples/resample) does.
- **Latency:** 1440 samples (30 ms) at 48 kHz, which it reports, so hosts with delay compensation line it up. RNNoise needs 960 of them, and the rest lets the plugin take blocks of any size.
- **Stereo:** each channel is cleaned by itself.
- **Audio thread:** nothing is allocated there.

## Testing

The tests load the built plugin as a host does. The sound must be RNNoise's, sample for sample, the latency as reported, and the sound unchanged at 44.1 kHz. CI also runs clap-validator, pluginval, Steinberg's validator, and `auval` on macOS.

| Command, from `libs/audio-plugin` | What it does |
|---|---|
| `(cd examples/denoise && jacket test)` | Runs the tests |
| `jaic examples/denoise/tools/validate.jai -interp` | Runs the validators. Get them first, with the scripts in `libs/audio-plugin/tools/` that its messages name |

On Linux the plugin is linked with `--exclude-libs,ALL`, so that RNNoise's names stay inside it. The Audio Unit is `aufx vw9c Jail`.

## License

This example is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE). A build also contains RNNoise and its model, under the BSD-3-Clause license, and the font Noto Sans, under the SIL Open Font License 1.1. The plugin formats' headers are under the MIT License (CLAP) and the BSD-3-Clause license (VST3). **If you give a build to others, give them `Denoise-licenses/` too,** which the build writes beside the plugin, with the texts of all of these. [NOTICE](NOTICE) has the details.
