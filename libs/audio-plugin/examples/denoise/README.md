# Denoise: RNNoise as a plugin

[denoise.jai](denoise.jai) is a noise suppressor for voice, [RNNoise](../../../../bindings/rnnoise/README.md) 0.2 through `bindings/rnnoise`, built as a CLAP, VST3 and (on macOS) Audio Unit plugin with this library. Each channel of the stereo input gets its own denoiser. One parameter, **Mix** (0 to 100 %, default 100), blends the denoised signal with the input, which is delayed to line up with it.

- **Latency:** 1440 samples (30 ms) at 48 kHz, `RNNOISE_STREAM_LATENCY`, reported through the core's `latency` procedure, so hosts compensate. RNNoise itself accounts for 960 of them (it looks a frame ahead); the rest is one 10 ms frame of buffering, which lets the plugin take blocks of any size.
- **48 kHz only.** RNNoise has no other rate. At any other rate the plugin passes its input through unchanged and reports no latency. To use it at 44.1 kHz, resample around it, as `bindings/rnnoise/examples/resample.jai` does with bindings/soxr.
- **Real time:** nothing is allocated on the audio thread; the denoisers are made in `activate`.
- It's a speech model: music, tones and other steady sounds are mostly removed as noise.

From `libs/audio-plugin`:

```sh
jaic examples/denoise/build.jai -import_dir ..        # writes Denoise.clap, Denoise.vst3, Denoise.component on macOS
(cd examples/denoise && jacket test)                  # through the test host, in every format
jaic examples/denoise/tools/validate.jai -interp      # clap-validator, pluginval and Steinberg's validator, once fetched
```

It needs bindings/rnnoise's archive for the platform in `bindings/rnnoise/lib/`: from the repository's root, `jaic build.jai -interp -- libs rnnoise`. On Linux the plugin is linked with `--exclude-libs,ALL`, so RNNoise's symbols stay private to it. The AU is `aufx vw9c Jail`.

**Tests** ([tests/denoise.jai](tests/denoise.jai)): in every format, the reported latency is 1440 at 48 kHz and 0 at 44.1 kHz, at Mix 100 % each channel's output is bindings/rnnoise's own streaming `denoise` on the same input, sample for sample (and that binding's tests check RNNoise against upstream's `rnnoise_demo` bit for bit), and at 44.1 kHz it's the input. Through CLAP only: blocks of 480 and of mixed sizes as well as 512, the input exactly 1440 samples late at Mix 0 %, and silence staying silent at Mix 0 %. CI runs them with clap-validator, pluginval and Steinberg's validator in [audio-plugin-denoise.yml](../../../../.github/workflows/audio-plugin-denoise.yml), plus `auval` on macOS.

**License:** this example is MIT. A build also contains RNNoise and its built-in model, BSD-3-Clause, and the editor's Noto Sans, SIL OFL 1.1. [NOTICE](NOTICE) has the details, and the build writes both license texts into `Denoise-licenses/` beside the plugin; they must go with a distributed build.
