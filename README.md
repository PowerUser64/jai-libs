# Jai bindings

Bindings that let [Jai](https://en.wikipedia.org/wiki/Jai_(programming_language)) programs use well-known C and C++ libraries as if they were native Jai modules. Add a folder to your import path, write `#import "sqlite"`, and you have a Jai-style API with the library linked statically into your program. They're built with [Jacket](https://github.com/matteopolak/jacket), an implementation of Jai.

| Binding | Library | Use it for | Archive |
|---|---|---|---|
| [blake3](blake3/README.md) | BLAKE3 1.8.9 | Hashing, MACs, key derivation | In the repo |
| [sqlite](sqlite/README.md) | SQLite 3.54.1 | SQL database, an ORM, full-text search, user functions | In the repo |
| [ffmpeg](ffmpeg/README.md) | FFmpeg 9.1 (LGPL build) | Decoding, encoding, muxing, scaling, resampling | In the repo |
| [sherpa-onnx](sherpa-onnx/README.md) | sherpa-onnx 2.0.3 | Speech recognition, text to speech, VAD, keyword spotting | Downloaded |
| [llvm-faust](llvm-faust/README.md) | LLVM 23.1.3 for libfaust | Building IR, emitting objects, JIT compiling | Downloaded |
| [faust](faust/README.md) | Faust 2.95.5 | Compiling and running Faust audio programs | Downloaded |
| [soloud](soloud/README.md) | SoLoud at `e82fd32` | Sound playback, mixing, speech and effects synthesis, offline rendering | In the repo |
| [chromaprint](chromaprint/README.md) | Chromaprint 1.6.2 (LGPL as built) | Audio fingerprinting and comparing recordings | In the repo |

Also here is one library rewritten rather than bound:

| Port | From | Use it for | License |
|---|---|---|---|
| [audacity-timestretch](audacity-timestretch/README.md) | Audacity 3.7.9's StaffPad code | High-quality time stretching and pitch shifting, in pure Jai | **GPL-2.0-or-later** |

## Quick start

```jai
#import "Basic";
#import "sqlite";

main :: () {
    db := open_sqlite(":memory:");
    defer close(*db);
    answer := query_value(db, int, "select 6 * 7");
    print("%\n", answer);
}
```

```sh
git clone https://github.com/PowerUser64/jai-bindings
jaic main.jai -import_dir jai-bindings/sqlite -exe main && ./main
```

To see everything working together:

```sh
cd jai-bindings
jaic build.jai -interp
```

This provides every archive, runs each binding's tests and examples, then runs an [integration test](integration/all_bindings.jai) and a [demo](demo/demo.jai) in which all the libraries cooperate. The demo composes a tune with a JIT-compiled envelope and a Faust synthesizer, mixes spoken narration over it, encodes it as a video, fingerprints the file and catalogs the result in a database.

`jaic build.jai -interp -- <command> [binding...]` runs one part, where the command is `list`, `libs`, `test`, `examples`, `integration` or `demo`.

## What every binding provides

| Requirement | What it means here |
|---|---|
| **Nice to use** | A hand-written Jai API on top of the generated declarations, about as pleasant as the library's C++ API: `string` and slices, readable errors, `defer`-friendly cleanup, overloads, `for` loops over results. The raw C API stays available as `C`. |
| **Statically linked** | The library and its dependencies end up inside your executable, with no shared library to ship. |
| **Cross-platform** | Targets `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`. See [Status](#status) for what's been proven. |
| **Easy to start with** | One `-import_dir` and one `#import`. Archives too large for git take one extra command, which `build.jai` runs for you. |
| **Examples and tests** | Runnable examples and tests that check real results against independently known values. |
| **No system or compiler dependencies** | You don't need a compiler for the wrapped library, CMake, or any system package of it. |
| **Build scripts in Jai** | Every script here is Jai, with a [generator](blake3/tools/generate.jai) and a [build script](blake3/tools/build_libs.jai) for each binding. |

Each of these has a limit you should know about:

- **A linker is still required.** Jacket doesn't include one, so even a Jai hello world needs `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio build tools on Windows.
- **Executables still use the platform's standard libraries.** That's libc and libm, plus `libgcc_s` on Linux for the C++ bindings. On Windows, C++ libraries built with `/MD` need `MSVCP140.dll`, from the Visual C++ runtime.
- **On Windows, build from PowerShell or a developer prompt.** Git Bash's own `/usr/bin/link.exe` shadows MSVC's.
- **Rebuilding archives is different.** Consumers never do this, but maintainers need a C/C++ compiler, and the ffmpeg, sherpa-onnx, llvm-faust and faust scripts call upstream's own tools from Jai: `configure` and `make`, CMake, `tar`.

## Status

<!-- CI-STATUS -->
Every binding's tests and examples, the integration test, the demo and a compiler-free consumer check run on GitHub Actions on all five platforms: `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`. Workflow badges are on the Actions tab.

CI has limits. sherpa-onnx's inference tests need downloaded models, so they've only run on Linux. The linux-arm64 jobs on Ubuntu 22.04 run a Jacket patched to start on older glibc, because the released arm64 compiler requires glibc 2.39; the consumer check runs an unpatched one on 24.04.
<!-- /CI-STATUS -->

## Contributing a binding

[MAKING_BINDINGS.md](MAKING_BINDINGS.md) walks through adding a library. [docs/JAI_BINDINGS_GUIDE.md](docs/JAI_BINDINGS_GUIDE.md) is the deeper reference. Claude Code picks up [the jai-bindings skill](.claude/skills/jai-bindings/SKILL.md) automatically when working in this repo.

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
| soloud | `soloud` | `e82fd32` | `commit` |
| chromaprint | `chromaprint` | `1.6.2` | `commit` |

## Licenses

Each binding's README names the license of its library. FFmpeg, libfaust and Chromaprint are LGPL as built here, and static linking carries relinking obligations for programs you distribute. audacity-timestretch is GPL-2.0-or-later, so distributing a program that imports it means offering the whole program under GPL-compatible terms, with source. It's kept out of the integration test and demo for that reason. This repository has no license of its own yet.
