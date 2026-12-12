# Maintaining miniaudio

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/miniaudio in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/miniaudio). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests. They need no sound card | Jacket and a linker |
| `tests/virtual/run.sh jacket test` | Also runs those with virtual devices, beside a sound server of its own. Nothing can be heard | Linux, `pactl`, and PulseAudio or PipeWire with WirePlumber 0.5 |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source | `cc`, or `cl` from a Visual Studio prompt |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from the header in `tools/shim/` | libclang |

## How it's built

`tools/build_libs.jai` downloads miniaudio 0.11.26, checks its SHA-256, and compiles `tools/shim/jai_miniaudio.c`, which includes it.

- **Why a C API of our own:** miniaudio's structs hold every backend's state in unions, so declarations made from `miniaudio.h` would be right on one platform only.
- **Names:** everything of miniaudio's is `static` in the archive.
- **macOS:** built with `MA_NO_RUNTIME_LINKING`, which Apple's notarization prefers.
- **`.NULL_LOOPBACK`** is ours: miniaudio's null device with its read and write wrapped, so that what's played comes back after a fixed number of frames.
- **Linux:** for an older glibc, compile with `zig cc -target <cpu>-linux-gnu.2.28` as `cc`.

- **Closing a running device on PulseAudio** stops it first, in `module.jai`. miniaudio 0.11.26 waits for its thread without waking it, and if the device was unplugged, nothing else does: `close` never returned.

## Why this binding exists

Jacket's standard library had nothing that records or calls back on the audio thread without a shared library, as of 0.44.0:

| Module | What's missing |
|---|---|
| `Sound_Player` | Only plays, from a queue. 44.1 kHz on macOS and Windows. On Linux, programs need ALSA's development package to link |
| `SDL`, `Extensions/SDL3` | They need SDL's shared library. SDL3 has no callback for playing and recording at once |
| `Extensions/Audio_Stream`, `Wav_File`, `stb_vorbis` | Only files, and no FLAC or MP3 |

## How it was checked

| Tests | What they check |
|---|---|
| `null_backend.jai` | Devices with the settings that were asked for, calls of exactly one period, the rate, silence when recording, matching input and output, restarting, devices by name and ID, defaults, nothing after `stop`, zero values and refusals |
| `loopback.jai` | A ramp of exact values comes back sample for sample, on every channel and in three formats, after exactly two periods. Clipping, and a second device refused |
| `virtual_devices.jai`, PulseAudio | See below. Only with `run.sh` |
| `virtual_devices.jai`, ALSA | Every sample is right in a file that it plays into, and from one that it records from. Only with `run.sh` |
| `decode.jai` | WAVs written in the test, decoded exactly, in other channels and rates. Junk, empty and missing files refused |

- **PulseAudio:** two tones on two channels come back from a virtual sink with the right pitch. The level is within 1%, and nothing else is above 0.5% of it. That's with floats at 48 kHz, and with 16 bits from 44.1 to 32 kHz. Other tests list the devices, start again, look at the thread, ask for a device that isn't there, and take one away while it plays.
- **The rate** is judged on every call: never more than three periods ahead of the clock, and back within three periods of the right place at the end. A busy machine only makes calls late, so it can't fail the test. A clock that was 3% fast or 4% slow failed in every run, and one that was 2% fast passes.
- **A mistake on purpose,** one sample off in the output, fails 5 tests. 13 others, such as a wrong device, rate, channel, level or pitch, or a recording of NaN, each fail a test with virtual devices.
- **Beside the others:** one program links this with every other binding in the repository, and runs.

## Trying it on real hardware

On 2026-12-11, `check_hardware` ran on real speakers and a real microphone on Linux x64. The tone was heard, and it printed `OK`. A first try printed `NOT HEARD`, because of the microphone.

CI's machines have no sound devices, so WASAPI, Core Audio and JACK have never opened one.

| Try | Look for |
|---|---|
| `examples/check_hardware.bin out-loud` | `OK`: it plays a quiet tone and finds it in what the microphone hears |
| `examples/list_devices.bin` | All devices, with the right default |
| `examples/sine.bin out-loud` | A clean tone of 440 Hz |
| `examples/record.bin 5`, then play `record.wav` | What was said |
| Short periods, `exclusive`, and unplugging a device | The real latency, and errors instead of crashes |
