# whisper for Jai

Bindings for [whisper.cpp](https://github.com/ggml-org/whisper.cpp) 1.9.6: speech recognition with OpenAI's Whisper models. Open a model file, hand it 16 kHz mono audio as `float32` samples, and get timed segments of text with their tokens and probabilities; it can also detect the language, translate into English, report progress and stop early. It runs on the [ggml](../ggml/) binding, which it shares with [llama](../llama/). CPU only for now. Linked statically.

## Quick start

The archives aren't in git. Download them once, from the repository root (this also gets ggml's), then a model, from this folder:

```sh
jaic build.jai -interp -- libs whisper                                     # from the repository root
jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model   # ggml-tiny.en.bin (75 MB) and jfk.wav
```

To build the archive instead, from this folder: `jaic tools/build_libs.jai -interp`, which also gets ggml's.

```jai
#import "Basic";
#import "ggml";
#import "whisper";

main :: () {
    whisper, error := open_whisper("models/ggml-tiny.en.bin");
    defer close(*whisper);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    samples: [] float32 = load_your_audio();   // 16 kHz, mono, in [-1, 1]
    transcript:, error = transcribe(*whisper, samples, .{threads = 4});
    defer free_transcript(*transcript);
    for transcript.segments print("[% --> % ms]%\n", it.start_ms, it.end_ms, it.text);
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

`examples/transcribe_file.jai` reads a WAV file and prints what whisper-cli prints; `examples/hello.jai` needs no model.

```sh
jaic examples/transcribe_file.jai -import_dir .. -exe examples/transcribe_file.bin
examples/transcribe_file.bin models/ggml-tiny.en.bin models/jfk.wav
jacket test
```

## Getting it into a project

1. Copy `bindings/whisper/` and `bindings/ggml/` into `modules/` beside your program, with their archives in `lib/`. They need nothing else.
2. Or point at them: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name whisper --module bindings/whisper`, and the same for `ggml`, then `jacket run`.

## What you need

