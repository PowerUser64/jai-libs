# Jai Pitch Shift

**License: GNU GPL, version 2 or later, like the port that it's built on.** If you distribute a build, you must offer its complete source under the GPL: this folder, `ports/staffpad-timestretch`, `libs/audio-plugin` and the bindings that it uses, with the build scripts. Keep the port's [LICENSE](../../LICENSE) and [NOTICE](../../NOTICE) and this folder's [NOTICE](NOTICE) with it. `build.jai` copies all three into `PitchShift-licenses/` beside the plugins. See [License](#license).

A real-time pitch shifter for stereo audio, as a CLAP, VST3 and, on macOS, Audio Unit plugin. It's about 150 lines of Jai, [pitch_shift.jai](pitch_shift.jai), on Audacity's pitch shifting from [staffpad-timestretch](../../README.md) and on [audio-plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin).

**Nobody has tried it in a DAW yet.** It passes the formats' validators in CI. [What to try](TESTING_IN_A_DAW.md) is a list for those who'd like to.

| Parameter | Range | What it does |
|---|---|---|
| Semitones | -12 to 12 | Shifts in whole semitones |
| Cents | -100 to 100 | Is added to the semitones |
| Preserve Formants | Off, on | Keeps voices natural |
| Reduce Imaging | Off, on | Hides mirror images near the top of the spectrum when shifting down. On at first |

All of them can be automated, and take effect at their own sample.

## Build

From `ports/staffpad-timestretch`, in a clone of [jai-libs](https://github.com/PowerUser64/jai-libs), with Jacket 0.45.0 and a linker:

```sh
jaic examples/plugin/build.jai -import_dir ../../libs
```

That makes `PitchShift.clap`, `PitchShift.vst3`, and `PitchShift.component` on macOS.

## Latency

The plugin is too late for playing live. A DAW with delay compensation puts it right for mixing.

| Sample rate | Window | Latency |
|---|---:|---|
| 44.1 and 48 kHz | 4096 | 6649 samples: 151 ms at 44.1 kHz, 139 ms at 48 kHz |
| 88.2 and 96 kHz | 8192 | 13293 samples: 151 ms, 138 ms |

It's the same for every setting, so that hosts can line its output up with other tracks. [MAINTAINING.md](MAINTAINING.md#the-latency) says where it comes from.

## Good to know

- **At 0 semitones and 0 cents from the start,** the output is the input, bit for bit, only later. Once the pitch has moved, the audio goes through the vocoder even at 0, until the plugin is reset. That has a gain of about -0.5 dB and smears sharp sounds.
- **Changing the pitch** while it plays is smooth, but also moves the audio in time, by up to about 60 ms across the whole range at 48 kHz. When the delay gets shorter, up to that much audio is skipped.
- **Stereo:** Preserve Formants and Reduce Imaging work only on what both channels have in common.
- **It can't stretch time:** a plugin has to give as many samples as it gets. To stretch a file, use [stretch_wav](../stretch_wav.jai).

## License

This folder is **GPL-2.0-or-later**, as it's derived from the GPL port. What goes into a built plugin, by our reading, which isn't legal advice:

| Part | License | With the GPL |
|---|---|---|
| The port and this folder | GPL-2.0-or-later, with PFFFT's BSD-style terms | The terms of the whole |
| audio-plugin and the bindings | MIT | Compatible |
| CLAP's headers | MIT | Compatible |
| `vst3_c_api` | BSD-3-Clause, Steinberg 2025 | Compatible. Steinberg's VST3 SDK isn't used |
| Apple's frameworks | Apple's | System libraries, which aren't distributed with the plugin. The GPL has an exception for them |
| libX11 on Linux, loaded at run time | MIT/X11 | Compatible, and a system library |

The notices of the MIT and BSD parts have to go with a build. They're in [NOTICE](NOTICE), which `build.jai` copies.

VST is a trademark of Steinberg. The license of `vst3_c_api` gives no right to it, and nothing here claims Steinberg's endorsement.
