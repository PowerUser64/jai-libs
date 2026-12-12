# soloud for Jai

Bindings for the [SoLoud](https://github.com/jarikomppa/soloud) audio engine, at commit `e82fd32` of master (the last tagged release is from 2020): sound playback, offline rendering into a buffer, speech and retro sound synthesis, filters, mixing buses and 3D audio. Linked statically.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs soloud` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

```jai
#import "Basic";
#import "soloud";

main :: () {
    engine: Soloud;
    is_null, error := init_or_null(*engine);     // a real device, or the null driver if there isn't one
    defer close(*engine);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    speech := make_soloud_speech("Hello from Jai");
    defer close(*speech);
    voice := play(engine, speech, volume = 0.8);
    set_pan(voice, -0.5);

    if !is_null while is_valid(voice) sleep_milliseconds(10);
}
```

To get it into a project, the simplest way first:

1. Copy this folder, `bindings/soloud/`, into `modules/` beside your program. It needs nothing else.
2. Or name it on each build: `jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main`. `-import_dir` names the folder that contains the `soloud/` module: `bindings/` in a clone of this repo.
3. Or `jacket dep add <repo> --name soloud --module bindings/soloud`, then `jacket run`.

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin   # add --play to hear it
jaic examples/render_to_wav.jai -import_dir .. -exe examples/render_to_wav.bin && ./examples/render_to_wav.bin
jaic examples/play_tone.jai -import_dir .. -exe examples/play_tone.bin && ./examples/play_tone.bin
jacket test
```

None of them needs an audio device. `hello` mixes its sound on the null driver and checks it, and plays it aloud only with `--play`; `play_tone` plays on the device if there is one. Tests render through the null driver and need no media files.

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C++ compiler for SoLoud, a C++ runtime, or any audio development package.

| Platform | Backends in the archive | What it needs at run time |
|---|---|---|
| Linux | miniaudio, null driver | Nothing to link. miniaudio loads PulseAudio, ALSA or JACK with `dlopen` when you ask for a device, and if none loads you get an error, not a crash |
| macOS | CoreAudio, null driver | AudioToolbox and CoreFoundation, which are part of the OS |
| Windows | WASAPI, WinMM, null driver | ole32 and winmm, which are part of the OS |

Without a working device, libasound itself may print `ALSA lib ...` lines to stderr while miniaudio looks for one. They're harmless.

## Rendering offline

For rendering, use the null driver and call `mix`. Time moves only when you mix, so this runs as fast as the machine can go, with no audio device.

```jai
engine: Soloud;
init(*engine, .NULL_DRIVER, sample_rate = 48000, channels = 2);
defer close(*engine);

speech := make_soloud_speech("Rendered offline");
defer close(*speech);
play(engine, speech);

// Until every voice has ended, in a new buffer from context.allocator: interleaved stereo float32. There's a limit, for
// looping sounds.
samples := render_until_finished(engine, max_seconds = 30);
defer array_free(samples);

// Or a fixed time, in a new buffer.
next := render(engine, 1.5);
defer array_free(next);

// Or into your own buffer, of any length. It returns the number of frames.
buffer: [4096] float32;
mix(engine, buffer);
```

Levels: a mono source at pan 0 gets `cos(45 degrees)`, 0.707, on each side, and the default flags add SoLoud's soft clipper (`0.87x - 0.1x^3`, with a post-scaler of 0.95). For exact levels, pass `flags = cast(Soloud_Flags) 0` and call `set_post_clip_scaler(engine, 1)`. A voice's output starts one sample late, from the resampler.

The null driver also keeps SoLoud from setting flush-to-zero in the FPU flags of your thread. `examples/render_to_wav.jai` is a complete program, writing a WAV file.

## API

Every source (`Soloud_Wav`, `Soloud_Wav_Stream`, `Soloud_Speech`, `Sfxr`, `Soloud_Noise`, `Monotone`, `Ted_Sid`, `Vic`, `Vizsn`, `Soloud_Bus`, `Soloud_Queue`) converts implicitly to `Audio_Source`, and every filter to `Soloud_Filter`, and a pointer to one converts the same way, so these procedures, `close` among them, take any of them. They're small handles: copying one doesn't copy the sound. Procedures that can fail return a `Soloud_Error` last, with `kind` (`.NONE` is zero), `code`, SoLoud's own number, and `message`. `error_text(error)` gives it as one line, in temporary storage.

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

The raw C API stays out of plain imports. To reach it, import it under the name you choose, with upstream's names. It's the module this one uses, so handles pass straight to it:

```jai
C :: #import "soloud/c";
print("%\n", C.Soloud_getVoiceCount(engine.ptr));
```

### Lifetime and memory

- SoLoud allocates its engine, sources and filters with `new`, not `context.allocator`, and `close` frees them. `render` and `render_until_finished` return memory from `context.allocator`, so `,, temp` works on them. `backend_name` and filter parameter names are static. `calc_fft` and `wave_data` are borrowed until the next mix. `error.message` is static or temporary, and never needs freeing.
- `close(*x)` releases an engine, source, filter or voice group and zeroes it. It's safe twice on the same variable, and on a zero or failed value, so `defer close(*x)` can go straight after making it, before checking the error.
- A copy of a handle is another name for the same object, and `close` zeroes only the variable it's given. Close only one of them, and don't use the other after that.
- A zero or closed engine, source or filter asserts with a message saying which call, or returns a `Soloud_Error` from procedures that can fail, and never reaches C. A zero `Voice` is fine: it does nothing, and getters return zero. It's what you get from a bus that isn't playing.

### Good to know

- A source may be closed after its engine, so `defer` order doesn't matter. Once its engine is gone, `close` is the only thing you can do with a source that played on it.
- A `Voice` or `Voice_Group` mustn't be used at all after its engine is closed: it points at the engine, and nothing can tell it has gone. This one can crash. Close groups first, which `defer` does when they're made after the engine.
- A filter must outlive the voices using it.
- Only one engine at a time can use a real device. Null-driver engines are independent.
- A raw-sample `Soloud_Wav` with two channels isn't interleaved: all of channel 0, then all of channel 1. `mix` output is interleaved.
- `stop` on a `Voice` silences it from the next mix on; `Voice` procedures on an ended voice do nothing, and getters return zero.

- Counts, sizes, slots and channels are all `int`. One out of range does what any slot, channel or band SoLoud doesn't have does: it's refused with an error where the call can return one, and ignored otherwise.
- Raw samples need `sample_rate` above 0 and from 1 to 8 `channels`.
- SoLoud gives 1 from `get_filter_parameter` if the slot holds no filter.

### Using it at compile time

With `lib/linux-x64/libsoloud.so` in place, compile-time code can call everything here, with the null driver. For example, `#run` can render speech, and the final program still links the static archive, with no shared library at run time. Without that file, `#run` gives a clear error, and can't silently load a system `libsoloud`, which may be another version.

`tools/make_shared.jai` makes this file for the host, and it's under 1 MB. Only Linux x64 has been run, and only there is the file kept. Rebuild it whenever you rebuild the archive. Nothing in this module calls back from C, so the known problem with callbacks into `#run` doesn't arise.

### What's changed from upstream

SoLoud at this commit has mistakes in its 3D audio, and plays NaN at full level. The archive is built with these fixed. SoLoud's own documentation describes what its 3D audio does now.

| | Upstream, and this library's releases up to `e82fd32-1` | Now |
|---|---|---|
| **Gain by distance** | Applied twice. The inverse model at ten times the minimum distance gave 0.01 | Applied once: 0.1. `overall_volume` always said 0.1 |
| **Doppler** | The wrong way around. A source coming nearer at a tenth of the speed of sound went from 1000 Hz to 909 | 1111 Hz coming nearer, 909 going away |
| **Doppler at the speed of sound and above** | A listener and a source both that fast, one behind the other, crashed the mixer or left it in an endless loop | Silent when the source comes nearer that fast, or the listener goes away that fast, as such a sound can't arrive as it was made |
| **`LINEAR` with equal limits, or a minimum of 0 and a source at the listener's own place** | The gain was 0 / 0, which came out at full level | 1 |
| **`set_3d_distance_delay` with `play_3d_clocked`** | The delay was measured from the origin | From the listener, as with `play_3d` |
| **A voice too fast to play**, at more than 512 times the output's sample rate by its play speed or Doppler, or at no speed | The mixer could go on forever. Otherwise the voice before it was heard once more in its place, or uninitialized memory | Silent |
| **An inaudible, looping voice that keeps its place**, with nothing to play after its loop point | The mixer went on forever | It stays silent |
| **More voices that must tick than can be active**, such as 17 buses | Crashed | As many as can be active are mixed |
| **More than 256 active voices** | Wrote outside an array | Works, up to 1023 |
| **NaN and infinity**, from a volume, a position, a source's samples or a filter | Came out at full level, and could silence a filter for good | A voice with such a volume is silent, and the others go on. Any other such sample is 0, also before it gets into a filter |

**Changed after e82fd32-1:** your program will sound different if it uses `play_3d` with a distance model or with velocities. Distant sounds are louder: by 6 dB where the model's gain is a half, and by 20 dB where it's a tenth. What comes nearer now rises in pitch, and what goes away falls. If you turned a sound up, set a smaller rolloff or negated velocities to make up for the mistakes, take that out. Sources that come nearer faster than `set_3d_sound_speed`, 343 units a second, are now silent, where before it was those that went away: set the speed to suit your units.

To get the old sound back:

- **Doppler:** `set_3d_doppler_factor(source, -1)`, or the negative of the factor you use.
- **Gain, `EXPONENTIAL`:** twice the rolloff, which gives the same gain.
- **Gain, `INVERSE` and `LINEAR`:** no setting does it. Multiply the volume you give by the model's gain once more, after each move: `set_volume(voice, volume * gain)`, with the formulas at `Attenuation_Model`.

### Upstream's behavior, kept as it is

- A listener's velocity shifts the pitch of listener-relative sources too, though they move with it. Set their Doppler factor to 0.
- With a minimum distance of 0, `INVERSE` and `EXPONENTIAL` are silent everywhere but at the listener's own place, as their formulas say. A maximum below the minimum, or a rolloff below zero, can make a source louder than it is.
- A loop point above 0 doesn't loop cleanly. Seeking to it overwrites part of what was just mixed, and at a play speed other than 1 it goes to the wrong place. For a clean loop of a part, make a source of that part and loop all of it.
- An engine mixes 16 voices at once, and a playing bus is one of them. With 16 buses, nothing on them is heard: give `set_max_active_voice_count` enough for the buses and what plays on them.
- A filter that makes NaN by itself, as with a parameter of NaN, is silent until you set it anew.
- Panning is gentle: a source straight to the right is still heard a little on the left, one behind you is quieter than one in front, and one at your own place is as loud as half of one on each side.

### What's left out

Openmpt needs an external library, so it isn't in the archive. SoLoud's own custom sources, colliders and attenuators are C++ classes that the C API can't express. `Ay` has no way to load a song from the C API, so it's raw only, as `C.Ay_create`.

## Platforms

Archives for all five platforms are published in this repository's release `soloud-e82fd32-1`. The tests and examples ran on linux-x64, linux-arm64, macos-arm64, macos-x64 and windows-x64, on Jacket 0.45.0, in integration run 48505388574.

## Maintainers

Only needed when upgrading SoLoud, or to provide an archive for a platform that doesn't have one.

```sh
jaic tools/build_libs.jai -interp   # fetch pinned source, build lib/<host>/, refresh vendor/include
jaic tools/generate.jai -interp     # regenerate c/module.jai from the header
jaic tools/make_shared.jai -interp  # the .so for compile-time use, on Linux
```

SoLoud's GENie build isn't used. `tools/build_libs.jai` names the sources and compiles them with `compile_c`, so it needs only a C and C++ compiler, not CMake, GENie or audio development packages. On Linux it also uses `ld`, `objcopy`, `nm` and `ar` from binutils; on macOS, Xcode Command Line Tools; on Windows, a Visual Studio prompt. The generator also needs `llvm-nm`.

How the C++ is handled, on Linux and macOS: SoLoud is built with `-fno-exceptions -fno-rtti -fno-threadsafe-statics`, and `tools/soloud_shim.cpp` supplies `operator new`, `operator delete` and `__cxa_pure_virtual`, so no libstdc++ or libc++ is linked. Then `ld -r` merges everything into one object, and only the C API stays global. The bundled dr_wav, dr_mp3, dr_flac, stb_vorbis and miniaudio can't clash with anything else in your program. Windows uses plain objects over the `/MD` C runtime, which supplies the C++ parts.

The `soloud` GitHub workflow runs `tools/build_libs.jai` on all five platforms, building whichever archive isn't published, before testing.

## License

SoLoud is under the zlib/libpng license. The libraries it bundles are all liberal: dr_wav, dr_mp3, dr_flac, stb_vorbis and miniaudio are public domain or MIT-0 at your option, the speech synthesizer and AY player are public domain, tedplay is under the Unlicense, and vizsn is under the WTFPL, as its source says. See upstream's [legal page](http://soloud-audio.com/legal.html).
