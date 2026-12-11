# jai-libs

**Licenses:** the code written here is MIT, but most bindings wrap libraries with their own licenses, and some have real duties when you ship: LGPL for FFmpeg, Faust, Chromaprint and soxr (relinking and source), GPL for the staffpad port (your whole program), and GPL or AGPL for some functions in Faust's own libraries. Check [the table](#licenses) before you pick, and read [NOTICE](NOTICE) before you ship. Nothing here is legal advice.

Libraries for [Jai](https://en.wikipedia.org/wiki/Jai_(programming_language)). Most are bindings that let Jai programs use well-known C and C++ libraries as if they were native Jai modules, and a few are ports, rewritten in Jai. Add a folder to your import path, write `#import "sqlite"`, and you have a Jai-style API with the library linked statically into your program. Everything is built with [Jacket](https://github.com/matteopolak/jacket), an implementation of Jai.

Bindings, in [bindings/](bindings/):

| Binding | Library | Use it for | Archive | Library's license |
|---|---|---|---|---|
| [blake3](bindings/blake3/README.md) | BLAKE3 1.8.9 | Hashing, MACs, key derivation | Release | CC0-1.0, Apache-2.0 or Apache-2.0 with LLVM exception |
| [sqlite](bindings/sqlite/README.md) | SQLite 3.54.1 | SQL database, an ORM, full-text search, user functions | Release | Public domain |
| [ffmpeg](bindings/ffmpeg/README.md) | FFmpeg 9.1 | Decoding, encoding, muxing, scaling, resampling | Release | **LGPL-2.1-or-later** as built, holding zlib and BSD-2-Clause dav1d |
| [sherpa-onnx](bindings/sherpa-onnx/README.md) | sherpa-onnx 2.0.3 | Speech recognition, text to speech, VAD, keyword spotting | Downloaded | Apache-2.0; onnxruntime and many third-party parts, including MPL-2.0 Eigen |
| [llvm-faust](bindings/llvm-faust/README.md) | LLVM 23.1.3 for libfaust | Building IR, emitting objects, JIT compiling | Downloaded | Apache-2.0 with LLVM exception |
| [faust](bindings/faust/README.md) | Faust 2.95.5 | Compiling and running Faust audio programs | Downloaded | **LGPL-2.1-or-later** |
| [soloud](bindings/soloud/README.md) | SoLoud at `e82fd32` | Sound playback, mixing, speech and effects synthesis, offline rendering | Release | zlib/libpng |
| [chromaprint](bindings/chromaprint/README.md) | Chromaprint 1.6.2 | Audio fingerprinting and comparing recordings | Release | **LGPL-2.1-or-later** as built |
| [soxr](bindings/soxr/README.md) | libsoxr 0.1.3 | High-quality sample-rate conversion, one-shot, streaming or variable-rate | Release | **LGPL-2.1-or-later**; bundled PFFFT BSD-style |
| [ebur128](bindings/ebur128/README.md) | libebur128 1.2.6 | Loudness, loudness range and true peak, per EBU R 128 | Release | MIT |
| [zstd](bindings/zstd/README.md) | Zstandard 1.6.0 | Fast compression: one-shot, streaming, dictionaries | Release | BSD-3-Clause (or GPL-2.0, at your option) |
| [box2d](bindings/box2d/README.md) | Box2D 3.2.0 | 2D rigid-body physics: bodies, shapes, joints, queries, events | Release | MIT |
| [tree-sitter](bindings/tree-sitter/README.md) | tree-sitter 0.27.2, with JSON, C, Python and Bash grammars | Incremental parsing, syntax trees and queries | Release | MIT; ICU's UTF macros under the ICU license |
| [sodium](bindings/sodium/README.md) | libsodium 1.0.22 | Encryption, signatures, key exchange, password hashing | Release | ISC |
| [taglib](bindings/taglib/README.md) | TagLib 2.3.2 | Reading and writing audio metadata, pictures and properties | Release | MPL-1.1 (or LGPL-2.1) |
| [git2](bindings/git2/README.md) | libgit2 1.9.7 | Git repositories: history, commits, diffs, clone, fetch and push over HTTPS | Release | GPL-2.0 with a linking exception; bundled mbedTLS on Linux Apache-2.0 |
| [onnxruntime](bindings/onnxruntime/README.md) | ONNX Runtime 1.28.2, CPU | Running ONNX models | Downloaded | MIT, with Apache-2.0, BSD, MPL-2.0 and other parts (see its README) |
| [vst3](bindings/vst3/README.md) | VST3 C API, SDK 3.8.1 | Writing or hosting VST 3 plugins: the interfaces, IDs and types | None: types only | BSD-3-Clause |
| [clap](bindings/clap/README.md) | CLAP 1.2.11 | Writing or hosting CLAP plugins: every header, as Jai types | None: types only | MIT |
| [audio-unit](bindings/audio-unit/README.md) | Apple's Audio Unit v2 C API, the part plugins need | Writing Audio Unit v2 plugins on macOS; written from Apple's public docs, as Apple's headers can't be redistributed | None: Apple's system frameworks | MIT (this repo's own declarations) |
| [lv2](bindings/lv2/README.md) | LV2 1.18.10 headers | Writing or hosting LV2 plugins: the types and URIs | None: types only | ISC |
| [kbtextshape](bindings/kbtextshape/README.md) | kb_text_shape 2.33 | Text shaping for every script: ligatures, kerning, Arabic, Indic, bidi runs, emoji | Release | Zlib |
| [miniaudio](bindings/miniaudio/README.md) | miniaudio 0.11.26 | Live audio in and out: playback, capture and duplex devices with a callback; WAV, FLAC and MP3 decoding | Release | Unlicense or MIT-0 |
| [ggml](bindings/ggml/README.md) | ggml 1.0.0, CPU, with the best code for each CPU picked at run time | The one tensor library whisper and llama share; building and computing graphs | Release | MIT; libstdc++ and libgcc on Linux under the GCC Runtime Library Exception |
| [whisper](bindings/whisper/README.md) | whisper.cpp 1.9.6 | Speech to text with Whisper models; needs ggml | Release | MIT; libstdc++ and libgcc on Linux under the GCC Runtime Library Exception |
| [llama](bindings/llama/README.md) | llama.cpp b12359 | Running LLMs on the CPU: generation, sampling, chat templates, embeddings; needs ggml | Release | MIT; libstdc++ and libgcc on Linux under the GCC Runtime Library Exception |
| [rnnoise](bindings/rnnoise/README.md) | RNNoise 0.2 | Noise suppression for voice: mono 48 kHz, whole buffers or streams, voice probability | Release | BSD-3-Clause |

