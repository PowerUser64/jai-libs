# soloud

Jai bindings for [SoLoud](https://github.com/jarikomppa/soloud), an audio engine for games: it plays and mixes sounds, places them in 3D, has filters, buses and queues, and makes speech and retro sounds by itself. It also renders into memory, without a sound card. This is its master at commit `e82fd32`, as its last release is from 2020.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | zlib, with bundled parts under others that ask for nothing more: [details](#license) |
| **At run time** | On Linux the C library, on Windows the Visual C++ runtime, and the system's audio libraries, if there are any: [details](#what-it-needs-on-each-platform) |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

**Use a version after e82fd32-1.** With some settings, e82fd32-1 can crash, hang, or write outside its memory, and its 3D sound is wrong: [details](CHANGELOG.md#after-e82fd32-1).

This says a sentence through the default device, or does nothing audible if there isn't one:

```jai,no_run
#import "Basic";
#import "soloud";

main :: () {
    engine: Soloud;
    is_null, error := init_or_null(*engine);   // a real device, or the null driver if there isn't one
    defer close(*engine);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    speech := make_soloud_speech("Hello from Jai");
    defer close(*speech);
    voice := play(engine, speech, volume = 0.8);
    set_pan(voice, -0.5);

    if !is_null while is_valid(voice) sleep_milliseconds(10);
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs soloud` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=soloud&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `soloud/`, or put `soloud/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name soloud --module bindings/soloud --min-release-age 0`, then `jaic modules/soloud/build.jai -interp -- libs soloud`. Then `jacket run`, or compile with `-import_dir modules/soloud/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## Rendering without a device

With the null driver, time moves only when you mix, so this runs as fast as the computer can:

```jai,ignore
engine: Soloud;
init(*engine, .NULL_DRIVER, sample_rate = 48000, channels = 2);
defer close(*engine);

speech := make_soloud_speech("Rendered offline");
defer close(*speech);
play(engine, speech);

// Until every voice has ended, in a new buffer from context.allocator: interleaved stereo float32.
// There's a limit, for looping sounds.
samples := render_until_finished(engine, max_seconds = 30);
defer array_free(samples);

// Or a fixed time, in a new buffer.
next := render(engine, 1.5);
defer array_free(next);

// Or into your own buffer, of any length. It returns the number of frames.
buffer: [4096] float32;
mix(engine, buffer);
```

- **Levels:** a mono source in the middle has 0.707 of its level on each side, and SoLoud's soft clipper changes it a little. For exact levels, give `flags = cast(Soloud_Flags) 0`, and call `set_post_clip_scaler(engine, 1)`. A voice begins one sample late.
- **The CPU's mode for tiny numbers** stays as it is on your thread with the null driver.

## API

[module.jai](module.jai) documents each of these.

| Area | Calls |
|---|---|
| Engine | `init(*engine, backend, flags, sample_rate, buffer_size, channels)`, `init_or_null`, `close(*engine)`, `backend_id`, `backend_name`, `backend_channels`, `backend_sample_rate`, `set_global_volume`, `fade_global_volume`, `stop_all`, `pause_all`, `voice_count`, `set_main_resampler` |
| Rendering | `mix(engine, [] float32 or [] s16)`, `render(engine, seconds)`, `render_until_finished(engine, max_seconds)` |
| Loading | `load_wav(path or [] u8)`, `wav_from_samples([] float32, [] s16 or [] u8, sample_rate, channels)`, `load_wav_stream(path or [] u8)`, `load(source, path or [] u8)`, `make_soloud_wav`, `make_soloud_wav_stream`, `length`. WAV, FLAC, MP3 and Ogg Vorbis |
| Synthesis | `make_soloud_speech(text)`, `set_text`, `set_params`, `make_sfxr(preset, seed)`, `load_preset`, `load_params`, `make_soloud_noise(type)`, `make_vic`, `make_vizsn(text)`, `make_monotone`, `make_ted_sid` |
| Any source | `close(*source)`, `set_volume`, `set_looping`, `set_auto_stop`, `set_loop_point`, `set_filter`, `clear_filter`, `set_inaudible_behavior`, `set_3d_*`, `stop` |
| Playing | `play(engine, source, volume, pan, paused)` returns a `Voice`; `play_clocked`, `play_background`, `play_3d`, `play_3d_clocked` |
| A `Voice` | `is_valid`, `stop`, `seek`, `set_volume`, `set_pan`, `set_pan_absolute`, `set_channel_volume`, `set_relative_play_speed`, `set_pause`, `set_looping`, `set_protect`, `set_delay_samples`, each `get_` counterpart, `overall_volume`, `loop_count`, `stream_time`, `stream_position`, `info` |
| Faders | `fade_volume`, `fade_pan`, `fade_relative_play_speed`, `oscillate_volume`, `oscillate_pan`, `oscillate_relative_play_speed`, `schedule_stop`, `schedule_pause` |
| Groups | `make_voice_group`, `add`, `is_empty`, `close(*group)`. A group works wherever a `Voice` does |
| Buses | `make_soloud_bus`, `play(engine, bus)`, then `play(bus, source)`, `annex`, `set_channels`, `calc_fft`, `wave_data`, `approximate_volume` |
| Queues | `make_soloud_queue(sample_rate, channels)`, `play(engine, queue)`, then `play(queue, source)`, `queue_count`, `is_playing`, `set_params_from` |
| 3D | `set_3d_listener`, `set_3d_listener_position`, `set_3d_source`, `set_3d_source_position`, `set_3d_min_max_distance`, `set_3d_attenuation`, `set_3d_sound_speed`, `update_3d_audio` |
| Filters | `make_biquad_filter`, `make_echo_filter`, `make_lofi_filter`, `make_flanger_filter`, `make_freeverb_filter`, `make_bassboost_filter`, `make_robotize_filter`, `make_waveshaper_filter`, `make_dc_removal_filter`, `make_fft_filter`, `make_duck_filter`, `make_eq_filter` and `set_band`; `set_filter`, `set_global_filter`, `close(*filter)` |
| Filter parameters | `set_filter_parameter`, `get_filter_parameter`, `fade_filter_parameter`, `oscillate_filter_parameter`, on a voice or the engine, with `Biquad_Param.FREQUENCY` and so on; `filter_param_count`, `filter_param_name`, `filter_param_max`, `filter_param_min` |

- **Sources and filters** are small handles. Each kind of source, such as `Soloud_Wav`, `Soloud_Speech` or `Soloud_Bus`, works where an `Audio_Source` is wanted, and each filter where a `Soloud_Filter` is. So does a pointer to one.
- **A group** works wherever a `Voice` does.

## Good to know

- **Errors** are a `Soloud_Error`, returned last, with a `kind` to branch on and a message. `error_text(error)` gives one line. They never need freeing.
- **Closing:** `close(*x)` is safe twice, and after a failed call. A copy of a handle is the same object, so close only one of them, and don't use the other after that. A closed or empty engine, source or filter gives an error, or an assertion where a call can't return one.
- **After its engine is closed, don't use a `Voice` or `Voice_Group` at all.** That can crash, as nothing can tell that the engine is gone. A source can only be closed then. `defer` closes groups in time if they're made after the engine.
- **A filter must outlive** the voices that use it.
- **A voice that has ended** does nothing, and gives zeros. So does an empty `Voice`, which is what you get from a bus that isn't playing.
- **Only one engine at a time** can use a real device. Those with the null driver are independent.
- **Samples of your own:** `Soloud_Wav` takes all of the first channel and then all of the second, and not interleaved ones. `mix` gives interleaved ones. `sample_rate` has to be above 0, and there can be 1 to 8 channels.
- **A slot, channel or band that doesn't exist** is an error where the call can return one, and is ignored otherwise. `get_filter_parameter` gives 1 for a slot without a filter.
- **Memory:** `render` and `render_until_finished` return memory from `context.allocator`. `calc_fft` and `wave_data` are good until the next mix. SoLoud's own state comes from its own allocator, and `close` frees it.
- **Messages:** on Linux, the ALSA library may print `ALSA lib ...` while a device is looked for. That's harmless.

## What it needs on each platform

| Platform | Drivers, beside the null driver | What it needs |
|---|---|---|
| Linux | miniaudio | PulseAudio, ALSA or JACK, which are loaded when a device is opened. Without them, that's an error |
| macOS | CoreAudio | AudioToolbox and CoreFoundation, which are part of it |
| Windows | WASAPI, WinMM | ole32 and winmm, which are part of it, and the Visual C++ runtime |

No development packages are needed.

## Limits

| What | What happens |
|---|---|
| Voices mixed at once | 16, and up to 1023 with `set_max_active_voice_count`. A playing bus is one of them: with 16 buses, nothing on them is heard. If more have to be mixed than can be, such as 17 buses, as many as can be are |
| A voice at more than 512 times the output's sample rate, by its play speed or by Doppler, or at no speed | Silent |
| A source that comes nearer at the speed of sound or faster, or a listener that goes away that fast | Silent. `set_3d_sound_speed` sets the speed, at first 343 units a second |
| NaN and infinity in a source's samples or a filter's output | Such a sample is 0, also before it gets into a filter |
| NaN and infinity in a volume or a position | That voice is silent, and the others go on |
| An inaudible, looping voice that keeps its place, with nothing to play after its loop point | Stays silent |
| `seek` before the start or past the end | Goes to the start or the end |
| `seek` forward at speed 1, in a sound that's in memory and has another sample rate than the engine | A little off, and more the longer it has played: about 25 ms after 30 s, and 150 ms after 5 minutes, with 44.1 kHz in an engine at 48 kHz. Back is exact, so seek to 0 first |
| `seek` after a play speed of NaN, in a sound that's in memory | Stays where it is |
| A loop point below 0 | Loops the whole sound |
| A loop point late in a long MP3 stream | Each loop can take longer than the sound that's due, which you hear as a gap: 90 ms in a 3-minute file that loops from 160 s. Use Ogg, FLAC or WAV, or load it into memory |
| A stream that loops only its last few samples | Can take far longer than it lasts. Load it into memory |
| Sources that move with the listener | The listener's velocity shifts their pitch too. Set their Doppler factor to 0 |
| A minimum distance of 0, with `INVERSE` or `EXPONENTIAL` | Silent everywhere but at the listener's own place, as the formulas say |
| A maximum distance below the minimum, or a rolloff below zero | Can make a source louder than it is |
| Panning in 3D | Gentle: a source straight to the right is still heard a little on the left, one behind you is quieter than one in front, and one at your own place is as loud as half of one on each side |
| A filter with a parameter of NaN | Silent until you set it anew |
| Openmpt, and sources, colliders and attenuators of your own | Not available |
| Songs for `Ay` | Can't be loaded. `C.Ay_create` is only in the raw API |
| Real audio devices | Not tested. The tests use the null driver |

[UPSTREAM.md](UPSTREAM.md) says what this library changes in SoLoud, such as the gain by distance and the Doppler effect.

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`. None needs a device.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | Mixes a sound on the null driver and checks it. With `--play`, plays it |
| [render_to_wav](examples/render_to_wav.jai) | Renders into a WAV file |
| [play_tone](examples/play_tone.jai) | Plays a tone, on the device if there is one |

## The raw C API

It's in `soloud/c`, with upstream's names. Handles pass straight to it:

```jai,ignore
C :: #import "soloud/c";
print("%\n", C.Soloud_getVoiceCount(engine.ptr));
```

## Using it at compile time

On Linux x64, `#run` can call everything here with the null driver, for example to render speech while compiling. The program still links SoLoud statically. It needs `lib/linux-x64/libsoloud.so`, which comes with the compiled library. Without it, such a call gives an error: a library of the system's is never loaded instead.

## Testing

Each package is built and tested on all five platforms, and isn't published if a test fails on one. The tests render into memory and compare levels, pitch and timing. [MAINTAINING.md](MAINTAINING.md) says how the library is built. [CHANGELOG.md](CHANGELOG.md) says what sounds different after an update.

## License

SoLoud is under the [zlib/libpng license](vendor/licenses/soloud-LICENSE), which asks nothing of a program that you distribute. The libraries in it ask nothing more: dr_wav, dr_mp3, dr_flac, stb_vorbis and miniaudio are in the public domain or under MIT-0, as you choose, the speech synthesizer and the AY player are in the public domain, tedplay is under the Unlicense, and vizsn under the WTFPL. The FFT is Takuya Ooura's, free for any use, and the FFT filters are based on Stephan M. Bernsee's code, under the Wide Open License. Upstream has [a page on this](http://soloud-audio.com/legal.html). The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
