# midi

MIDI in pure Jai: MIDI 1.0 messages, Standard MIDI Files, MIDI 2.0 Universal MIDI Packets with the spec's 1.0/2.0
translation, MPE, and note, frequency and velocity helpers. It needs no C library, so it builds anywhere Jacket does,
with only a linker.

## Quick start

```jai
#import "Basic";
#import "midi";

main :: () {
    // Bytes from a MIDI input: a note, a clock in the middle of the second (running status), then its release.
    parser: Midi_Parser;
    for m: midi_messages(*parser, u8.[0x90, 60, 100, 64, 0xF8, 90, 0x80, 60, 0]) {
        if is_note_on(m)  print("on  % velocity %\n", note_name(m.key), m.velocity);
        if is_note_off(m) print("off %\n", note_name(m.key));
    }

    // A one-note file, written and timed.
    smf := make_smf(.FORMAT_0, 480);
    defer free_smf(*smf);
    track := add_track(*smf);
    add(track, smf_tempo_event(0, smf_tempo_from_bpm(90)));
    add_note(track, 0, 960, 0, 69, 100);
    error := save_smf(smf, "a4.mid");
    if error.kind != .NONE  print("%\n", error_text(error));
    map := make_tempo_map(smf);
    defer free_tempo_map(*map);
    print("% Hz for % s\n", note_to_frequency(69), ticks_to_seconds(map, 960));
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/libs -exe main && ./main
```

From this folder: `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

## Getting it into a project

1. Copy this folder, `libs/midi/`, into `modules/` beside your program. It needs nothing else.
2. Or point the compiler at the repository: `jaic main.jai -import_dir path/to/jai-libs/libs`.
3. Or with Jacket: `jacket dep add <this repository> --name midi --module libs/midi`, then `jacket run`.

`for` over [midi_messages] and [ump_packets] needs a plain `#import "midi"` (or a local `using`). Every exported
name is safe to import plainly beside the stdlib and the other libraries here: types start with `Midi_`, `Midi2_`,
`Smf_`, `Ump`, `Mpe_` or `Sysex7_`, and free procedures carry a domain word.

## What's in it

| File | What |
|---|---|
| `message.jai` | [Midi_Message]: channel voice, channel mode (CC 120-127 get kinds of their own), system common and real time, SysEx. Constructors (`midi_note_on`, ...), [encode] with optional running status, and [Midi_Parser], a streaming parser with running status, real time between any bytes, and SysEx into a buffer you give it |
| `smf.jai` | Standard MIDI Files, formats 0, 1 and 2: [read_smf], [load_smf], [write_smf], [save_smf], typed meta events (tempo, time and key signature, SMPTE offset, text), SysEx and F7 escapes, [vlq_encode]/[vlq_decode], [merge_tracks], and [Smf_Tempo_Map] for ticks to seconds and back through tempo changes, with metrical or SMPTE (24, 25, 29.97 drop-frame, 30 fps) division |
| `ump.jai` | Universal MIDI Packets: sizes by message type, [ump_packets] to walk a word stream, MIDI 1.0 in UMP ([to_ump], [ump_to_midi1]), [Midi2_Message] for every MIDI 2.0 channel voice message (16-bit velocity with attributes, 32-bit controllers, RPN/NRPN and relative, per-note controllers, per-note pitch bend and management, program with bank), Pitch 7.9 and 7.25, and 7-bit SysEx packets ([sysex7_to_umps], [Sysex7_Assembler]) |
| `translate.jai` | [midi_scale_up]/[midi_scale_down] (Min-Center-Max), [midi_zero_extend]/[midi_scale_down_rounded]; [Midi1_To_Midi2], the stateful default translation (RPN/NRPN assembly, bank select), and [midi2_to_midi1] |
| `mpe.jai` | MPE zones ([Mpe_Layout], [configure] with the spec's overlap rules), Configuration and pitch-bend sensitivity messages, the spec's pitch-bend equations, [Mpe_Receiver] for per-note pitch bend, pressure and timbre, and [Mpe_Channel_Allocator] for senders |
| `notes.jai` | [note_name], [parse_note_name], [note_to_frequency]/[frequency_to_note] with any A4, [Velocity_Curve], [velocity_to_gain] |

Examples: `hello.jai`; `dump_smf.jai` (every event of a file in time order, with seconds); `write_melody.jai` (a
three-track file with a tempo change, read back and timed); `audio_plugin_events/` (below).

### Real-time contract and memory

The message, UMP, translation, MPE and helper procedures never allocate, lock or print, so they're safe on an audio
thread. Parsers work in caller-owned buffers: a SYSEX message's data borrows [Midi_Parser]'s `sysex_buffer` until the
next parse call, and [parse] stops after each SysEx so it stays valid. [note_name] and error text are temporary.

File I/O allocates, from `context.allocator`: [read_smf] keeps a copy of the file that events borrow, tracks are
`[..]` arrays, and [write_smf] returns a new byte array. Release with [free_smf] (safe twice and on a failed read),
[free_tempo_map] and `array_free`. Events you build borrow the strings and SysEx data you give them.

### Errors

SMF reading and writing return an [Smf_Error] with a kind (`NOT_SMF`, `TRUNCATED`, `BAD_HEADER`, `BAD_EVENT`,
`BAD_QUANTITY`, `FILE`), the byte offset, and [error_text]. Packet and message decoders return `ok: bool`. The reader is
lenient where real files need it: unknown chunks and anything after End of Track are skipped, and running status carries
across meta and SysEx events. The writer is strict: events sorted by tick (stably), one End of Track, a status byte after
every meta or SysEx event.

### With audio-plugin

[examples/audio_plugin_events](examples/audio_plugin_events/audio_plugin_events.jai) shows the mapping both ways, as two procedures a
plugin can copy, without changing `libs/audio-plugin`:

| audio-plugin `Event` | midi |
|---|---|
| `NOTE_ON` / `NOTE_OFF`, `note.velocity` 0 to 1 | `midi_note_on` / `midi_note_off`, velocity 0 to 127 (a Note On never gets 0); a Note On with velocity 0 back is `NOTE_OFF` |
| `MIDI`, `midi: [3] u8` | [midi_message_from_bytes]; back, [encode] returns `[3] u8` and a count |
| `NOTE_EXPRESSION` `TUNING` / `PRESSURE` / `BRIGHTNESS` | [mpe_expression]: pitch bend in semitones, pressure and CC 74 from 0 to 1 |
| `NOTE_CHOKE`, `NOTE_END`, `PARAM` | no MIDI 1.0 form |

## Tests

`jacket test` runs 46 tests (doc examples included), all against independently known values:

- Hand-assembled bytes from the specs: the SMF variable-length quantity table; the SMF 1.0 appendix's format 0 file,
  read event by event and written back byte for byte with running status; the UMP formats of M2-104-UM Appendix F;
  the SysEx packet examples of its Appendix E; MPE's Configuration Message examples (M1-100-UM Appendix B, examples 1
  to 6, including overlapping and deactivated zones) and pitch-bend equations (Appendix C, examples C.4 and C.6).