Libraries, in [libs/](libs/), written in Jai from the start:

| Library | Use it for | License |
|---|---|---|
| [audio-plugin](libs/audio-plugin/README.md) | Writing audio plugins as one Jai struct: CLAP, VST3, LV2 and Audio Unit v2 (macOS) from one source, with editors drawn in pure Jai, standalone apps, and a Jai test host. Not yet tested in a DAW | MIT |
| [testkit](libs/testkit/README.md) | Shared test helpers: tolerance and golden-file checks, standard skips, signal measurements, timing | MIT |
| [realtime](libs/realtime/README.md) | Lock-free building blocks for audio threads: SPSC ring and queue, triple buffer, seqlock, a real-time-safe pool allocator | MIT |
| [dsp](libs/dsp/README.md) | Signal processing: FFT of any size, windows, convolution, STFT and mel/MFCC features, filter design and streaming filters, oscillators, noise, delay lines, sample formats | MIT |
| [midi](libs/midi/README.md) | MIDI 1.0 messages, Standard MIDI Files, MIDI 2.0 UMP and MPE | MIT |
| [font](libs/font/README.md) | TrueType fonts in pure Jai: parsing, kerning, an anti-aliased rasterizer and layout; bundles Noto Sans | MIT (Noto Sans: OFL-1.1) |
| [uniform](libs/uniform/README.md) | Regular expressions in linear time, safe with patterns from others: search, groups, replace. From rluba/uniform, a port of RE2, with fixes | MIT, with BSD-3-Clause parts (RE2) |
| [shell](libs/shell/README.md) | Shell-script-like Jai programs: commands without injection, real pipes, redirection, globbing, built-in file and text commands; its tests run on all five platforms | MIT |

