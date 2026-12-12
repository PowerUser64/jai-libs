# lv2

Jai declarations for the C headers of [LV2](https://lv2plug.in) 1.18.10, the open standard for audio plugins: every struct, function type, enum and URI of the core and its extensions. It also has the headers' inline helpers in Jai, for atom sequences, features and MIDI. Use it to write an LV2 host or your own adapter for plugins. To write a plugin, [audio-plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin) is easier, and is built on this.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | ISC, with MIT for the binding: [details](#license) |
| **At run time** | Nothing. LV2 is only types and constants, so there's nothing to link |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "lv2";

main :: () {
    print("%\n", Lv2.ATOM__Sequence);   // http://lv2plug.in/ns/ext/atom#Sequence

    // A MIDI sequence, as a host puts on an atom port: write it, then walk it.
    MIDI_EVENT :: 7;   // What the host's URID map gives for Lv2.MIDI__MidiEvent.
    buffer: [256] u8 #align 8;
    writer := begin_sequence(buffer.data, buffer.count, unit = 0);
    append_event(*writer, 10, MIDI_EVENT, u8.[0x90, 60, 100]);
    for event: sequence_events(writer.sequence) {
        bytes := atom_body(*event.body);
        type := midi_message_type(bytes[0]);
        print("frame %: %\n", event.time.frames, type);   // frame 10: NOTE_ON
    }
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=lv2&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `lv2/`, or put `lv2/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name lv2 --module bindings/lv2 --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/lv2/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents the helpers. `Lv2` holds all the headers, and is also `#import "lv2/c"`.

| Name in `Lv2` | What it is |
|---|---|
| `Lv2.Descriptor`, `Lv2.Feature`, `Lv2.URID_Map`, `Lv2.UI_Descriptor`, ... | C's types without `LV2_`. `LV2UI_` becomes `UI_` |
| `Lv2.ATOM__Sequence`, `Lv2.MIDI__MidiEvent`, `Lv2.UI__X11UI`, ... | URIs, as Jai strings that end in a zero, so `.data` can go into an `Lv2.Feature` |
| `Lv2.Midi_Message_Type.NOTE_ON`, `Lv2.State_Status.SUCCESS`, ... | Enums |

| Call | What it does |
|---|---|
| `for sequence_events(seq)` | Goes through the events of an atom sequence. It stops at an event that claims more than the sequence holds |
| `begin_sequence(buffer, bytes, unit)`, `append_event(*w, frames, type, data)`, `set_sequence_type(*w, urid)` | Writes a sequence into a buffer, such as an output port's. A full one refuses the event |
| `atom_body(atom)`, `atom_pad_size(size)` | An atom's data, and its size with padding |
| `find_feature(features, uri)` | A feature from the host's list, and whether it was there |
| `midi_message_type(status)` | The kind of MIDI message |

## Good to know

- **Threads and context:** a host calls a plugin's `run` on the audio thread and the rest on others. These procedures are `#c_call` and have no context, so use `push_context` before calling ordinary Jai code.
- **A plugin's exports** (`lv2_descriptor`, `lv2ui_descriptor` and `lv2_lib_descriptor`) aren't declared. Define yours with `#program_export "lv2_descriptor"` in the program's own files. Their types are `Lv2.Descriptor_Function` and `Lv2.UI_DescriptorFunction`.
- **Names:** fields called `context` in C are `_context`.
- **Compile time:** everything works in `#run` too.

## Limits

| Not available | Instead |
|---|---|
| Reading or writing Turtle (`.ttl`), the files beside a plugin that describe it | Write them yourself, or use [audio-plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin), which makes them |
| `printf` and `vprintf` of `Lv2.Log_Log`, as typed procedures | They're `*void`, as C's variable arguments differ between platforms |

## Examples

[hello](examples/hello.jai) writes a small amplifier plugin and runs it as a host does: `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

## Testing

The tests compare every struct, number and URI with what a C compiler gets from the same headers, and atom sequences with bytes laid out by hand. They and the example pass in CI on all five platforms. The types of procedures' parameters can't be compared that way. They're checked only by reading them, and audio-plugin's LV2 plugins call them in real hosts in CI. [MAINTAINING.md](MAINTAINING.md) has the details.

## License

The headers are LV2's, under the ISC license. A program that you distribute must come with its text, [lv2-COPYING.txt](vendor/licenses/lv2-COPYING.txt). The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
