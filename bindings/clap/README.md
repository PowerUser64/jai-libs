# clap for Jai

Bindings for [CLAP](https://github.com/free-audio/clap) 1.2.11, the CLever Audio Plugin API: every type, constant and string id in its headers, stable and draft, with a few helpers in Jai. CLAP is an interface of structs and function pointers, with no library behind it, so there's nothing to link and no archive.

To write a plugin, use [libs/audio-plugin](../../libs/audio-plugin/README.md), which is built on this. Use this directly to write a CLAP host, or a CLAP adapter of your own.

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

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

From here: `jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin`, and `jacket test`.

## Getting it into a project

1. Copy this folder, `bindings/clap/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name clap --module bindings/clap`, then `jacket run`.

## What you need

Jacket. Nothing is linked, so not even a linker for this module alone.

## API

`#import "clap"` gives the helpers; `C :: #import "clap/c"` gives CLAP itself.

| | |
|---|---|
| `C.clap_plugin`, `C.clap_host`, `C.clap_process`, `C.clap_event_note`, ... | Every struct, under CLAP's own name, with the `_t` aliases too |
| `C.CLAP_EXT_PARAMS`, `C.CLAP_PLUGIN_FACTORY_ID`, `C.CLAP_PLUGIN_FEATURE_*`, ... | String ids, as Jai strings. Their bytes end in a zero, so `.data` passes where CLAP wants a `const char *` |
| `C.CLAP_EVENT.NOTE_ON`, `C.CLAP_PARAM.IS_AUTOMATABLE`, ... | Enums, with the C names as members too: `C.CLAP_EVENT.CLAP_EVENT_NOTE_ON` |
| `CLAP_VERSION_TEXT`, `clap_header_version()` | "1.2.11", and the same as a `Clap_Version` |
| `clap_version_is_compatible(v)` | The header's inline function: any 1.x |
| `clap_version_older_than(v, major, minor, revision)` | CLAP_VERSION_LT, for any version |
| `clap_id_is(id, "clap.params")` | Compares a C string from CLAP with a Jai string. Null is never equal |
| `clap_string(p)`, `clap_string_copy(p)` | A C string viewed in place, or copied into `context.allocator`. Null gives "" |
| `clap_write_string(buffer, text)` | Fills a fixed `char` array such as `clap_param_info.name`, always zero-terminated, cutting at a whole UTF-8 character; returns whether it fit |
| `clap_embedded_hardware_pixels_size(n)`, `clap_embedded_hardware_pixels_colors(event)` | The draft embedded-hardware extension's macro and inline function |

Things worth knowing:

- **`clap_entry` isn't declared.** It's what a plugin exports, and declaring it here would give every program an empty one. A plugin defines it as data; see [libs/audio-plugin](../../libs/audio-plugin/README.md) for how, since Jacket can't export a variable.
- **Memory.** Nothing allocates, except `clap_string_copy`, from `context.allocator`.
- **Function pointers** are `#c_call`. A Jai procedure you put in one needs `push_context` before calling Jai code.

## How it was checked

`tests/layout_values.jai` holds the size and alignment of all 167 structs, the offsets of 664 fields, the values of 312 integer constants and the text of all 116 string ids, as GCC 16.2.1 computes them from the headers in `vendor/include`. `tools/layout.jai` wrote it: it takes the list of what to measure from `c/module.jai`, but every number from a C program it compiles with `cc` and runs, and the test compares each with what Jai sees. Changing any one number makes the test fail, naming the field.

The same C program, with its values put in an array and compiled with Zig 0.17.1 (`zig cc -S`) for x86_64-linux-gnu, aarch64-linux-gnu, x86_64-windows-msvc, aarch64-macos and x86_64-macos, gave identical numbers on all five, which is why one file serves every platform. CLAP uses only fixed-size integers, pointers, `double` and `bool`, so `long` and `wchar_t` don't arise.

`tests/api.jai` checks the helpers against values from the headers, read by hand: the version, string ids, comparisons, cutting UTF-8 text to fit, and the pixels macro.

The generated module also carries the generator's own `#assert`s on every struct, from libclang, which every build checks.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran here: tests and example, on Jacket 0.44.0 and a source checkout of that time. And in CI, where on Jacket 0.45.0 they ran on all five (integration run 48505388574) |
| linux-arm64, macos-arm64, macos-x64, windows-x64 | Ran in CI (`clap` workflow, run 47630525887): all 8 tests and the example |

## Maintainers

The headers in `vendor/include/clap/` are those of the [1.2.11 tag](https://github.com/free-audio/clap/releases/tag/1.2.11), commit `e0657772aac32bb40ab383d9bc2e342ee77aab6a`, from `https://github.com/free-audio/clap/archive/refs/tags/1.2.11.tar.gz` (SHA-256 `a107b95a7a3e2f5aed661f2774cd0d49e4e7f8e340c33819606a1101aa700a14`), copied unchanged.

```sh
jaic tools/generate.jai -interp     # c/module.jai from vendor/include/clap/all.h; needs libclang
jaic tools/layout.jai -interp       # tests/layout_values.jai; needs cc
```

`generate.jai` fixes three things the generator gets wrong, and fails if any is left: string ids came out as zero-filled arrays and become string constants read from the headers, `clap_entry` came out as an ordinary zero global and is removed, and `static inline` helpers came out as foreign procedures with no library and are removed (they're in `module.jai`). The function-like macros `CLAP_VERSION_LT`, `_EQ`, `_GE` and `CLAP_EMBEDDED_HARDWARE_PIXELS_SIZE` are dropped by the generator; `module.jai` has the first and last.

## License

CLAP is under the MIT License, Copyright (c) 2021 Alexandre BIQUE, as its `LICENSE` says; a copy is in [vendor/licenses/CLAP-LICENSE](vendor/licenses/CLAP-LICENSE). The headers in `vendor/include` keep that license. The rest of this folder is under this repository's MIT License.
