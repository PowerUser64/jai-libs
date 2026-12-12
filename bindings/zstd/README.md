# zstd

Jai bindings for [Zstandard](https://github.com/facebook/zstd) 1.6.0, the lossless compression library. Compress and decompress in one call or as a stream, and train dictionaries for small pieces of data. The format is the standard one, so the `zstd` program and other implementations read what this writes, and the other way round.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | BSD-3-Clause, with an MIT part: [details](#license) |
| **At run time** | Nothing but the C library (on Linux, glibc 2.28 or later). zstd is linked into your program |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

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

    print("% bytes -> % bytes\n", text.count, packed.count);   // 51 bytes -> 29 bytes
    print("%\n", cast(string) unpacked);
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs zstd` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=zstd&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `zstd/`, or put `zstd/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name zstd --module bindings/zstd --min-release-age 0`, then `jaic modules/zstd/build.jai -interp -- libs zstd`. Then `jacket run`, or compile with `-import_dir modules/zstd/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these.

| Call | What it does |
|---|---|
| `compress(data, level = 3)`, `compress(data, options)` | Compresses a `[] u8` or a `string` into one frame |
| `decompress(data, dictionary = .[], max_size = 0)` | Decompresses all the frames in `data` |
| `open_compressor(options)`, `open_decompressor(dictionary, max_size, window_log_max)`, `close` | A reusable compressor or decompressor, which loads its dictionary once |
| `compress(*c, data)`, `decompress(*d, data)` | The same as above, with a reusable one |
| `feed(*c, data, *out)`, `flush(*c, *out)`, `finish(*c, *out)` | Streams into a frame. `flush` makes everything so far readable without ending the frame |
| `pledge_content_size(*c, size)` | Puts the size in a streamed frame's header. A different size then fails |
| `feed(*d, data, *out)`, `finish(*d)` | Streams out of frames, in pieces of any size. `finish` reports a stream that was cut short |
| `train_dictionary(samples, max_size = 112640)`, `dictionary_id(dictionary)` | Makes a dictionary from samples, and gives its ID |
| `frame_header(data)`, `frame_compressed_size(data)`, `is_zstd_frame(data)` | What a frame says of itself, and where it ends |
| `compress_bound(size)` | The largest that a frame of `size` bytes can be |
| `zstd_version()`, `zstd_min_level()`, `zstd_max_level()` | The library's version, and the range of levels |

`Zstd_Options`:

| Field | Default | Meaning |
|---|---|---|
| `level` | 3 | 1 to 22, or negative for more speed. Above 19 takes much more memory on both sides |
| `checksum` | `false` | Ends each frame with a checksum, which decompressing verifies |
| `content_size`, `dictionary_id` | `true` | Records these in the frame's header |
| `dictionary` | none | From `train_dictionary`, or any bytes |
| `window_log`, `long_distance_matching`, `strategy`, `hash_log`, `chain_log`, `search_log`, `min_match`, `target_length`, `target_block_size` | zstd's choice | Tuning. Values out of range fail, except that levels are clamped |

## Good to know

- **Untrusted data:** a small frame can expand to gigabytes. Give `decompress` a `max_size`, and anything beyond it fails with `.TOO_LARGE`. The size in a frame's header isn't believed. Frames that ask for a window over 128 MiB are refused, unless you raise `window_log_max`.
- **Damaged data:** without `checksum = true`, a damaged frame may decode to the wrong bytes without an error.
- **Errors** come last, as a `Zstd_Error`. Branch on its `kind` and print `error_text(error)`. Never free them. A compressor or decompressor that's zero or closed gives `.NOT_OPEN`.
- **Memory:** results come from `context.allocator`, or are appended to your own array. zstd's own state comes from `malloc`, and `close` frees it. Closing twice is safe.
- **Threads:** use a compressor or decompressor from one thread at a time. Separate ones can run on separate threads.
- **Dictionaries** help with pieces of a few KB or less. Train one on samples like your data, about 100 times as large together as the dictionary. Both sides need the same one: another one, or none, fails with `.DICTIONARY_WRONG`. Bytes that weren't trained have no ID, so a wrong one can't be told by its ID.

## Limits

| Not available | Why |
|---|---|
| Compressing one piece of data on several threads (`nb_workers`) | The library is built without multithreading, as upstream's static library is by default |
| Formats from before zstd 0.8, of 2016 | Left out of the build. They fail with `.UNSUPPORTED` |
| `#run` on anything but Linux x64 | Only that package has the shared library that it needs |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | Generated text at four levels, and back |
| [streaming](examples/streaming.jai) | 100,000 log lines, streamed into `examples/streaming.log.zst` and back |
| [dictionary](examples/dictionary.jai) | A dictionary that shrinks small JSON records to about a third of their size without one |

## The raw C API

All of `zstd.h`, `zdict.h` and `zstd_errors.h`, with the advanced parts, is in `zstd/c`. Handles pass straight to it:

```jai,ignore
C :: #import "zstd/c";
C.ZSTD_CCtx_setParameter(compressor.handle, .targetCBlockSize, 4096);
```

## Using it at compile time

On Linux x64, `#run` can call everything here, for example to compress a file that the program embeds. The program still links zstd statically.

```jai,ignore
ASSET  :: #run read_entire_file("asset.txt");
PACKED :: #run pack(ASSET);   // at run time: decompress(cast([] u8) PACKED)

pack :: (text: string) -> string {
    packed, error := compress(text, 19);
    assert(error.kind == .NONE, error_text(error));
    return cast(string) packed;
}
```

<<<<<<< e400b29d1b3cfd84423c97f3321bb939bef25bf9
It needs `lib/linux-x64/libzstd.so`, which comes with the compiled library. Without it, such a call gives an error: a `libzstd` of the system's is never loaded instead.
=======
Without that file, `#run` gives a clear error, and can't silently load a system `libzstd`, which may be another version. With a Jacket that you built from source, calling the raw `C.ZSTD_compress` in `#run` can abort the compiler. This module's own `compress` works there. `tools/make_shared.jai` makes the file for the host. Only linux-x64 has been run, and only there is the file published. Nothing in this module calls back from C, so the known problem with callbacks into `#run` doesn't arise.
>>>>>>> e08b65e933ac24073a70f39066f1f76dc1422064

With a Jacket that you built from source, calling the raw `C.ZSTD_compress` in `#run` can abort the compiler. This module's own `compress` works there.

## Testing

The tests and examples pass in CI on all five platforms, except that the compile-time test runs only on Linux x64. They compare with the `zstd` program: the same bytes for the same input and settings, frames that it made, and upstream's own test frames, damaged ones included. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

zstd is under the BSD license or the GPL-2.0, as you choose. **This binding uses the BSD license:** a program that you distribute must come with the text of [zstd-LICENSE](vendor/licenses/zstd-LICENSE). Its dictionary builder has a part under the MIT license, [divsufsort-MIT.txt](vendor/licenses/divsufsort-MIT.txt), which goes along too. The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
