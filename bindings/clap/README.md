# clap

Jai declarations for [CLAP](https://github.com/free-audio/clap) 1.2.11, the CLever Audio Plugin API: every type, constant and ID in its headers, stable and draft, with a few helpers. Use it to write a CLAP host, or your own adapter for plugins. To write a plugin, [audio-plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin) is easier, and is built on this.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT: [details](#license) |
| **At run time** | Nothing. CLAP is only types and constants, so there's nothing to link |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "clap";
C :: #import "clap/c";

main :: () {
    print("CLAP %, %\n", CLAP_VERSION_TEXT, C.CLAP_EXT_PARAMS);   // CLAP 1.2.11, clap.params
    info: C.clap_param_info;
    clap_write_string(info.name, "Gain");
    assert(clap_id_is(C.CLAP_EXT_PARAMS.data, "clap.params"));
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
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=clap&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `clap/`, or put `clap/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name clap --module bindings/clap --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/clap/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

`C :: #import "clap/c"` is CLAP itself:

| Name | What it is |
|---|---|
| `C.clap_plugin`, `C.clap_host`, `C.clap_process`, ... | Every struct, under CLAP's own name, and with `_t` too |
| `C.CLAP_EXT_PARAMS`, `C.CLAP_PLUGIN_FACTORY_ID`, ... | IDs, as Jai strings. They end in a zero, so `.data` works where CLAP wants a `const char *` |
| `C.CLAP_EVENT.NOTE_ON`, `C.CLAP_PARAM.IS_AUTOMATABLE`, ... | Enums. C's names work too: `C.CLAP_EVENT.CLAP_EVENT_NOTE_ON` |

`#import "clap"` has helpers, which [module.jai](module.jai) documents:

| Call | What it does |
|---|---|
| `CLAP_VERSION_TEXT`, `clap_header_version()` | The version, as `"1.2.11"` and as a `Clap_Version` |
| `clap_version_is_compatible(v)`, `clap_version_older_than(v, major, minor, revision)` | Compares versions. Any 1.x is compatible |
| `clap_id_is(id, text)` | Compares a C string with a Jai string. Null is never equal |
| `clap_string(p)`, `clap_string_copy(p)` | Reads a C string in place, or copies it into `context.allocator`. Null gives `""` |
| `clap_write_string(buffer, text)` | Fills a field such as `clap_param_info.name`. It always ends in a zero, is cut at a whole character, and says whether it fitted |
| `clap_embedded_hardware_pixels_size(n)`, `clap_embedded_hardware_pixels_colors(event)` | For the draft extension for embedded hardware |

## Good to know

- **A plugin's `clap_entry` isn't declared here,** since every program would then export an empty one. The plugin has to define it as data. Jacket can't export a variable, and [audio-plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin) shows a way round that.
- **Callbacks** are `#c_call`. A Jai procedure that you give to CLAP needs `push_context` before it calls ordinary Jai code.
- **Memory:** only `clap_string_copy` allocates.

## Examples

[hello](examples/hello.jai) prints the version and some IDs: `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

## Testing

The tests compare the size of every struct, the offset of every field, every number and every ID with what a C compiler gets from the same headers. They and the example pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) has the details.

## License

CLAP is under the MIT License, Copyright (c) 2021 Alexandre BIQUE. A program that you distribute must come with its text, [CLAP-LICENSE](vendor/licenses/CLAP-LICENSE). The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
