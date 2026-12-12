# miniaudio for Jai

Live audio in and out, with a Jai procedure called on the audio thread for every period: playback, capture and full-duplex devices on WASAPI (Windows), Core Audio (macOS), and PulseAudio, ALSA or JACK (Linux, which reaches PipeWire through its PulseAudio, ALSA or JACK service); device enumeration; latency settings; and decoding of WAV, FLAC and MP3. Built on [miniaudio](https://github.com/mackron/miniaudio) 0.11.26, statically linked.

## Quick start

```jai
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
    audio, error := open_miniaudio();      // the first audio system that starts here
    defer close(*audio);

    sine: Sine;
    device, device_error := open_device(*audio, .{kind = .PLAYBACK, playback_channels = 2}, *sine, play);
    defer close(*device);
    if device_error.kind != .NONE { print("%\n", error_text(device_error)); return; }
    sine.step = 2 * PI * 440 / device.sample_rate;

    start(*device);
    sleep_milliseconds(1000);
}
```

`jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main` plays a second of A4. [examples/sine.jai](examples/sine.jai) is the same, but plays into the null device unless given `out-loud`.

## Getting it into a project

1. Copy `bindings/miniaudio/` into `modules/` beside your program. It needs nothing else.
2. Or `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or `jacket dep add https://github.com/PowerUser64/jai-libs --name miniaudio --module bindings/miniaudio`, then `jacket run`.

## What you need

Jacket 0.45.0 and the platform's linker. Nothing else at link time on any platform:

| Platform | Linked | Loaded at run time |
|---|---|---|
| Linux | libc's `m`, `pthread`, `dl` | `libpulse`, `libasound` or `libjack`, with `dlopen`, when a context opens. None needs to be installed for the program to start; without them only the null backends work. No development packages needed |
| macOS | CoreFoundation, CoreAudio, AudioToolbox: part of the OS | nothing (built with `MA_NO_RUNTIME_LINKING`, which Apple's notarization prefers) |
| Windows | nothing | WASAPI's COM libraries, DirectSound, WinMM, by miniaudio itself |

`ldd` on a Linux program using it shows only libc and libm.

## What the standard library has, and why this binding exists

Jacket's stdlib was checked first (0.44.0, `stdlib/`):

- **`Sound_Player`** plays mixed sound effects and streams: output only, through a queue it fills from its own update loop (`audio_output_submit` of 16-bit buffers, `backend.jai`), with no callback of yours on the audio thread, no capture and no duplex. It fixes the rate at 44100 on macOS and Windows and takes 2, 6 or 8 channels only. On Linux it links `libasound` at link time (`#library,system,link_always "asound"`), so a consumer needs ALSA's development library to link.
- **`Extensions/Audio_Stream`** decodes WAV and Ogg Vorbis files. No devices.
- **`SDL`** (SDL 2) and **`Extensions/SDL3`** have callback playback and capture, but bind the system's shared SDL (`#library,system "SDL2"`, `#system_library "SDL3"`), which every user would have to install. SDL3's capture and playback streams are separate devices with no shared clock, so it has no full-duplex callback.
- **`Wav_File`** and **`stb_vorbis`** decode WAV and Vorbis. Nothing in the stdlib reads FLAC or MP3.

So low-latency capture and duplex, with a callback, statically linked and needing nothing installed, needed a binding. miniaudio's decoders are kept for FLAC and MP3 (and WAV, which comes with them); Vorbis is left to the stdlib.

## The API

| | |
|---|---|
| Context | `open_miniaudio(backends: ..Miniaudio_Backend)`, `close(*audio)`, `audio.backend` |
| Devices | `playback_devices(*audio)`, `capture_devices(*audio)` (each `Miniaudio_Device_Info`: `name`, `is_default`, `id`), `free_devices`, `native_formats(*audio, kind, *info)` |
| A device | `open_device(*audio, config, user, callback)`, or `open_device(config, user, callback)` on a context of its own; `start`, `stop`, `is_started`, `close` |
| Its settings | `Miniaudio_Device_Config`: `kind` (`.PLAYBACK`, `.CAPTURE`, `.DUPLEX`, `.LOOPBACK`), `sample_rate`, `playback_channels`, `capture_channels`, `period_frames` or `period_ms`, `periods`, `profile` (`.LOW_LATENCY`, `.CONSERVATIVE`), `exclusive`, `playback_device`, `capture_device`, `clip`, `silence_output`, `fixed_size_callback`, `flush_denormals`. Zeros mean the device's own |
| What it settled on | `Miniaudio_Device`: `backend`, `format`, `sample_rate`, `playback_channels`, `capture_channels`, `period_frames`, `periods`, `device_sample_rate`, `playback_name`, `capture_name` |
| Decoding | `decode_audio_file(path, channels, sample_rate)`, `decode_audio(bytes, ...)`: WAV, FLAC, MP3 to interleaved float, converted to the channels and rate asked for; `free_decoded_audio` |
| Other | `miniaudio_version()`, `backend_name(backend)`, `backend_enabled(backend)`, `error_text(error)` |

**The callback** is `(user: *T, output: [] S, input: [] S, frames: int)`, where `S` is `float`, `s16`, `s32` or `u8` and picks the device's format; miniaudio converts to and from whatever the hardware uses. Samples are interleaved. `output` is empty for capture and `input` for playback. It runs on miniaudio's thread, in a new `#Context` with a 4 KB page of temporary storage, reset after each call, and the logger that was current at `open_device`. With `fixed_size_callback` (the default), every call is exactly one period.

**Errors** are `Miniaudio_Error`: a `kind` to branch on (`NOT_OPEN`, `INVALID_ARGUMENT`, `NO_BACKEND`, `NO_DEVICE`, `FORMAT_NOT_SUPPORTED`, `DEVICE_KIND_NOT_SUPPORTED`, `SHARE_MODE_NOT_SUPPORTED`, `DEVICE_IN_USE`, `DEVICE_FAILED`, `FILE`, ...), miniaudio's `code`, and a `message` naming the procedure.

**Memory:** miniaudio allocates contexts, devices and decoded frames with `malloc`, and `close` frees them. Device lists and decoded audio are copied into `context.allocator`, so `,, temp` works. Names in `Miniaudio_Device` are borrowed until `close`.

**The null backends.** `.NULL` is miniaudio's: it keeps real time with a timer, plays into nothing and captures silence. `.NULL_LOOPBACK` is this binding's (in [tools/shim/jai_miniaudio.c](tools/shim/jai_miniaudio.c)): miniaudio's null device with its read and write wrapped, so what a duplex device plays comes back as its input, a fixed number of frames later. One device at a time, duplex only. Both let a program or a test run its real audio path on a machine with no sound card.

**`#run`:** not supported. There's no shared build, and audio devices call back on threads of their own, which compile-time code can't take.

**Logging:** miniaudio's own log isn't forwarded. On Linux, libasound itself may print `ALSA lib ...` lines to stderr while miniaudio probes devices; they're harmless.

**The raw API** is `C :: #import "miniaudio/c";`: the flat C API of [tools/shim/jai_miniaudio.h](tools/shim/jai_miniaudio.h), not miniaudio's own. miniaudio's structs hold every backend's state in unions, whose layout differs on each platform, so declarations generated from `miniaudio.h` would be right on one platform only. The shim's types are the same everywhere. Everything of miniaudio's is compiled `static` in the archive (`MA_API` is `static`), so its symbols can't clash with another copy of miniaudio in the same program (SoLoud's, for one, which is also hidden).

**Changed after 0.11.26-1:** in the raw module, the parameters `_context` and `device` are `audio_context` and `audio_device`. Only calls that name them have to change: `C.device_close(device = d)` is `C.device_close(audio_device = d)`.

## How it was checked

`jacket test` (26 tests, no sound card needed) runs:

- [tests/null_backend.jai](tests/null_backend.jai): a playback device at 44100 Hz, 3 channels, periods of 441 frames, 2 periods, reporting exactly that; every call exactly 441 frames; the rate judged on every call: never more than three periods ahead of the clock, and back within three periods of where a right device is (one period ahead of the clock since its first call) in the last quarter of the run, which goes on past 1 s, up to 10 s and half a second more, until it is. So a stalled runner, which only makes calls late, can't fail it, while a clock 3% fast or 4% slow does (measured: 25/25 and 15/15 runs failed, and 5% slow 40/40; 2% fast passes); that judgement is also checked on made-up runs; nothing more after `stop`; the callback's temporary storage working. Capture at 16 kHz in s16: silence, in 160-frame periods. Duplex: input and output in the same calls, with the right sample counts. Restarting. Enumeration by name and opening by id. miniaudio's defaults (48000 Hz, stereo, 480 frames low-latency, 4800 conservative). Zero values, double `close`, bad configs and backends, and `.LOOPBACK` refused by the null backend.
- [tests/loopback.jai](tests/loopback.jai): through `.NULL_LOOPBACK`, a ramp of exact values (multiples of 1/4096) comes back sample for sample, on every channel, in float stereo, s16 mono and s32 with four channels, after exactly two periods (512, 960 and 256 frames); `clip` clamping 3.0 to 1.0 and not when off; a second device refused as in use.
- [tests/decode.jai](tests/decode.jai): WAVs written in the test, decoded to x / 32768 exactly; mono to stereo; 8 kHz to 16 kHz; a file; junk, empty and missing files refused.
- The doc examples in [module.jai](module.jai).

A mutation, offsetting the output slice the callback gets by one sample, fails 5 of them.

Locally on linux-x64 (both toolchains of the time: the 0.44.0 release and a source checkout), the tests passed, and enumeration on the real system lists ALSA's devices (this machine's PulseAudio server isn't running, so PulseAudio and JACK fail cleanly). Nothing was played out loud. In a copy of tests/integration/all_bindings.jai with miniaudio added, every binding linked and passed in one program, the loopback ramp included.

### What only real hardware can show

CI runners have no sound devices, so CI proves the API, the callback thread and context, timing on miniaudio's clock, the duplex path and format conversion, on all five platforms, with the null backends. It can't prove that WASAPI, Core Audio, PulseAudio, ALSA or JACK open a real device, the latency they actually reach, behaviour when a device is unplugged, or exclusive mode. To check by hand: `examples/list_devices.bin`, `examples/sine.bin out-loud` and `examples/record.bin 5`, then listen to `record.wav`.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Tests and examples ran here, and in CI |
| linux-arm64, macos-arm64, macos-x64, windows-x64 | Archives built, and the examples and tests run against them, by publish-prebuilts run 47656138717 (all five green); then miniaudio.yml on all five (run 47657596553). On Jacket 0.45.0, the tests and examples ran on all five in integration run 48505388574 |

## Regenerating

- `jaic tools/build_libs.jai -interp [-- force]` downloads miniaudio 0.11.26 (checked by SHA-256) and compiles `tools/shim/jai_miniaudio.c`, which includes it, into `lib/<platform>/`. Linux archives here were built with `zig cc -target <cpu>-linux-gnu.2.28` as `cc`, for a glibc 2.28 floor. Left out: the engine, node graph and resource manager (use bindings/soloud for high-level playback), encoding, and waveform generation.
- `jaic tools/generate.jai -interp` regenerates `c/module.jai` from the shim's header.

## License

miniaudio is in the public domain, or under MIT No Attribution, at your choice, as its `LICENSE` says (copied to [vendor/LICENSE-miniaudio](vendor/LICENSE-miniaudio)); the dr_wav, dr_flac and dr_mp3 code inside it is under the same terms. The shim and this binding are MIT, like the rest of the repository.
