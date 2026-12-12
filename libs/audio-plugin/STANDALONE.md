# A plugin as a program

For the rest, see [GUIDE.md](GUIDE.md).

`.STANDALONE` in `formats` (`export_plugin(Gain, .{formats = .[.CLAP, .VST3, .STANDALONE]})`) also makes the plugin a program of its own: `build_plugin` compiles the source a second time, as an executable, and writes `<name>` (`<name>.exe` on Windows) beside the plugin files. Its `main` is [standalone/module.jai](standalone/module.jai)'s, which runs the plugin on the computer's audio devices through [bindings/miniaudio](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/miniaudio/README.md) (WASAPI, Core Audio, PulseAudio, ALSA or JACK), with the same core every format uses: blocks split at events, the audio-thread allocator, flush-to-zero. `libs/audio-plugin` then needs `bindings/miniaudio` beside it, and the program links miniaudio's archive statically, so it needs nothing installed (on Linux, `ldd` shows only libc and libm; libX11 and the sound libraries are loaded at run time).

```sh
Gain --list                                    # backends and devices
Gain                                           # the default devices, with the editor in a window
Gain --input-file in.wav --output-file out.wav --set Gain=-6 --seconds 5 --no-gui
Gain --state gain.state                        # loads it at start if it's there, saves it on exit
Synth --midi-file song.mid --output 2          # notes from a file, to output device 2 of --list
```

- **Audio:** an effect gets a duplex device (input and output on one clock), an instrument or a plugin fed from `--input-file` a playback device, a plugin with no outputs a capture device; miniaudio converts to the plugin's channel counts and the device's rate. `--period` (default 256 frames) and `--periods` set the latency. `--backend null` plays into nothing on a timer, for machines with no sound card.
- **Editor:** the plugin's editor (generic or its own) in a top-level window titled with its name: X11 on Linux, Win32, or AppKit with a Dock icon. Edits go to the core as a host's would. Closing the window exits; `--no-gui` runs without one, for `--seconds` or until stopped.
- **State:** `--state PATH` loads the core's state bytes (state.jai's layout, the same as every format's) at start, then `--set NAME=VALUE` applies, and the state is saved there at a clean exit: the window closed or `--seconds` done. Stopping the program with Ctrl-C saves nothing.
- **MIDI:** `--midi-file` plays a Standard MIDI File (format 0 or 1, following its tempo changes) into the plugin, each event at its own sample, notes as NOTE_ON and NOTE_OFF and the rest as MIDI. **Live MIDI input from a device isn't there yet:** it needs a separate native API on each platform (ALSA sequencer, CoreMIDI, WinMM), none of which miniaudio covers, and CI runners have no MIDI devices to test it with.
- **Output file:** `--output-file` writes what the plugin produced, as 32-bit float WAV, through a ring buffer the main thread empties, so the audio thread never waits on the disk.
