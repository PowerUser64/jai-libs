# Maintaining zstd

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/zstd in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/zstd). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source | `cc` and `ar` on Linux, Xcode Command Line Tools on macOS, a Visual Studio prompt on Windows |
| `jaic tools/make_shared.jai -interp` | Makes the shared library for `#run`, on Linux | Zig, or `cc` with `-- local`, for this machine only |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from the headers in `vendor/include/` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |

## How it's built

`tools/build_libs.jai` downloads zstd's 1.6.0 release, checks its SHA-256, and compiles the sources in its `lib/` into one archive per platform. It needs no Make or CMake.

- **Left out:** the legacy formats from before 0.8 (`ZSTD_LEGACY_SUPPORT=0`), the deprecated ZBUFF API, and the `zstd` program.
- **No multithreading:** it's built without `ZSTD_MULTITHREAD`, so the archive needs no pthread.
- **Assembly:** zstd has one assembly file, a faster Huffman decoder for x86-64. It's in the archives for linux-x64 and macos-x64. MSVC can't assemble it, so the one for windows-x64 is built with `ZSTD_DISABLE_ASM` and decodes with the C version, as upstream's Visual Studio build does. There's no assembly for arm64.
- **Names:** the bundled xxHash is renamed with `XXH_NAMESPACE=ZSTD_`, as upstream does, so that it can't clash with another copy. Other internal names (`HUF_*`, `FSE_*`, `HIST_*`, `POOL_*`, `COVER_*`, `divsufsort`) stay global, as in upstream's static library. No other binding in this repository defines them.
- **C library:** the archives for Linux need glibc 2.28 or later. The one for Windows is built for the `/MD` C runtime.
- **The generator** reads the headers with `ZSTD_STATIC_LINKING_ONLY` and `ZDICT_STATIC_LINKING_ONLY`, which brings the advanced API. It turns the one C `?:` that comes out into `ifx`.

## How it was checked

- **The tests** decompress frames made by the `zstd` program (the commands are in `tests/vectors.jai`) and upstream's golden test frames, three of which must fail as corrupt. They check content sizes, window sizes and checksums against `zstd -lv` and `xxhsum -H64`. Compressing must give the same bytes as the `zstd` program for the same input and settings. Frames that are damaged, cut short, of another format or made with another dictionary must fail with the right kind of error. A trained dictionary must at least halve the size of small records.
- **By hand,** on linux-x64 with `zstd` 1.6.0: `zstd -t` and `zstd -lv` accept the file that the `streaming` example writes, and report its checksum. `zstd -d -D` reads a frame made with a dictionary trained here, and says "Dictionary mismatch" without it.
- **Beside the others:** one program links this with every other binding in the repository, and runs.
