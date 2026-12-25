# Maintaining Jai Pitch Shift

For people who change this plugin. To use it, see [README.md](README.md).

## Commands

Run them from this folder.

| Command | What it does |
|---|---|
| `jaic ../../../../build_new.jai - test staffpad-timestretch in=plugin` | Builds the plugin and runs the tests on it. On Linux, under `xvfb-run` if there's no display |
| `jaic tools/validate.jai -interp` | Runs clap-validator, pluginval at strictness 10 with its editor tests, Steinberg's validator (also with `-e`), and `auval -v aufx 151a Jail` on macOS |

CI runs both, in the port's own workflow, so that audio-plugin's stays free of GPL code. The validators only run beside the plugin. Nothing of them is linked.

## The latency

`Stretcher` gives its output in bursts, a step at a time, and drops its own delay at the start. So its output lags the input by an amount that varies. The plugin puts it through a queue that makes it constant, at the sum of:

| Part | Size |
|---|---|
| The delay that's dropped at the highest pitch | `(window - window/4 + 3) * (pitch * 2/3 + 1/3)`, with a pitch of 2^(13/12) |
| The step that it waits for | `window/4` |
| A margin | `window/16` |

| Sample rate | Largest lag measured | Latency |
|---|---:|---:|
| 44.1 and 48 kHz | 6390 | 6649 |
| 96 kHz | 12778 | 13293 |

The largest lag is at the start at the top of the range. The window is Audacity's for the sample rate, about 93 ms. Audacity halves it for formant preservation. The plugin doesn't, so that turning formants on or off doesn't change the latency. A shorter window would halve the latency, as an option, once audio-plugin supports a latency that changes.

## How it's tested

`tests/plugin.jai` loads the built plugin as a host does. The expected values are worked out without it.

| What | Must be |
|---|---|
| The latency | 6649 and 13293, from the formula by hand, through CLAP, VST3 and the Audio Unit |
| At 0 semitones | Noise and a sine come out bit for bit, 6649 samples late, and silence before |
| The frequency of a 440 Hz sine, shifted by 8 amounts | Within 0.01% of 440 * 2^(n/12) Hz. The original is at least 40 dB weaker |
| Silence | Exactly zero |
| Against `Stretcher` with the same changes at the same samples, in odd blocks | Bit for bit. One run starts at the top of the range, and one has 403 random changes in 60000 samples |
| The largest lag, sample by sample at 44.1, 48 and 96 kHz | Within the latency, and within a sixteenth of a window of it |
| VST3 and the Audio Unit | The same samples as CLAP |

The tests failed for a latency that was one sample too long or too short for the lag, a pitch formula that was slightly off, and swapped channels.

## Why it doesn't stretch time

CLAP, VST3 and Audio Units give a plugin a block and want as many samples back. Slowing down needs a buffer that grows without end, and speeding up needs input that hasn't come. What a plugin could still offer:

- **A bounded effect,** such as a tape stop, which slows down into a buffer of a fixed size and then catches up. `set_ratio` allows it.
- **ARA 2,** Celemony's extension, with which a plugin reads a whole clip and renders it at another length. audio-plugin doesn't support it.
