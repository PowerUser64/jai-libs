# jai-libs

37 libraries for [Jai](https://en.wikipedia.org/wiki/Jai_(programming_language)). Most are bindings to well-known C and C++ libraries, such as FFmpeg, SQLite, Box2D and llama.cpp. Others are written in Jai, such as signal processing, regular expressions and a framework for audio plugins.

They're built with [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai. Most of them also ran on [the official compiler](#official-compiler).

| What you get | |
|---|---|
| **An API for Jai** | Written by hand over each library, with strings, slices, readable errors and `defer`. The raw C API is there too |
| **One program** | Each library is linked into it, and they all link together |
| **Platforms** | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
| **What you need** | Jacket and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. No C compiler, CMake or system packages |
| **Compiled code** | None in git. It's downloaded from this repository's releases, and checked |
| **License** | MIT for this repository's own code. **FFmpeg, Faust, Chromaprint and soxr are LGPL, and `staffpad-timestretch` is GPL:** see [the table](#licenses) and [NOTICE](NOTICE) |

## Quick start

1. Get the repository, and the compiled library that you want:

   ```sh
   git clone https://github.com/PowerUser64/jai-libs.git
   jaic jai-libs/build.jai -interp -- libs zstd
   ```

2. Save this as `main.jai`, beside `jai-libs/`:

   ```jai
   #import "Basic";
   #import "zstd";

   main :: () {
       text := "Hello, zstd! Hello, zstd! Hello, zstd! Hello, zstd!";
       packed, error := compress(text, level = 19);
       if error.kind { print("%\n", error_text(error)); exit(1); }
       print("% bytes -> % bytes\n", text.count, packed.count);   // 51 bytes -> 29 bytes
   }
   ```

3. Compile and run it:

   ```sh
   jaic main.jai -import_dir jai-libs/bindings -exe main && ./main
   ```

For the libraries written in Jai, add `-import_dir jai-libs/libs`. Leave `ports/` out unless you mean to use the GPL port. Your program links only what it imports. [Usage](#usage) has the other ways to get a library.

## Libraries

The Status column says whether to use a library yet:

- ⭐ **Recommended:** everything 🟢 means, and it has also proved itself beyond its own tests, for example in trial programs, in an independent check, or on the official Jai compiler.
- 🟢 **Ready to use:** what it offers is tested against independently known results on all five platforms, and no known problem is serious.
- 🟡 **Use with care:** it works, but its tests are thin for what it does, important parts are missing, it has a known problem you may meet, or a coming change will break programs that use it.
- 🔴 **Don't use it yet:** it can lose data, give wrong results or fail in ordinary use, or it's about to be replaced.

All of these libraries are new: the first commit is from 5 December 2026, nobody outside the project has used them as far as we know, and their APIs can still change.

Bindings, in [bindings/](bindings/):

| Library | Status | What it is | Notes |
|---|:---:|---|---|
| [audio-unit](bindings/audio-unit/) | 🟡 | Apple's Audio Unit v2 C API, the parts plugins need (macOS) | Has only what plugins need, and not all of it is checked against Apple's SDK. |
| [blake3](bindings/blake3/) | 🟢 | BLAKE3 hashing, MACs and key derivation | - |
| [box2d](bindings/box2d/) | 🟢 | Box2D 2D rigid-body physics | The published package has wrong callback types in its raw C module. |
| [chromaprint](bindings/chromaprint/) | 🟢 | Chromaprint audio fingerprinting | - |
| [clap](bindings/clap/) | 🟢 | CLAP plugin API, as Jai types | - |
| [ebur128](bindings/ebur128/) | 🟢 | libebur128 loudness, loudness range and true peak (EBU R 128) | - |
| [faust](bindings/faust/) | 🟢 | Faust: compiling and running Faust audio programs | - |
| [ffmpeg](bindings/ffmpeg/) | ⭐ | FFmpeg decoding, encoding, muxing, scaling and resampling | The published package has wrong callback types in its raw C module. |
| [ggml](bindings/ggml/) | 🟢 | ggml tensor library, shared by whisper and llama | - |
| [git2](bindings/git2/) | 🟡 | libgit2: Git repositories, history, diffs, clone, fetch and push | **The published version can lose files.** Most of it is fixed here, for the next one: [details](bindings/git2/README.md#what-can-lose-files). |
| [kbtextshape](bindings/kbtextshape/) | 🟡 | kb_text_shape text shaping for every script | Some punctuation and joined emoji come out wrong, [as upstream](bindings/kbtextshape/README.md#upstreams-limits). The published raw C module has wrong callback types. |
| [llama](bindings/llama/) | 🟢 | llama.cpp: running LLMs on the CPU | - |
| [llvm-faust](bindings/llvm-faust/) | 🟢 | LLVM, as used by libfaust: IR, object files and JIT | - |
| [lv2](bindings/lv2/) | 🟢 | LV2 plugin API, as Jai types | - |
| [miniaudio](bindings/miniaudio/) | 🟡 | miniaudio audio devices: playback, capture and decoding | Tried on real speakers and a microphone on Linux. Windows' and macOS' sound systems are untested. |
| [onnxruntime](bindings/onnxruntime/) | 🟢 | ONNX Runtime (CPU): running ONNX models | - |
| [opus](bindings/opus/) | 🟢 | Opus codec, with opusfile and libogg for `.opus` files | - |
| [rnnoise](bindings/rnnoise/) | 🟢 | RNNoise noise suppression for voice | - |
| [sherpa-onnx](bindings/sherpa-onnx/) | 🟡 | sherpa-onnx speech recognition, text to speech, VAD and keyword spotting | Streaming, text to speech and keywords [were tried only on Linux](bindings/sherpa-onnx/README.md#what-has-been-run). Tests with models don't run in CI. |
| [sodium](bindings/sodium/) | 🟢 | libsodium encryption, signatures, key exchange and password hashing | - |
| [soloud](bindings/soloud/) | 🟡 | SoLoud sound playback, mixing and synthesis | Two bugs of SoLoud's own: 3D distance gain is applied twice, and the [Doppler effect is reversed](bindings/soloud/README.md). |
| [soxr](bindings/soxr/) | 🟢 | libsoxr sample-rate conversion | - |
| [sqlite](bindings/sqlite/) | 🟡 | SQLite, with an ORM, full-text search and user functions | SQLite itself is solid. **Don't use the ORM yet for data you can't lose:** [known problems](bindings/sqlite/README.md#known-problems). |
| [taglib](bindings/taglib/) | 🔴 | TagLib audio metadata reading and writing | **Saving can destroy a file's audio**, so [work on copies](bindings/taglib/README.md#quick-start). Only MP3, WAV and FLAC are tested. |
| [tree-sitter](bindings/tree-sitter/) | 🟢 | tree-sitter incremental parsing, with JSON, C, Python and Bash grammars | - |
| [vst3](bindings/vst3/) | 🟢 | VST3 C API, as Jai types | - |
| [whisper](bindings/whisper/) | 🟢 | whisper.cpp speech to text | - |
| [zstd](bindings/zstd/) | 🟢 | Zstandard compression | - |

Libraries written in Jai, in [libs/](libs/):

| Library | Status | What it is | Notes |
|---|:---:|---|---|
| [audio-plugin](libs/audio-plugin/) | 🟡 | Audio plugins from one Jai struct: CLAP, VST3, LV2 and Audio Unit v2, with editors and standalone apps | Plugins pass the formats' validators, but nobody has confirmed them in a real DAW. Audio Units lack transport, sidechain and resizing. |
| [dsp](libs/dsp/) | 🟢 | Signal processing: FFT, filters, convolution, STFT and mel features, oscillators, delay lines | - |
| [font](libs/font/) | 🟢 | TrueType parsing, rasterizing and layout; bundles Noto Sans | - |
| [midi](libs/midi/) | 🟢 | MIDI 1.0 messages, Standard MIDI Files, MIDI 2.0 UMP and MPE | - |
| [realtime](libs/realtime/) | 🟢 | Lock-free building blocks for audio threads | - |
| [shell](libs/shell/) | 🔴 | Shell-script-like programs: commands, pipes, redirection and globbing | It's being replaced by a smaller library. Programs written for this one will have to change. |
| [testkit](libs/testkit/) | 🟡 | Shared test helpers | It will change when the new build system takes over the tests. |
| [uniform](libs/uniform/) | 🟢 | Regular expressions in linear time, from rluba/uniform, a port of RE2 | - |

Ports to Jai, in [ports/](ports/):

| Library | Status | What it is | Notes |
|---|:---:|---|---|
| [staffpad-timestretch](ports/staffpad-timestretch/) | 🟢 | StaffPad's time stretching and pitch shifting, from Audacity | GPL, unlike the rest: see [Licenses](#licenses). |

## Official compiler

How each library did when it was last tried on the official Jai compiler. That was on 12 December 2026, on Linux x64 only. It's about the code in this repository, or, where the notes say so, about that code with changes that weren't merged yet. Changes made since haven't been tried there. Where a note calls the published package too old, it's from before the changes that make the library compile there.

- ✅ **Works:** everything that was tried there passed, and it did its main job there, checked against known results. Some tests were skipped, some number checks couldn't have noticed a NaN, and the notes say what wasn't tried where it matters.
- ⚠️ **Partly:** some of it ran, but something failed or didn't compile, or its main job wasn't tried. Or it passed, or some of it ran, only with changes or an archive that weren't out yet: the notes say which.
- ❌ **Not yet:** it, or most of it, didn't compile. Where that has been changed since, the change hasn't been tried there yet.
- ❔ **Not tried:** nothing of it has run there.

[docs/OFFICIAL_STATUS.md](docs/OFFICIAL_STATUS.md) has the details for each library. `tools/official_status/status.sh -write` writes that page.

| Library | Result | Notes |
|---|:---:|---|
| [audio-plugin](libs/audio-plugin/) | ⚠️ | The gain example works as CLAP, VST3 and LV2, with changes that aren't merged yet. No window was opened, and no real DAW tried it. |
| [audio-unit](bindings/audio-unit/) | ⚠️ | Only its declarations were checked, on Linux. It waits for a trial on a Mac. |
| [blake3](bindings/blake3/) | ⚠️ | Everything passed, with the archive that is to be released next. The published one doesn't link there. |
| [box2d](bindings/box2d/) | ⚠️ | Everything passed, with the archive that is to be released next. The published one doesn't link there. |
| [chromaprint](bindings/chromaprint/) | ✅ | Fingerprints are exactly the reference program's. The published package is too old. |
| [clap](bindings/clap/) | ✅ | Sizes and offsets are C's. The published package is too old. |
| [dsp](libs/dsp/) | ✅ | All examples and tests passed, with the CPU's mode for tiny numbers set in another way than here. |
| [ebur128](bindings/ebur128/) | ✅ | The EBU's test cases pass. The published package is too old. |
| [faust](bindings/faust/) | ⚠️ | Everything passed, with an archive and one added line that aren't out yet. |
| [ffmpeg](bindings/ffmpeg/) | ⚠️ | Everything passed, with an archive that isn't published yet. |
| [font](libs/font/) | ✅ | Draws the same pixels as FreeType and the stored images. |
| [ggml](bindings/ggml/) | ✅ | Matrix products are exactly right. |
| [git2](bindings/git2/) | ⚠️ | What was tried passed, with an archive that isn't published yet. SSH, HTTPS, symbolic links and the latest fixes weren't tried. |
| [kbtextshape](bindings/kbtextshape/) | ⚠️ | Everything passed, with an archive that isn't published yet. The published one probably doesn't link there. |
| [llama](bindings/llama/) | ✅ | Its text, tokens and embeddings are upstream's, with small models. Chat runs. |
| [llvm-faust](bindings/llvm-faust/) | ⚠️ | Everything passed, with an archive and one added line that aren't out yet. |
| [lv2](bindings/lv2/) | ✅ | Sizes, offsets and bytes are C's. The published package is too old. |
| [midi](libs/midi/) | ✅ | Messages and files are right byte for byte. The published package is too old. |
| [miniaudio](bindings/miniaudio/) | ✅ | Plays and records on null devices. No real audio device was opened. The published package is too old. |
| [onnxruntime](bindings/onnxruntime/) | ✅ | Runs ONNX's own operator tests, but for one that needs `float16`. |
| [opus](bindings/opus/) | ✅ | Encodes and decodes. Two tests with ffmpeg passed, with an archive of ffmpeg's that isn't published yet. |
| [realtime](libs/realtime/) | ✅ | Ten million numbers passed between threads in order. The published package is too old. |
| [rnnoise](bindings/rnnoise/) | ✅ | Its output is upstream's, bit for bit. Real speech wasn't tried. |
| [shell](libs/shell/) | ❔ | This version wasn't tried. Of its replacement, all 58 tests that were tried passed. |
| [sherpa-onnx](bindings/sherpa-onnx/) | ✅ | Transcribes speech, also in pieces, and finds it. Text to speech, keywords and speaker identification compile, but weren't run. |
| [sodium](bindings/sodium/) | ✅ | Matches published test vectors. |
| [soloud](bindings/soloud/) | ✅ | Mixes to memory and files. No real audio device was opened. |
| [soxr](bindings/soxr/) | ✅ | Resamples correctly between five pairs of rates. The published package is too old. |
| [sqlite](bindings/sqlite/) | ⚠️ | SQLite, vector search and nearly all of the ORM passed, with unmerged changes, without which nothing compiles. Constants below zero need a variable in some filters. |
| [staffpad-timestretch](ports/staffpad-timestretch/) | ✅ | Its output is Audacity's, bit for bit. The published package is too old. |
| [taglib](bindings/taglib/) | ✅ | Reads and writes tags in MP3, WAV and FLAC files. |
| [testkit](libs/testkit/) | ⚠️ | Passed, with a stand-in for Jacket's test module, which it still needs. |
| [tree-sitter](bindings/tree-sitter/) | ✅ | Parses as the grammars' own test files say. |
| [uniform](libs/uniform/) | ✅ | Its answers are RE2's. |
| [vst3](bindings/vst3/) | ✅ | Sizes, offsets and IDs are C's. The published package is too old. |
| [whisper](bindings/whisper/) | ✅ | Transcribes as whisper-cli does. |
| [zstd](bindings/zstd/) | ✅ | Its output is the zstd program's, byte for byte. The published package is too old. |

## Licenses

What you ship when you use each library. **LGPL** marks those that ask for the source, and for a way to link again, when you distribute a program. Their exact source is on the same release as the package, as `-source.tar.gz`. Each library's README has the details. Nothing here is legal advice.

| Library | License of what you ship | Source in release |
|---|---|---|
| audio-unit | MIT (this repository's declarations) | |
| blake3 | CC0-1.0, Apache-2.0 or Apache-2.0 with LLVM exception | |
| box2d | MIT | |
| chromaprint | **LGPL-2.1-or-later** as built, for its FFmpeg-derived resampler; its own code MIT; KissFFT BSD-3-Clause | yes |
| clap | MIT | |
| ebur128 | MIT; `queue.h` BSD-3-Clause; R128Scan notice | |
| faust | **LGPL-2.1-or-later**; LLVM Apache-2.0 with LLVM exception; libstdc++ on Linux (GCC Runtime Library Exception); Faust library files under their own terms, some functions GPL or AGPL ([details](bindings/faust/README.md#license)) | yes |
| ffmpeg | **LGPL-2.1-or-later**; zlib under the zlib License; dav1d BSD-2-Clause, its x86inc.asm ISC; AV1 patents under the AOM Patent License 1.0 | yes |
| ggml | MIT; libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| git2 | GPL-2.0 with a linking exception; parts under LGPL, BSD, zlib and MIT; mbedTLS on Linux Apache-2.0 | yes |
| kbtextshape | zlib | |
| llama | MIT, with ggml (MIT); libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| llvm-faust | Apache-2.0 with LLVM exception | |
| lv2 | ISC | |
| miniaudio | Unlicense or MIT-0 | |
| onnxruntime | MIT, with Apache-2.0, BSD, BSL-1.0 and MPL-2.0 (Eigen) parts | |
| opus | BSD-3-Clause (opus, opusfile and libogg) | |
| rnnoise | BSD-3-Clause | |
| sherpa-onnx | Apache-2.0; ONNX Runtime and its parts as above; Kaldi and OpenFst parts Apache-2.0; KissFFT BSD-3-Clause; utf8proc MIT; libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| sodium | ISC | |
| soloud | zlib/libpng; bundled parts Unlicense, MIT-0, public domain or WTFPL | |
| soxr | **LGPL-2.1-or-later**; PFFFT BSD-style; Ooura notice | yes |
| sqlite | Public domain; the ORM's float conversion BSL-1.0 | |
| taglib | MPL-1.1, chosen from MPL-1.1 or LGPL-2.1; utfcpp BSL-1.0 | yes |
| tree-sitter | MIT; ICU's UTF macros under the ICU license; uniform and its parts as below | |
| vst3 | BSD-3-Clause; no right to the VST name or logo | |
| whisper | MIT, with ggml (MIT); libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| zstd | BSD-3-Clause, chosen from BSD-3-Clause or GPL-2.0; divsufsort MIT | |
| audio-plugin, dsp, midi, realtime, shell, testkit | MIT | |
| font | MIT; Noto Sans OFL-1.1 | |
| uniform | MIT; parts translated from RE2 BSD-3-Clause; Lucent notice; Unicode License for its tables | |
| staffpad-timestretch | **GPL-2.0-or-later**, for the whole program that uses it; PFFFT BSD-style. No other library imports it | |

## Usage

### Ways to get a library

| From | How |
|---|---|
| A clone | As in the [quick start](#quick-start) |
| A git submodule | `git submodule add https://github.com/PowerUser64/jai-libs.git jai-libs`. Its commit fixes each library's version. After a fresh checkout of your project, run `git submodule update --init` |
| A package | See [below](#packages). It needs no clone |
| Jacket's dependencies | See the library's own README |

In a clone or submodule, run `libs` again after you update it, to get new compiled libraries.

### build.jai

```sh
jaic jai-libs/build.jai -interp -- <command> [library...] [option...]
```

| Command | What it does |
|---|---|
| `list` | Lists the libraries, and whether what's compiled for this platform is here |
| `libs` | Downloads what's compiled, also of libraries that yours need. Without names, that's about 770 MB |
| `test` | Runs the tests |
| `examples` | Builds the examples, and runs those that need no downloads or input |
| `all` | Everything, with combined tests of all the bindings. **This is what it does without a command** |

| Option | What it does |
|---|---|
| `prebuilt-only` | `libs` fails if nothing can be downloaded. Otherwise it then builds from source, which needs a C or C++ compiler and the tools that the library's MAINTAINING.md or README lists |
| `force` | `libs` builds from source in any case |
| `offline` | Nothing connects to the network. `JAI_LIBS_OFFLINE`, set to anything, does the same |

**Offline,** what's compiled is used if it's here and matches its checksums. If it's missing, it's built from source only if all that needs is here too. Otherwise the command fails and says what to do. Tests and examples never download anything.

Downloads are checked against `tools/prebuilts.sha256` in the library's folder.

### Packages

Each version of a library has a [release](https://github.com/PowerUser64/jai-libs/releases), named `<library>-<version>`. It has one file for each platform (`.tar.gz`, and `.zip` for Windows), or one with `-any` if nothing is compiled. Each holds a folder with the module, what's compiled, the README and the licenses.

Unpack a package, and those that it needs, into one folder, and give that folder to `-import_dir`. [index.json](https://github.com/PowerUser64/jai-libs/releases/latest/download/index.json) lists every library and version, with addresses, SHA-256, licenses, and what each needs (`needs`).

### Contributing

To add a library, see [docs/MAKING_BINDINGS.md](docs/MAKING_BINDINGS.md).

## License

This repository's own code is under the [MIT License](LICENSE). [NOTICE](NOTICE) lists what that doesn't cover: the wrapped libraries and what's compiled from them, generated bindings, fonts, test data, and the GPL port.
