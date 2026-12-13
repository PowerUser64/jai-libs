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

**Look at a library's [status](#libraries) first:** git2's packages up to 1.9.7-3 can lose files, taglib's up to 2.3.2-2 can destroy a file's audio, the ORM in sqlite's up to 3.54.1-1 can lose data, and kbtextshape's before 2.33-2 can write outside their memory.

- **You need** [Jacket](https://github.com/matteopolak/jacket), an independent Jai compiler, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Many libraries also work with [the official compiler](#official-compiler), which needs [other steps](#with-only-the-official-compiler).
- **For Jai:** strings, slices, `defer` and readable errors. The raw C API is there too.
- **All in one program:** the libraries link statically, and nearly all of them are tested together in one.
- **Five platforms:** Linux x64 and ARM64, macOS ARM64 and x64, Windows x64.
- **MIT for this repository's own code.** The wrapped libraries keep their own licenses, most of them permissive. FFmpeg, Faust, Chromaprint and soxr are LGPL, libgit2 is GPL with an exception for linking, and `staffpad-timestretch` is GPL without one. See [Licenses](#licenses).

## Libraries

The libraries are new and have no users outside this project that we know of. Their APIs can still change.

| Status | Meaning |
|:---:|---|
| 🟢 | **Ready to use:** what it offers is tested against independently known results, on all five platforms unless the note says otherwise, and no known problem of ours is serious |
| 🟡 | **Use with care:** it works, but is thinly tested for what it does, lacks important parts, has a known problem that you may meet, or will change in a way that breaks programs |
| 🔴 | **Don't use it yet:** it can lose data, give wrong results or fail in ordinary use, or it's about to be replaced |

The status is for the code in this repository. A package can be older, and the notes say where that matters. A bug of the wrapped library itself doesn't change a binding's mark: the note names it.

**License** is the main one, in short. [Licenses](#licenses) has all that your program contains, and what it asks of you.

### Official compiler

The column **Official**, and **Notes on Official**, say how the library works with the official Jai compiler on Linux x64. Other platforms are untested there.

| Official | Meaning |
|:---:|---|
| ✅ | **Works,** with the code in this repository or a slightly older state of it: it does its main job, with results checked against known ones, and all tests run there pass. The notes after it say what's untested where it matters |
| ⚠️ | **Partly:** a part fails or doesn't compile, its main job is untested, or it works only with a change or a package that isn't out |

The results are for the code in this repository, whose newest changes can be untested. "Unmerged" means that a change isn't in this repository. [docs/OFFICIAL_STATUS.md](docs/OFFICIAL_STATUS.md) has the details.

### Bindings

| Library | What it is | License | Status | Notes | Official | Notes on Official |
|---|---|---|:---:|---|:---:|---|
| [audio-unit](bindings/audio-unit/) | Apple's Audio Unit v2 C API, the parts plugins need (macOS) | MIT | 🟢 | Covers what plugins need, and no more. | ⚠️ | Its declarations compile. Untested on macOS, where Audio Units run. |
| [blake3](bindings/blake3/) | BLAKE3 hashing, MACs and key derivation | CC0-1.0 or Apache-2.0 | 🟢 | - | ✅ | Hashes match the published test vectors. Packages up to 1.8.9-2 don't link. |
| [box2d](bindings/box2d/) | Box2D 2D rigid-body physics | MIT | 🟢 | - | ✅ | Positions and speeds are those that the laws of motion give. Packages up to 3.2.0-1 don't link. |
| [chromaprint](bindings/chromaprint/) | Chromaprint audio fingerprinting | **LGPL-2.1 or later** | 🟢 | - | ✅ | Fingerprints are exactly the reference program's. The package doesn't compile there. |
| [clap](bindings/clap/) | CLAP plugin API, as Jai types | MIT | 🟢 | The types of procedures' parameters are checked only by reading. | ✅ | Sizes and offsets are C's. The package doesn't compile there. |
| [ebur128](bindings/ebur128/) | libebur128 loudness, loudness range and true peak (EBU R 128) | MIT | 🟢 | - | ✅ | 19 of the EBU's test cases pass. The others need the EBU's files or a meter's display. The package doesn't compile there. |
| [faust](bindings/faust/) | Faust: compiling and running Faust audio programs | **LGPL-2.1 or later** | 🟢 | - | ⚠️ | Works with an unpublished package and one unmerged line of code. |
| [ffmpeg](bindings/ffmpeg/) | FFmpeg decoding, encoding, muxing, scaling and resampling | **LGPL-2.1 or later** | 🟢 | Doesn't encode H.264, HEVC, VP8, VP9 or AV1. The package has wrong callback types in its raw C API. | ⚠️ | Works with an unpublished package. |
| [ggml](bindings/ggml/) | ggml tensor library, shared by whisper and llama | MIT | 🟢 | - | ✅ | Matrix products are exactly right. |
| [git2](bindings/git2/) | libgit2: Git repositories, history, diffs, clone, fetch and push | GPL-2.0 with a linking exception | 🟢 | **Packages up to 1.9.7-3 can lose files and edits without an error, in stashes, patches and forced resets:** use the code here or a newer package. Some can still be lost, for example if another program changes the repository during a call: [details](bindings/git2/README.md#what-can-lose-files). Damaged repositories, and ones from strangers, [can crash it](bindings/git2/README.md#security). | ⚠️ | What's tested works, with an unpublished package. SSH, HTTPS, symbolic links and much of applying patches are untested. |
| [kbtextshape](bindings/kbtextshape/) | kb_text_shape text shaping for every script | zlib | 🟢 | **Don't use packages before 2.33-2:** they can write outside their memory with some texts. **Some ordinary Khmer words end the program.** Thai, Khmer and Burmese lines break only at spaces, and some marks in Arabic and Burmese stand in the wrong place with some fonts: [details](bindings/kbtextshape/README.md#unicodes-own-tests). Only use fonts that you trust. | ⚠️ | An older version worked, with an archive that was never published. 2.33-2 is untested. |
| [llama](bindings/llama/) | llama.cpp: running LLMs on the CPU | MIT | 🟢 | - | ✅ | Text, tokens and embeddings are upstream's, with small models. Chat runs. |
| [llvm-faust](bindings/llvm-faust/) | LLVM, as used by libfaust: IR, object files and JIT | Apache-2.0 with LLVM exception | 🟢 | - | ✅ | Code that it compiles gives exactly the right results, also from several threads. Packages up to 23.1.3-4 probably don't link. |
| [lv2](bindings/lv2/) | LV2 plugin API, as Jai types | ISC | 🟢 | The types of procedures' parameters are checked only by reading. | ✅ | Sizes, offsets and bytes are C's. The package doesn't compile there. |
| [miniaudio](bindings/miniaudio/) | miniaudio audio devices: playback, capture and decoding | Unlicense or MIT-0 | 🟢 | Tested with each system's own audio, into virtual devices. Real hardware was tried only on Linux. [Duplex](bindings/miniaudio/README.md#limits) is tested only on simulated devices, and JACK not at all. | ✅ | Plays and records on null devices. Real devices and the newest changes are untested. The package doesn't compile there. |
| [onnxruntime](bindings/onnxruntime/) | ONNX Runtime (CPU): running ONNX models | MIT | 🟢 | - | ✅ | Passes 7 of ONNX's operator tests. The eighth that's in this repository needs `float16`. |
| [opus](bindings/opus/) | Opus codec, with opusfile and libogg for `.opus` files | BSD-3-Clause | 🟢 | The RFC's test vectors haven't run on macOS. | ✅ | Encodes and decodes. Together with ffmpeg, it works with an unpublished ffmpeg package. |
| [rnnoise](bindings/rnnoise/) | RNNoise noise suppression for voice | BSD-3-Clause | 🟢 | On Windows, the sound is compared only with stored results, and with none on some newer processors. | ✅ | Its output is upstream's, bit for bit. Real speech is untested. |
| [sherpa-onnx](bindings/sherpa-onnx/) | sherpa-onnx speech recognition, text to speech, VAD and keyword spotting | Apache-2.0 | 🟢 | Int8 models [can lose words on some computers](bindings/sherpa-onnx/README.md#int8-models), and packages up to 2.0.3-8 prefer them. Only [some kinds of model](bindings/sherpa-onnx/README.md#configs) are tested, and on macOS not the 32-bit ones for whole recordings. | ✅ | **The default 32-bit models are untested.** Speech recognition works with int8 models. Text to speech, keywords and speaker identification are untested. |
| [sodium](bindings/sodium/) | libsodium encryption, signatures, key exchange and password hashing | ISC | 🟢 | - | ✅ | Matches published test vectors. |
| [soloud](bindings/soloud/) | SoLoud sound playback, mixing and synthesis | zlib | 🟡 | 3D distance gain is applied twice, and the [Doppler effect is reversed](bindings/soloud/README.md). Both are SoLoud's own bugs. | ✅ | Mixes to memory and files. Real audio devices are untested. The package doesn't compile there. |
| [soxr](bindings/soxr/) | libsoxr sample-rate conversion | **LGPL-2.1 or later** | 🟢 | - | ✅ | Resamples correctly between five pairs of rates. The package doesn't compile there. |
| [sqlite](bindings/sqlite/) | SQLite, with an ORM, full-text search and user functions | Public domain | 🟢 | **Coming from 3.54.1-1, [read what changed](bindings/sqlite/README.md#breaking-changes):** its ORM could lose data. The ORM is new, so back up before you change a schema. When you ask it to, it adds tables, columns and indexes. Any other change to a table is a migration that you write, and the README has the steps. | ⚠️ | SQLite, vector search and nearly all of the ORM work. The ORM's latest changes and one of its test files are untested. Some filters need a variable for constants below zero. |
| [taglib](bindings/taglib/) | TagLib audio metadata reading and writing | MPL-1.1 | 🟢 | **Don't save with packages up to 2.3.2-2:** they can destroy a file's audio without an error. A crash or a power cut in the middle of a save can still break the file. | ⚠️ | An older version worked for MP3, WAV and FLAC files. 2.3.2-3 saves in another way and is untested, and so are other formats. |
| [tree-sitter](bindings/tree-sitter/) | tree-sitter incremental parsing, with JSON, C, Python and Bash grammars | MIT | 🟢 | - | ✅ | Parses as the grammars' own test files say. |
| [vst3](bindings/vst3/) | VST3 C API, as Jai types | BSD-3-Clause | 🟢 | The types of procedures' parameters are checked only by reading. | ✅ | Sizes, offsets and IDs are C's. The package doesn't compile there. |
| [whisper](bindings/whisper/) | whisper.cpp speech to text | MIT | 🟢 | - | ✅ | Transcribes as whisper-cli does. |
| [zstd](bindings/zstd/) | Zstandard compression | BSD-3-Clause | 🟢 | - | ✅ | Its output is the zstd program's, byte for byte. The package doesn't compile there. |

### Libraries written in Jai

| Library | What it is | License | Status | Notes | Official | Notes on Official |
|---|---|---|:---:|---|:---:|---|
| [audio-plugin](libs/audio-plugin/) | Audio plugins from one Jai struct: CLAP, VST3, LV2 and Audio Unit v2, with editors and standalone apps | MIT | 🟡 | Plugins pass the formats' validators. Bitwig on Linux is the only real DAW that was tried, and [only in part](libs/audio-plugin/TESTING_IN_A_DAW.md). On some Linux desktops editors come up small. | ⚠️ | The gain example works as CLAP, VST3 and LV2, and so does a plugin in a project of its own as CLAP and VST3. One with compiled Faust code couldn't be loaded, and the fix for that is untested. Editor windows and real DAWs are untested. |
| [dsp](libs/dsp/) | Signal processing: FFT, filters, convolution, STFT and mel features, oscillators, delay lines | MIT | 🟢 | - | ✅ | All examples and tests give the right results. The package doesn't compile there. |
| [font](libs/font/) | TrueType parsing, rasterizing and layout; bundles Noto Sans | MIT | 🟢 | - | ✅ | Draws nearly the same pixels as FreeType, and exactly those of the stored images. |
| [midi](libs/midi/) | MIDI 1.0 messages, Standard MIDI Files, MIDI 2.0 UMP and MPE | MIT | 🟢 | - | ✅ | Messages and files are right byte for byte. The package doesn't compile there. |
| [realtime](libs/realtime/) | Lock-free building blocks for audio threads | MIT | 🟢 | - | ✅ | Ten million numbers pass between threads in order. The package doesn't compile there. |
| [shell](libs/shell/) | Running programs: commands, pipes, redirection, timeouts and jobs, and text commands such as grep and sort | MIT | 🟢 | - | ✅ | Commands, pipes, redirection, timeouts and text commands work. Ending process trees, named pipes, `fork`, an ignored SIGCHLD and sharing a job between threads are untested. |
| [testkit](libs/testkit/) | Helpers for tests: numbers that are nearly equal, files with expected results, NumPy's files and measurements of audio | MIT | 🟢 | - | ⚠️ | Works with a stand-in for Jacket's test module, which it needs. |
| [uniform](libs/uniform/) | Regular expressions in linear time, from rluba/uniform, a port of RE2 | MIT | 🟢 | - | ✅ | Its answers are RE2's. |

### Ports to Jai

| Library | What it is | License | Status | Notes | Official | Notes on Official |
|---|---|---|:---:|---|:---:|---|
| [staffpad-timestretch](ports/staffpad-timestretch/) | StaffPad's time stretching and pitch shifting, from Audacity | **GPL-2.0 or later** | 🟢 | GPL, unlike the rest: see [Licenses](#licenses). | ✅ | Its output is Audacity's, bit for bit, if Audacity's code uses the same math functions. The package doesn't compile there. |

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

### New build (build_new.jai)

Beside `build.jai` is `build_new.jai`, a build that **never starts a compiler**: it does all of its compiling inside the one compiler run that is already going. That is what lets it work the same on the official compiler, which has no `-interp` and no `jacket test`. It is still being brought up to everything `build.jai` does, and it runs one library at a time.

```sh
jaic jai-libs/build_new.jai - list                 # or: jai  jai-libs/build_new.jai - list
jaic jai-libs/build_new.jai - libs zstd            # get the compiled part of zstd
jaic jai-libs/build_new.jai - imports zstd         # check its imports without writing
jaic jai-libs/build_new.jai - examples dsp         # build the examples, run the ones that need no arguments
jaic jai-libs/build_new.jai - test zstd            # run its tests, one at a time
```

It does the same `list`, `libs`, `examples` and `test` as `build.jai`, plus `imports`, `shared` (a shared library for `#run`, Linux) and `rejections`. The two builds differ in how they run: `build.jai` starts a child compiler for each thing, while `build_new.jai` compiles each inside its own run, and builds a library from source in a temporary copy that it swaps into your checkout only when the archive is verified. `build_new/README.md` has the full list of commands and what isn't done yet.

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

Every version of a library is a [release](https://github.com/PowerUser64/jai-libs/releases), named `<library>-<version>`. Choose the file for your platform:

| Platform | File |
|---|---|
| `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` | `<library>-<platform>.tar.gz` |
| `windows-x64` | `<library>-windows-x64.zip` |
| All, if nothing is compiled | `<library>-any.tar.gz` or `.zip` |

Unpack it into a folder, with the packages that it needs, and give that folder to `-import_dir`. [index.json](https://github.com/PowerUser64/jai-libs/releases/latest/download/index.json) lists every library and version, with addresses, SHA-256 and licenses, and what each needs: `needs`, and on Windows also `windows_needs`.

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
