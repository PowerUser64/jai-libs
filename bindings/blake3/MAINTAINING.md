# Maintaining blake3

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/blake3 in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/blake3). Packages leave out `tools/` and `tests/`.

Run these from this folder. On Windows, use a Visual Studio prompt.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests, with BLAKE3's official test vectors | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Downloads BLAKE3's source, checks it, builds the archive, and refreshes `vendor/include` | A C compiler |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from the header | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `jaic tools/make_shared.jai -interp` | Makes the shared library for `#run`, on Linux | Zig, or `cc` with `-- local`, for this machine only |

**On linux-x64,** packages after 1.8.9-2 also link without libgcc, as the official Jai compiler links: the archive has its own `__popcountdi2`.

To publish, run the `publish-prebuilts` workflow with `lib=blake3`, the version and `mode=release`. It builds the archives on all five platforms and tests them before it releases anything.
