# whisper

Jai bindings for [whisper.cpp](https://github.com/ggml-org/whisper.cpp) 1.9.6: speech to text with OpenAI's Whisper models, without a network. Give it a model and audio, and get text in timed pieces. It can also detect the language and translate into English. It runs on the CPU only.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT, and on Linux GPL-3.0 with the GCC Runtime Library Exception for the C++ runtime: [details](#license) |
| **At run time** | A model file. On Linux the C library (glibc 2.32 or later), on macOS the system's libc++, on Windows the Visual C++ runtime |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai,no_run
#import "Basic";
#import "ggml";
#import "whisper";

main :: () {
    whisper, error := open_whisper("models/ggml-tiny.en.bin");
    defer close(*whisper);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    // Your audio: 16 kHz, mono, from -1 to 1. Here, five seconds of silence.
    samples := NewArray(16000 * 5, float32);

    transcript:, error = transcribe(*whisper, samples, .{threads = 4});
    defer free_transcript(*transcript);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    for transcript.segments print("[% --> % ms]%\n", it.start_ms, it.end_ms, it.text);
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

**A model:** [ggml-tiny.en.bin](https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.en.bin) (75 MB, English only) is the smallest, and [others](https://huggingface.co/ggerganov/whisper.cpp) are better and slower. Put it into `models/`. In a clone of this repository, `jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model` from this folder gets it, and a recording to try.

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs whisper` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=whisper&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `whisper/`, or put `whisper/` into `modules/` beside your program. It needs [ggml](https://github.com/PowerUser64/jai-libs/releases?q=ggml&expanded=true) beside it |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name whisper --module bindings/whisper --min-release-age 0`, then `jaic modules/whisper/build.jai -interp -- libs whisper`. Then `jacket run`, or compile with `-import_dir modules/whisper/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these.

| Call | What it does |
|---|---|
| `open_whisper(path, options)`, `open_whisper(bytes, options)`, `close` | Loads a model, a `ggml-*.bin` |
| `transcribe(*whisper, samples, options)`, `free_transcript(*transcript)` | Gives a `Transcript`: the `language`, and `segments` with `start_ms`, `end_ms`, `text` and `tokens` |
| `transcribe(*whisper, samples, options, user, on_progress, on_segment, should_abort)` | The same, and calls you back on the way |
| `tokenize(whisper, text)`, `token_text(whisper, id)`, `end_of_text_token`, `first_timestamp_token` | The model's tokens |
| `whisper_language_id(code)`, `whisper_language_code(id)`, `whisper_language_name(id)`, `whisper_language_count()` | Languages |
| `whisper_version()` | `"1.9.6"` |

`Transcribe_Options` has whisper.cpp's defaults:

| For | Fields |
|---|---|
| Language | `language` (`"auto"` detects it), `translate` |
| Quality and speed | `strategy` (`.GREEDY` or `.BEAM_SEARCH`), `beam_size`, `best_of`, `threads`, the temperature and when to raise it |
| Times, and the length of segments | `timestamps`, `token_timestamps`, `max_segment_length`, `split_on_word`, `single_segment` |
| A part of the audio | `offset_ms`, `duration_ms` |
| Context | `initial_prompt`, `no_context`, `suppress_blank`, `suppress_non_speech` |

## Good to know

- **Audio** must have 16 kHz and one channel. [soxr](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/soxr) converts other rates.
- **Damaged models:** whisper.cpp takes any file that begins like a model, even one without weights. So only a file of another kind fails to open.
- **`should_abort`** is also called from ggml's threads, from several at once. Only read a flag in it. Stopping makes the call fail with `.ABORTED`. `on_progress` and `on_segment` run on your thread.
- **Threads:** one `Whisper` can transcribe on several threads at once.
- **Errors** are a `Whisper_Error`, with a `kind` to branch on. `error_text(error)` gives one line.
- **Memory:** a transcript comes from `context.allocator`. The model comes from `malloc`, and `close` frees it. `token_text` is good until then. Closing and freeing twice are safe.
- **Logging** is ggml's, to stderr. `set_ggml_log_level(.WARN)` makes it quieter.

## Limits

| Not available | |
|---|---|
| GPUs | Not built |
| `#run` | Compile-time code can't call it |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | What works without a model |
| [transcribe_file](examples/transcribe_file.jai) | A WAV file as text: `.build/transcribe_file models/ggml-tiny.en.bin models/jfk.wav` |

## The raw C API

`C :: #import "whisper/c"` is `whisper.h`, with three more calls, `whisper_jai_*`, that take pointers where `whisper.h` passes large structs by value.

## Testing

The tests transcribe a recording and compare text, times and tokens with whisper.cpp's own program. They and the examples pass in CI on all five platforms, with the smallest model. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

A program that you distribute must come with the notices in [vendor/licenses/](vendor/licenses/). The models are OpenAI's, under the MIT License, converted by whisper.cpp's authors, and aren't part of this.

| Part | License | File |
|---|---|---|
| whisper.cpp, by the ggml authors | MIT | `LICENSE-whisper.cpp` |
| ggml | MIT | `LICENSE-ggml`, `NOTICE-ggml.txt` |
| On Linux: libstdc++ and libgcc | GPL-3.0 with the GCC Runtime Library Exception | `libstdc++-COPYING3`, `libstdc++-COPYING.RUNTIME` |
| On Linux: older parts of those | Their own notices | `libstdc++-more-notices.txt` |
| On Linux: libstdc++'s name demangler | GPL-2.0-or-later, with a permission to link it | `libstdc++-more-notices.txt` |
| On ARM64 Linux: arithmetic for 128-bit floats in libgcc | LGPL-2.1-or-later, with a permission to link it | `libgcc-soft-fp.txt`, `LGPL-2.1.txt` |

**Packages up to 1.9.6 don't have** `libstdc++-more-notices.txt`, `libgcc-soft-fp.txt` and `LGPL-2.1.txt`.

The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
