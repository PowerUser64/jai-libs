# sherpa-onnx for Jai

Bindings for [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) 2.0.3 with onnxruntime 1.28.2 built in (on Windows, the [onnxruntime binding](../onnxruntime/README.md)'s instead: see [ONNX Runtime on Windows](#onnx-runtime-on-windows)): speech recognition (non-streaming and streaming), text to speech, voice activity detection, keyword spotting and speaker identification, all running locally. A typed, Jai-string API sits on top of the C API, and everything is linked statically.

No audio device code is included: you give it samples and it gives you samples. WAV reading and writing are included.

## Quick start

From an empty folder to a transcribed file, on linux-x64. You need `curl`, `tar`, `bzip2`, `sha256sum`, and a Jai compiler that can link a program. `jai` is the official one. With Jacket, write `jaic`.

<!-- official: these blocks are run as they are by .github/official-release/try.sh -->

1. Get the package and check it:

   ```sh
   curl -fLO https://github.com/PowerUser64/jai-libs/releases/download/sherpa-onnx-2.0.3-8/sherpa-onnx-linux-x64.tar.gz
   curl -fLO https://github.com/PowerUser64/jai-libs/releases/download/sherpa-onnx-2.0.3-8/SHA256SUMS
   sha256sum -c --ignore-missing SHA256SUMS
   mkdir -p modules && tar -xzf sherpa-onnx-linux-x64.tar.gz -C modules
   ```

2. Get a model (112 MB, English, with clips to try it on) and check it:

   ```sh
   curl -fLO https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-zipformer-small-en-2023-06-26.tar.bz2
   echo "c8bff1091c26c49731cddbcd60ef18061142ea11523df1b73bf1b14451b9c15e  sherpa-onnx-zipformer-small-en-2023-06-26.tar.bz2" | sha256sum -c
   tar -xjf sherpa-onnx-zipformer-small-en-2023-06-26.tar.bz2
   ```

3. Compile the example and run it:

   ```sh
   cp modules/sherpa-onnx/examples/transcribe_file.jai main.jai
   jai main.jai -import_dir modules -exe transcribe
   ./transcribe sherpa-onnx-zipformer-small-en-2023-06-26 sherpa-onnx-zipformer-small-en-2023-06-26/test_wavs/0.wav
   ```

   It prints `AFTER EARLY NIGHTFALL THE YELLOW LAMPS WOULD LIGHT UP HERE AND THERE THE SQUALID QUARTER OF THE BROTHELS`.

<!-- official: end -->

On another platform, take its file from [the release](https://github.com/PowerUser64/jai-libs/releases/tag/sherpa-onnx-2.0.3-8) instead: a package holds one platform's archive. On Windows the onnxruntime package has to be in `modules` too (see [ONNX Runtime on Windows](#onnx-runtime-on-windows)), and its download is about 840 MB.

The same in your own program:

```jai
#import "Basic";
#import "sherpa-onnx";

main :: () {
    config, error := offline_config_from_folder("sherpa-onnx-zipformer-small-en-2023-06-26");
    assert(!error, error);

    recognizer:, error = open_recognizer(config);
    assert(!error, error);
    defer close(*recognizer);

    wave:, error = read_wave("sherpa-onnx-zipformer-small-en-2023-06-26/test_wavs/0.wav");
    assert(!error, error);
    defer close(*wave);

    text:, error = transcribe(recognizer, wave);
    assert(!error, error);
    defer free(text);
    print("%\n", text);
}
```

## With the official Jai compiler

The steps above are the whole of it. Use 2.0.3-6 or later: earlier packages don't compile or link with it.

**What was tested.** On 2026-12-11, linux-x64, with the official compiler (its report gave no version): this example gave that text, and 50 checks passed, none failed and 10 were skipped for want of a model ([the table](https://github.com/PowerUser64/jai-libs/blob/trunk/docs/OFFICIAL_STATUS.md)). That was with the module as it was at commit 5e15280 (one error message and one comment have changed since) and the archive of 2.0.3-5 with one byte changed, not with the package above. These steps themselves have been run with Jacket 0.45.0 in the compiler's place. Nothing has been run with the official compiler on Windows, macOS or ARM64.

## From a clone of this repository

`tools/` is only in [the repository](https://github.com/PowerUser64/jai-libs), not in a package, and needs Jacket. The archives (74-110 MB) aren't in git, so get yours once, from `bindings/sherpa-onnx`. On Windows this also gets the onnxruntime binding's archive:

```sh
jaic tools/fetch.jai -exe .build/fetch && .build/fetch                                        # the prebuilt archive
jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model offline              # a small model, into models/
```

Then, from your program's folder:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

The program above then opens `path/to/jai-libs/bindings/sherpa-onnx/models/sherpa-onnx-zipformer-small-en-2023-06-26`. `-import_dir` names the folder that contains `sherpa-onnx/`. Without the archive, the compile stops and says how to get it. To build the archive yourself, see [Maintainers](#maintainers): `jaic tools/build_libs.jai -interp` downloads upstream's static release (20-95 MB) and merges it, which takes a minute.

With Jacket's project tool: `jacket dep add <this repository> --name sherpa-onnx --module bindings/sherpa-onnx`, then `jacket run`.

## Run from here

In a clone, from this folder:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && examples/hello.bin     # needs no model
jacket test
```

`jacket test` needs no network. Tests that need a model say so and skip themselves unless you have run `fetch_model all`; the rest always run. Set `SHERPA_ONNX_MODELS` to use a folder other than `models/`. With `JAI_LIBS_REQUIRE_TEST_MODELS` set, as in CI, a missing model is a failure.

## What you need

A Jai compiler and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need CMake, Python, a C++ compiler, onnxruntime or any system package.

Prebuilt targets are `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`. Any other target stops with a clear compile error. Programs come out at about 37 MB on Linux, since onnxruntime is inside them.

What your program ends up depending on:

| Platform | At run time | C++ runtime |
|---|---|---|
| Linux | `libc`, `libm`, and nothing else | Static and private: libstdc++ and its unwinder are inside the archive, and every symbol but the C API is hidden. Programs can also link libraries that use libc++ or their own libstdc++. |
| macOS | system `libc++`, Foundation, CoreFoundation | The system's, which is always present |
| Windows | the Visual C++ runtime DLLs (`/MD`). onnxruntime's objects also ask the linker for `d3d12`, `dxgi`, `dbghelp`, `setupapi` and `pathcch`, all in the Windows SDK | Microsoft's. Use Visual Studio 2022 or newer |

### ONNX Runtime on Windows

On Linux and macOS the archive has its own private onnxruntime, and a program can also link a different one, such as the [onnxruntime binding](../onnxruntime/README.md)'s, without either noticing the other. That needs symbols made local, which `ld -r` and objcopy do on Linux and `ld -r -exported_symbol` on macOS (the onnxruntime binding hides its copy there). COFF archives have no local symbols and MSVC's tools can't hide them, so on Windows two copies in one program would collide, or the linker would quietly take some objects from each.

So on Windows this archive leaves onnxruntime out, and [c/link.jai](c/link.jai) links the onnxruntime binding's archive, `../onnxruntime/lib/windows-x64/onnxruntime.lib`, instead. Every program has exactly one onnxruntime, shared with the onnxruntime binding when it imports that too. What that means:

- **The onnxruntime binding must sit beside this one**, as it does in this repository (`bindings/onnxruntime`). `tools/fetch.jai`, `tools/build_libs.jai` and `build.jai -- libs sherpa-onnx` get its archive too; a missing one is a compile error saying how to get it.
- **Which versions work.** sherpa-onnx's own objects need one symbol from onnxruntime, `OrtGetApiBase` (checked against upstream's 2.0.3 objects: it's the only name they refer to that only onnxruntime defines), and through it ask for version 28 of the C API (`GetApi(28)`, read from the compiled `Ort::GetApi`). onnxruntime keeps older C API versions working in newer releases, so any onnxruntime 1.x from 1.28 on serves sherpa-onnx 2.0.3; an older one returns no API, and sherpa-onnx can't start. A newer sherpa-onnx may ask for a newer version, which the onnxruntime binding must then have. The objects must also agree on the `/MD` runtime, as the onnxruntime binding's `/MD` build does, and link with a Visual Studio at least as new as the newest one that built them.
- `sherpa_onnxruntime_version()` reports the onnxruntime binding's version, and sherpa-onnx's onnxruntime messages go to whichever logger started onnxruntime first.

[tests/linking.jai](tests/linking.jai) checks this on Windows: the archive defines no onnxruntime symbol, the onnxruntime binding's defines `OrtGetApiBase`, and both bindings report the same version. Since no other onnxruntime is linked, every test here that runs a model on Windows runs on the onnxruntime binding's.

On Linux, the workflow builds the archives on Ubuntu 22.04, so they're expected to need glibc 2.34 or newer. They have run on glibc 2.35 and 2.44.

### What has been run

CI runs every test that needs a model, and a missing model is a failure there. Which kinds of model those are is under [Configs](#configs).

| Platform | Status |
|---|---|
| linux-x64, linux-arm64, windows-x64 | All tests pass in CI, with real models: recognition, streaming, Whisper, hotwords, keywords, voice activity, speakers and text to speech (commit a10f4be5, run 48949433168) |
| macos-arm64, macos-x64 | The same tests passed on commit 89c0134e (run 48947589564, which failed on Windows, by what [Int8 models](#int8-models) says). Since then the 32-bit models have become the default, and that hasn't run on a Mac yet. The 32-bit streaming model had, the offline one hadn't |
| The examples | `hello` runs in CI on every platform. The others were run with models on linux-x64, by hand, on 2026-12-11, before that change; CI only builds them |
| linux-x64, the official Jai compiler | On 2026-12-11, with the trial kit in [tests/official/libs/](../../tests/official/libs/README.md): an exact transcription, voice detection, and the tests that need no model or only those two models passed. Streaming, keywords, speaker identification and text to speech compile and link there, and haven't run. It needs an archive that doesn't ask for an executable stack: releases up to 2.0.3-5 do, on linux-x64 |

## API

Every object with C resources has `close(*x)`, which zeroes it and is safe after a failed open and safe to call twice, so `defer close(*x)` works everywhere. Close streams before the recognizer they came from. A zero or closed value gives an error, or an assertion from the few procedures with nowhere to put one (`is_ready`, `reset`, `num_speakers` and their like).

Errors come last and are empty on success, so `if error` reads naturally. A missing file is named, along with the config member that names it.

**Memory.** sherpa-onnx and onnxruntime allocate their own state with C++ `new` and `malloc`, not `context.allocator`, and offer no hook. What this binding hands you comes from `context.allocator`, so `,, temp` works on any call:

| You got | Release it with |
|---|---|
| A `string` or `[] float32`: `transcribe`, `resample`, `compute_embedding`, `search_speaker`, `write_wave_to_memory` | `free`, `array_free` |
| `all_speakers`, `best_speakers`: their text shares the array's allocation | `array_free` |
| `Offline_Result`, `Online_Result`, `Keyword_Result` | `free_result(*r)` |
| `Speech_Segment`, or the list from `find_speech` | `free_segment(*s)`, `free_segments(*list)` |
| Anything from an `open_*`, `create_stream`, `read_wave*`, `generate` | `close(*x)` |
| Error text, and the strings in a `*_config_from_folder` config, which are temporary | Nothing. Open what you're opening before the next `reset_temporary_storage` |

The `free_` procedures and `close` remember the allocator, so they may run under another one. `samples` in a `Sherpa_Wave` or `Sherpa_Audio` is borrowed, and lasts until `close`.

Audio is mono `float32` from -1 to 1, at any sample rate from 1000 Hz to 1 MHz. Recognizers resample for you. Whole numbers, including those in configs, are `int`.

**Logging.** sherpa-onnx writes its own diagnostics to stderr, with paths from the machine that built it, and has no hook to route them. This binding logs nothing itself. It returns errors.

**What can still end your program.** sherpa-onnx calls `exit` or lets a C++ exception escape in some situations it can't report. Those this binding can see coming are errors: a sample rate out of range, a clip under `OFFLINE_MIN_SECONDS`, a second clip on an offline stream, an unknown `decoding_method`, a Silero rate other than 16000, a bad `buffer_seconds`. These remain, because they depend on what's inside the model:

- a real model file in the wrong member, such as an encoder given as a decoder, or a transducer given as Whisper;
- a `feature_dim` the model doesn't take, which fails at the first decode;
- a positive `window_size` the VAD model doesn't take.

### Configs

Each config is a plain struct mirroring upstream's, with the same member names and `string`s in place of C strings, so upstream's documentation applies. Fill one by hand, or let these read a model folder and then change what you like:

| Call | Finds |
|---|---|
| `offline_config_from_folder(folder, prefer_int8 = false)` | Transducer, Whisper, Moonshine, Canary, SenseVoice, Paraformer and other single-file models, by file and folder name |
| `online_config_from_folder(folder, prefer_int8 = false)` | Transducer, Paraformer, CTC |
| `keyword_config_from_folder(folder, prefer_int8 = false)` | As online, plus `keywords.txt` |
| `tts_config_from_folder(folder, prefer_int8 = false)` | VITS and Piper, Kokoro, Kitten, Supertonic, Pocket, with rule FSTs |
| `vad_config_from_file(path)` | Silero or TEN VAD |

**Which kinds have been run:** zipformer transducers (offline, streaming and keywords), Whisper (`tiny.en`), Silero VAD, NeMo's SpeakerNet and Piper voices. The tests run these with real models. Every other kind that the table names, TEN VAD among them, is only checked for picking the right files, not for running them. The same goes for choosing among a model's speakers: both Piper voices tried here have one.

### Int8 models

Many model folders have each model twice: in 32-bit floats, and quantized to 8-bit integers (`.int8.onnx`). The `*_config_from_folder` calls take the floats when both are there, the int8 one with `prefer_int8 = true`, and whichever there is when there's only one. Packages up to 2.0.3-8 take the int8 one: see [CHANGELOG.md](CHANGELOG.md).

**What an int8 model hears can depend on the computer.** With the streaming model in `fetch_model online` and one test clip, GitHub's machines gave three different texts: what the 32-bit model gives, one with another last word (which the model mishears anyway), and, on one Windows machine, one without its first three words. The 32-bit model gave upstream's text in every run that had it, also on that Windows machine. It wasn't there yet in the run with the other last word. The offline int8 model gave the right text everywhere it was tried.

The likely cause is the processor, though we haven't shown it. [ONNX Runtime's documentation](https://onnxruntime.ai/docs/performance/model-optimizations/quantization.html#data-type-selection) says of x64 processors without VNNI instructions that the instruction it uses for 8-bit models "might suffer from saturation issues", that this is generally "not a big issue for the final result", but that "if you do encounter a large accuracy drop, it may be caused by saturation", and that "There is no such issue on other CPU architectures (x64 with VNNI and Arm®)".

**Clips decoded together affect each other** with an int8 model, probably because they share the range that the numbers are scaled by. With `decode(recognizer, streams)`, the streaming model lost the first three words of one clip when another was decoded with it. With 32-bit floats, each gave what it gives alone.

**What the floats cost:** about 1.3 times the processor time for the offline model in `fetch_model offline`, and 1.4 times for the streaming one, with one thread on a Ryzen AI Max+ 395, which has VNNI. Both are far faster than real time there: 0.012 and 0.032 seconds for a second of speech. The files are about 3.4 times and twice as large.

### Recognition

| Call | Purpose |
|---|---|
| `open_recognizer(config)` | Takes either config, giving an `Offline_Recognizer` or `Online_Recognizer` |
| `transcribe(recognizer, wave)` or `(recognizer, samples, rate)` | Offline, in one call |
| `create_stream(recognizer, hotwords = ...)`, `accept_waveform(*stream, ...)`, `decode`, `stream_result`, `free_result` | Offline, with tokens, timestamps and language. A stream takes one clip, and so takes a pointer. `decode` also takes a `[] Offline_Stream` as a batch |
| `transcribe_streaming(recognizer, samples, rate, *user, on_text)` | Online, calling `on_text(user, text, is_final)` as the text changes |
| `accept_silence`, `accept_waveform`, `is_ready`, `decode_ready`, `stream_result`, `is_endpoint`, `reset`, `input_finished` | Online, by hand, for live audio |

For live audio, lead with `accept_silence` and end with `input_finished`, which adds silence of its own: streaming models can lose the first and last words otherwise. The same goes for upstream's own programs, which pad by the same amounts.

See [Int8 models](#int8-models) before you decode several streams at once with one.

### Text to speech, voice activity, keywords, speakers

| Call | Purpose |
|---|---|
| `open_tts`, `generate(tts, text, options)` | Speech as a `Sherpa_Audio`, which you `close`. Options are a `Tts_Options` |
| `generate(tts, text, *user, on_chunk, options)` | Also hands over audio as it is made; `on_chunk` returns false to stop |
| `sample_rate(tts)`, `num_speakers(tts)` | |
| `open_vad`, `find_speech(vad, samples)`, `free_segments` | All speech segments in some audio, in one call |
| `accept_waveform(vad, samples)`, `next_segment`, `free_segment`, `is_speech`, `flush`, `reset` | The same, for live audio |
| `open_keyword_spotter`, `spot_keywords(spotter, samples, rate, *user, on_keyword)` | Calls back for each keyword found |
| `create_stream(spotter, keywords = ...)`, `is_ready`, `decode`, `stream_result`, `free_result`, `reset` | The same, by hand |
| `open_speaker_embedding_extractor`, `compute_embedding`, `dimension` | A vector describing a voice |
| `open_speaker_manager`, `add_speaker`, `remove_speaker`, `has_speaker`, `all_speakers`, `search_speaker`, `best_speakers`, `verify_speaker` | Enrolling voices and looking them up |

**A keyword's `timestamps` aren't times in your audio.** They count from the last `reset`, or the stream's start, and silence you added counts. `spot_keywords` resets after each keyword and begins with half a second of silence, and sherpa-onnx resets by itself after 1.5 seconds of silence without saying so. For live audio, take the time at which the keyword is reported.

Keywords are written as the model's tokens, not as text, since the C API has no converter: `▁LOVE LY ▁CHI L D @LOVELY_CHILD`, one per line. Upstream's `sherpa-onnx-cli text2token` makes them. Keywords and hotwords that don't encode are skipped with a line on stderr, and aren't an error here, since sherpa-onnx doesn't report them.

Piper voices no longer use espeak-ng in this version of sherpa-onnx, so they need a phoneme lexicon beside the model. `fetch_model tts` includes upstream's, `lexicon-en-us.txt` from its `tts-models` release (see [Models](#models) for its license). Words that aren't in the lexicon are left out, with a line on stderr, so a small one of your own works too: [tests/lexicon.txt](tests/lexicon.txt) has 17 words.

A voice says the same text a little differently each time. `noise_scale` and `noise_scale_w` set by how much, and 0 means the default, as in the C API. For the same speech every time, set both to `1.0e-20`.

### Audio

| Call | Purpose |
|---|---|
| `read_wave(path)`, `read_wave_from_memory(bytes)` | A file's first channel into a `Sherpa_Wave`, which you `close` |
| `write_wave(path, samples, rate)`, `write_wave_to_memory(samples, rate)` | 16-bit PCM |
| `read_wave_channels(path)`, `write_wave_channels(path, channels, rate)` | Several channels |
| `open_resampler(from, to)`, `resample(r, samples, flush = false)` | Changing the sample rate, with a `Sherpa_Resampler` |
| `sherpa_version()`, `sherpa_onnxruntime_version()`, `sherpa_git_sha1()` | |

The raw C API is in `Sherpa_C`, with `SherpaOnnx` stripped from its names, for example `Sherpa_C.CreateOfflineRecognizer`. `x.handle` passes straight to it. (`#import "sherpa-onnx/c"` is the same module, if the import path has this binding.) Punctuation, audio tagging, diarization, denoising, source separation, language identification, forced alignment and diacritization are reachable that way; `to_c(config)` converts the configs above for it.

### Using it at compile time

With a shared build beside the Linux archive, compile-time code can call this module, and the final program still links the archive:

```sh
jaic tools/make_shared.jai -interp     # needs zig; about 37 MB, so it's opt-in and not published
```

```jai
VERSION :: #run sherpa_version();
```

Without one, `#run` calling into sherpa-onnx is a compile error rather than a silent use of some system library. Callbacks from C into `#run` code don't work yet, so `generate` with `on_chunk` can't run there. Nothing has been run this way on macOS or Windows.

## Models

`tools/fetch_model.jai` takes these names, or `all` (about 460 MB). Files are pinned by commit or release and checked by SHA-256.

| Name | Model | Size | License, as its makers state it | Trained on |
|---|---|---|---|---|
| `offline` | zipformer transducer, English, in 32-bit floats and int8 | 123 MB | [Apache-2.0](https://huggingface.co/csukuangfj/sherpa-onnx-zipformer-small-en-2023-06-26) | LibriSpeech, [CC BY 4.0](https://www.openslr.org/12/) |
| `online` | streaming zipformer transducer, English, in 32-bit floats and int8 | 134 MB | [Apache-2.0](https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17) | LibriSpeech, as above |
| `whisper` | OpenAI's Whisper `tiny.en`, int8 | 104 MB | [MIT, "code and model weights"](https://github.com/openai/whisper#license) | Audio ["collected from the internet"](https://github.com/openai/whisper/blob/main/model-card.md) |
| `keywords` | zipformer keyword spotter, English, int8 | 6 MB | Apache-2.0, in `README.md` of [upstream's archive](https://github.com/k2-fsa/sherpa-onnx/releases/tag/kws-models) | GigaSpeech, whose [terms](https://huggingface.co/datasets/speechcolab/gigaspeech) say "Researcher shall use the Database only for non-commercial research and educational purposes" |
| `vad` | Silero VAD v5 | 2 MB | [MIT](https://github.com/snakers4/silero-vad/blob/master/LICENSE) | "Huge corpora" that aren't named |
| `speaker` | NeMo SpeakerNet | 22 MB | [NeMo's](https://catalog.ngc.nvidia.com/orgs/nvidia/teams/nemo/models/speakerverification_speakernet), Apache-2.0 | VoxCeleb 1 and 2, which state a license only [for their metadata](https://www.robots.ox.ac.uk/~vgg/data/voxceleb/vox1.html), CC BY-SA 4.0; MUSAN, [CC BY 4.0](https://www.openslr.org/17/) |
| `voice` | Piper's `en_US-kristin-medium`, without a lexicon | 64 MB | [Public domain](https://brycebeattie.com/files/tts/) | Recordings from LibriVox, public domain |
| `tts` | The same voice with upstream's English lexicon | 70 MB | **The lexicon's isn't stated.** It's made from CMUdict and an "en_list", very probably espeak-ng's, which is GPL version 3 or later: 187 of that file's 190 phrases are in it | |

Upstream publishes whole models only as `.tar.bz2`, which Jai's archive reader can't unpack, so this tool downloads the same models' individual files from Hugging Face and upstream's GitHub releases. Two consequences:

- The keyword spotter's files are on a third-party Hugging Face mirror, because upstream's own needs a login. Their hashes are those of the files in upstream's official archive.
- The Piper voice is the full 64 MB one. The 21 MB quantized one exists only inside a `.tar.bz2`.

For any other model, unpack upstream's `.tar.bz2` with `tar` and point a `*_config_from_folder` call at the folder. See upstream's [model list](https://k2-fsa.github.io/sherpa/onnx/).

## Maintainers

Only needed when upgrading sherpa-onnx or building an archive yourself. Consumers never run these.

```sh
jaic tools/build_libs.jai -interp   # download and merge upstream's static build into lib/<host>/
jaic tools/generate.jai -interp     # regenerate c/module.jai from vendor/include/c-api.h; needs cc and llvm-nm
```

Nothing is compiled from upstream source: k2-fsa publishes static builds, with static onnxruntime, for all five platforms, and building onnxruntime from source would be far slower and more fragile. These scripts are written in Jai and drive these tools:

| Platform | Tools | What happens |
|---|---|---|
| Linux | `tar`, `bzip2`, `cc`, `ld`, `objcopy`, `ar`, `g++` (for finding `libstdc++.a`) | `ld -r` joins what the C API reaches with `libstdc++.a`, `libgcc_eh.a` and `libgcc.a` into one object, then every symbol except the C API is made local. `-z noexecstack` keeps ONNX Runtime's assembly files, which don't say whether they need an executable stack, from making the object ask for one. Pass `force` to rebuild, and see the top of the script for cross-building |
| macOS | `tar`, `libtool` | Upstream's archives merged with `libtool -static` |
| Windows | `tar`, `lib.exe`, from a Visual Studio developer prompt | Upstream's `/MD` archives, all but `onnxruntime.lib`, merged with `lib.exe`; the result is checked to define no onnxruntime symbol, and then the onnxruntime binding's archive is provided |

Upstream built its Linux objects on glibc 2.17, and `tools/compat_glibc.c` supplies `__xstat` and friends, which newer glibc no longer lets you link.

To publish, run the `publish-prebuilts` workflow with `lib: sherpa-onnx`, the version in `jai-libs.toml` and `tools/fetch.jai`, and `mode: release` (the `-N` after sherpa-onnx's own version counts this repository's packagings of it). `mode: build` builds, tests and packs the same way and publishes nothing. That fills in `tools/prebuilts.sha256`, which `tools/fetch.jai` checks against.

## License

sherpa-onnx is Apache-2.0, and onnxruntime is MIT. The archives also contain upstream's third-party dependencies under their own licenses: Kaldi and OpenFst parts (Apache-2.0), KissFFT (BSD-3-Clause), Darts-clone and fastcluster (BSD-2-Clause), utf8proc (MIT), code from whisper.cpp and code based on Supertonic's (MIT) and on CATT's tokenizer (Apache-2.0), Eigen 5.0.1 (MPL-2.0), nlohmann/json (MIT), and what onnxruntime contains. On macOS they have a file buffer from libc++ (MIT or the University of Illinois license). On Linux they contain libstdc++ and libgcc, under the GPL with the GCC Runtime Library Exception. Two parts of them have terms of their own, with a permission to link them: libstdc++'s name demangler, under the GPL 2 or later (`libstdc++-more-notices.txt`), and on linux-arm64 arithmetic for 128-bit floating point numbers in libgcc, under the LGPL 2.1 or later (`libgcc-soft-fp.txt`, `LGPL-2.1.txt`). Packages up to 2.0.3-7 don't have these notices. `onnxruntime-dependencies-more-notices.txt` has notices inside RE2, nlohmann/json and others. The texts are in [vendor/licenses/](vendor/licenses/), and a program you distribute should carry them. The MPL also asks you to tell recipients where Eigen's source is: https://gitlab.com/libeigen/eigen/-/archive/5.0.1/eigen-5.0.1.tar.gz. The one inside ONNX Runtime 1.28.2, as its `cmake/deps.txt` pins it, is https://github.com/eigen-mirror/eigen/archive/1d8b82b0740839c0de7f1242a3585e3390ff5f33/eigen-1d8b82b0740839c0de7f1242a3585e3390ff5f33.zip, and the changed copy of Eigen's thread pool is in `include/onnxruntime/core/platform/` of https://github.com/microsoft/onnxruntime/tree/v1.28.2. Models have licenses of their own.
