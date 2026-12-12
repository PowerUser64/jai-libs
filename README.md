# jai-libs

**Licenses:** this repository's own code is under the [MIT License](LICENSE). Some libraries, and the releases built from them, carry other licenses: FFmpeg, Faust, Chromaprint and soxr are LGPL, so their releases ship source, and the `staffpad-timestretch` port is GPL. See [the license table](#licenses) and [NOTICE](NOTICE). Nothing here is legal advice.

## About

Libraries for [Jai](https://en.wikipedia.org/wiki/Jai_(programming_language)), built with [Jacket](https://github.com/matteopolak/jacket). Most are bindings to well-known C and C++ libraries. Others are written in Jai, among them a framework for audio plugins, and one is a port of C++ code to Jai.

Goals:

- **Jai-native APIs:** a hand-written Jai API over each library, using strings, slices, readable errors and `defer`. The raw C API stays available as `C`.
- **Static linking:** each library is linked into your executable, and they all link together in one program.
- **Five platforms:** `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`.
- **No system dependencies:** you need only Jacket and a linker (`cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows). You don't need a C compiler, CMake or system packages.
- **No binaries in git:** compiled archives come from GitHub Releases, checked against checksums kept in the repository.
- **Build tooling in Jai:** `build.jai` and each library's scripts are written in Jai.

## Libraries

The Status column says whether to use a library yet:

- ⭐ **Recommended:** everything 🟢 means, and it has also proved itself beyond its own tests, for example in trial programs, in an independent check, or on the official Jai compiler.
- 🟢 **Ready to use:** what it offers is tested against independently known results on all five platforms, and no known problem is serious.
- 🟡 **Use with care:** it works, but its tests are thin for what it does, important parts are missing, it has a known problem you may meet, or a coming change will break programs that use it.
- 🔴 **Don't use it yet:** it can lose data, give wrong results or fail in ordinary use, or it's about to be replaced.

The Official compiler column says how a library did when it was last tried on the official Jai compiler, which has been on Linux x64 only. It's about the code in this repository, or, where the list below says so, about that code with changes that weren't merged yet. Published packages can be older:

- ✅ **Works:** everything that was tried there passed, and it did its main job there, checked against known results. Some tests were skipped, some number checks couldn't have noticed a NaN, and what wasn't tried is listed below for the libraries where it matters.
- ⚠️ **Partly:** some of it ran, but something failed or didn't compile, or its main job wasn't tried. Or it passed, or some of it ran, only with changes or an archive that weren't out yet: the list below says which.
- ❌ **Not yet:** it, or most of it, didn't compile. Where that has been changed since, the change hasn't been tried there yet.
- ❔ **Not tried:** nothing of it has run there.

[docs/OFFICIAL_STATUS.md](docs/OFFICIAL_STATUS.md) has the details for each library.

All of these libraries are new: the first commit is from 5 December 2026, nobody outside the project has used them as far as we know, and their APIs can still change.

Bindings, in [bindings/](bindings/):

| Library | Status | Official compiler | What it is |
|---|:---:|:---:|---|
| [audio-unit](bindings/audio-unit/) | 🟡 | ⚠️ | Apple's Audio Unit v2 C API, the parts plugins need (macOS) |
| [blake3](bindings/blake3/) | 🟢 | ⚠️ | BLAKE3 hashing, MACs and key derivation |
| [box2d](bindings/box2d/) | 🟢 | ⚠️ | Box2D 2D rigid-body physics |
| [chromaprint](bindings/chromaprint/) | 🟢 | ✅ | Chromaprint audio fingerprinting |
| [clap](bindings/clap/) | 🟢 | ✅ | CLAP plugin API, as Jai types |
| [ebur128](bindings/ebur128/) | 🟢 | ✅ | libebur128 loudness, loudness range and true peak (EBU R 128) |
| [faust](bindings/faust/) | 🟢 | ⚠️ | Faust: compiling and running Faust audio programs |
| [ffmpeg](bindings/ffmpeg/) | ⭐ | ⚠️ | FFmpeg decoding, encoding, muxing, scaling and resampling |
| [ggml](bindings/ggml/) | 🟢 | ✅ | ggml tensor library, shared by whisper and llama |
| [git2](bindings/git2/) | 🟡 | ⚠️ | libgit2: Git repositories, history, diffs, clone, fetch and push |
| [kbtextshape](bindings/kbtextshape/) | 🟡 | ⚠️ | kb_text_shape text shaping for every script |
| [llama](bindings/llama/) | 🟢 | ⚠️ | llama.cpp: running LLMs on the CPU |
| [llvm-faust](bindings/llvm-faust/) | 🟢 | ⚠️ | LLVM, as used by libfaust: IR, object files and JIT |
| [lv2](bindings/lv2/) | 🟢 | ✅ | LV2 plugin API, as Jai types |
| [miniaudio](bindings/miniaudio/) | 🟡 | ✅ | miniaudio audio devices: playback, capture and decoding |
| [onnxruntime](bindings/onnxruntime/) | 🟢 | ✅ | ONNX Runtime (CPU): running ONNX models |
| [opus](bindings/opus/) | 🟢 | ✅ | Opus codec, with opusfile and libogg for `.opus` files |
| [rnnoise](bindings/rnnoise/) | 🟢 | ✅ | RNNoise noise suppression for voice |
| [sherpa-onnx](bindings/sherpa-onnx/) | 🟡 | ✅ | sherpa-onnx speech recognition, text to speech, VAD and keyword spotting |
| [sodium](bindings/sodium/) | 🟢 | ✅ | libsodium encryption, signatures, key exchange and password hashing |
| [soloud](bindings/soloud/) | 🟡 | ✅ | SoLoud sound playback, mixing and synthesis |
| [soxr](bindings/soxr/) | 🟢 | ✅ | libsoxr sample-rate conversion |
| [sqlite](bindings/sqlite/) | 🟡 | ⚠️ | SQLite, with an ORM, full-text search and user functions |
| [taglib](bindings/taglib/) | 🟡 | ✅ | TagLib audio metadata reading and writing |
| [tree-sitter](bindings/tree-sitter/) | 🟢 | ✅ | tree-sitter incremental parsing, with JSON, C, Python and Bash grammars |
| [vst3](bindings/vst3/) | 🟢 | ✅ | VST3 C API, as Jai types |
| [whisper](bindings/whisper/) | 🟢 | ✅ | whisper.cpp speech to text |
| [zstd](bindings/zstd/) | 🟢 | ✅ | Zstandard compression |

Libraries written in Jai, in [libs/](libs/):

| Library | Status | Official compiler | What it is |
|---|:---:|:---:|---|
| [audio-plugin](libs/audio-plugin/) | 🟡 | ⚠️ | Audio plugins from one Jai struct: CLAP, VST3, LV2 and Audio Unit v2, with editors and standalone apps |
| [dsp](libs/dsp/) | 🟢 | ⚠️ | Signal processing: FFT, filters, convolution, STFT and mel features, oscillators, delay lines |
| [font](libs/font/) | 🟢 | ✅ | TrueType parsing, rasterizing and layout; bundles Noto Sans |
| [midi](libs/midi/) | 🟢 | ✅ | MIDI 1.0 messages, Standard MIDI Files, MIDI 2.0 UMP and MPE |
| [realtime](libs/realtime/) | 🟢 | ✅ | Lock-free building blocks for audio threads |
| [shell](libs/shell/) | 🔴 | ❔ | Shell-script-like programs: commands, pipes, redirection and globbing |
| [testkit](libs/testkit/) | 🟡 | ⚠️ | Shared test helpers |
| [uniform](libs/uniform/) | 🟢 | ⚠️ | Regular expressions in linear time, from rluba/uniform, a port of RE2 |

Ports to Jai, in [ports/](ports/):

| Library | Status | Official compiler | What it is |
|---|:---:|:---:|---|
| [staffpad-timestretch](ports/staffpad-timestretch/) | 🟢 | ✅ | StaffPad's time stretching and pitch shifting, from Audacity |

### Why some are 🟡 or 🔴

- **audio-plugin:** its plugins pass the formats' validators, but nobody has confirmed yet that they work in a real DAW. Audio Units lack transport, sidechain and resizing.
- **audio-unit:** it has only what plugins need, and not all of it has been checked against Apple's SDK.
- **git2:** the published version, 1.9.7-3, can lose files. An edit that keeps a file's size and is made within the same few milliseconds as a checkout can be lost by a stash, or go unseen after a merge, a cherry-pick or an apply. And `apply` deletes a file that isn't what the patch says it removes, and with `.INDEX` replaces what's staged at a path that the patch adds. Both are fixed here, for the next release. Still open: a rare case of `apply` to the working tree on disks that ignore case, as on Windows and macOS, and a stash that can lose a file's text where `core.ignorecase` is on.
- **kbtextshape:** some punctuation in mixed-direction text and some joined emoji come out wrong, as they do upstream.
- **miniaudio:** its tests use a null device, so playing and recording on real hardware is untested.
- **sherpa-onnx:** the tests that need speech models don't run in CI. Streaming, text to speech and keyword spotting have been tried only on Linux.
- **shell:** it's being replaced by a smaller library for running commands and handling text. Programs written for this one will have to change.
- **soloud:** two bugs of SoLoud's own remain: 3D distance gain is applied twice, and the Doppler effect is reversed.
- **sqlite:** SQLite itself is solid. The ORM has known bugs, such as dropping `AUTOINCREMENT` when it rebuilds a table, and `u64` values of 2^63 or more that match the wrong rows. Fixes are being written.
- **taglib:** only MP3, WAV and FLAC files are tested, and it writes to your files.
- **testkit:** it will change when the new build system takes over the tests.

### Why some are ⚠️, and what ✅ leaves out

This says what happened on the official compiler the last time each was tried, which was on 2026-12-12. Changes made since haven't been tried there.

⚠️, where everything passed:

- **blake3**, **box2d**, **faust**, **kbtextshape** and **llvm-faust:** but with archives that weren't published then. Those published before don't link there, or probably don't. faust also needed a change that wasn't merged then, and without it most of it doesn't compile.
- **testkit:** but with a change that wasn't merged then. Without it, its comparisons within a tolerance seem to take a NaN as close there.

⚠️, for another reason:

- **audio-plugin:** with changes that weren't merged then, the gain example worked as CLAP, VST3 and LV2. Some numbers are rounded another way in text: 1.25 is "1.3" there. No window was opened, and no real DAW tried it.
- **audio-unit:** Audio Units are for macOS, and it was tried on Linux, so only its declarations were checked.
- **dsp:** with a change that wasn't merged then, one test of 147 failed, by the last bit of a number.
- **ffmpeg:** with changes and an archive that weren't out then, it decoded, encoded and converted. One line, in `frame_at`, was refused, and so was the test file that needs it. Without the changes nothing of it compiles.
- **git2:** with changes and an archive that weren't out then, 36 tests passed. One line, for patches with unusual characters, was refused, and so was the test file that needs it. SSH and HTTPS weren't tried. Without the changes none of its tests compile.
- **llama:** no model was loaded. Running one is its main job, so this isn't only a limit, as for the libraries with ✅ below.
- **sqlite:** with changes that weren't merged then, SQLite itself, vector search and the ORM's migrations worked. Most of the test files didn't compile, and most of the ORM didn't. Without the changes nothing of it compiles.
- **uniform:** its answers were right. One test failed: after a very large pattern was closed, some memory was still held, and it isn't known for sure why.

✅, with parts that weren't tried:

- **miniaudio** and **soloud:** no real audio device was opened. miniaudio played and recorded on null devices, which are part of it.
- **sherpa-onnx:** it transcribed a recording, whole and in pieces, and found the speech in one. Text to speech, keyword spotting and speaker identification compiled, but weren't run.

❔ **shell:** what's here wasn't tried. Of its replacement, which wasn't merged then, the module and two examples compiled, and 8 tests passed. The other tests didn't compile, because of three things in a program that they share.

Published packages can be older than this table. Those of chromaprint, clap, ebur128, lv2, midi, miniaudio, realtime, soxr, staffpad-timestretch, vst3 and zstd that were out on 2026-12-12 are from before the changes that make them compile on the official compiler. Those of box2d, kbtextshape and ffmpeg still have wrong callback types in their raw C modules.

## Licenses

What you ship when you use each library, from its `jai-libs.toml` and the license files in its folder (mostly `vendor/`). **LGPL** marks the libraries under that license, whose section 6 is about programs that contain them; the releases with a `-source.tar.gz` hold upstream's exact source. Each library's README has the detail. Where a row has libstdc++ or libgcc, a part of each can have terms of its own: see [NOTICE](NOTICE).

| Library | License of what you ship | Source in release |
|---|---|---|
| audio-unit | MIT (this repository's declarations) | |
| blake3 | CC0-1.0, Apache-2.0 or Apache-2.0 with LLVM exception | |
| box2d | MIT | |
| chromaprint | **LGPL-2.1-or-later** as built, for its FFmpeg-derived resampler; its own code MIT; KissFFT BSD-3-Clause | yes |
| clap | MIT | |
| ebur128 | MIT; `queue.h` BSD-3-Clause; R128Scan notice | |
| faust | **LGPL-2.1-or-later**; LLVM Apache-2.0 with LLVM exception, with BSD, ISC, Unicode and MIT parts; compiler parts Apache-2.0 and MIT; libstdc++ and libgcc on Linux (GCC Runtime Library Exception); Faust library files under their own terms, some functions GPL or AGPL, and some files and functions state no license ([details](bindings/faust/README.md#license)) | yes |
| ffmpeg | **LGPL-2.1-or-later**; zlib under the zlib License; dav1d BSD-2-Clause, its x86inc.asm ISC; AV1 patents under the AOM Patent License 1.0 | yes |
| ggml | MIT; libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| git2 | GPL-2.0 with a linking exception; parts under LGPL, BSD, zlib and MIT; mbedTLS on Linux Apache-2.0 | yes |
| kbtextshape | zlib | |
| llama | MIT, with ggml (MIT); Unicode License v3 for its character tables; libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| llvm-faust | Apache-2.0 with LLVM exception, with BSD, ISC, Unicode and MIT parts; libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| lv2 | ISC | |
| miniaudio | Unlicense or MIT-0 | |
| onnxruntime | MIT, with Apache-2.0, BSD, BSL-1.0 and MPL-2.0 (Eigen) parts, and Lucent's notice; libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| opus | BSD-3-Clause (opus, opusfile and libogg) | |
| rnnoise | BSD-3-Clause | |
| sherpa-onnx | Apache-2.0; ONNX Runtime and its parts as above; Kaldi and OpenFst parts Apache-2.0; KissFFT BSD-3-Clause; Darts-clone and fastcluster BSD-2-Clause; utf8proc, Supertonic and whisper.cpp parts MIT; a libc++ part on macOS MIT or NCSA; libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| sodium | ISC; SHA-2 and scrypt parts BSD-2-Clause | |
| soloud | zlib/libpng; bundled parts Unlicense, MIT-0, public domain or WTFPL | |
| soxr | **LGPL-2.1-or-later**; PFFFT BSD-style; Ooura notice | yes |
| sqlite | Public domain; the ORM's float conversion BSL-1.0 | |
| taglib | MPL-1.1, chosen from MPL-1.1 or LGPL-2.1; utfcpp BSL-1.0; libstdc++ and libgcc on Linux (GCC Runtime Library Exception), with parts under GPL-2.0-or-later and LGPL-2.1-or-later ([details](bindings/taglib/README.md#license)) | yes |
| tree-sitter | MIT; ICU's UTF macros under the ICU license; uniform and its parts as below | |
| vst3 | BSD-3-Clause; no right to the VST name or logo | |
| whisper | MIT, with ggml (MIT); libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| zstd | BSD-3-Clause, chosen from BSD-3-Clause or GPL-2.0; divsufsort MIT | |
| audio-plugin, dsp, midi, realtime, shell, testkit | MIT | |
| font | MIT; Noto Sans OFL-1.1 | |
| uniform | MIT; parts translated from RE2 BSD-3-Clause; Lucent notice; Unicode License for its tables | |
| staffpad-timestretch | **GPL-2.0-or-later. This one is different: [read what it asks of a program that uses it](ports/staffpad-timestretch/README.md#license) before you import it**; PFFFT BSD-style. No other library imports it | |

## Usage

### Get the libraries

Clone the repository, or add it to your project as a git submodule:

```sh
git clone https://github.com/PowerUser64/jai-libs.git
# or
git submodule add https://github.com/PowerUser64/jai-libs.git jai-libs
```

After a fresh checkout of a project that uses it, run `git submodule update --init`. The submodule's commit fixes each library's version.

Compiled archives aren't in git. Fetch the ones you need, which also fetches what they depend on:

```sh
jaic jai-libs/build.jai -interp -- libs zstd sqlite
```

Each archive is downloaded from GitHub Releases and checked against the library's `tools/prebuilts.sha256`. If none can be downloaded, `libs` builds it from source, which needs a C/C++ compiler and the tools in that library's README. Add `prebuilt-only` to fail instead, or `force` to build from source anyway. Plain `libs` with no names fetches every archive, about 770 MB. Run `libs` again after `git pull` to pick up any new archives.

**Offline:** add `offline` to any command, or set `JAI_LIBS_OFFLINE` to any non-empty value, and nothing connects to the network. An archive already in place is used if it matches its checksums. A missing one is built from source only if everything that needs is already downloaded; otherwise the command fails and says what to do. Tests and examples never download.

```sh
jaic jai-libs/build.jai -interp -- libs zstd offline
```

### Import a library

Point `-import_dir` at `bindings/`, `libs/` or `ports/`, then `#import` the library by name:

```jai
#import "Basic";
#import "zstd";

main :: () {
    text := "Hello, zstd! Hello, zstd! Hello, zstd! Hello, zstd!";
    packed, error := compress(text, level = 19);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    print("% bytes -> % bytes\n", text.count, packed.count);
}
```

```sh
jaic main.jai -import_dir jai-libs/bindings -exe main && ./main
```

Add `-import_dir jai-libs/libs` for the Jai libraries. Your program links only the libraries it imports. Leave `ports/` off your import path unless you mean to use the GPL port.

### build.jai commands

From the repository's root (or with the path to `build.jai`):

```sh
jaic build.jai -interp -- <command> [library...] [offline] [prebuilt-only] [force]
```

| Command | What it does |
|---|---|
| `list` | Lists every library and whether this platform's archive is in place |
| `libs` | Fetches archives, or builds them from source |
| `test` | Runs each library's tests |
| `examples` | Builds each library's examples, and runs those that need no downloads or input |
| `all` | Everything, including combined tests of all the bindings in one program. This is the default |

Name libraries to limit `libs`, `test` and `examples`, such as `-- test sqlite zstd`.

### Packages

You can also download a library without cloning. Each library version has a release tagged `<library>-<version>`, with one file per platform (`.tar.gz`, or `.zip` for `windows-x64`), or one `-any` file for libraries with nothing compiled. Each file holds a `<library>/` folder with the module, that platform's archives, the README and the licenses. [index.json](https://github.com/PowerUser64/jai-libs/releases/latest/download/index.json) lists every library and version, with each file's URL, SHA-256, license and dependencies (`needs`). Unpack a package and its dependencies into one folder and pass that folder to `-import_dir`.

### Contributing

To add a library, see [docs/MAKING_BINDINGS.md](docs/MAKING_BINDINGS.md).

## License

This repository's own code is under the [MIT License](LICENSE). [NOTICE](NOTICE) lists what it doesn't cover: the wrapped libraries and their archives, generated bindings, fonts, test data, and the GPL port.
