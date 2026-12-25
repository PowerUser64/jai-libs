# A plugin as a program

For the rest, see [GUIDE.md](GUIDE.md).

`.STANDALONE` in `formats` (`export_plugin(Gain, .{formats = .[.CLAP, .VST3, .STANDALONE]})`) also makes the plugin a program of its own: `build_plugin` compiles the source a second time, as an executable, and writes `<name>` (`<name>.exe` on Windows) beside the plugin files. Its `main` is [standalone/module.jai](standalone/module.jai)'s, which runs the plugin on the computer's audio devices through [bindings/miniaudio](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/miniaudio/README.md) (WASAPI, Core Audio, PulseAudio, ALSA or JACK), with the same core every format uses: blocks split at events, the audio-thread allocator, flush-to-zero. `libs/audio-plugin` then needs `bindings/miniaudio` beside it, and the program links miniaudio's archive statically, so it needs nothing installed (on Linux, `ldd` shows only libc and libm; libX11 and the sound libraries are loaded at run time).

```sh
Gain --list                                    # backends and devices
Gain                                           # the default devices, with the editor in a window
Gain --input-file in.wav --output-file out.wav --set Gain=-6 --seconds 5 --no-gui
Gain --state gain.state                        # loads it at start if it's there, saves it on exit
Synth --midi-file song.mid --output 2          # notes from a file, to output device 2 of --list
Synth --midi-in all                            # notes from every MIDI input, and those plugged in later
Synth --midi-in 1 --midi-in keystation         # MIDI input 1 of --list, and any whose name holds "keystation"
```

- **Audio:** an effect gets a duplex device (input and output on one clock), an instrument or a plugin fed from `--input-file` a playback device, a plugin with no outputs a capture device; miniaudio converts to the plugin's channel counts and the device's rate. `--period` (default 256 frames) and `--periods` set the latency. `--backend null` plays into nothing on a timer, for machines with no sound card.
- **Editor:** the plugin's editor (generic or its own) in a top-level window titled with its name: X11 on Linux, Win32, or AppKit with a Dock icon. Edits go to the core as a host's would. Closing the window exits; `--no-gui` runs without one, for `--seconds` or until stopped.
- **State:** `--state PATH` loads the core's state bytes (state.jai's layout, the same as every format's) at start, then `--set NAME=VALUE` applies, and the state is saved there at a clean exit: the window closed or `--seconds` done. Stopping the program with Ctrl-C saves nothing.
- **MIDI:** `--midi-file` plays a Standard MIDI File (format 0 or 1, following its tempo changes) into the plugin, each event at its own sample, notes as NOTE_ON and NOTE_OFF and the rest as MIDI. `--midi-in` takes MIDI from devices as it's played, on Linux and Windows: see [Live MIDI](#live-midi). Both can be used at once. A plugin that takes no notes (an effect without `note_input`) ignores both.
- **Output file:** `--output-file` writes what the plugin produced, as 32-bit float WAV, through a ring buffer the main thread empties, so the audio thread never waits on the disk.

## Live MIDI

`--midi-in` opens MIDI inputs, on Linux through the ALSA sequencer and on Windows through WinMM. Not on macOS yet (CoreMIDI). `--list` numbers them after the audio devices:

```
MIDI inputs (ALSA sequencer):
  0  Midi Through Port-0  [14:0]
  1  Keystation 49 MK3 MIDI 1  [20:0]
```

