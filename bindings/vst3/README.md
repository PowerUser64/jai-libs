# vst3

Jai declarations for Steinberg's [VST3 C API](https://github.com/steinbergmedia/vst3_c_api), from the VST SDK 3.8.1: every interface, struct, enum, constant and interface ID. It also has helpers for IDs, UTF-16 text, and for writing an interface in Jai. Use it to write a VST3 host or your own adapter for plugins. To write a plugin, [audio-plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin) is easier, and is built on this.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | BSD-3-Clause, without a right to the name VST: [details](#license) |
| **At run time** | Nothing. The API is only types and constants, so there's nothing to link |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "vst3";

main :: () {
    // Interface IDs, in the byte order this platform's hosts use.
    print("IAudioProcessor is %\n", tuid_to_text(iid_of(Vst3.IAudioProcessor)));

    // Structs as the header has them, with UTF-16 names.
    bus: Vst3.BusInfo;
    bus.mediaType = cast(s32) Vst3.MediaTypes.kAudio;
    bus.channelCount = 2;
    write_utf16(bus.name, "Stereo Out");
    print("% has % channels\n", read_utf16(bus.name,, temp), bus.channelCount);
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
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=vst3&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `vst3/`, or put `vst3/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name vst3 --module bindings/vst3 --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/vst3/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

`Vst3` holds all of `vst3_c_api.h`, without `Steinberg_` and `Steinberg_Vst_`, and is also `#import "vst3/c"`. [module.jai](module.jai) documents the helpers:

| Call | What it does |
|---|---|
| `make_tuid(l1, l2, l3, l4)`, `tuid_words(id)` | A 16-byte `Tuid` from its four words, as the SDK's `INLINE_UID` makes it, and back. Works in `#run` |
| `iid_of(Vst3.IComponent)` | An interface's ID |
| `tuid_equal(a, b)` | Compares IDs. `a` can be what `queryInterface` or `createInstance` gets |
| `tuid_to_text(id)`, `tuid_from_text(text)` | The form with 32 hex digits, which is the same on every platform |
| `write_utf16(dest, text)`, `read_utf16(src)`, `to_utf16(text)` | UTF-16 for fields such as `Vst3.String128`, and for parameters. Text that's too long is cut at a whole character, and you're told |
| `write_c_string(dest, text)`, `read_c_string(src)` | The same for 8-bit fields such as `PClassInfo.name` |
| `Vst3_Methods(Vtbl, This)`, `vtable(methods)` | Write an interface in Jai, with a typed `this` |
| `owner_of(this, Object, "field")` | From one interface of an object back to the object |
| `VST3_AUDIO_EFFECT_CLASS`, `VST3_COMPONENT_CONTROLLER_CLASS` | Two of the SDK's names that the C header leaves out |

Interfaces work as in COM: an object is a pointer to a table of procedures, and `queryInterface` gives its other interfaces by their IDs. To write one:

```jai,ignore
My_Factory :: struct {
    // First, so that the object's address is the interface's.
    #as using iface: Vst3.IPluginFactory;
}

methods: Vst3_Methods(Vst3.IPluginFactoryVtbl, My_Factory);
methods.countClasses = (this: *My_Factory) -> s32 #c_call { return 1; };
// ... every other method ...
table := vtable(methods);   // Keep it for as long as an object points to it
```

The compiler checks each procedure against the header, and `vtable` asserts that none is missing.

## Good to know

- **Threads and context:** hosts call plugins from several threads, and `#c_call` procedures have no context. Use `push_context` before calling ordinary Jai code, and give a callback its own temporary storage. Change reference counts with atomic operations.
- **IDs and results differ between platforms.** On Windows, IDs are stored in the byte order of GUIDs, and results are COM's: `kNoInterface` is `0x80004002`. Elsewhere, IDs are big-endian, and `kNoInterface` is `-1`. `Vst3`'s constants, `iid_of` and `make_tuid` follow the platform.
- **Names:** `Steinberg_Vst_IAudioProcessor` is `Vst3.IAudioProcessor`. Enum values lose their enum's name (`Vst3.MediaTypes.kAudio`), and members of unions without a name lose their struct's (`event.noteOn`). Parameters that are reserved words in Jai get an underscore: `_context`, `_string`.
- **Enums in structs** are `s32` or `u32`, as in C, so they need a cast: `cast(s32) Vst3.MediaTypes.kAudio`.
- **Arrays as parameters** (`const TUID iid`, `String128 name`) are `*Tuid` and `*Vst3.String128`.
- **`Vst3.kPlatformString`** is this platform's. The C header gives `"MAC"` everywhere.
- **Compile time:** everything works in `#run` too.

## Examples

[hello](examples/hello.jai) writes a plugin factory with one class and uses it as a host does: `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

## Testing

The tests compare every struct, number, ID and text with what a C compiler gets from the same header, and use an object with two interfaces by COM's rules. They and the example pass in CI on all five platforms. The types of the procedures' parameters can't be compared that way. They're checked only by reading them. [MAINTAINING.md](MAINTAINING.md) has the details, and [CHANGELOG.md](CHANGELOG.md) the changes that can break a program.

## License

The header is Steinberg's, (c) 2025, Steinberg Media Technologies GmbH, under the BSD-3-Clause license. A program that you distribute must come with its text, [vst3_c_api-LICENSE.txt](vendor/licenses/vst3_c_api-LICENSE.txt), and mustn't use Steinberg's name to endorse it. The header also points to www.steinberg.net/sdklicenses. The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).

VST is a trademark of Steinberg Media Technologies GmbH. This project isn't affiliated with Steinberg or endorsed by it, and **the license gives no right to use the VST name or logos.**
