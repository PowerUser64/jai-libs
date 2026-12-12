# Maintaining midi

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [libs/midi in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/midi). Packages leave out `tools/` and `tests/`.

`jacket test`, from this folder, runs the tests. `tools/oracle/make_fixtures.py` makes the files in `tests/fixtures/`, and `tools/oracle/check_written.py` reads a file that this library wrote. Both need [mido](https://github.com/mido/mido) in a virtual environment, as their tops say. Users and CI never need Python.

## How it was checked

Every expected value comes from somewhere else:

| What | From |
|---|---|
| The quantities of variable length, and a file of format 0, read event by event and written back byte for byte | Standard MIDI Files 1.0 |
| Packet formats, and SysEx packets | M2-104-UM, appendixes F and E |
| MPE's configuration messages (examples 1 to 6) and pitch bend equations (C.4, C.6) | M1-100-UM, appendixes B and C |
| Scaling, and the rules of translation. MIDI 1.0 to 2.0 and back gives every 7-bit value | M2-115-U, tables 5 to 10, and M2-104-UM, appendix D |
| Files of formats 0, 1 and 2, with events, ticks and times, also through changes of tempo. Written back, they're mido's bytes exactly | mido 1.3.3 |

mido reads the file of the example `write_melody` with the same 3 tracks and length, 10.753125 s.

Each of these mistakes, made on purpose, made tests fail: the continuation bit of a variable length, the width that's repeated in scaling, the drop-frame rate, overlapping MPE zones, running status after a system common message, tempo events in the tempo map, and Note On with velocity 0.

## Specifications

| Document | Version | By |
|---|---|---|
| *Universal MIDI Packet (UMP) Format and MIDI 2.0 Protocol*, M2-104-UM | 1.1.1, 2023-07-19 | MMA and AMEI |
| *MIDI 2.0 Bit Scaling and Resolution*, M2-115-U | 1.0.2, 2023-12-18 | MMA and AMEI |
| *MIDI Polyphonic Expression*, M1-100-UM | 1.1, 2022-04-14 | MMA and AMEI |
| *Standard MIDI Files*, which was submitted as 1.0 | Draft 0.06, 1988-03-01 | Dave Oppenheim |

- **The Complete MIDI 1.0 Detailed Specification** wasn't available. Status bytes and layouts were checked with their repetition in M2-104-UM, tables 27 and 28.
- **The example file of format 0** is the one in the published SMF 1.0. The draft doesn't have it, so it was written from memory. Its track length (0x3B) fits its contents, and mido reads it the same.
- **M1-100-UM contradicts itself** in example B.5, which says that an upper zone of 11 members has channels 6 to 15. From channel 15 down, 11 members end at channel 5. The library does that, and the lower zone keeps 3.
- **Registered controllers** with an index below 32 are extended with zeros, as M2-104-UM leaves that to M2-115-U.

## Rules

Names must be safe to import plainly beside the standard library and the other libraries here. So types begin with `Midi_`, `Midi2_`, `Smf_`, `Ump`, `Mpe_` or `Sysex7_`, and procedures carry a word of their area.
