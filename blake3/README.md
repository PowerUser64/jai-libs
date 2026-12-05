# blake3 for Jai

Bindings for [BLAKE3](https://github.com/BLAKE3-team/BLAKE3) 1.8.9: hashing, keyed MACs, key derivation and output of any length. The official test vectors pass on every supported platform.

## Quick start

No build step. The archive for your platform is already in `blake3/lib/`.

```jai
#import "Basic";
#import "blake3";

main :: () {
    print("%\n", to_hex(hash("hello world")));
}
```

```sh
jaic main.jai -import_dir path/to/blake3 -exe main && ./main
```

`-import_dir` names the folder that contains the `blake3/` module, so this folder when you run it from a clone of this repo. You can instead copy the inner `blake3/` module folder to `modules/` beside your program.

Run the example and tests from here:

```sh
jaic examples/hello.jai -import_dir . -exe examples/hello && ./examples/hello
jacket test
```

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C compiler for BLAKE3, CMake, or a system BLAKE3 package. The result links BLAKE3 statically.

Prebuilt for `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`. Any other target stops with a clear compile error.

## API

| Call | Purpose |
|---|---|
| `hash(data) -> Digest` | Hash a `string` or `[] u8` |
| `hash_keyed(key, data) -> Digest` | Keyed hash (MAC) with a 32-byte `Key` |
| `derive_key(context_string, material) -> Digest` | Key derivation; use a hardcoded, unique context |
| `init(*h)`, `init_keyed(*h, key)`, `init_derive_key(*h, context_string)` | Start a streaming `Hasher` |
| `update(*h, data)` | Add input; call as often as you like |
| `finalize(*h) -> Digest` | The 32-byte output; more input may follow |
| `finalize(*h, out, seek = 0)` | Fill `out` with output of any length, from any position |
| `reset(*h)` | Restart, keeping the key or context |
| `to_hex(bytes_or_digest) -> string` | Lower-case hex, from the temporary allocator |
| `equal(a, b) -> bool` | Constant-time comparison for checking MACs |
| `version() -> string` | The C library's version |

The raw C API is available as `C`, for example `C.hasher_update`.

## Maintainers

Only needed when upgrading BLAKE3. These scripts need a C compiler, and the generator also needs `llvm-nm`.

```sh
jaic tools/build_libs.jai -interp   # fetch pinned source, build blake3/lib/<host>/, refresh vendor/include
jaic tools/generate.jai -interp     # regenerate blake3/c.jai from the header
```

On Windows, run them from a Visual Studio developer prompt. The `blake3` GitHub workflow builds the archive on all five platforms, and offers them as artifacts, when run by hand with `build_prebuilts` on.

BLAKE3 itself is CC0, Apache-2.0 or Apache-2.0 with LLVM exception, at your option.