Ports, in [ports/](ports/), rewritten in pure Jai rather than bound:

| Port | From | Use it for | License |
|---|---|---|---|
| [staffpad-timestretch](ports/staffpad-timestretch/README.md) | StaffPad's time stretching, as in Audacity 3.7.9 | High-quality time stretching and pitch shifting | **GPL-2.0-or-later** |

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
git clone https://github.com/PowerUser64/jai-libs
jaic main.jai -import_dir jai-libs/bindings -exe main && ./main
```

`-import_dir jai-libs/bindings` makes every binding importable. Add `-import_dir jai-libs/libs` for the Jai libraries, and `-import_dir jai-libs/ports` for the ports, after reading their licenses.

To see everything working together:

```sh
cd jai-libs
jaic build.jai -interp
```

This provides every archive, runs each binding's tests and examples, then runs an [integration test](tests/integration/all_bindings.jai), which links every binding and every library in `libs/` into one program and checks each against known values, and a [demo](tests/demo/demo.jai) in which most of them cooperate on one job. The demo composes a tune with a JIT-compiled envelope and a Faust synthesizer, mixes spoken narration over it, sets its loudness, puts it in a titled video and an Ogg Opus file, tags, fingerprints and signs both files, and catalogs the result in a database. Each says how many checks passed, and lists what it skipped: the integration test needs [small models](tests/integration/all_bindings.jai) for its sherpa-onnx, whisper and llama inference, which CI fetches and requires, and the demo's spoken sentence needs a voice that CI doesn't fetch, as its license isn't stated. Neither includes `libs/shell` yet, or the GPL port. The plugin-format bindings (clap, vst3, lv2, audio-unit) are types for `libs/audio-plugin`'s adapters, so they appear in neither.

**Compiled archives aren't in git.** After cloning, a binding needs its archive before anything can link against it, and one command downloads and checks it, needing only Jacket:

```sh
jaic build.jai -interp -- libs                 # every library, about 770 MB on disk
jaic build.jai -interp -- libs blake3 sqlite   # only these, and what they need
```

Without it, the compiler stops with a message giving that command. `git pull` can bring a newer archive: run `libs` again and it replaces what changed. If you'd rather not clone at all, download a package instead: see [Packages](#packages). The `libs` command takes only the compiled files from a package, since the rest is in your clone.

`jaic build.jai -interp -- <command> [binding...]` runs one part, where the command is `list`, `libs`, `test`, `examples`, `integration` or `demo`.

## Use it as a submodule

To keep jai-libs inside your own project, at a version you choose:

```sh
git submodule add https://github.com/PowerUser64/jai-libs.git jai-libs
jaic jai-libs/build.jai -interp -- libs sqlite
jaic main.jai -import_dir jai-libs/bindings -exe main && ./main
```

With the program from [Quick start](#quick-start) as `main.jai`, that prints 42. The archives go in folders git ignores, so the submodule stays clean.

Or let Jacket find the modules, with this `jacket.toml` and `jacket run`:

```toml
[project]
entry = ["main.jai"]
import-path = ["jai-libs/bindings", "jai-libs/libs"]
```

**Name the libraries you want.** Plain `jaic jai-libs/build.jai -interp` runs everything, tests included, and fetches every archive, about 770 MB. You want `libs <names>`.

**A teammate's fresh checkout** needs the submodule and the archives, which aren't in git:

```sh
git submodule update --init
jaic jai-libs/build.jai -interp -- libs sqlite
```

**The submodule's commit is your version.** It fixes each library's version and the checksums its archive must match. To update, pull in it, get the archives again, and commit the new position:

```sh
git -C jai-libs pull origin trunk
jaic jai-libs/build.jai -interp -- libs sqlite
git add jai-libs
```

**Downloads or building.** `libs` downloads a published archive and checks it. If it can't, it builds from source, which downloads upstream's source (or, for sherpa-onnx and a few others, upstream's own compiled release) and needs a C/C++ compiler and the tools that library's README lists. Add `force` to build from source anyway, or `prebuilt-only` to fail rather than build. A build that fails leaves the archive you had. After one that's killed, the next `libs` puts back what you had if the build wrote no archive, keeps a fetched archive that matches its checksums, and otherwise stops, deleting nothing, and says how to keep what's there or go back. A rebuilt library has no `.so` for `#run` until you run its `tools/make_shared.jai`.

