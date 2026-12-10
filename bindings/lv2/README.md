# lv2 for Jai

Bindings for the [LV2](https://lv2plug.in) plugin standard's C headers, version 1.18.10: every struct, function type, enum and URI of the core and its extensions (atom, URID, MIDI, state, options, buf-size, UI, worker, log, time, patch, parameters, units, port properties and groups, presets, morph, resize-port, data-access, instance-access, and the deprecated event and uri-map), as Jai declarations. Also, in Jai, what the headers have as `static inline` C: walking and writing atom sequences, finding a host's feature, a MIDI message's type. The headers hold only types and constants, so there's no library to link and nothing to build.

This is the layer a plugin or host is written on, not a plugin framework: [libs/audio-plugin](../../libs/audio-plugin/README.md#lv2) uses it for its LV2 adapter. LV2 keeps most of what a plugin is in Turtle (RDF) files beside the binary; this module has nothing for reading or writing Turtle.

## Quick start

```jai
#import "Basic";
#import "lv2";

main :: () {
    print("%\n", Lv2.ATOM__Sequence);            // http://lv2plug.in/ns/ext/atom#Sequence

    // A MIDI sequence, as a host puts on an atom port: write it, then walk it.
    MIDI_EVENT :: 7;                             // what the host's URID map gave for Lv2.MIDI__MidiEvent
    buffer: [256] u8 #align 8;
    writer := begin_sequence(buffer.data, buffer.count, unit = 0);
    append_event(*writer, 10, MIDI_EVENT, u8.[0x90, 60, 100]);
    for event: sequence_events(writer.sequence) {
        bytes := atom_body(*event.body);
        print("frame %: %\n", event.time.frames, midi_message_type(bytes[0]));   // frame 10: NOTE_ON
    }
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

From here, [examples/hello.jai](examples/hello.jai) writes a small amplifier's `LV2_Descriptor` in Jai and runs it the way a host does, through its procedures:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jacket test
```

## Getting it into a project

1. Copy this folder, `bindings/lv2/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name lv2 --module bindings/lv2`, then `jacket run`.

## What you need

Jacket. No archive, no foreign code: nothing else at build or run time. It works in `-interp` and `#run` too. A plugin built on it needs a host to load it; one to try with is in [Testing in a DAW](../../libs/audio-plugin/README.md#lv2-in-a-daw).

## API

Everything from `#import "lv2"`; the doc comments in [module.jai](module.jai) have the details.

| | |
|---|---|
| `Lv2` | All of the headers. Names lose `LV2_`, and `LV2UI_` becomes `UI_`: `Lv2.Descriptor`, `Lv2.Feature`, `Lv2.Atom_Sequence`, `Lv2.URID_Map`, `Lv2.State_Interface`, `Lv2.UI_Descriptor`; URIs likewise: `Lv2.ATOM__Sequence`, `Lv2.MIDI__MidiEvent`, `Lv2.UI__X11UI`, `Lv2.BUF_SIZE__maxBlockLength`. Enum members lose their shared prefix: `Lv2.Midi_Message_Type.NOTE_ON`, `Lv2.State_Status.SUCCESS`. Also `#import "lv2/c"` |
| `sequence_events(seq)` | For `for`: each `*Lv2.Atom_Event` of a sequence, in order (C's `LV2_ATOM_SEQUENCE_FOREACH`). Stops at an event that claims more than the sequence holds |
| `begin_sequence(buffer, bytes, unit)`, `append_event(*w, frames, type, data)`, `set_sequence_type(*w, urid)` | Writing a sequence into a buffer, such as an output port's (C's `lv2_atom_sequence_append_event`); padding is zeroed; a full sequence refuses the event |
| `atom_body(atom)`, `atom_pad_size(size)` | `LV2_ATOM_BODY`, `lv2_atom_pad_size` |
| `find_feature(features, uri) -> data, found` | A feature's data from the host's null-terminated list (`lv2_features_data`) |
| `midi_message_type(status)` | `lv2_midi_message_type`, from the status byte |

Things worth knowing:

- **Exports aren't declared.** `lv2_descriptor`, `lv2ui_descriptor` and `lv2_lib_descriptor` are prototypes for a plugin to define, so they aren't here; the function types are (`Lv2.Descriptor_Function`, `Lv2.UI_DescriptorFunction`). Define yours with `#program_export "lv2_descriptor"` in your program's own files.
- **Strings.** URIs are Jai string constants; their `.data` is zero-terminated, so `Lv2.URID__map.data` can go in an `Lv2.Feature`. Fields such as `Feature.URI` are `*u8`, C strings.
- **Log.** `Lv2.Log_Log`'s `printf` is a C variadic and `vprintf` takes a `va_list`, which differs between platforms, so both are `*void` here.
- **`context`** fields (in `Atom_Property_Body` and `Options_Option`) are `_context`.
- **Layout.** No `#pragma pack`, `long` or `wchar_t` anywhere, and `size_t` is 64 bits on every platform here, so every struct is the same on all five.
- **Threads.** Hosts call a plugin's `run` on the audio thread and the rest on others, and `#c_call` procedures have no context: `push_context` before calling what needs one.

## Tests

`jacket test` runs:

- **The ABI check** ([tests/abi.jai](tests/abi.jai)). [tests/abi/abi_dump.c](tests/abi/abi_dump.c) prints a C compiler's view of the headers, 764 lines: the size, alignment and field offsets of all 48 structs, the size of 27 typedefs, the size and every value of the 9 enums, the 4 numeric constants and all 436 URIs. The binding must print the same table, [reference.txt](tests/abi/reference.txt), which is gcc's output on Linux x64; clang's there, `zig cc -target aarch64-linux-gnu` run under QEMU and `zig cc -target x86_64-windows-gnu` run under Wine printed the same, line for line. In CI, [tools/check_abi.jai](tools/check_abi.jai) builds it with each platform's own compiler (MSVC on Windows) and must get the same table. A few rows are checked against values known without the headers: an atom header is 8 bytes, an event 16, a descriptor 64; note on is 144; the URIs of the specification.
- **Atoms** ([tests/atoms.jai](tests/atoms.jai)): a two-event sequence against its bytes laid out by hand from the atom specification (with padding zeroed and nothing written past it), a sequence read back in order, a full sequence refusing more and an exactly full one taking its last event, a walk stopping at an event that claims too much, features found and not found, MIDI types and padding.
- The doc example in module.jai.

What the ABI check can't see: the parameter types of function pointers, which have no size or offset in C. They come from Bindings_Generator's reading of the headers and were reviewed by hand; the LV2 adapter in libs/audio-plugin calls them from real hosts in CI.

## Where it has run

Locally on linux-x64, with Jacket 0.44.0 and with Jacket built from a source checkout: the 9 tests passed, none skipped, and the example ran natively and under `-interp`; on Jacket 0.45.0, the 9 tests pass too. CI (`lv2.yml`) runs the same and the ABI check with each platform's own C compiler: on all five in run 47658857766, on Jacket 0.44.0, where every compiler agreed with the reference on all its lines. Trunk pushes now run `lv2.yml` on Linux and Windows only. The tests and example ran on all five on Jacket 0.45.0 in integration run 48505388574, which doesn't include the ABI check.

## Regenerating

[vendor/include/lv2](vendor/include/lv2) holds the headers from [lv2/lv2](https://github.com/lv2/lv2) at tag `v1.18.10`, commit `0bcde338db1c63bbc503b4d1f6d7b55ed43154af` (the `include/lv2` folder, unchanged), plus `all.h`, written here, which includes the 23 headers with types. To move to another version, replace them, then:

```sh
jaic tools/generate.jai -interp           # c/module.jai, with libclang, as Bindings_Generator needs
jaic tools/make_abi_check.jai -interp     # tests/abi/abi_dump.c and tests/abi/dump.jai
jaic tools/check_abi.jai -interp -- write # tests/abi/reference.txt, from cc
jacket test
```

[tools/generate.jai](tools/generate.jai) says what it fixes in the generator's output, and fails if any of it is left: URIs that join macros, which the generator drops, are written from the headers' text (all 436; the 23 it did emit are checked equal); prototypes and inline helpers are removed; the log's variadics become `*void`.

## License

This folder is MIT, like the rest of the repository. The vendored headers are LV2's, under the ISC license in [vendor/licenses/lv2-COPYING.txt](vendor/licenses/lv2-COPYING.txt) (the repository's `COPYING` at the tag above: "Copyright 2006-2012 Steve Harris, David Robillard. Copyright 2000-2002 Richard W.E. Furse, Paul Barton-Davis, Stefan Westerfeld."); each of the 30 headers says `SPDX-License-Identifier: ISC`. ISC asks that the copyright and permission notice go with copies, which that file does.
