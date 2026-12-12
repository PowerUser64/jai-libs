# blake3

Jai bindings for [BLAKE3](https://github.com/BLAKE3-team/BLAKE3) 1.8.9, a fast cryptographic hash. Hash data in one call or piece by piece, authenticate messages with a key, derive keys, and get output of any length. It isn't for storing passwords, which need a slow hash: [sodium](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/sodium) has one.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | CC0-1.0, Apache-2.0, or Apache-2.0 with the LLVM exception, as you choose: [details](#license) |
| **At run time** | Nothing but the C library. BLAKE3 is linked into your program |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "blake3";

main :: () {
    print("%\n", to_hex(hash("hello world")));   // d74981efa70a0c88...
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs blake3` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=blake3&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `blake3/`, or put `blake3/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name blake3 --module bindings/blake3 --min-release-age 0`, then `jaic modules/blake3/build.jai -interp -- libs blake3`. Then `jacket run`, or compile with `-import_dir modules/blake3/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these. Data is a `string` or a `[] u8`.

| Call | What it does |
|---|---|
| `hash(data)` | Gives a `Blake3_Digest` of 32 bytes |
| `hash_keyed(key, data)` | The same with a `Blake3_Key` of 32 bytes, to authenticate a message |
| `derive_key(context_string, material)` | Makes a key. Write the context into the program, and use it for nothing else |
| `to_hex(digest)` | Text, in temporary storage |
| `equal(a, b)` | Compares in constant time, for checking a message's authentication |
| `blake3_version()`, `BLAKE3_KEY_LEN`, `BLAKE3_OUT_LEN` | The library's version, and the sizes of a key and a digest |

Piece by piece, with a `Hasher`:

| Call | What it does |
|---|---|
| `update(*h, data)` | Adds data, as often as you like |
| `finalize(*h)` | Gives the digest. More data can follow |
| `finalize(*h, out, seek = 0)` | Fills `out` with output of any length, from any position |
| `init_keyed(*h, key)`, `init_derive_key(*h, context_string)` | Starts in another mode |
| `init(*h)`, `reset(*h)` | Starts again. `reset` keeps the key or context |

## Good to know

- **A new `Hasher` is ready** as a plain hash. With a key or context, call `init_keyed` or `init_derive_key` first. After `h: Hasher = ---`, call `init`: otherwise, old memory can look like a hash that was begun.
- **Nothing to free:** a `Hasher` is plain data. Copy one to go on in two ways.
- **Errors:** nothing can fail while it runs. A negative `seek` asserts.
- **Printing:** a digest prints as 32 numbers, so use `to_hex`.

## Examples

[hello](examples/hello.jai): `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

## The raw C API

It's in `Blake3_C`, and a hasher's `state` passes straight to it:

```jai,ignore
Blake3_C.hasher_update(*h.state, data.data, xx data.count);
```

`#import "blake3/c"` is the same module, if you import the binding by its name. The package 1.8.9-2 has only that, and not the name `Blake3_C`. **If you start a `Hasher` with raw calls, stay with raw calls:** this module's own don't see that, and start it afresh.

## Using it at compile time

On Linux x64, `#run` can call everything here:

```jai,ignore
SCHEMA_DIGEST :: #run hash("create table notes(id int);");
```

It needs `lib/linux-x64/libblake3.so`, which comes with the compiled library. Without it, such a call gives an error: a `libblake3` of the system's is never loaded instead.

## Testing

BLAKE3's official test vectors pass. The tests and the example pass in CI on all five platforms, except that the compile-time test runs only on Linux x64. [MAINTAINING.md](MAINTAINING.md) says how to build the library from source.

## License

BLAKE3 is under one of these, as you choose. Read the one that you choose.

| License | File |
|---|---|
| CC0-1.0 | [BLAKE3-LICENSE_CC0](vendor/licenses/BLAKE3-LICENSE_CC0) |
| Apache-2.0 | [BLAKE3-LICENSE_A2](vendor/licenses/BLAKE3-LICENSE_A2) |
| Apache-2.0 with the LLVM exception | [BLAKE3-LICENSE_A2LLVM](vendor/licenses/BLAKE3-LICENSE_A2LLVM) |

The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
