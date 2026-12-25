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

- **Changes to miniaudio.h:** `tools/header_changes.jai` has them, all in the JACK backend. They're in archives built from now on, and not in the package 0.11.26-1.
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
| `jack.jai` | See below. Only with `run.sh`, where there's a JACK library and its server |
| `virtual_devices.jai`, a cable | See below. Only with `run.sh`, or with a virtual cable in CI |
| `decode.jai` | WAVs written in the test, decoded exactly, in other channels and rates. What converting a rate costs in level. Junk, empty and missing files refused |

- **PulseAudio:** two tones on two channels come back from a virtual sink with the right pitch. The level is within 1%, and nothing else is above 0.5% of it. That's with floats at 48 kHz, and with 16 bits from 44.1 to 32 kHz. Other tests list the devices, start again, look at the thread, ask for a device that isn't there, and take one away while it plays.
- **JACK:** a JACK client in the test is the sound card, so every sample of a ramp can be compared, with no tolerance, at 44.1 and 48 kHz. Where miniaudio converts the rate, tones are compared as above. Also both at once, 1, 2 and 6 channels, blocks of 64 to 4096 frames that change while it runs, starting again, names and formats, no server, a server that's killed while a device runs, and opening that fails, also for want of memory: the test program's own `malloc` refuses one allocation of miniaudio's then, and checks that everything allocated meanwhile is freed. Each test starts a server of its own without hardware. On developers' Linux x64 machines, the first 11 tests passed with PipeWire 1.6.12, and all 12 with jackd2 1.9.22 from conda-forge and its dummy driver (Jacket 0.44.0). CI has jobs for jackd2 1.9.20 and for PipeWire 1.0.5. There, PipeWire passed the first 11 in an earlier version, and jackd2 hasn't been seen passing.
- **A cable:** the same two tones, on every system, through a device whose sound comes back from a recording device. Also the pace of playing, starting again and a missing device. CI does this with Core Audio on ARM and Intel Macs, with WASAPI, DirectSound and WinMM, and with PulseAudio. The tones are lower where rates are converted, as miniaudio's converter takes a little of their level.
- **The rate** is judged on every call: never more than three periods ahead of the clock, and back within three periods of the right place at the end. A busy machine only makes calls late, so it can't fail the test. A clock that was 3% fast or 4% slow failed in every run, and one that was 2% fast passes.
- **A mistake on purpose,** one sample off in the output, fails 5 tests. 13 others, such as a wrong device, rate, channel, level or pitch, or a recording of NaN, each fail a test with virtual devices.
- **Beside the others:** one program links this with every other binding in the repository, and runs.

## Virtual cables on Windows and macOS

GitHub's machines have no sound hardware, and the cables are other people's drivers, so these tests run only when they're asked for:

```sh
gh workflow run miniaudio.yml --ref <branch> -f cable=windows   # or macos
```

| System | Cable | How it gets there |
|---|---|---|
| Windows | [VB-CABLE](https://vb-audio.com/Cable/) by VB-Audio Software, which is donationware | Downloaded from its maker and installed, and the runner's user is allowed to record |
| macOS | [BlackHole](https://github.com/ExistentialAudio/BlackHole) by Existential Audio | Built from its GPL-3.0 source under another name, as its ready-made installer reserves all rights |

- **The scripts** are in [.github/virtual-cable](https://github.com/PowerUser64/jai-libs/tree/trunk/.github/virtual-cable). They pin what they download by SHA-256, and refuse to run anywhere but on GitHub's own machines.
- **Nothing of the cables is kept:** no package, cache or artifact has any of it.

## Trying it on real hardware

`check_hardware` ran on real speakers and a real microphone on Linux x64: the tone was heard, and it printed `OK`. It can print `NOT HEARD` because of the microphone, as it did there at first.

JACK, Core Audio, WASAPI, DirectSound and WinMM have only opened virtual devices.

| Try | Look for |
|---|---|
| `.build/check_hardware out-loud` | `OK`: it plays a quiet tone and finds it in what the microphone hears |
| `.build/list_devices` | All devices, with the right default |
| `.build/sine out-loud` | A clean tone of 440 Hz |
| `.build/record 5`, then play `record.wav` | What was said |
| Short periods, `exclusive`, and unplugging a device | The real latency, and errors instead of crashes |