Jacket and a platform linker, as for [ggml](../ggml/README.md#what-you-need): on Linux the C++ runtime is inside the archive and private, on macOS it's the system's libc++, on Windows the Visual C++ runtime DLLs.

## API

| Call | Purpose |
|---|---|
| `open_whisper(path, options)`, `open_whisper(bytes, options)`, `close` | Load a `ggml-*.bin` model, as a `Whisper` (`multilingual`, `model_type`, `vocabulary_size`) |
| `transcribe(*whisper, samples, options)` | A `Transcript`: `segments`, each with `start_ms`, `end_ms`, `text` and `tokens`, and the `language` |
| `transcribe(*whisper, samples, options, user, on_progress, on_segment, should_abort)` | The same, calling back as it goes |
| `free_transcript(*transcript)` | Release a transcript |
| `tokenize(whisper, text)`, `token_text(whisper, id)`, `end_of_text_token`, `first_timestamp_token` | The model's tokens |
| `whisper_language_id(code)`, `whisper_language_code(id)`, `whisper_language_name(id)`, `whisper_language_count()` | The languages |
| `whisper_version()` | `"1.9.6"` |

`Transcribe_Options` has whisper.cpp's own defaults (`whisper_full_default_params`) except that nothing is printed: `strategy` (`.GREEDY` or `.BEAM_SEARCH`, with `beam_size` and `best_of`), `threads`, `language` (`"auto"` to detect), `translate`, `timestamps`, `token_timestamps`, `max_segment_length` with `split_on_word`, `single_segment`, `offset_ms`, `duration_ms`, `initial_prompt`, `no_context`, the temperature and its fallback thresholds, `suppress_blank`, `suppress_non_speech`. Times are milliseconds, at whisper.cpp's 10 ms resolution.

**Callbacks.** `on_progress(user, percent)` and `on_segment(user, segment)` run on your thread, in your context, during the call. `should_abort(user) -> bool` is asked before each encoder run on your thread and also inside ggml's compute, from ggml's worker threads, several at once, each with a fresh context with its own temporary storage: keep it to reading a flag. Stopping fails the call with `.ABORTED`.

**Errors** are `Whisper_Error` values with a `kind` (`.NOT_FOUND`, `.INVALID_MODEL`, `.INVALID_INPUT`, `.ABORTED`, `.FAILED`), whisper.cpp's `code` when it gave one, and a message; `error_text(error)` gives one line. Unknown languages, a language or translation an English-only model can't do, and empty audio are caught before whisper.cpp runs. whisper.cpp itself accepts any file that starts with a model's header, even with no weights after it (it loads it as an empty test model), so only a file with the wrong magic number fails to open.

**Lifetime and threads.** `close(*whisper)` and `free_transcript` are safe twice and on zero values. Every `transcribe` makes a whisper.cpp state of its own, so one `Whisper` can transcribe on several threads at once; the tests do, from two.

**Memory.** whisper.cpp allocates its model and states with `malloc` and `new`; a transcript is a copy in `context.allocator`, so `,, temp` works. `token_text` is borrowed from the model until `close`.

**Logging** is ggml's: `set_ggml_log_level(.WARN)` or `use_ggml_context_logger()` from the ggml binding covers whisper.cpp too.

**The raw C API**: `C :: #import "whisper/c";`, whisper.h plus three calls of this binding (`whisper_jai_*`) that take pointers where whisper.h passes big structs by value.

**Changed after 1.9.6:** `C.ggml_tensor.ggml_backend_buffer` is `C.ggml_backend_buffer`, as in C.

## How it was checked

Against upstream's own `whisper-cli`, built in a scratch folder from the same release with its bundled ggml (identical to ggml 1.0.0) and `GGML_CPU_ALL_VARIANTS`, with the same model, recording and 4 threads ([tests/golden.jai](tests/golden.jai) has its output and the commands):

- greedy (`-bs 1`): both segments' text exactly and their times to the millisecond;
- greedy with every token (`-ojf`): each token's id and text, its probability within 0.002 (the JSON prints six digits, and other CPU variants round differently), and its start and end time;
- beam search (`-bs 5`), one segment per word (`-ml 1 -sow`), and without timestamps (`-nt`), exactly;
- the tokenizer gives the ids in whisper-cli's transcript, and they read back;
- callbacks: progress rises, segments arrive in order with the right text, `should_abort` is asked, and returning true aborts; two threads transcribing at once; a model from memory; bad input and missing files; zero values.

The model tests skip, saying so, without `models/` (or `WHISPER_MODELS`). The recording is whisper.cpp's `samples/jfk.wav`, eleven seconds of John F. Kennedy's 1961 inaugural address, a work of the US government and so in the public domain; it is downloaded, not committed.

## Platforms

| Platform | What has run |
|---|---|
| linux-x64, linux-arm64, macos-arm64, macos-x64, windows-x64 | Tests with the models and examples, run by CI on Jacket 0.45.0, against archives built there (`ggml` workflow, run 48433634308) |
| linux-x64 | Also tests with the models and examples locally, and the combined program with every binding |

## Maintainers

```sh
jaic tools/build_libs.jai -interp     # build lib/<host>/, getting ggml's archive first if it's missing; `-- force` to rebuild
jaic tools/generate.jai -interp       # regenerate c/module.jai from vendor/include; needs llvm-nm
```

whisper.cpp's two library sources and [tools/whisper_jai.cpp](tools/whisper_jai.cpp) are compiled as its CMake would, against ../ggml/vendor/include. On Linux the archive's second member is a copy of ggml's object (see [the ggml README](../ggml/README.md#shared-by-whisper-and-llama)), so rebuild this archive whenever ggml's changes; `tests/linking.jai` fails until you do. Publish after ggml, with `lib: whisper`, `version: 1.9.6`, `mode: release`.

## License

whisper.cpp is MIT ([vendor/licenses/LICENSE-whisper.cpp](vendor/licenses/LICENSE-whisper.cpp)), copyright the ggml authors, and so is ggml, which it runs on. No third-party code is compiled into this archive beyond ggml's (see its README). The tiny.en model is OpenAI's Whisper, MIT, converted by whisper.cpp's authors; it's downloaded, not part of this repository. On Linux the archive also contains libstdc++ and libgcc, under the GPL with the GCC Runtime Library Exception. Their texts, and older notices of Hewlett-Packard and Silicon Graphics in `libstdc++-more-notices.txt`, are in [vendor/licenses/](vendor/licenses/). Two parts of them have terms of their own, with a permission to link them: libstdc++'s name demangler, under the GPL 2 or later (`libstdc++-more-notices.txt`), and on linux-arm64 arithmetic for 128-bit floating point numbers in libgcc, under the LGPL 2.1 or later (`libgcc-soft-fp.txt`, `LGPL-2.1.txt`). Packages up to 1.9.6 don't have these notices.
