# zstd for Jai

Bindings for [Zstandard](https://github.com/facebook/zstd) 1.6.0, the compression library from Meta: fast lossless compression across a wide range of speeds and ratios, streaming in both directions, dictionaries for small data, and frames that every other zstd implementation reads. Linked statically, with no system libzstd involved.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs zstd` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

```jai
#import "Basic";
#import "zstd";

main :: () {
    text := "Hello, zstd! Hello, zstd! Hello, zstd! Hello, zstd!";

    packed, error := compress(text, level = 19);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    defer array_free(packed);

    unpacked:, error = decompress(packed);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    defer array_free(unpacked);

    print("% bytes -> % bytes -> \"%\"\n", text.count, packed.count, cast(string) unpacked);
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jaic examples/streaming.jai -import_dir .. -exe examples/streaming.bin && ./examples/streaming.bin
jaic examples/dictionary.jai -import_dir .. -exe examples/dictionary.bin && ./examples/dictionary.bin
jacket test
```

`hello` compresses generated text at four levels and checks the round trips. `streaming` streams 100,000 log lines into `examples/streaming.log.zst` a piece at a time, which `zstd -d` also reads, then streams the file back and checks every line. `dictionary` trains a dictionary on small JSON records and shows it cutting their compressed size to about a third.

## Getting it into a project

1. Copy this folder, `bindings/zstd/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name zstd --module bindings/zstd`, then `jacket run`.

## What you need

Jacket and the platform's linker, which Jacket uses for every program. That means Xcode Command Line Tools on macOS, MSVC Build Tools on Windows, and `cc`/`ld` on Linux. Nothing else, and nothing at run time: zstd is plain C and needs only libc. On Linux that's glibc 2.28 or later; on Windows the archive is built against the `/MD` CRT, which every MSVC-linked program uses anyway.

## API

Everything from `#import "zstd"`. The doc comments in [module.jai](module.jai) have the details, and `jacket doc` renders them.

| | |
|---|---|
| `compress(data, level = 3)`, `compress(data, options)` | One frame, as a `[] u8` from `context.allocator`. `data` is `[] u8` or `string` |
| `decompress(data, dictionary = .[], max_size = 0)` | All the frames in `data`, as a `[] u8`. `max_size` caps the output for data you don't trust |
| `Zstd_Options` | `level`, `checksum`, `content_size`, `dictionary_id`, `window_log`, `long_distance_matching`, `strategy`, the advanced `hash_log`, `chain_log`, `search_log`, `min_match`, `target_length`, `target_block_size`, and `dictionary` |
| `open_compressor(options)`, `close(*c)` | A reusable compressor, which loads its dictionary once |
| `compress(*c, data)` | One frame with the compressor's options |
| `feed(*c, data, *out)`, `flush(*c, *out)`, `finish(*c, *out)` | Streaming: output is appended to your `[..] u8`. `flush` makes everything so far decodable without ending the frame |
| `pledge_content_size(*c, size)` | Puts the size in a streamed frame's header; a mismatch then fails |
| `open_decompressor(dictionary, max_size, window_log_max)`, `close(*d)` | A reusable decompressor |
| `decompress(*d, data)` | One-shot, with the decompressor's dictionary and limits |
| `feed(*d, data, *out)`, `finish(*d)` | Streaming: pieces of any size, frames one after another. `finish` reports a stream cut short |
| `train_dictionary(samples, max_size = 112640)` | A dictionary from `[] [] u8` or `[] string` samples |
| `dictionary_id(dictionary)` | The ID frames made with it record |
| `frame_header(data)` | A `Zstd_Frame_Header`: `content_size` (-1 if unknown), `window_size`, `block_size_max`, `dictionary_id`, `has_checksum`, `header_size`, `skippable` |
| `frame_compressed_size(data)`, `is_zstd_frame(data)` | Where the first frame ends; whether data starts with one |
| `compress_bound(size)` | The largest one frame of `size` bytes can be |
| `zstd_version()`, `zstd_min_level()`, `zstd_max_level()`, `ZSTD_DEFAULT_LEVEL` | |
| `Zstd_Error`, `Zstd_Error_Kind`, `error_text(error)` | Errors |

Things worth knowing:

- **Errors** are a `Zstd_Error` returned last: `kind` to branch on, zstd's own `code`, and `message`, which is zstd's static text or this module's in temporary storage. Never free them. `error_text` gives one line, such as `CHECKSUM_WRONG: Restored data doesn't match checksum`. The kinds follow zstd's error codes (`NOT_ZSTD`, `CORRUPTED`, `CHECKSUM_WRONG`, `DICTIONARY_WRONG`, `WINDOW_TOO_LARGE`, `INVALID_PARAMETER` and so on), plus three of this module's: `TRUNCATED` for data that stops in the middle of a frame (or is empty), `TOO_LARGE` for output past `max_size`, and `NOT_OPEN` for a zero or closed handle.
- **Memory.** zstd allocates its contexts and tables with `malloc`, not `context.allocator`, and `close` frees them. Everything you get back comes from `context.allocator` or is appended to your own `[..] u8`, so `,, temp` works on any call. An empty result holds no allocation.
- **A zero `Zstd_Compressor` or `Zstd_Decompressor` fails clearly** with `.NOT_OPEN`, as does a closed one. `close` is safe twice.
- **Untrusted input.** A frame's header can claim any size. `decompress` grows its output as it decodes rather than believing it, and `max_size` stops a small frame from expanding into gigabytes. Frames asking for a window over 128 MiB are refused (`.WINDOW_TOO_LARGE`) unless you raise `window_log_max`.
- **Checksums.** With `checksum = true`, each frame ends in the low 32 bits of XXH64 of its content, and decompression checks it, failing with `.CHECKSUM_WRONG`. Without one, a damaged frame may still decode, to the wrong bytes, if zstd's structure checks don't catch it.
- **Dictionaries** pay off for data of a few KB or less, which has too little in it to learn from. Train one on samples like the data, about 100 times the dictionary's size in total, and use the same one on both sides. A frame records its dictionary's ID, so the wrong one, or none, fails with `.DICTIONARY_WRONG`. Any bytes can serve as a raw-content dictionary, with no ID.
- **Levels** run from `zstd_min_level()` (very negative, fastest) to 22. Above 19 needs much more memory on both sides. Out-of-range levels are clamped by zstd; other options out of range fail with `.INVALID_PARAMETER`.
- **Threads.** One compressor or decompressor per thread. This build has no multithreaded compression (see below), so each call uses only the calling thread.
- **Logging.** zstd logs nothing in this build, and neither does this module.

### The raw C API

It's private to the module, so that plain imports stay clean. To reach it, import it under a name you choose. It's the same module, so handles pass straight to it. It has the whole of `zstd.h` including the advanced section, `zdict.h` and `zstd_errors.h`:

```jai
C :: #import "zstd/c";
C.ZSTD_CCtx_setParameter(compressor.handle, .targetCBlockSize, 4096);
```

**Changed after 1.6.0-1:**

- `C.ZSTD_EndDirective.continue` is `._continue`, because `continue` is a reserved word that the official Jai compiler doesn't take as a name. C's own name, `.ZSTD_e_continue`, works as before. Either prints `_continue`.
- The experimental parameters, such as `C.ZSTD_c_format`, pass to `C.ZSTD_CCtx_setParameter` without a cast. A cast still works.
- `C.ZSTD_MAGICNUMBER`, `C.ZSTD_MAGIC_DICTIONARY` and `C.ZSTD_MAGIC_SKIPPABLE_MASK` are `u32`, as in C. They were plain numbers. **Arithmetic with them wraps at 32 bits,** without an error: write `(cast(int) C.ZSTD_MAGICNUMBER) << 8`. In a 64-bit mask, `~C.ZSTD_MAGIC_SKIPPABLE_MASK` clears the upper half too: write `~cast(int) C.ZSTD_MAGIC_SKIPPABLE_MASK`.
- Constants such as `C.ZSTD_WINDOWLOG_MAX` no longer have the type `s32`. A variable made from one is an `s64`: write `x: s32 = C.ZSTD_WINDOWLOG_MAX;`, not `x := C.ZSTD_WINDOWLOG_MAX;`, to pass it to an `s32` parameter.
- `C.ZSTD_HASHLOG_MAX` and `C.ZSTD_LDM_HASHLOG_MAX` are `s32`, as in C. They were plain numbers. They no longer go into a `u32`: write `cast(u32) C.ZSTD_HASHLOG_MAX`. Shifting them can overflow: write `(cast(int) C.ZSTD_HASHLOG_MAX) << 30`.
- `C.ZSTD_STATIC_LINKING_ONLY` and `C.ZDICT_STATIC_LINKING_ONLY` are gone. They said how this binding reads the headers: the advanced API is always there.

### Using it at compile time

With `lib/linux-x64/libzstd.so` in place, which comes with the published archive, compile-time code can call everything here. For example, `#run` can compress an asset that the program embeds, and the final program still links the static archive, with no shared library at run time:

```jai
ASSET  :: #run read_entire_file("asset.txt");
PACKED :: #run pack(ASSET);   // a string holding the frame; `decompress(cast([] u8) PACKED)` at run time

pack :: (text: string) -> string {
    packed, error := compress(text, 19);
    assert(error.kind == .NONE, error_text(error));
    return cast(string) packed;
}
```

Without that file, `#run` gives a clear error, and can't silently load a system `libzstd`, which may be another version. With a Jacket that you built from source, calling the raw `C.ZSTD_compress` in `#run` can abort the compiler. This module's own `compress` works there. `tools/make_shared.jai` makes the file for the host. Only linux-x64 has been run, and only there is the file published. Nothing in this module calls back from C, so the known problem with callbacks into `#run` doesn't arise.

## How it's built

`tools/build_libs.jai` downloads the zstd 1.6.0 release tarball, checks its SHA-256, and compiles `lib/`'s sources with `cc`, or `cl` from a Visual Studio prompt, into one archive per platform. No Make or CMake.

- **Left out:** the legacy formats from before v0.8 (`ZSTD_LEGACY_SUPPORT=0`), so frames from 2016's pre-releases fail with `.UNSUPPORTED`; the deprecated ZBUFF API; and the `zstd` program.
- **No multithreading:** built without `ZSTD_MULTITHREAD`, as upstream builds its own static library by default, so the archive needs no pthread and `nb_workers` isn't offered. Several compressors on several threads work.
- **Assembly:** zstd's one assembly file is a faster Huffman decoder for x86-64, in GNU syntax. It's compiled into the linux-x64 and macos-x64 archives. MSVC can't assemble it, so the Windows archive is built with `ZSTD_DISABLE_ASM` and decodes with the C version, as upstream's own Visual Studio build does. arm64 has no assembly.
- **Names:** the bundled xxHash is renamed with `XXH_NAMESPACE=ZSTD_`, as upstream does, so it can't clash with another copy. zstd's other internal names (`HUF_*`, `FSE_*`, `HIST_*`, `POOL_*`, `COVER_*`, `divsufsort`) stay global in the archive, as in upstream's static library. No other binding in this repository defines any of them.
- **Generating:** `jaic tools/generate.jai -interp` regenerates `c/module.jai` from `vendor/include/`, reading the headers with `ZSTD_STATIC_LINKING_ONLY` and `ZDICT_STATIC_LINKING_ONLY` so the advanced API comes too. It rewrites the one C `?:` the generator copies into `ifx`.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran: all tests and examples, locally on Jacket 0.44.0 and on a source checkout of that time, including `#run`; and in CI, on Jacket 0.45.0 too (integration run 48505388574) |
| linux-arm64 | Ran in CI, and under qemu: all tests and examples, on both toolchains. `#run` has no `.so` here, so its test skips |
| macos-arm64, macos-x64, windows-x64 | Tests and examples run by CI, with archives built by CI |

Every binding in this repository linked into one program with this one, and ran, on linux-x64.

## How it was checked

The tests decompress frames made outside this binding: by the reference `zstd` program (the commands are in `tests/vectors.jai`), and upstream's golden test frames, including the three that must fail as corrupt. They check content sizes, window sizes and checksum fields against `zstd -lv` and `xxhsum -H64`, and that `compress` gives exactly the bytes the `zstd` program gives for the same input and settings. Damaged, cut-short, wrong-magic and wrong-dictionary frames must fail with the right kind, and a trained dictionary must at least halve the size of small records compared with none.

By hand, on linux-x64, with the `zstd` program 1.6.0: `zstd -t` and `zstd -lv` accept `examples/streaming.log.zst`, streamed by this binding, and report its checksum. A dictionary trained here and a frame compressed with it decode with `zstd -d -D`, which reports the same dictionary ID, and without the dictionary fail with "Dictionary mismatch".

## License

zstd is dual-licensed, BSD or GPLv2, at the user's choice, as its `LICENSE`, `COPYING` and every source file's header say. **This binding relies on the BSD license**, in [vendor/licenses/zstd-LICENSE](vendor/licenses/zstd-LICENSE), which only asks that the copyright notice and conditions travel with source and binary copies. The dictionary builder includes libdivsufsort-lite, under the MIT license in [vendor/licenses/divsufsort-MIT.txt](vendor/licenses/divsufsort-MIT.txt). This binding's own code is under the repository's MIT license.
