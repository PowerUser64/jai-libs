# miniaudio

Jai bindings for [miniaudio](https://github.com/mackron/miniaudio) 0.11.26, for live audio in and out. A Jai procedure of yours is called on the audio thread for every piece of sound, to play it, record it, or both at once. It also decodes WAV, FLAC and MP3 files. For mixing sounds in a game, [soloud](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/soloud) does more by itself.

**Playing and recording work on Linux, macOS and Windows.** CI has played tones through each system's own audio, into virtual devices, and compared what came back. On real hardware it was tried once, on Linux x64.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | Public domain (Unlicense) or MIT-0, as you choose: [details](#license) |
| **At run time** | The system's audio libraries, if there are any: [details](#what-it-needs-on-each-platform) |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

This plays a second of A4 through the default device:

```jai,no_run
#import "Basic";
#import "Math";
#import "miniaudio";

Sine :: struct { phase: float64; step: float64; }

play :: (sine: *Sine, output: [] float, input: [] float, frames: int) {
    for f: 0..frames - 1 {
        sample := cast(float) (0.2 * sin(sine.phase));
        sine.phase += sine.step;
        output[f * 2] = sample;
        output[f * 2 + 1] = sample;
    }
}

main :: () {
    audio, error := open_miniaudio();   // The first audio system that starts here.
    defer close(*audio);

    sine: Sine;
    config := Miniaudio_Device_Config.{kind = .PLAYBACK, playback_channels = 2};
    device, device_error := open_device(*audio, config, *sine, play);
    defer close(*device);
    if device_error.kind != .NONE { print("%\n", error_text(device_error)); return; }
    sine.step = 2 * PI * 440 / device.sample_rate;

    start(*device);
    sleep_milliseconds(1000);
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs miniaudio` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=miniaudio&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `miniaudio/`, or put `miniaudio/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name miniaudio --module bindings/miniaudio --min-release-age 0`, then `jaic modules/miniaudio/build.jai -interp -- libs miniaudio`. Then `jacket run`, or compile with `-import_dir modules/miniaudio/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these.

| Call | What it does |
|---|---|
| `open_miniaudio(backends)`, `close(*audio)` | Starts an audio system: the best one, or the first of yours that works |
| `playback_devices(*audio)`, `capture_devices(*audio)`, `free_devices`, `native_formats(*audio, kind, *info)` | The devices, and their formats |
| `open_device(*audio, config, user, callback)`, `close(*device)` | Opens a device. Without `audio`, it starts an audio system of its own |
| `start`, `stop`, `is_started` | |
| `decode_audio_file(path, channels, sample_rate)`, `decode_audio(bytes, ...)`, `free_decoded_audio` | WAV, FLAC or MP3 as interleaved floats, in the channels and rate that you ask for |
| `miniaudio_version()`, `backend_name(backend)`, `backend_enabled(backend)`, `error_text(error)` | |

`Miniaudio_Device_Config`, where 0 means the device's own:

| Field | Meaning |
|---|---|
| `kind` | `.PLAYBACK`, `.CAPTURE`, `.DUPLEX` for both, or `.LOOPBACK` for what the computer plays |
| `sample_rate`, `playback_channels`, `capture_channels` | miniaudio converts to what the hardware uses |
| `period_frames` or `period_ms`, `periods`, `profile` | How much sound at a time, and so the latency |
| `playback_device`, `capture_device` | From the lists of devices |
| `exclusive`, `clip`, `silence_output`, `fixed_size_callback`, `flush_denormals` | See `module.jai` |

The opened `Miniaudio_Device` says what it settled on, such as `sample_rate`, `period_frames` and `playback_name`.

**The callback** is `(user: *T, output: [] S, input: [] S, frames: int)`. `S` is `float`, `s16`, `s32` or `u8`, and sets the device's format. Samples are interleaved. `output` is empty when recording, and `input` when playing.

## Good to know

- **The callback runs on miniaudio's own thread,** so share data with it as with any other thread, for example through [realtime](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/realtime). Don't wait or allocate in it. It has a context of its own, with 4 KB of temporary storage that's reset after each call, and the logger that was set at `open_device`.
- **Without a sound card:** the backend `.NULL` plays into nothing and records silence, in real time. `.NULL_LOOPBACK` gives what a `.DUPLEX` device plays back as its input, for one device at a time. So programs and tests can run their audio code anywhere.
- **Errors** are a `Miniaudio_Error`, with a `kind` to branch on and a message that names the procedure.
- **Memory:** lists of devices and decoded audio come from `context.allocator`. miniaudio's own state comes from `malloc`, and `close` frees it. The names in a `Miniaudio_Device` are good until `close`. Closing twice is safe.
- **Converting rates costs treble.** miniaudio draws straight lines between samples. Between 44.1 and 48 kHz, a tone of 1 kHz keeps 99.8% of its level, one of 5 kHz 96%, and one of 10 kHz about 85%, which is 1.5 dB less. Leave `sample_rate` at 0 to get the device's own rate, or convert with [soxr](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/soxr).
- **Permission to record:** Windows and macOS ask their user who may use the microphone. Without permission, opening the device fails on Windows. WASAPI, which is tried first, gives an error of the kind `.DEVICE_FAILED` whose message names the setting. WinMM gives `.DEVICE_FAILED` without the reason, and DirectSound only `.OTHER`. What macOS gives then is untested.
- **Unplugging a device on PulseAudio:** a device that you chose from the list stops calling your callback then, but `is_started` stays true, as miniaudio doesn't notice. If it matters, watch whether the callback still runs. A default device moves to another by itself.
- **Messages:** on Linux, the ALSA library may print `ALSA lib ...` while devices are looked for. That's harmless. miniaudio's own log isn't passed on.

## What it needs on each platform

| Platform | Linked | Loaded when an audio system starts |
|---|---|---|
| Linux | The C library | PulseAudio, ALSA or JACK, also for PipeWire. A program starts without them, but then has only the null backends |
| macOS | CoreFoundation, CoreAudio and AudioToolbox, which are part of it | Nothing |
| Windows | Nothing | WASAPI, DirectSound or WinMM, which are part of it |

No development packages are needed.

## Limits

| What | State |
|---|---|
| Real hardware | Tried once, on Linux x64: a tone was played and recorded. Not on macOS or Windows |
| Latency on real hardware, exclusive mode, unplugging real hardware | Not tested |
| `.DUPLEX` | Tested only on simulated devices. With the systems' own audio, playing and recording are tested as two devices |
| `.LOOPBACK`, on Windows | Not tested |
| The JACK backend | Tested on Linux x64 with a simulated sound card, on developers' machines: with PipeWire 1.6.12's JACK, and with JACK's own server, jackd2 1.9.22, and its dummy driver. Not yet seen passing in CI with jackd2. All sound cards that the server has are one device |
| JACK, in the package 0.11.26-1 | Two faults of miniaudio's, corrected in archives built from source. If opening a device fails, as where there's none of that kind, a JACK client stays behind, and the program can crash when the JACK server stops later. Starting one after another sound card was plugged in fails, and reads past the end of a list |
| JACK, `.DUPLEX` | If the server's blocks become more than five times as large while the device is open, sound is lost. Open it again then |
| PulseAudio or PipeWire without a default source, as with no microphone | miniaudio 0.11.26 can't give the formats of other sources, and calls an opened one "Capture Device". They record all the same |
| Encoding, waveforms, and miniaudio's engine, node graph and resource manager | Not in this build |
| Vorbis | Use the standard library's `stb_vorbis` |
| `#run` | Not supported |

## Examples

Run them from this folder, such as `jaic examples/sine.jai -import_dir .. -exe .build/sine && .build/sine`.

| Example | What it shows |
|---|---|
| [sine](examples/sine.jai) | A tone, into the null device. With `out-loud`, through the speakers |
| [list_devices](examples/list_devices.jai) | The devices of this computer |
| [record](examples/record.jai) | Records for as many seconds as you say, into `record.wav` |
| [check_hardware](examples/check_hardware.jai) | With `out-loud`, plays a quiet tone, records it, and says whether it was there |

## The raw C API

`C :: #import "miniaudio/c"` is a small C API of this binding's own, not miniaudio's, whose structs differ between platforms. It's in `tools/shim/jai_miniaudio.h` [in the repository](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/miniaudio/tools/shim/jai_miniaudio.h). miniaudio's own names are hidden, so it can't clash with another copy in the same program, such as SoLoud's.

## Testing

The tests play and record on simulated devices and check counts, timing and samples, exactly where they can. More tests play tones through PulseAudio, ALSA, Core Audio, WASAPI, DirectSound and WinMM, with virtual devices, and compare pitch and level of what comes back. Those for Linux run with every change, and those for macOS and Windows when a maintainer starts them. If you try it on real hardware, [MAINTAINING.md](MAINTAINING.md#trying-it-on-real-hardware) says what's worth checking. It also says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

miniaudio, with the decoders in it, is in the public domain, or under MIT No Attribution where that isn't possible, as you choose. Neither asks for anything. The text is in [LICENSE-miniaudio](vendor/LICENSE-miniaudio). The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
