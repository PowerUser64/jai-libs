# midi

MIDI in Jai: MIDI 1.0 messages, Standard MIDI Files, MIDI 2.0 packets and their translation to and from 1.0, MPE, and helpers for notes, frequencies and velocities. It reads and writes bytes, files and packets. It doesn't open MIDI ports.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT: [details](#license) |
| **At run time** | Nothing but the C library. There's no C code to link |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "midi";

main :: () {
    // Bytes from a MIDI input: a note, a clock in the middle of the second note, its release.
    parser: Midi_Parser;
    for m: midi_messages(*parser, u8.[0x90, 60, 100, 64, 0xF8, 90, 0x80, 60, 0]) {
        if is_note_on(m)  print("on  % velocity %\n", note_name(m.key), m.velocity);
        if is_note_off(m) print("off %\n", note_name(m.key));
    }

    // A file with one note, written and timed.
    smf := make_smf(.FORMAT_0, 480);
    defer free_smf(*smf);
    track := add_track(*smf);
    add(track, smf_tempo_event(0, smf_tempo_from_bpm(90)));
    add_note(track, 0, 960, 0, 69, 100);
    error := save_smf(smf, "a4.mid");
    if error.kind != .NONE print("%\n", error_text(error));

    map := make_tempo_map(smf);
    defer free_tempo_map(*map);
    print("% Hz for % s\n", note_to_frequency(69), ticks_to_seconds(map, 960));
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/libs -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | Compile with `-import_dir path/to/jai-libs/libs` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=midi&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `midi/`, or put `midi/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name midi --module libs/midi --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/midi/libs` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

Each file documents what's in it.

| File | What it's for | Begin with |
|---|---|---|
| [message.jai](message.jai) | MIDI 1.0 messages, made, encoded and parsed from a stream | `Midi_Message`, `midi_note_on`, `encode`, `Midi_Parser`, `midi_messages` |
| [smf.jai](smf.jai) | Standard MIDI Files, formats 0, 1 and 2, with tempo, signatures, text and SysEx | `load_smf`, `save_smf`, `read_smf`, `write_smf`, `merge_tracks` |
| [smf.jai](smf.jai) | Ticks to seconds and back, through tempo changes and SMPTE time | `make_tempo_map`, `ticks_to_seconds` |
| [ump.jai](ump.jai) | MIDI 2.0's Universal MIDI Packets, and every MIDI 2.0 channel voice message | `ump_packets`, `Midi2_Message`, `to_ump`, `ump_to_midi1`, `Sysex7_Assembler` |
| [translate.jai](translate.jai) | MIDI 1.0 to 2.0 and back, by the specification's default rules | `Midi1_To_Midi2`, `midi2_to_midi1`, `midi_scale_up`, `midi_scale_down` |
| [mpe.jai](mpe.jai) | MPE zones, per-note expression, and channels for senders | `Mpe_Layout`, `configure`, `Mpe_Receiver`, `Mpe_Channel_Allocator` |
| [notes.jai](notes.jai) | Names, frequencies, velocity curves | `note_name`, `parse_note_name`, `note_to_frequency`, `Velocity_Curve` |

## Good to know

- **Audio threads:** messages, packets, translation, MPE and the helpers never allocate, lock or print. Files do allocate.
- **SysEx** goes into a buffer that you give the parser as `sysex_buffer`, and a message's data points into it until the next call. `parse` stops after each SysEx, so that it stays good.
- **Memory of files:** it comes from `context.allocator`. Free a file with `free_smf`, which is safe twice and after a read that failed, a tempo map with `free_tempo_map`, and what `write_smf` returns with `array_free`. Events that you build borrow the text and data that you give them.
- **Text** from `note_name` and `error_text` is in temporary storage.
- **Errors:** files give an `Smf_Error` with a `kind`, the byte offset and `error_text`. Decoders of packets and messages return whether it worked.
- **Reading is lenient, and writing strict.** The reader skips chunks that it doesn't know and what's after the end of a track. The writer sorts events, and gives each track one end.
- **Loops** over `midi_messages` and `ump_packets` need a plain `#import "midi"`.

## With audio-plugin

[audio_plugin_events](examples/audio_plugin_events/audio_plugin_events.jai) has two procedures that a plugin can copy, for events of [audio-plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin) and MIDI messages:

| audio-plugin's `Event` | Here |
|---|---|
| `NOTE_ON`, `NOTE_OFF`, with a velocity of 0 to 1 | `midi_note_on`, `midi_note_off`, with 0 to 127. A Note On never gets 0, and one with 0 is a `NOTE_OFF` |
| `MIDI` | `midi_message_from_bytes`, and `encode` back |
| `NOTE_EXPRESSION` for `TUNING`, `PRESSURE` and `BRIGHTNESS` | `mpe_expression`: semitones, pressure, and controller 74 from 0 to 1 |
| `NOTE_CHOKE`, `NOTE_END`, `PARAM` | MIDI 1.0 has nothing for them |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | The smallest program |
| [dump_smf](examples/dump_smf.jai) | Every event of a file, in order, with seconds |
| [write_melody](examples/write_melody.jai) | A file with three tracks and a change of tempo, read back and timed |
| [audio_plugin_events](examples/audio_plugin_events/audio_plugin_events.jai) | See above |

## Testing

The tests compare with bytes and tables from the specifications, and with files written by another program, mido. They and the examples pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) has the details, and lists the specifications.

## License

This library is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE). It's written from the specifications, which are copyright MMA and AMEI and aren't included. No code comes from other MIDI libraries.
