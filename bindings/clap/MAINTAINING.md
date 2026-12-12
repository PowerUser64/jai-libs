# Maintaining clap

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/clap in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/clap). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/clap/all.h` | libclang |
| `jaic tools/layout.jai -interp` | Writes `tests/layout_values.jai` | `cc` |

## The headers

`vendor/include/clap/` holds the headers of [CLAP 1.2.11](https://github.com/free-audio/clap/releases/tag/1.2.11), unchanged.

| What | Value |
|---|---|
| Commit | `e0657772aac32bb40ab383d9bc2e342ee77aab6a` |
| Archive | `https://github.com/free-audio/clap/archive/refs/tags/1.2.11.tar.gz` |
| SHA-256 | `a107b95a7a3e2f5aed661f2774cd0d49e4e7f8e340c33819606a1101aa700a14` |

## The generator

`tools/generate.jai` corrects three things that `Bindings_Generator` gets wrong, and fails if any is left:

- IDs came out as arrays of zeros. They become string constants, read from the headers.
- `clap_entry` came out as a global full of zeros. It's removed.
- `static inline` helpers came out as foreign procedures without a library. They're removed, and `module.jai` has them in Jai.

The macros `CLAP_VERSION_LT`, `_EQ`, `_GE` and `CLAP_EMBEDDED_HARDWARE_PIXELS_SIZE` are dropped by the generator. `module.jai` has the first and the last.

## How it was checked

- **Layout:** `tests/layout_values.jai` holds the size and alignment of 167 structs, the offsets of 664 fields, 312 integer constants and 116 IDs. `tools/layout.jai` takes the list of what to measure from `c/module.jai`, and every number from a C program that it compiles and runs (GCC 16.2.1). Changing any number makes the test fail, and it names the field.
- **Other platforms:** the same C program, compiled with Zig 0.17.1 for x64 and ARM64 Linux, x64 Windows, and ARM64 and x64 macOS, gave the same numbers on all five. That's why one file serves every platform. CLAP has only integers of a fixed size, pointers, `double` and `bool`.
- **Helpers:** `tests/api.jai` compares them with values read from the headers by hand.
- **In every build,** the generated module asserts each struct's layout, as libclang sees it.