- The scaling tables of M2-115-U (Tables 5 to 10) and M2-104-UM D.1, and the translation rules of D.2 and D.3,
  including MIDI 1.0 -> 2.0 -> 1.0 giving back every 7-bit value.
- Files written by an independent tool: `tests/fixtures/format{0,1,2}.mid`, written by
  [mido](https://github.com/mido/mido) 1.3.3, with the events, ticks and times in seconds mido reads from them
  (`tests/fixtures/expected.jai`), including tempo changes, a format 2 file whose patterns have their own tempos, and
  the total length. Written back, they match mido's bytes exactly.
- Round trips through the writer and reader, and the error paths of the reader.

The fixtures are made at maintainer time by `tools/oracle/make_fixtures.py`, which needs mido in a virtual environment
(the script's docstring says how); consumers and CI never need Python. `tools/oracle/check_written.py` reads a file this
library wrote with mido: `write_melody`'s output reads back with the same 3 tracks and length (10.753125 s).

Every test can fail: mutations tried while writing them (the VLQ continuation bit, Min-Center-Max's repeat width, the
drop-frame rate, MPE zone overlap, running status after system common, tempo events in the tempo map, velocity-0 Note
On translation) each made tests fail.

## Platforms

Run under `jacket test` and the examples on linux-x64, with both the 0.44.0 release and a source toolchain of that
time. On Jacket 0.45.0, the tests and examples ran in CI on all five platforms (integration run 48505388574). The
workflow `.github/workflows/midi.yml` runs the examples and tests on the platforms `_platforms.yml` chooses: Linux for
a push to its branch, Linux and Windows for a push to trunk (macOS is skipped there for now), and all five for
`[all platforms]` commits.

## Specifications read

- *Universal MIDI Packet (UMP) Format and MIDI 2.0 Protocol*, M2-104-UM v1.1.1 (2023-07-19), MMA and AMEI.
- *MIDI 2.0 Bit Scaling and Resolution*, M2-115-U v1.0.2 (2023-12-18), MMA and AMEI.
- *MIDI Polyphonic Expression*, M1-100-UM v1.1 (2022-04-14), MMA and AMEI.
- *Standard MIDI Files*: the 0.06 draft of 1 March 1988 (Dave Oppenheim), the text submitted to the MMA as 1.0.
  The format 0 example file in the tests is the one in the appendix of the published SMF 1.0, written down from
  memory, since the draft doesn't have it; its track length (0x3B) agrees with its contents, and mido reads it the same.
- MIDI 1.0 status bytes and data layouts were checked against their restatement in M2-104-UM Appendix F (Tables
  27 and 28); the Complete MIDI 1.0 Detailed Specification itself was not available to read.

Where the specs disagree with themselves, this library follows the rule rather than the prose: M1-100-UM example B.5
says an upper zone of 11 members spans channels 6-15, but 11 members from channel 15 down end at channel 5, and the
library does that (and the lower zone keeps 3). M2-104-UM Appendix D defers to M2-115-U, so registered controllers with
an index below 32 use zero extension.

## License

MIT, as the rest of this repository. Written from the specifications above; no code is taken from other MIDI
libraries. mido (MIT) is used only at maintainer time to write and read the test fixtures, and isn't distributed.
The specifications are copyright MMA and AMEI and aren't included.
