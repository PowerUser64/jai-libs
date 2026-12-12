# sherpa-onnx

Jai bindings for [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) 2.0.3, for speech on your own computer, without a network: speech recognition of files and live audio, text to speech, finding speech in audio, spotting keywords, and telling speakers apart. You give it samples and get text or samples back. It reads and writes WAV files, and has no code for audio devices: [miniaudio](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/miniaudio) is for those.

Everything is linked statically, ONNX Runtime 1.28.2 too, so programs have about 37 MB on Linux. Besides a Jai compiler and its linker, you don't need Python, CMake or a C++ compiler. On Windows, you also need [the onnxruntime package](#onnx-runtime-on-windows).

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | Apache-2.0, with parts under others; models have their own: [details](#license) |
| **At run time** | Linux: the C library, 2.34 or newer. macOS and Windows: parts of the system, and Visual C++'s runtime DLLs on Windows |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

From an empty folder to a transcribed file, on Linux x64. You need `curl`, `tar`, `bzip2`, `sha256sum`, and a Jai compiler that can link a program. `jai` is the official one. With Jacket, write `jaic`.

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

On another platform, take its file from [the release](https://github.com/PowerUser64/jai-libs/releases/tag/sherpa-onnx-2.0.3-8) instead, as a package is for one platform. Windows also needs [the onnxruntime package](#onnx-runtime-on-windows).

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

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs sherpa-onnx` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=sherpa-onnx&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `sherpa-onnx/`, or put `sherpa-onnx/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name sherpa-onnx --module bindings/sherpa-onnx --min-release-age 0`, then `jaic modules/sherpa-onnx/build.jai -interp -- libs sherpa-onnx`. Then `jacket run`, or compile with `-import_dir modules/sherpa-onnx/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

### ONNX Runtime on Windows

On Linux and macOS, this library has its own ONNX Runtime, hidden, so a program can use another one too. **On Windows it uses the one of the [onnxruntime binding](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/onnxruntime),** because two can't be in one program there:

| What | Details |
|---|---|
| Where it has to be | `onnxruntime/` beside `sherpa-onnx/`. With a package, get the [onnxruntime package](https://github.com/PowerUser64/jai-libs/releases?q=onnxruntime&expanded=true) too, about 840 MB. The other two ways in the table above get it by themselves. If it's missing, compiling stops and says how to get it |
| Which version | ONNX Runtime 1.28 or a later 1.x. With an older one, sherpa-onnx can't start |
| Visual Studio | 2022 or newer, and the Windows SDK |
| If your program uses both bindings | They share it. Its messages go to the logger of whichever started it first |

### With the official Jai compiler

The steps of the quick start are all it takes, with package 2.0.3-6 or later: earlier ones don't compile or link with it. These steps are tested with Jacket in its place.

On Linux x64, transcribing a file, streaming and finding speech work, with int8 models. Keywords, speaker identification and text to speech compile and link, and are untested. So are **models in 32-bit floats, which the code here prefers** and packages up to 2.0.3-8 don't. Windows, macOS and ARM64 are untested with it.

## Models

A model is a folder of files, or a single file, that you download. Upstream has [a list of them](https://k2-fsa.github.io/sherpa/onnx/). Unpack a `.tar.bz2` with `tar`, and give the folder to one of the calls under [Configs](#configs).

In a clone of jai-libs, a tool gets small ones for the examples and tests, into `bindings/sherpa-onnx/models/`. From `bindings/sherpa-onnx`:

```sh
jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model offline
```

The names are `offline` and `online` for recognition, `whisper`, `keywords`, `vad`, `speaker`, `voice` and `tts`, or `all` (460 MB). [MODELS.md](MODELS.md) says what each is.

**Each model has a license of its own, and so has what it was trained on.** Read [the list of licenses](MODELS.md#licenses) before you use or distribute one: the data behind `keywords` is for non-commercial research and education, and the license of the lexicon in `tts` isn't stated, and is very probably the GPL's.

## API

[module.jai](module.jai) and [config.jai](config.jai) document each of these. Audio is mono `float32` from -1 to 1, at any rate from 1000 Hz to 1 MHz. Recognizers resample for you.

### Configs

A config is a plain struct with the same members as upstream's, so upstream's documentation applies. Fill one yourself, or let these read a model's folder and then change what you like:

| Call | Finds |
|---|---|
| `offline_config_from_folder(folder, prefer_int8 = false)` | Transducer, Whisper, Moonshine, Canary, SenseVoice, Paraformer and other single-file models, by the names of files and folders |
| `online_config_from_folder(folder, prefer_int8 = false)` | Transducer, Paraformer, CTC |
| `keyword_config_from_folder(folder, prefer_int8 = false)` | As online, and `keywords.txt` |
| `tts_config_from_folder(folder, prefer_int8 = false)` | VITS and Piper, Kokoro, Kitten, Supertonic, Pocket, with rule FSTs |
| `vad_config_from_file(path)` | Silero or TEN VAD |

**Only these kinds are tested with real models:** zipformer transducers (offline, streaming and keywords), Whisper (`tiny.en`), Silero VAD, NeMo's SpeakerNet, and Piper voices with one speaker. For every other kind, TEN VAD among them, the tests only check that the right files are picked. Choosing among the speakers of a voice is untested.

### Int8 models

Many folders have each model twice: in 32-bit floats, and in 8-bit integers (`.int8.onnx`), which are smaller and faster. The calls above take the floats if both are there, and the int8 one with `prefer_int8 = true`. **Packages up to 2.0.3-8 take the int8 one.**

- **An int8 model can lose words on some computers.** With one streaming model, the same clip gave three different texts on different machines, once without its first three words. The floats gave upstream's text on every machine that they were tried on.
- **Clips that are decoded together affect each other** with an int8 model: with `decode(recognizer, streams)`, a clip lost its first three words because of another. With floats, each gave what it gives alone.

[MODELS.md](MODELS.md#int8-or-32-bit-floats) says what's known about the cause, and what the floats cost.

### Recognition

| Call | What it does |
|---|---|
| `open_recognizer(config)` | Gives an `Offline_Recognizer` or an `Online_Recognizer`, by the config |
| `transcribe(recognizer, wave)` or `(recognizer, samples, rate)` | Offline, in one call |
| `create_stream(recognizer, hotwords = ...)`, `accept_waveform(*stream, ...)`, `decode`, `stream_result`, `free_result` | Offline, with tokens, timestamps and language. A stream takes one clip. `decode` also takes several streams |
| `transcribe_streaming(recognizer, samples, rate, *user, on_text)` | Online. Calls `on_text(user, text, is_final)` as the text changes |
| `accept_silence`, `accept_waveform`, `is_ready`, `decode_ready`, `stream_result`, `is_endpoint`, `reset`, `input_finished` | Online, step by step, for live audio |

**For live audio, begin with `accept_silence` and end with `input_finished`,** which adds silence of its own. Streaming models can lose the first and last words otherwise.

### Text to speech

| Call | What it does |
|---|---|
| `open_tts`, `generate(tts, text, options)` | Speech as a `Sherpa_Audio`. The options are a `Tts_Options` |
| `generate(tts, text, *user, on_chunk, options)` | Also hands over the audio as it's made. `on_chunk` returns false to stop |
| `sample_rate(tts)`, `num_speakers(tts)` | |

- **Piper voices need a lexicon** beside the model, as this version of sherpa-onnx doesn't use espeak-ng for them. Words that aren't in it are left out, with a line on stderr. A small one of your own works too, such as [the tests' one](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/sherpa-onnx/tests/lexicon.txt) of 17 words.
- **The same text sounds a little different each time.** `noise_scale` and `noise_scale_w` set by how much, where 0 means the default. For the same speech every time, set both to `1.0e-20`.

### Voice activity, keywords, speakers

| Call | What it does |
|---|---|
| `open_vad`, `find_speech(vad, samples)`, `free_segments` | All the speech in some audio, in one call |
| `accept_waveform(vad, samples)`, `next_segment`, `free_segment`, `is_speech`, `flush`, `reset` | The same, for live audio |
| `open_keyword_spotter`, `spot_keywords(spotter, samples, rate, *user, on_keyword)` | Calls back for each keyword |
| `create_stream(spotter, keywords = ...)`, `is_ready`, `decode`, `stream_result`, `free_result`, `reset` | The same, step by step |
| `open_speaker_embedding_extractor`, `compute_embedding`, `dimension` | A vector that describes a voice |
| `open_speaker_manager`, `add_speaker`, `remove_speaker`, `has_speaker`, `all_speakers`, `search_speaker`, `best_speakers`, `verify_speaker` | Enrolls voices and finds them again |

- **Keywords are written as the model's tokens,** one keyword on each line: `▁LOVE LY ▁CHI L D @LOVELY_CHILD`. Upstream's `sherpa-onnx-cli text2token` makes them from text. Keywords and hotwords that the model has no tokens for are skipped, with a line on stderr and no error.
- **A keyword's `timestamps` aren't times in your audio.** They count from the last `reset` or the stream's start, and count silence that was added. `spot_keywords` resets after each keyword and begins with half a second of silence, and sherpa-onnx resets by itself after 1.5 seconds of silence, without saying so. For live audio, take the time at which the keyword is reported.

### Audio

| Call | What it does |
|---|---|
| `read_wave(path)`, `read_wave_from_memory(bytes)` | The first channel of a WAV file, as a `Sherpa_Wave` |
| `write_wave(path, samples, rate)`, `write_wave_to_memory(samples, rate)` | 16-bit PCM |
| `read_wave_channels(path)`, `write_wave_channels(path, channels, rate)` | Several channels |
| `open_resampler(from, to)`, `resample(r, samples, flush = false)` | Another sample rate |
| `sherpa_version()`, `sherpa_onnxruntime_version()`, `sherpa_git_sha1()` | |

## Good to know

- **Errors** are the last result, a text that's empty if all went well. A missing file is named, with the member of the config that names it.
- **Closing:** `close(*x)` is safe after a failed open, and twice. Close streams before their recognizer. A closed or empty value gives an error, or an assertion in calls that can't return one, such as `is_ready` and `reset`.
- **Memory:** results come from `context.allocator`, so `,, temp` works on any call. sherpa-onnx's own state comes from C++'s `new` and from `malloc`.

| You got | Free it with |
|---|---|
| A `string` or `[] float32`: `transcribe`, `resample`, `compute_embedding`, `search_speaker`, `write_wave_to_memory` | `free`, `array_free` |
| `all_speakers`, `best_speakers` | `array_free`, which frees their text too |
| `Offline_Result`, `Online_Result`, `Keyword_Result` | `free_result(*r)` |
| `Speech_Segment`, or the list from `find_speech` | `free_segment(*s)`, `free_segments(*list)` |
| Anything from `open_*`, `create_stream`, `read_wave*` and `generate` | `close(*x)`. Its `samples` are good until then |
| Errors, and the strings in a config from `*_config_from_folder` | Nothing. They're temporary, so open what you want to open before the next `reset_temporary_storage` |

- **Messages:** sherpa-onnx writes its own to stderr, with paths of the machine that built it, and they can't be turned elsewhere.

## Limits

**Some mistakes end your program,** because sherpa-onnx calls `exit` or throws a C++ exception. What this binding can see beforehand is an error instead: a sample rate out of range, a clip shorter than `OFFLINE_MIN_SECONDS`, a second clip on an offline stream, an unknown `decoding_method`, a rate other than 16000 for Silero, and a bad `buffer_seconds`. These remain:

- a real model file in the wrong member, such as an encoder given as a decoder, or a transducer given as Whisper;
- a `feature_dim` that the model doesn't take, which fails at the first decode;
- a positive `window_size` that the VAD model doesn't take.

| What | State |
|---|---|
| Punctuation, audio tagging, diarization, denoising, source separation, language identification, forced alignment, diacritization | Only in [the raw C API](#the-raw-c-api) |
| Text to keyword tokens | Not in sherpa-onnx's C API |
| macOS, offline recognition with a model in 32-bit floats | Untested. The int8 one is tested |
| Linux with a C library older than 2.34 | Not expected to work. 2.35 and 2.44 are tested |

## Examples

Run them from this folder. `hello` needs no model: `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`. The others say at their top which files they take, with the [models](#models) that the tool gets.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | The versions, and a tone written to a WAV file and read again |
| [transcribe_file](examples/transcribe_file.jai) | A WAV file to text |
| [streaming](examples/streaming.jai) | Text that changes as the audio arrives |
| [vad](examples/vad.jai) | Finds the speech in a file and transcribes each piece |
| [keywords](examples/keywords.jai) | Spots keywords in a file |
| [speaker_id](examples/speaker_id.jai) | Enrolls voices, then says who is speaking |
| [tts](examples/tts.jai) | Text to a WAV file |

## The raw C API

It's in `Sherpa_C`, without the `SherpaOnnx` in front of its names, such as `Sherpa_C.CreateOfflineRecognizer`. `#import "sherpa-onnx/c"` is the same module. `x.handle` passes straight to it, and `to_c(config)` converts the configs.

## Using it at compile time

On Linux, `#run` can call this module, as in `VERSION :: #run sherpa_version();`, and the program still links everything statically. It needs a shared library of 37 MB, which packages don't have. In a clone, with [Zig](https://ziglang.org), `jaic tools/make_shared.jai -interp` in `bindings/sherpa-onnx` makes it. Without it, such a call is a compile error: a library of the system's is never loaded instead. `generate` with `on_chunk` doesn't work in `#run`.

## Testing

The tests pass in CI on Linux and Windows with real models: recognition, streaming, Whisper, hotwords, keywords, voice activity, speakers and text to speech. On macOS they passed with the int8 model for offline recognition, and haven't run since the 32-bit floats became the default. CI runs only the example `hello` and compiles the others, which are tried by hand on Linux x64, with int8 models where there's a choice. [MAINTAINING.md](MAINTAINING.md) says how to run the tests and how the library is built. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

sherpa-onnx is under the Apache License 2.0, and ONNX Runtime under the MIT License. The compiled library also has third-party parts under their own licenses, such as Eigen under the MPL 2.0, and on Linux libstdc++ and libgcc, under the GPL with the GCC Runtime Library Exception. **A program that you distribute must come with the texts** in [vendor/licenses](vendor/licenses), and on Windows also with the onnxruntime package's. Models have licenses of their own: see [MODELS.md](MODELS.md). The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).

The third-party parts are: Kaldi and OpenFst parts (Apache-2.0), KissFFT (BSD-3-Clause), Darts-clone and fastcluster (BSD-2-Clause), utf8proc (MIT), code from whisper.cpp and code based on Supertonic's (MIT) and on CATT's tokenizer (Apache-2.0), Eigen 5.0.1 (MPL-2.0), nlohmann/json (MIT), and what onnxruntime contains. On macOS they have a file buffer from libc++ (MIT or the University of Illinois license). Two parts of libstdc++ and libgcc have terms of their own, with a permission to link them: libstdc++'s name demangler, under the GPL 2 or later (`libstdc++-more-notices.txt`), and on linux-arm64 arithmetic for 128-bit floating point numbers in libgcc, under the LGPL 2.1 or later (`libgcc-soft-fp.txt`, `LGPL-2.1.txt`). Packages up to 2.0.3-7 don't have these notices. `onnxruntime-dependencies-more-notices.txt` has notices inside RE2, nlohmann/json and others. The MPL also asks you to tell recipients where Eigen's source is: https://gitlab.com/libeigen/eigen/-/archive/5.0.1/eigen-5.0.1.tar.gz. The one inside ONNX Runtime 1.28.2, as its `cmake/deps.txt` pins it, is https://github.com/eigen-mirror/eigen/archive/1d8b82b0740839c0de7f1242a3585e3390ff5f33/eigen-1d8b82b0740839c0de7f1242a3585e3390ff5f33.zip, and the changed copy of Eigen's thread pool is in `include/onnxruntime/core/platform/` of https://github.com/microsoft/onnxruntime/tree/v1.28.2.