- **Choosing:** a number from `--list`, text that is part of a name (any case), or `all`. Repeat `--midi-in` for more. A number names the input it was at start; text and `all` also take inputs that appear later. Two inputs of one name are told apart as `Keyboard` and `Keyboard (2)`. At most 16 are open at once.
- **Plugged in and out:** an input that goes away is closed and said to be gone, and opened again when it comes back under its name; one asked for that isn't there yet is opened when it appears. ALSA tells the program when ports come and go; WinMM can't without a window, so there the inputs are listed again once a second. Whether WinMM's list follows a device plugged in while the program runs hasn't been tried.
- **Timing:** each message is stamped with the monotonic clock when it arrives, and the audio callback places the messages of the span of time before it started on its frames at the sample rate: the spacing between them is kept to the sample, and every event is one callback late. A message that arrives after a callback was late lands on its first frame. On a real device the spacing also carries the jitter of ALSA's reader thread waking up, or of WinMM's callback, which hasn't been measured.
- **What's passed on:** notes as NOTE_ON and NOTE_OFF, every other message of up to three bytes as MIDI (controllers, pitch bend, pressure, program changes, the clock and transport, song position), running status and real-time bytes between others' bytes sorted out on the way. Active sensing is dropped. An ALSA client that sends 14-bit controllers, NRPNs or RPNs as sequencer events has them turned into the controller messages that carry them.
- **SysEx:** messages up to **256 bytes** (F0 and F7 included), joined when they arrive in pieces, are passed to the audio thread whole; longer ones are dropped and counted. The plugin doesn't get them yet, as the core has no event for SysEx (`Plugin_Event` holds three bytes), so the program counts them and says how many came.
- **Losses:** each input has a queue of 1024 messages to the audio thread. What doesn't fit is dropped, never waited for, and the program prints how many, as it does for SysEx over the limit.
- **Others' connections:** on Linux the program is a sequencer client named after the plugin, with an input port; what other programs connect to it (aconnect, qjackctl, a DAW) arrives too.
- **Nothing to install or link:** libasound.so.2 is loaded when `--midi-in` or `--list` asks for it, as libX11 is for the window; without it, or without a sequencer (`/dev/snd/seq`, which containers lack), `--midi-in` stops the program with the reason, and `--list` says there are none. WinMM is part of Windows. JACK MIDI isn't offered: miniaudio's JACK client has no MIDI ports, and JACK's ALSA bridge (a2jmidid) or PipeWire shows MIDI devices as ALSA sequencer ports anyway.

How it's built: [standalone/midi_input.jai](standalone/midi_input.jai) is the part the platforms share: the choosing, one [realtime](../realtime/README.md) `Spsc_Queue` per input, [midi](../midi/README.md)'s parser on the thread that receives, and the placing on frames. [midi_alsa.jai](standalone/midi_alsa.jai) and [midi_winmm.jai](standalone/midi_winmm.jai) are the platforms' sides, each behind a small `Midi_Backend` of procedures. A program built with `.STANDALONE` then needs `libs/midi` and `libs/realtime` beside `libs/audio-plugin`.

**Tested** by [standalone/tests/live_midi.jai](standalone/tests/live_midi.jai), with no MIDI devices (CI has none, and the tests here ran where `/dev/snd` isn't reachable), through a model backend and recorded bytes: ALSA events made by alsa-lib 1.2.16's own encoder (`snd_midi_event_encode_byte`, [tests/midi/alsa_layout.c](standalone/tests/midi/alsa_layout.c)) decoded back to the MIDI bytes written out by hand; `snd_seq_event_t`'s 28-byte layout and the constants against that program's output from alsa-lib's headers; WinMM's `MIDIHDR` (packed by mmsystem.h, so 112 bytes with `lpNext` at 28) and `MIDIINCAPSW` against mingw-w64's headers ([tests/midi/winmm_layout.c](standalone/tests/midi/winmm_layout.c)); every procedure of libasound.so.2 resolving at run time; running status, clocks inside other messages and SysEx over several chunks; SysEx of exactly 256 bytes passed and of 257 and 300 dropped; an input opened again starting without the old running status; times to frames at 48 and 44.1 kHz; a full queue keeping the oldest and counting the rest; inputs chosen by number, text and `all`, lost, found again at another address in their old queue, and one that won't open; and the events of two inputs and a MIDI file reaching a plugin merged in time order at their samples over a callback split in two blocks, with nothing allocated on the audio thread. Each of these fails when the code it checks is broken on purpose. Not tried: a real MIDI device on either system, the ALSA sequencer itself, and WinMM at all (the Windows code is type-checked only).
