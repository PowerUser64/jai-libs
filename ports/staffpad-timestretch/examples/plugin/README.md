# Jai Pitch Shift: a real-time pitch-shift plugin

**License: GNU GPL, version 2 or later, like the port it's built on.** A plugin built from this folder, in any format, is a combined work of that GPL code and the MIT framework, and is GPL as a whole. **If you distribute a build, you must offer its complete corresponding source under the GPL**: this folder, `ports/staffpad-timestretch`, `libs/audio-plugin` and the bindings it uses, with the build scripts. Keep [LICENSE](../../LICENSE), [NOTICE](../../NOTICE) and this folder's [NOTICE](NOTICE) with it; `build.jai` copies all three into `PitchShift-licenses/` beside the plugins. See [License](#license).

StaffPad's phase-vocoder pitch shifting, from Audacity 3.7.9, through this folder's pure-Jai port, as a CLAP, VST3, VST 2 and (on macOS) Audio Unit effect, built with [libs/audio-plugin](../../../../libs/audio-plugin/README.md). One source, [pitch_shift.jai](pitch_shift.jai), about 150 lines; no C or C++.

| Parameter | Range | |
|---|---|---|
| Semitones | -12 to 12, whole steps | |
| Cents | -100 to 100 | added to the semitones, so the whole range is 13 semitones each way |
| Preserve Formants | off / on | Audacity's formant preservation: keeps voices natural. Only matters away from 0 |
| Reduce Imaging | on / off | scrambles the mirror images that shifting down makes near the top of the spectrum |

Stereo in, stereo out. Every parameter can be automated, and takes effect at its own sample. The editor is the framework's generic one: a knob for each number, a switch for each on/off.

## Build and test

From `ports/staffpad-timestretch`:

```sh
jaic examples/plugin/build.jai -import_dir ../../libs    # PitchShift.clap, .vst3, the VST 2 file, and .component on macOS
cd examples/plugin && jacket test                        # on Linux, under xvfb-run if there's no display
jaic tools/validate.jai -interp                          # clap-validator, pluginval, Steinberg's validator (see below)
```

The VST 2 file is `PitchShift.so` on Linux, `PitchShift.dll` on Windows and `PitchShift.vst` on macOS. You need Jacket 0.44.0 and the platform's linker, as for any plugin from `libs/audio-plugin`; the plugin needs nothing at run time beyond what that README lists.

## Latency

The plugin reports a fixed latency, so hosts can line its output up with other tracks:

| Sample rate | Window | Latency |
|---|---|---|
| 44.1 and 48 kHz | 4096 | 6649 samples (151 ms at 44.1 kHz, 139 ms at 48 kHz) |
| 88.2 and 96 kHz | 8192 | 13293 samples (151 ms, 138 ms) |

Why it's that long, and constant. The port's streaming API, `Stretcher`, gives output that is aligned with its input, because it drops its own start-up delay, but it gives it in bursts, a hop at a time, so the output it has lags the input it was given by an amount that varies. The worst lag is the alignment it drops at the highest pitch, upstream's `latency_samples_for_stretch_ratio`, (window - window/4 + 3) * (pitch * 2/3 + 1/3) with the pitch at 2^(13/12), plus the hop it waits for, window/4. The plugin adds window/16 as a margin, plays the Stretcher's output back through a FIFO exactly that many samples late, and reports that. The measured worst lag is 6390 samples at 44.1 and 48 kHz and 12778 at 96 kHz, from the start at the top of the range, which is the worst case found (jumps between the ends of the range lag less). The tests check both that it stays within the latency and that it's within a sixteenth of a window of it.

A latency of 140 ms is fine for mixing, where the host compensates, but too long to play through live. A shorter window would halve it: that's a possible option, which would need the framework to support a latency that changes, which it doesn't yet.

The window is Audacity's for the sample rate, about 93 ms. Audacity halves it for formant preservation; the plugin doesn't, so that switching formants doesn't change the latency.

## How it behaves

- **At 0 semitones and 0 cents from the start, the output is the input exactly**, delayed by the latency: the `Stretcher` copies, as Audacity does. Once the pitch has moved, the audio goes through the vocoder even at 0, until the plugin is reset or reactivated. Through the vocoder at a factor of 1 there's a gain of 16/17, about -0.5 dB, from upstream's normalization curve, and a vocoder's smearing of transients.
- **Changing the pitch while playing** is smooth, but the vocoder's own delay depends on the pitch, so a change moves the audio slightly in time, by up to about 60 ms across the whole range at 48 kHz. That's upstream's behaviour too. When a change lowers the delay, the `Stretcher` drops the output that ran ahead, so it stays aligned with the input: a skip of up to that much audio.
- Stereo is processed as mid and side, with both locked to the peaks of the mid channel, as upstream does, so the image holds. Formant correction and imaging reduction apply to the mid channel only, as upstream.

## A time-stretch mode?

Not as a real-time effect, and not added. A plugin's output must keep pace with its input: CLAP, VST3, VST 2 and AUv2 give a plugin a block in and want the same number of samples out. Stretching by r ≠ 1 makes r times as much audio, so slowing down needs an ever-growing buffer, and speeding up needs input that hasn't arrived. The port also has no "freeze" (holding one spectrum indefinitely): `ratio * pitch` must stay within window/4 of 1 (1/1024 to 1024 with the default window), and a hold would be a new feature of the vocoder, not a setting. The ways a plugin could still offer stretching:

- **Bounded:** a stutter or tape-stop style effect that slows down into a buffer of fixed size, then catches up or resets. Possible with `set_ratio`, but it's a different effect from "time stretch".
- **Offline:** ARA 2 (Celemony's extension, which Melodyne uses) lets a plugin read a whole clip and render it at another length. That's a separate SDK and a large project; this framework has no ARA support.
- **As a tool:** [examples/stretch_wav.jai](../stretch_wav.jai) stretches a file, with the same code.

## How it's tested

[tests/plugin.jai](tests/plugin.jai), through libs/audio-plugin's test host, which loads the built plugin as a host does (`jacket test` in this folder). The values are worked out without the plugin:

- **Latency:** 6649 at 44.1 and 48 kHz and 13293 at 96 kHz, from the formula above by hand (in Python), reported the same through CLAP's latency extension, VST3's `getLatencySamples`, VST 2's `initialDelay` and on macOS the AU's `kAudioUnitProperty_Latency` (in seconds, compared within 1e-6 of a sample).
- **Identity:** at 0 semitones, noise and a sine come out exactly, bit for bit, 6649 samples late, and silent before; so the measured delay is the reported latency, with an error bound of zero.
- **Frequency:** a 440 Hz sine at -12, -7, -5, -1, 3, 7, 12 and 4.5 semitones comes out at 440 * 2^(n/12) Hz, measured from interpolated zero crossings over a steady stretch, within 0.01% (0.17 cents). The measured errors were all under 0.005 cents. The expected frequency is also at least 40 dB stronger than the original in a Hann-windowed DFT (measured: 54 dB at -1 semitone, over 90 dB elsewhere).
- **Silence** stays exactly zero, at 0, -12, 7 and 12 semitones, with formants on and off.
- **Against the port's streaming API, sample for sample:** stereo audio through the plugin, in blocks of 512, 1, 37, 300, 511, 64, 2 and 199 samples, with every parameter changed at odd samples inside blocks, equals the port's `Stretcher`, driven directly with the same changes at the same samples, delayed by the latency, bit for bit. A second run starts at the top of the range, where the lag is worst, and a third has 403 random changes of every parameter in 60000 samples, up to 300 samples apart. Any shortfall in the latency would show here as a difference, since the FIFO would run dry.
- **The worst lag** of the `Stretcher`, measured a sample at a time at 44.1, 48 and 96 kHz over schedules that start at the top, jump between the ends and switch formants, stays within the latency, and within a sixteenth of a window of it.
- **Every format gives the same audio:** VST3, VST 2 and on macOS the AU give the same output as CLAP, bit for bit, at 0 and 12 semitones.

Checked by breaking the plugin on purpose: a latency one sample too long, a pitch formula off by a hair, swapping a channel, and a latency too short to cover the lag each made the tests fail.

Validators, in CI in [staffpad-timestretch.yml](../../../../.github/workflows/staffpad-timestretch.yml)'s `plugin` job, by [tools/validate.jai](tools/validate.jai): clap-validator; pluginval at strictness 10 with its editor tests, on the VST 2 build, the VST3 bundle and on macOS the component; Steinberg's validator, normal and extensive (`-e`); and `auval -v aufx 151a Jail` on macOS. The GPL code is validated there rather than in audio-plugin.yml, so that workflow stays free of it.

## Testing in a DAW

Not done by us: nobody has loaded this plugin in a DAW yet. Install the build as for the framework's examples ([libs/audio-plugin's "Testing in a DAW"](../../../../libs/audio-plugin/README.md#testing-in-a-daw) has the folders for each format and host), then:

1. **Load** Jai Pitch Shift on an audio track (CLAP and VST3 in Bitwig Studio or REAPER, VST 2 in REAPER, AU in Logic Pro, GarageBand or REAPER). It should show a generic editor with four controls: Semitones, Cents, Preserve Formants, Reduce Imaging.
2. **Identity and latency:** with everything at 0, play a track with a sharp transient (a drum hit) and duplicate it to a second track without the plugin. Bounce or record both, or flip one's polarity: with the host's delay compensation on, the two should cancel completely, since the plugin's output is the input exactly. With compensation off, the plugin's track should be 6649 samples (at 44.1 or 48 kHz) late. REAPER shows the reported latency in the FX window's title ("PDC"); Bitwig shows it in the device's latency readout; Logic in the plug-in's latency in Plug-in Manager or as a delay in the mixer's tooltip.
3. **Pitch:** play a sustained note or a sine from a test-tone generator and set Semitones to 12: a tuner on the next slot should read an octave up; at 7, a fifth up. Try -12 with Reduce Imaging off and on: on should sound less metallic in the top octave.
4. **Formants:** on a vocal, shift +5 semitones with Preserve Formants off (chipmunk) and on (more natural).
5. **Automation:** automate Cents in a sweep from -100 to 100 while playing: it should glide without clicks. Automate Semitones in steps: each change should land where the automation point is, after the host's compensation.
6. **Sample rate:** switch the project to 96 kHz: the reported latency should become 13293 samples, and compensation should still line it up (some hosts need the plugin reloaded to pick up a new latency).
7. **Save and reload** the project: the parameters should come back.

Report what happens, including the host and version.

## License

This folder is **GPL-2.0-or-later**: its files carry that SPDX line, because the plugin is a derivative of the GPL port. Nothing outside the port imports it: not libs/audio-plugin, not the integration test or demo, and root `build.jai` still leaves the port out of the combined programs. The framework (MIT) is imported from here, which is fine: MIT code can be combined into a GPL work.

What goes into a built plugin, and why each is compatible with distributing it under the GPL (this is my reading, not legal advice):

| Part | License | With the GPL |
|---|---|---|
| The port, and this folder | GPL-2.0-or-later, with PFFFT/FFTPACK's BSD-style terms ([NOTICE](../../NOTICE)) | the terms of the whole |
| libs/audio-plugin, the bindings | MIT | compatible |
| CLAP's headers (bindings/clap) | MIT | compatible |
| vst3_c_api (bindings/vst3) | BSD-3-Clause, Steinberg 2025 | compatible; Steinberg's VST3 SDK itself isn't used |
| vst2sdk (bindings/vst2) | BSD-3-Clause, Xaymar's clean-room SDK | compatible; Steinberg's VST 2 SDK isn't used |
| Apple's AudioToolbox, CoreFoundation, AppKit, Core Graphics, libobjc | Apple's | system libraries, linked dynamically and not distributed with the plugin, which GPLv2's system-library exception covers |
| libX11 on Linux (editor), loaded at run time | MIT/X11 | compatible, and a system library |

The BSD and MIT terms ask for their notices to go with binaries; [NOTICE](NOTICE) has them, and `build.jai` copies it out. pluginval (GPL-3.0), clap-validator (MIT) and Steinberg's validator are only run beside the plugin in CI; nothing of them is linked.

"VST" is a Steinberg trademark. Neither vst2sdk nor vst3_c_api grants rights to it, the plugin's metadata doesn't use it, and nothing here claims Steinberg's endorsement.
