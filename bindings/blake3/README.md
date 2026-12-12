# blake3 for Jai

Bindings for [BLAKE3](https://github.com/BLAKE3-team/BLAKE3) 1.8.9: hashing, keyed MACs, key derivation and output of any length. The official test vectors pass on every supported platform.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs blake3` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

```jai
#import "Basic";
#import "blake3";

main :: () {
    print("%\n", to_hex(hash("hello world")));
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

`-import_dir` names the folder that contains the `blake3/` module: `bindings/` in a clone of this repo.

Run the example and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jacket test
```

## Getting it into a project

1. Copy this folder, `bindings/blake3/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name blake3 --module bindings/blake3`, then `jacket run`.

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C compiler for BLAKE3, CMake, or a system BLAKE3 package. The result links BLAKE3 statically.

Prebuilt for `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`. Any other target stops with a clear compile error.

## API

Everything from `#import "blake3"`. The doc comments in [module.jai](module.jai) have the details, and `jacket doc` renders them.

| Call | Purpose |
|---|---|
| `hash(data) -> Blake3_Digest` | Hash a `string` or `[] u8` |
| `hash_keyed(key, data) -> Blake3_Digest` | Keyed hash (MAC) with a 32-byte `Blake3_Key` |
| `derive_key(context_string, material) -> Blake3_Digest` | Key derivation; use a hardcoded, unique context |
| `Hasher` | Streaming state. A zero one is ready to use as a plain hash |
| `init(*h)`, `init_keyed(*h, key)`, `init_derive_key(*h, context_string)` | Start or restart a `Hasher` in a mode. `init` is only needed to restart |
| `update(*h, data)` | Add input; call as often as you like |
| `finalize(*h) -> Blake3_Digest` | The 32-byte output; more input may follow |
| `finalize(*h, out, seek = 0)` | Fill `out` with output of any length, from any position |
| `reset(*h)` | Restart, keeping the key or context |
| `to_hex(bytes_or_digest) -> string` | Lower-case hex, in temporary storage |
| `equal(a, b) -> bool` | Constant-time comparison for checking MACs |
| `blake3_version() -> string` | The C library's version, a static string |
| `BLAKE3_KEY_LEN`, `BLAKE3_OUT_LEN` | The sizes of a key and a digest, in bytes |

Things worth knowing:

- **A `Hasher` needs no cleanup.** It's plain data, and C holds nothing for it, so there's no `close`. Copy one to fork a computation.
- **A `Hasher` nobody initialized gives the right digest.** `h: Hasher; update(*h, "hello");` hashes normally, as C's API wouldn't. A keyed hash or key derivation still needs `init_keyed` or `init_derive_key` first, since only you know the key. After `h: Hasher = ---`, call `init`: memory that held another `Hasher` looks like one in progress.
- **Memory.** BLAKE3 allocates nothing, and nor does this module, apart from `to_hex`, whose text is in temporary storage. Use `copy_string` to keep it.
- **Errors.** Nothing here can fail at run time, apart from a negative `seek`, which is a programming error and asserts.
- **Printing.** A digest prints as 32 numbers, so show one with `to_hex`.

### The raw C API

It's in `Blake3_C`, the one name it adds to a plain import. `h.state` passes straight to it:

```jai
Blake3_C.hasher_update(*h.state, data.data, xx data.count);
```

`#import "blake3/c"` is the same module, if the import path has this binding. If you import the binding by its folder, use `Blake3_C`, or `#import,dir "<folder>/c"`.

The wrappers don't see raw initialization, and start a `Hasher` afresh if only `Blake3_C.hasher_init(*h.state)` has run on it. So a `Hasher` started with raw calls should stay with raw calls.

### Using it at compile time

With `lib/linux-x64/libblake3.so` in place, which comes with the published archive (277 KB), compile-time code can call everything here. The final program still links the static archive, with no shared library at run time:

```jai
SCHEMA_DIGEST :: #run hash(#string END
create table notes(id int);
END);
```

Without that file, `#run` gives a clear error, and can't silently load a system `libblake3`, which may be another version. `tools/make_shared.jai` makes it for the host. Only Linux x64 has been run, and only there is the file published. Nothing in this module calls back from C, so the known problem with callbacks into `#run` doesn't arise.

## Platforms

Archives for all five platforms are published in this repository's release `blake3-1.8.9-3`. The tests and the example ran on linux-x64, linux-arm64, macos-arm64, macos-x64 and windows-x64, on Jacket 0.45.0, in integration run 48505388574. On linux-x64, packages after 1.8.9-2 also link without libgcc, as the official Jai compiler links: that archive has its own `__popcountdi2`.

## Maintainers

Only needed when upgrading BLAKE3. These scripts need a C compiler, and the generator also needs `llvm-nm`.

```sh
jaic tools/build_libs.jai -interp   # fetch pinned source, build lib/<host>/, refresh vendor/include
jaic tools/generate.jai -interp     # regenerate c/module.jai from the header
jaic tools/make_shared.jai -interp  # the .so for compile-time use, on Linux
```

On Windows, run them from a Visual Studio developer prompt. The `blake3` GitHub workflow builds an archive for any platform that has no published one, before testing. To publish, run the `publish-prebuilts` workflow with `lib=blake3`, the version and `mode=release`: it builds the archives on all five platforms and runs the tests and examples against them before anything is released.

BLAKE3 itself is CC0, Apache-2.0 or Apache-2.0 with LLVM exception, at your option.