**Offline.** Add `offline` to any command and nothing it starts connects to the network:

```sh
jaic jai-libs/build.jai -interp -- libs sqlite offline
```

An archive that's here and matches its checksums is used. Without one, it builds from source only if what that needs is already in the library's `.build` folder. Otherwise it fails, naming the library and what to do; a damaged archive is an error and is left where it is. With `prebuilt-only` the archive has to be here. Tests and examples never download: a test whose data isn't here skips and says why. Setting `JAI_LIBS_OFFLINE` to anything but empty, even `0`, does the same as `offline`, for a whole CI job or a fetch script run by hand; set but empty counts as unset.

**Licenses.** Pointing `-import_dir` at all of `bindings/` doesn't change what you link: a program gets only the libraries it imports. Each one you import brings its own license, as listed in [Licenses](#licenses): among others, LGPL for FFmpeg, Faust, Chromaprint and soxr, GPL-2.0 with a linking exception for git2, and GPL or AGPL for some Faust library functions. `ports/` holds staffpad-timestretch, whose GPL covers your whole program, so leave it off your import path unless you mean to use it.

## Packages

Think of the releases as a package repository. Each library version has its own release, tagged `<library>-<version>`, with one file per platform: `.tar.gz` for `linux-x64`, `linux-arm64`, `macos-arm64` and `macos-x64`, and `.zip` for `windows-x64`. A library with nothing compiled in it has one `<library>-any` file in each format. Each file holds a `<library>/` folder with the module, that platform's archives, the README and licenses, and the examples; the tests and build scripts are only in this repository.

