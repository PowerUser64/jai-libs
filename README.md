# jai-libs

Libraries for the [Jai](https://en.wikipedia.org/wiki/Jai_(programming_language)) programming language: databases, video, sound, physics, language models, audio plugins and more. Each has an API written for Jai and is linked into your program, on Linux, macOS and Windows.

**[Libraries](#libraries) · [Official compiler](#official-compiler) · [Quick start](#quick-start) · [Licenses](#licenses) · [Packages](#packages) · [Contributing](#contributing)**

| For | Libraries |
|---|---|
| Audio and video | [ffmpeg](bindings/ffmpeg/), [miniaudio](bindings/miniaudio/), [soloud](bindings/soloud/), [opus](bindings/opus/), [soxr](bindings/soxr/), [ebur128](bindings/ebur128/), [chromaprint](bindings/chromaprint/), [taglib](bindings/taglib/), [rnnoise](bindings/rnnoise/) |
| Music and signal processing | [dsp](libs/dsp/), [midi](libs/midi/), [faust](bindings/faust/), [realtime](libs/realtime/), [staffpad-timestretch](ports/staffpad-timestretch/) |
| Audio plugins | [audio-plugin](libs/audio-plugin/), [clap](bindings/clap/), [vst3](bindings/vst3/), [lv2](bindings/lv2/), [audio-unit](bindings/audio-unit/) |
| Speech and language models | [llama](bindings/llama/), [whisper](bindings/whisper/), [sherpa-onnx](bindings/sherpa-onnx/), [onnxruntime](bindings/onnxruntime/), [ggml](bindings/ggml/) |
| Data and cryptography | [sqlite](bindings/sqlite/), [zstd](bindings/zstd/), [sodium](bindings/sodium/), [blake3](bindings/blake3/) |
| Code and text | [git2](bindings/git2/), [tree-sitter](bindings/tree-sitter/), [uniform](libs/uniform/), [llvm-faust](bindings/llvm-faust/) |
| Games and fonts | [box2d](bindings/box2d/), [kbtextshape](bindings/kbtextshape/), [font](libs/font/) |
| Scripts and tests | [shell](libs/shell/), [testkit](libs/testkit/) |

**Look at a library's [status](#libraries) first:** git2's package can lose files, and the ORM in sqlite's package can lose data.

- **You need** [Jacket](https://github.com/matteopolak/jacket), an independent Jai compiler, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Many libraries also work with [the official compiler](#official-compiler), which needs [other steps](#with-only-the-official-compiler).
- **For Jai:** strings, slices, `defer` and readable errors. The raw C API is there too.
- **All in one program:** the libraries link statically, and nearly all of them are tested together in one.
- **Five platforms:** Linux x64 and ARM64, macOS ARM64 and x64, Windows x64.
- **MIT for this repository's own code.** The wrapped libraries keep their own licenses, most of them permissive. FFmpeg, Faust, Chromaprint and soxr are LGPL, and `staffpad-timestretch` is GPL. See [Licenses](#licenses).

## Libraries

The libraries are new and have no users outside this project that we know of. Their APIs can still change.

| Status | Meaning |
|:---:|---|
| 🟢 | **Ready to use:** what it offers is tested against independently known results, on all five platforms unless the note says otherwise, and no known problem of ours is serious. For bindings, bugs of the wrapped library itself are named in the notes |
| 🟡 | **Use with care:** it works, but is thinly tested for what it does, lacks important parts, has a known problem that you may meet, or will change in a way that breaks programs |
| 🔴 | **Don't use it yet:** it can lose data, give wrong results or fail in ordinary use, or it's about to be replaced |

### Official compiler

The column **Official**, and the notes after it, say how the library works with the official Jai compiler on Linux x64. Other platforms are untested there.

| Official | Meaning |
|:---:|---|
| ✅ | **Works:** it does its main job, with results checked against known ones, and all tests run there pass. The notes say what's untested where it matters |
| ⚠️ | **Partly:** a part fails or doesn't compile, its main job is untested, or it works only with a change or a package that isn't out |
| ❌ | **Not yet:** most of it doesn't compile |
| ❔ | **Untested** |

The results are for the code in this repository, whose newest changes can be untested. "The package is too old" means that it lacks the changes that make the library compile there, and "unmerged" that a change isn't in this repository. [docs/OFFICIAL_STATUS.md](docs/OFFICIAL_STATUS.md) has the details.

### Bindings

| Library | Status | Notes | Official | Notes | What it is |
|---|:---:|---|:---:|---|---|
| [audio-unit](bindings/audio-unit/) | 🟡 | Covers what plugins need, and no more. Not all of it is compared with Apple's SDK. | ⚠️ | Its declarations compile. Untested on macOS, where Audio Units run. | Apple's Audio Unit v2 C API, the parts plugins need (macOS) |
| [blake3](bindings/blake3/) | 🟢 | - | ✅ | Hashes match the published test vectors. Packages up to 1.8.9-2 don't link. | BLAKE3 hashing, MACs and key derivation |
| [box2d](bindings/box2d/) | 🟢 | - | ✅ | Positions and speeds are those that the laws of motion give. Packages up to 3.2.0-1 don't link. | Box2D 2D rigid-body physics |
| [chromaprint](bindings/chromaprint/) | 🟢 | - | ✅ | Fingerprints are exactly the reference program's. The package is too old. | Chromaprint audio fingerprinting |
| [clap](bindings/clap/) | 🟢 | The types of procedures' parameters are checked only by reading. | ✅ | Sizes and offsets are C's. The package is too old. | CLAP plugin API, as Jai types |
| [ebur128](bindings/ebur128/) | 🟢 | - | ✅ | 19 of the EBU's test cases pass. The others need the EBU's files or a meter's display. The package is too old. | libebur128 loudness, loudness range and true peak (EBU R 128) |
| [faust](bindings/faust/) | 🟢 | - | ⚠️ | Works with an unpublished package and one unmerged line of code. | Faust: compiling and running Faust audio programs |
| [ffmpeg](bindings/ffmpeg/) | 🟢 | Doesn't encode H.264, HEVC, VP8, VP9 or AV1. The package has wrong callback types in its raw C API. | ⚠️ | Works with an unpublished package. | FFmpeg decoding, encoding, muxing, scaling and resampling |
| [ggml](bindings/ggml/) | 🟢 | - | ✅ | Matrix products are exactly right. | ggml tensor library, shared by whisper and llama |
| [git2](bindings/git2/) | 🟢 | **The published package (1.9.7-3) can lose files in stashes and patches:** take the code from this repository or a newer package. What's left: [details](bindings/git2/README.md#what-can-lose-files). | ⚠️ | What's tested works, with an unpublished package. SSH, HTTPS, symbolic links and much of applying patches are untested. | libgit2: Git repositories, history, diffs, clone, fetch and push |
| [kbtextshape](bindings/kbtextshape/) | 🟢 | **Don't use packages before 2.33-2:** they can write outside their memory with some texts. **Some ordinary Khmer words end the program:** a fix is being made. Thai, Khmer and Burmese lines break only at spaces, and some marks in Arabic and Burmese stand in the wrong place with some fonts: [details](bindings/kbtextshape/README.md#unicodes-own-tests). Only use fonts that you trust. | ⚠️ | An older version worked, with an archive built for that trial. 2.33-2 and its new code for mixed directions are untested. | kb_text_shape text shaping for every script |
| [llama](bindings/llama/) | 🟢 | - | ✅ | Text, tokens and embeddings are upstream's, with small models. Chat runs. | llama.cpp: running LLMs on the CPU |
| [llvm-faust](bindings/llvm-faust/) | 🟢 | - | ✅ | Code that it compiles gives exactly the right results, also from several threads. Packages up to 23.1.3-4 probably don't link. | LLVM, as used by libfaust: IR, object files and JIT |
| [lv2](bindings/lv2/) | 🟢 | The types of procedures' parameters are checked only by reading. | ✅ | Sizes, offsets and bytes are C's. The package is too old. | LV2 plugin API, as Jai types |
| [miniaudio](bindings/miniaudio/) | 🟢 | Plays and records through each system's own audio, into virtual devices. Real hardware was tried only on Linux. One device for both at once is tested only on simulated devices, and JACK not at all. | ✅ | Plays and records on null devices. Real audio devices are untested, and so are the newest changes, to closing a PulseAudio device and to errors. The package is too old. | miniaudio audio devices: playback, capture and decoding |
| [onnxruntime](bindings/onnxruntime/) | 🟢 | - | ✅ | Passes 7 of ONNX's operator tests. The eighth that's in this repository needs `float16`. | ONNX Runtime (CPU): running ONNX models |
| [opus](bindings/opus/) | 🟢 | The RFC's test vectors haven't run on macOS. | ✅ | Encodes and decodes. Together with ffmpeg, it works with an unpublished ffmpeg package. | Opus codec, with opusfile and libogg for `.opus` files |
| [rnnoise](bindings/rnnoise/) | 🟢 | On Windows, the sound is compared only with stored results, and with none on some newer processors. | ✅ | Its output is upstream's, bit for bit. Real speech is untested. | RNNoise noise suppression for voice |
| [sherpa-onnx](bindings/sherpa-onnx/) | 🟢 | Int8 models [can lose words on some computers](bindings/sherpa-onnx/README.md#int8-models). Packages up to 2.0.3-8 prefer them, and the code here doesn't. Only [some kinds of model](bindings/sherpa-onnx/README.md#configs) are tested. On macOS, the 32-bit models for whole recordings are untested. | ✅ | Transcribes speech, also in pieces, and finds it, with int8 models. **The 32-bit models, which are the default here, are untested,** and so are text to speech, keywords and speaker identification, which compile. | sherpa-onnx speech recognition, text to speech, VAD and keyword spotting |
| [sodium](bindings/sodium/) | 🟢 | - | ✅ | Matches published test vectors. | libsodium encryption, signatures, key exchange and password hashing |
| [soloud](bindings/soloud/) | 🟡 | 3D distance gain is applied twice, and the [Doppler effect is reversed](bindings/soloud/README.md). Both are SoLoud's own bugs. | ✅ | Mixes to memory and files. Real audio devices are untested. The package is too old. | SoLoud sound playback, mixing and synthesis |
| [soxr](bindings/soxr/) | 🟢 | - | ✅ | Resamples correctly between five pairs of rates. The package is too old. | libsoxr sample-rate conversion |
| [sqlite](bindings/sqlite/) | 🟡 | SQLite itself is solid. **Don't use the published ORM (3.54.1-1) for data you can't lose.** [Its bugs](bindings/sqlite/README.md#breaking-changes) are fixed here, for the next release. | ⚠️ | SQLite, vector search and nearly all of the ORM work. One of the ORM's test files didn't compile and has been rewritten. That and the latest changes are untested. Constants below zero need a variable in some filters. | SQLite, with an ORM, full-text search and user functions |
| [taglib](bindings/taglib/) | 🟢 | A crash or a power cut in the middle of a save can still break the file. | ✅ | Reads and writes tags in MP3, WAV and FLAC files. The new package, 2.3.2-3, saves in another way and is untested, and so are the other formats. | TagLib audio metadata reading and writing |
| [tree-sitter](bindings/tree-sitter/) | 🟢 | - | ✅ | Parses as the grammars' own test files say. | tree-sitter incremental parsing, with JSON, C, Python and Bash grammars |
| [vst3](bindings/vst3/) | 🟢 | The types of procedures' parameters are checked only by reading. | ✅ | Sizes, offsets and IDs are C's. The package is too old. | VST3 C API, as Jai types |
| [whisper](bindings/whisper/) | 🟢 | - | ✅ | Transcribes as whisper-cli does. | whisper.cpp speech to text |
| [zstd](bindings/zstd/) | 🟢 | - | ✅ | Its output is the zstd program's, byte for byte. The package is too old. | Zstandard compression |

### Libraries written in Jai

| Library | Status | Notes | Official | Notes | What it is |
|---|:---:|---|:---:|---|---|
| [audio-plugin](libs/audio-plugin/) | 🟡 | Plugins pass the formats' validators and load in one real DAW (Bitwig on Linux). Other DAWs are untested. On some Linux desktops editors come up small, and their menu has a choice of size, which is untested in DAWs. Audio Units lack transport, sidechain and resizing. | ⚠️ | The gain example works as CLAP, VST3 and LV2. Other plugins, editor windows and real DAWs are untested. | Audio plugins from one Jai struct: CLAP, VST3, LV2 and Audio Unit v2, with editors and standalone apps |
| [dsp](libs/dsp/) | 🟢 | - | ✅ | All examples and tests give the right results. The package is too old. | Signal processing: FFT, filters, convolution, STFT and mel features, oscillators, delay lines |
| [font](libs/font/) | 🟢 | - | ✅ | Draws nearly the same pixels as FreeType, and exactly those of the stored images. | TrueType parsing, rasterizing and layout; bundles Noto Sans |
| [midi](libs/midi/) | 🟢 | - | ✅ | Messages and files are right byte for byte. The package is too old. | MIDI 1.0 messages, Standard MIDI Files, MIDI 2.0 UMP and MPE |
| [realtime](libs/realtime/) | 🟢 | - | ✅ | Ten million numbers pass between threads in order. The package is too old. | Lock-free building blocks for audio threads |
| [shell](libs/shell/) | 🟢 | The package, 0.1.0, is an older and larger library with another API. | ✅ | Commands, pipes, redirection, timeouts and the text commands work. Ending whole process trees, named pipes, `fork`, an ignored SIGCHLD, and several threads with one job are untested. | Running programs: commands, pipes, redirection, timeouts and jobs, and text commands such as grep and sort |
| [testkit](libs/testkit/) | 🟡 | Made for this repository's own tests, so its API can change with them. | ⚠️ | Works with a stand-in for Jacket's test module, which it needs. | Shared test helpers |
| [uniform](libs/uniform/) | 🟢 | - | ✅ | Its answers are RE2's. | Regular expressions in linear time, from rluba/uniform, a port of RE2 |

### Ports to Jai

| Library | Status | Notes | Official | Notes | What it is |
|---|:---:|---|:---:|---|---|
| [staffpad-timestretch](ports/staffpad-timestretch/) | 🟢 | GPL, unlike the rest: see [Licenses](#licenses). | ✅ | Its output is Audacity's, bit for bit, if Audacity's code uses the same math functions. The package is too old. | StaffPad's time stretching and pitch shifting, from Audacity |

## Quick start

1. Get the repository, and the compiled part of the library that you want:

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
       print("% bytes -> % bytes\n", text.count, packed.count);
   }
   ```

3. Compile and run it:

   ```sh
   jaic main.jai -import_dir jai-libs/bindings -exe main && ./main
   ```

   It prints `51 bytes -> 29 bytes`.

For the libraries in `libs/`, add `-import_dir jai-libs/libs`. Leave out `ports/` unless you want the GPL port. Your program holds only what it imports.

Each library's page has an example, its API, and its limits. You can also use a [package](#packages) without cloning, or a [submodule](#the-repository-in-your-project).

### With only the official compiler

`build.jai` needs Jacket, so download the compiled part yourself, check it, and unpack it into the place where `build.jai` would put it. On Linux x64:

```sh
git clone https://github.com/PowerUser64/jai-libs.git
```

```sh
library=zstd
version=$(grep '^version' jai-libs/bindings/$library/jai-libs.toml | cut -d'"' -f2)
file=$library-linux-x64.tar.gz
curl -fLO https://github.com/PowerUser64/jai-libs/releases/download/$library-$version/$file
grep $file jai-libs/bindings/$library/tools/prebuilts.sha256 | sha256sum -c && tar -xzf $file -C jai-libs/bindings $library/lib
```

Save the same `main.jai` beside `jai-libs/`, and compile it with `jai`:

```sh
jai main.jai -import_dir jai-libs/bindings -exe main && ./main
```

- **What has run:** the program above compiled and ran with the official compiler on Linux x64, with the compiled part in its place. What works there [differs by library](#official-compiler).
- **Libraries written in Jai alone** need only the repository: everything in `libs/` but audio-plugin, which needs miniaudio, and staffpad-timestretch, clap, lv2, vst3 and audio-unit.
- **If a library needs others,** `needs` in its `jai-libs.toml` names them. Do the same for each that has a compiled part.

**If your source file isn't beside `jai-libs/`,** two things are different from Jacket:

- **A relative `-import_dir` goes by the source file's folder,** and not by the one where you are. Give an absolute path.
- **The program is written beside the source file.**

```sh
jai src/main.jai -import_dir "$PWD/jai-libs/bindings" -exe main && ./src/main
```

The commands on the libraries' pages are for Jacket. With the official compiler, run an example from its library's folder like this: `jai examples/hello.jai -import_dir "$PWD/.." -exe hello && ./examples/hello`.

**With a build file,** put the folders of `jai-libs` before the ones that are there already. Behind them, another module of the same name can be taken, as happened with `blake3`. The message is then `Undeclared identifier`, and not that a module is missing. This `build.jai`, beside `jai-libs/`, builds `src/main.jai` into `out/`:

```jai
#import "Basic";
#import "Compiler";
#import "File";

build :: () {
    set_build_options_dc(.{do_output = false});     // No program from this file itself.
    make_directory_if_it_does_not_exist(tprint("%out", #filepath));

    w := compiler_create_workspace("main");
    options := get_build_options(w);
    options.output_executable_name = "main";
    options.output_path = tprint("%out", #filepath);

    import_path: [..] string;
    array_add(*import_path, tprint("%jai-libs/bindings", #filepath));
    array_add(*import_path, tprint("%jai-libs/libs", #filepath));
    for options.import_path array_add(*import_path, it);
    options.import_path = import_path;

    set_build_options(options, w);
    add_build_file(tprint("%src/main.jai", #filepath), w);
}

#run build();
```

```sh
jai build.jai && ./out/main
```

Jacket takes the same file, with `jaic`. **With the official compiler, the commands and the file of this part, from "If your source file isn't beside" on, haven't run as they stand here.** They follow from what it did with others.

## Licenses

What your program contains when you use a library. **LGPL** marks those that ask for their source, and for a way to link them again, when you distribute the program. Their source is in the same release as the package. Each library's page has the details. Where a row has libstdc++ or libgcc, a part of each can have terms of its own: see [NOTICE](NOTICE). This isn't legal advice.

| Library | License of what you ship | Source in release |
|---|---|---|
| audio-unit | MIT (this repository's declarations) | |
| blake3 | CC0-1.0, Apache-2.0 or Apache-2.0 with LLVM exception | |
| box2d | MIT | |
| chromaprint | **LGPL-2.1-or-later** as built, for its FFmpeg-derived resampler; its own code MIT; KissFFT BSD-3-Clause | yes |
| clap | MIT | |
| ebur128 | MIT; `queue.h` BSD-3-Clause; R128Scan notice | |
| faust | **LGPL-2.1-or-later**; LLVM Apache-2.0 with LLVM exception, with BSD, ISC, Unicode and MIT parts; compiler parts Apache-2.0 and MIT; libstdc++ on Linux (GCC Runtime Library Exception); Faust library files under their own terms, some functions GPL or AGPL, and some files and functions state no license ([details](bindings/faust/README.md#license)) | yes |
| ffmpeg | **LGPL-2.1-or-later**; zlib under the zlib License; dav1d BSD-2-Clause, its x86inc.asm ISC; AV1 patents under the AOM Patent License 1.0 | yes |
| ggml | MIT; libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| git2 | GPL-2.0 with a linking exception; parts under LGPL, BSD, zlib and MIT; mbedTLS on Linux Apache-2.0 | yes |
| kbtextshape | zlib; Unicode License for its Unicode data | |
| llama | MIT, with ggml (MIT); Unicode License v3 for its character tables; libstdc++ and libgcc on Linux (GCC Runtime Library Exception) | |
| llvm-faust | Apache-2.0 with LLVM exception, with BSD, ISC, Unicode and MIT parts; libstdc++ and libgcc on Linux (GCC Runtime Library Exception), with parts under GPL-2.0-or-later and LGPL-2.1-or-later ([details](bindings/llvm-faust/README.md#license)) | |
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
| audio-plugin, dsp, midi, realtime, testkit | MIT | |
| shell | MIT; uniform and its parts as below | |
| font | MIT; Noto Sans OFL-1.1 | |
| uniform | MIT; parts translated from RE2 BSD-3-Clause; Lucent notice; Unicode License for its tables | |
| staffpad-timestretch | **GPL-2.0-or-later. This one is different: [read what it asks of a program that uses it](ports/staffpad-timestretch/README.md#license) before you import it**; PFFFT BSD-style. No other library imports it | |

This repository's own code is under the [MIT License](LICENSE). [NOTICE](NOTICE) lists what that doesn't cover.

## Packages

**All libraries in one download,** each in its newest released version, about 160 to 400 MB:

| Platform | File |
|---|---|
| Linux x64 | [jai-libs-linux-x64.tar.gz](https://github.com/PowerUser64/jai-libs/releases/latest/download/jai-libs-linux-x64.tar.gz) |
| Linux ARM64 | [jai-libs-linux-arm64.tar.gz](https://github.com/PowerUser64/jai-libs/releases/latest/download/jai-libs-linux-arm64.tar.gz) |
| macOS ARM64 | [jai-libs-macos-arm64.tar.gz](https://github.com/PowerUser64/jai-libs/releases/latest/download/jai-libs-macos-arm64.tar.gz) |
| macOS x64 | [jai-libs-macos-x64.tar.gz](https://github.com/PowerUser64/jai-libs/releases/latest/download/jai-libs-macos-x64.tar.gz) |
| Windows x64 | [jai-libs-windows-x64.zip](https://github.com/PowerUser64/jai-libs/releases/latest/download/jai-libs-windows-x64.zip) |

Unpack it beside your `main.jai`. You get a folder `modules`, which Jacket finds by itself: `jaic main.jai -exe main`. Its `README.md` has the rest, and `VERSIONS.md` the versions and which of them are known to work with the official compiler. `staffpad-timestretch` is in a folder of its own, `modules-gpl`, as it's under the GPL.

**Each library has its own license:** check [those of the libraries that you use](#licenses) before you distribute a program.

[SHA256SUMS](https://github.com/PowerUser64/jai-libs/releases/latest/download/SHA256SUMS) has the checksums.

**One library:** every version of a library is a [release](https://github.com/PowerUser64/jai-libs/releases), named `<library>-<version>`. Choose the file for your platform:

| Platform | File |
|---|---|
| `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` | `<library>-<platform>.tar.gz` |
| `windows-x64` | `<library>-windows-x64.zip` |
| All, if nothing is compiled | `<library>-any.tar.gz` or `.zip` |

Unpack it into a folder, with the packages that it needs, and give that folder to `-import_dir`. [index.json](https://github.com/PowerUser64/jai-libs/releases/latest/download/index.json) lists every library and version, with addresses, SHA-256 and licenses, and what each needs: `needs`, and on Windows also `windows_needs`. `official` says whether a version is known to work with the official compiler, and `all` has the downloads with everything.

## The repository in your project

```sh
git submodule add https://github.com/PowerUser64/jai-libs.git jai-libs
```

The submodule's commit fixes each library's version. `git submodule add` takes the newest, and after a fresh checkout of your project, `git submodule update --init` gets the one that you committed.

| To | Run |
|---|---|
| Choose another commit | `git -C jai-libs checkout <commit>` |
| Update to the newest | `git submodule update --remote jai-libs` |
| Keep what you chose | `git add jai-libs`, and commit |

If the compiler doesn't find a module such as `zstd`, the folder `jai-libs/` may be empty: run `git submodule update --init`. With the official compiler and `blake3`, the message is `Undeclared identifier` then, and also if the import path is wrong.

**After each change of commit, get the compiled parts again,** with `libs` below, or as [with only the official compiler](#with-only-the-official-compiler). Nothing tells you when they're too old. **`libs` doesn't replace a part that you downloaded by hand or built yourself.** Delete the library's `lib/` folder first, such as `jai-libs/bindings/zstd/lib`. Read the `CHANGELOG.md` of the libraries that you use, if they have one.

```sh
jaic jai-libs/build.jai -interp -- <command> [library...] [option...]
```

| Command | What it does |
|---|---|
| `libs` | Downloads the compiled parts, also of libraries that yours need, and checks them. Run it again after an update. Without names, that's 150 to 400 MB |
| `list` | Lists the libraries, and whether their compiled parts are here |
| `examples` | Builds the examples, and runs those that need no downloads or input |
| `test` | Runs the tests |
| `all` | Does everything. **It's what runs without a command** |

| Option | What it does |
|---|---|
| `prebuilt-only` | `libs` fails if nothing can be downloaded. Without this option, it builds from source then, which needs a C or C++ compiler and the tools that the library's page lists |
| `force` | `libs` builds from source in any case |
| `offline` | Nothing connects to the network. If a compiled part is missing and can't be built from what's here, the command fails and says what to do. Setting `JAI_LIBS_OFFLINE` to anything but empty does the same |

## Contributing

[docs/MAKING_BINDINGS.md](docs/MAKING_BINDINGS.md) says how to add a library. Problems and wishes are welcome as [issues](https://github.com/PowerUser64/jai-libs/issues).
