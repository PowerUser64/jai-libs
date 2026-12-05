# Jai bindings

Statically linked Jai bindings for six C and C++ libraries, built with [Jacket](https://github.com/matteopolak/jacket). Each one has a hand-written, idiomatic API over generated declarations, with tests and examples.

| Binding | Library | Provides | Archive |
|---|---|---|---|
| [blake3](blake3/README.md) | BLAKE3 1.8.9 | Hashing, MACs, key derivation | In the repo |
| [sqlite](sqlite/README.md) | SQLite 3.54.1 | SQL database, FTS5, user functions | In the repo |
| [ffmpeg](ffmpeg/README.md) | FFmpeg 9.1 (LGPL build) | Decoding, encoding, muxing, scaling, resampling | In the repo |
| [sherpa-onnx](sherpa-onnx/README.md) | sherpa-onnx 2.0.3 | Speech recognition, text to speech, VAD, keyword spotting | Fetch or build |
| [llvm-faust](llvm-faust/README.md) | LLVM 23.1.3 for libfaust | IR building, object emission, JIT | Fetch or build |
| [faust](faust/README.md) | Faust 2.95.5 | Compile and run Faust DSP from Jai | Fetch or build |

## Using one

```jai
#import "Basic";
#import "blake3";

main :: () {
    print("%\n", to_hex(hash("hello world")));
}
```

```sh
jaic main.jai -import_dir path/to/jai-bindings/blake3 -exe main && ./main
```

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. Jacket has no linker of its own, so this can't be avoided today. You don't need a compiler for the wrapped libraries, or any system package of them.

The bigger archives are too large for git, so those bindings add one step: `jaic tools/fetch.jai -interp`. This uses only Jacket. **It can't work until the archives are published** (see Status). Until then, `jaic tools/build_libs.jai -interp` builds them, which does need a C and C++ compiler and the tools named in that binding's README.

## Status

| Platform | State |
|---|---|
| linux-x64 | Every binding's tests and examples ran, alone and combined, on Jacket release 0.44.0 and on a newer checkout |
| linux-arm64 | Tests and examples ran under QEMU on archives cross-built with zig, except sherpa-onnx, where only recognition and text to speech ran. The combined program has not run |
| macos-arm64, macos-x64, windows-x64 | **Compile-checked only.** These have never been linked or run. The archive scripts for these platforms have never run either, so expect first-run fixes |

**The GitHub workflows have never run.** Nothing here has been verified in CI yet.

## Testing

```sh
jaic integration/run.jai -interp
```

This runs every binding's tests and examples, then [one program using all six together](integration/all_bindings.jai). sherpa-onnx's model tests skip themselves unless its models are downloaded.

## Publishing archives

Run the `publish-prebuilts` workflow by hand for each binding:

| Binding | `lib` | `version` | `mode` |
|---|---|---|---|
| blake3 | `blake3` | `1.8.9` | `commit` |
| sqlite | `sqlite` | `3.54.1` | `commit` |
| ffmpeg | `ffmpeg` | `9.1` | `commit` |
| sherpa-onnx | `sherpa-onnx` | `2.0.3` | `release` |
| llvm-faust | `llvm-faust` | `23.1.3-1` | `release` |
| faust | `faust` | `2.95.5` | `release` |

`docs/JAI_BINDINGS_GUIDE.md` records what was learned about writing bindings with Jacket.

## Licenses

Each binding's README names the license of its library. FFmpeg and libfaust are LGPL, and static linking carries relinking obligations for programs you distribute. This repository has no license of its own yet.