[The package index](https://github.com/PowerUser64/jai-libs/releases/latest/download/index.json) lists every library and version: for each platform, the URL, SHA-256 and size, plus its license and what it needs (`needs`, and `windows_needs` on Windows). A library's own `PACKAGE.txt` says the same. To use one, unpack it and whatever it needs into your modules folder, or use `jaic main.jai -import_dir <the folder holding them>`. All you need is Jacket and a linker.

Releases of copyleft libraries (FFmpeg, Faust, Chromaprint, soxr, libgit2, TagLib) also hold `<library>-<version>-source.tar.gz`: upstream's exact source, how it was built, and the license texts. `staffpad-timestretch` is GPL-2.0-or-later, unlike the rest, and its files are labelled `-GPL-`.

## What every binding provides

| Requirement | What it means here |
|---|---|
| **Nice to use** | A hand-written Jai API on top of the generated declarations, about as pleasant as the library's C++ API: `string` and slices, readable errors, `defer`-friendly cleanup, overloads, `for` loops over results. The raw C API stays available as `C`. |
| **Statically linked** | The library and its dependencies end up inside your executable, with no shared library to ship. |
| **Cross-platform** | Targets `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`. See [Status](#status) for what's been proven. |
| **Easy to start with** | One `-import_dir` and one `#import`. Archives come from a GitHub release, in one command that `build.jai` runs for you, or ready-made in a package. |
| **Examples and tests** | Runnable examples and tests that check real results against independently known values. |
| **No system or compiler dependencies** | You don't need a compiler for the wrapped library, CMake, or any system package of it. |
| **Build scripts in Jai** | Every script here is Jai, with a [generator](bindings/blake3/tools/generate.jai) and a [build script](bindings/blake3/tools/build_libs.jai) for each binding. |

Each of these has a limit you should know about:

- **A linker is still required.** Jacket doesn't include one, so even a Jai hello world needs `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio build tools on Windows.
- **Executables still use the platform's standard libraries.** That's libc and libm, plus `libgcc_s` on Linux for the C++ bindings. On Windows, C++ libraries built with `/MD` need `MSVCP140.dll`, from the Visual C++ runtime.
- **On Windows, build from PowerShell or a developer prompt.** Git Bash's own `/usr/bin/link.exe` shadows MSVC's.
- **Rebuilding archives is different.** Consumers never do this, but maintainers need a C/C++ compiler, and the ffmpeg, sherpa-onnx, llvm-faust and faust scripts call upstream's own tools from Jai: `configure` and `make`, meson, CMake, `tar`.

## Status

<!-- CI-STATUS -->
**Temporary, while a queue of branches merges:** a push to `trunk` skips macOS everywhere except the `integration` and `consumer` workflows, so a green workflow on trunk may mean Linux and Windows only. Each such run says so in a "macOS deliberately skipped" notice. See [CI notes](docs/MAKING_BINDINGS.md#ci-platforms).

As of 2026-12-06 (trunk at `ca1ffbd`):

**Done and verified on all five platforms** (`linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64`, `windows-x64`) by GitHub CI, last fully green on trunk at `636331c`:

- **Bindings:** blake3, sqlite (with the ORM and vectors), ffmpeg, sherpa-onnx, llvm-faust, faust, soloud, chromaprint, soxr, ebur128, zstd, box2d, tree-sitter, sodium, taglib, git2, onnxruntime, and the types-only vst3, clap and audio-unit.
- **libs/audio-plugin:** CLAP, VST3 and AU, the software-rendered editor, the example plugins, latency/tail/run-time parameters.
- **Also:** the staffpad-timestretch port, testkit, realtime, the integration test, the demo, and the compiler-free consumer check.

**Done, merged after `636331c`, not yet confirmed on every platform on trunk.** Each passed its own branch CI on the platforms listed, and its tests on Linux on both toolchains, but trunk CI for these commits hasn't finished:

- **dsp:** filters and synthesis on all five; FFT and spectral on Linux.
- **midi:** all five.
- **kbtextshape:** all five.
- **ggml, whisper and llama:** all five, with the models. On trunk, CI skips macOS for now; run 48433634308 on the branch ran them.
- **lv2:** the binding on all five, the plugin adapter on Linux.
- **font, the TrueType text in plugin editors:** all five except one macOS arm64 job.
- **miniaudio and standalone plugin apps:** Linux and Windows; archives tested on all five.
- **Display scaling for plugin editors:** follows the host's scale, or else the desktop's (X11 `Xft.dpi`/XSETTINGS and GDK/Qt variables, Windows DPI, macOS backing scale). Verified on Linux only, under Xvfb; Windows and macOS detection is type-checked only.
- **shell:** tests and examples pass on all five, native and under `-interp` (run 48452273867), and on Windows that includes real child processes through `CreateProcessW`. The process layer's later rework (killing whole process trees, stderr without a pipe) passes the same way (run 48472755417), except one test on macos-x64 under `-interp`, whose fix hasn't run on macOS.
- **opus:** archives built and tested on all five when published; its RFC 8251 test vectors aren't yet confirmed on macOS.
- **whisper and llama:** tests with real models pass on all five, against archives built in CI (run 48433634308). The published macOS archives have run only the tests that need no model. On macos-arm64 their threaded tests take far longer than elsewhere, for a reason not yet measured.
- **RNNoise and its denoise plugin:** all five. On Windows, a CPU with no golden file skips the comparison with RNNoise's exact output and stays green: see [its README](bindings/rnnoise/README.md#tests).

**Not yet tried in a real DAW, except the Faust reverb:** it loads, opens its editor and sounds right.

CI has limits:
- sherpa-onnx's inference tests need downloaded models, so they've only run on Linux, and they skip in CI.
- chromaprint's comparison with upstream's own recording needs upstream's test data, so it skips in CI too.
- The linux-arm64 jobs on Ubuntu 22.04 run a Jacket patched to start on older glibc, because the released arm64 compiler requires glibc 2.39; the consumer check runs an unpatched one on 24.04.
<!-- /CI-STATUS -->

## Layout

| Folder | What's in it |
|---|---|
| `bindings/<name>/` | One binding: `module.jai` and `c/` (the module), `lib/` (archives, fetched and not in git), `tests/`, `examples/`, `tools/`, `vendor/` and a README |
| `libs/<name>/` | A library written in Jai, with no C behind it, laid out like a binding without `c/`, `lib/` and `vendor/` |
| `ports/<name>/` | One library rewritten in Jai, laid out the same way, with no archive |
| `tests/` | The integration test, with every binding and library in one program, and the demo |
| `tools/` | Helpers shared by the bindings' maintainer scripts |
| `docs/` | How to make a binding, the deep reference, and research notes |
| `build.jai` | Builds and checks everything |

## Contributing a binding

[docs/MAKING_BINDINGS.md](docs/MAKING_BINDINGS.md) walks through adding a library. [docs/JAI_BINDINGS_GUIDE.md](docs/JAI_BINDINGS_GUIDE.md) is the deeper reference. Claude Code picks up [the jai-bindings skill](.claude/skills/jai-bindings/SKILL.md) automatically when working in this repo.

## Publishing archives

Compiled files are never committed: a check fails CI if a binary is added (allowed data files are listed in `.github/no-binaries/allowed.txt`). They live in each library's release files, and its `tools/prebuilts.sha256` holds their checksums, so a replaced file is caught. To publish, set `version` in the library's `jai-libs.toml` and `VERSION` in its `tools/fetch.jai`, then run the `publish-prebuilts` workflow by hand; [docs/MAKING_BINDINGS.md](docs/MAKING_BINDINGS.md) has the steps:

```sh
gh workflow run publish-prebuilts.yml -f lib=<lib> -f version=<version>
```

A version can be published once. For a rebuild or a fix to the same upstream version, use `<version>-1`, `-2` and so on. A fix to a module's source reaches people using packages only with a new release. The `index` workflow regenerates the package index afterwards, as a new `index-<n>` release marked latest, so every other release must be published with `--latest=false`.

## Licenses

What each library is under as built here, and what that asks of a program you distribute. A short summary, not legal advice: each library's README has the detail.

| Library | License as built | When you ship |
|---|---|---|
| blake3 | CC0-1.0, Apache-2.0 or Apache-2.0 with LLVM exception | Nothing, under CC0 |
| sqlite | Public domain | Nothing |
| miniaudio | Unlicense or MIT-0 | Nothing |
| soloud | zlib/libpng; bundled parts Unlicense, MIT-0, public domain or WTFPL | Nothing |
| kbtextshape | zlib | Nothing |
| box2d, clap, audio-unit | MIT | Notices |
| ggml, whisper, llama | MIT; libstdc++ and libgcc on Linux, GPL-3.0 with the GCC Runtime Library Exception | Notices |
| ebur128 | MIT; `queue.h` BSD-3-Clause; R128Scan notice | Notices |
| tree-sitter | MIT; ICU's UTF macros under the ICU license | Notices |
| zstd | BSD-3-Clause chosen, from BSD-3-Clause or GPL-2.0; divsufsort MIT | Notices |
| sodium, lv2 | ISC | Notices |
| rnnoise | BSD-3-Clause; bundled KISS FFT | Notices |
| vst3 | BSD-3-Clause; no right to the VST name or logo | Notices |
| llvm-faust | Apache-2.0 with LLVM exception | Notices |
| git2 | GPL-2.0 with a linking exception; parts under LGPL, BSD, zlib and MIT; mbedTLS on Linux Apache-2.0 | Notices |
| sherpa-onnx | Apache-2.0; onnxruntime and many third-party parts, including MPL-2.0 Eigen | Notices + source link |
| onnxruntime | MIT, with Apache-2.0, BSD, BSL-1.0 and MPL-2.0 Eigen parts | Notices + source link |
| taglib | MPL-1.1 chosen, from MPL-1.1 or LGPL-2.1; utfcpp BSL-1.0 | Notices + source link |
| ffmpeg | LGPL-2.1-or-later; zlib under the zlib License; dav1d BSD-2-Clause, with an ISC file and the AOM Patent License 1.0 | Relink + source + notices |
| chromaprint | LGPL-2.1-or-later as built, for its FFmpeg-derived `resample2`; its own code MIT; KissFFT BSD-3-Clause | Relink + source |
| soxr | LGPL-2.1-or-later; PFFFT BSD-style; Ooura notice | Relink + source |
| faust, with libfaust linked in | LGPL-2.1-or-later; LLVM; libstdc++ on Linux; 51 Faust library files under their own terms, some functions GPL or AGPL | Relink + source, and [check the functions](bindings/faust/README.md#license) |
| Faust code compiled ahead of time, no libfaust | The terms of the Faust functions it uses: exception, STK-4.3 or MIT, or for some GPL or AGPL | Depends: [check the functions](bindings/faust/README.md#license) |
| libs/ | MIT; libs/font's Noto Sans OFL-1.1; libs/uniform also BSD-3-Clause (RE2), and tree-sitter uses it | Notices |
| staffpad-timestretch | GPL-2.0-or-later; PFFFT BSD-style | Whole program GPL |

CI gets Jacket 0.45.0 from an [unmodified mirror](https://github.com/PowerUser64/jai-libs/releases/tag/jacket-0.45.0-1) in this repository, so an upstream release disappearing can't stop it; install Jacket yourself [from upstream](https://github.com/matteopolak/jacket). Jacket's compiler and tools are AGPL-3.0-or-later, with a runtime library exception for programs compiled with it; its standard library is also available under MIT or Apache-2.0; this repository stays MIT. The `jacket/` submodule pins the matching source for reference: nothing builds it, and clones don't need it.

This repository's own code is under the [MIT License](LICENSE): the hand-written Jai, the build scripts and the docs. That doesn't extend to the libraries the bindings wrap, the archives built from them, or the copies of their headers under `vendor/`, which keep their own licenses, listed in the table above and in each binding's README. It also doesn't extend to the generated bindings (`bindings/*/c/`), which are generated from upstream's headers and keep upstream's license where they're more than plain declarations; or to the fonts, test data from other projects, Faust-generated `.ll` files and objects, and `jacket/`. [NOTICE](NOTICE) has the full list. A program linking a binding has to meet the wrapped library's terms too: FFmpeg, libfaust, Chromaprint and libsoxr are LGPL as built here, and static linking carries relinking obligations for programs you distribute.

[ports/staffpad-timestretch](ports/staffpad-timestretch/) is the exception. It's derived from Audacity's GPL code, so it's under the GPL, version 2 or later, as its own [LICENSE](ports/staffpad-timestretch/LICENSE) says, and the MIT License doesn't cover it. Distributing a program that imports it means offering the whole program under GPL-compatible terms, with source. It's kept out of the integration test and demo for that reason.
