# llama

Jai bindings for [llama.cpp](https://github.com/ggml-org/llama.cpp) b12359: run large language models on your own computer, without a network. Load a model, generate text a token at a time, hold a conversation, and compute embeddings. It runs on the CPU only.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT, with the Unicode License for a part, and on Linux GPL-3.0 with the GCC Runtime Library Exception for the C++ runtime: [details](#license) |
| **At run time** | A model file. On Linux the C library (glibc 2.32 or later), on macOS the system's libc++, on Windows the Visual C++ runtime |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai,no_run
#import "Basic";
#import "ggml";
#import "llama";

main :: () {
    model, error := open_llama_model("models/stories15M-q4_0.gguf");
    defer close(*model);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    ctx:, error = open_llama_context(*model, .{context_size = 1024});
    defer close(*ctx);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    sampler := make_sampler(.{temperature = 0.8, top_k = 40, top_p = 0.95, seed = 42});
    defer close(*sampler);
    result:, error = generate(*ctx, *sampler, "Once upon a time", .{max_tokens = 100});
    defer free_generation(*result);
    print("%\n", result.text);
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

**A model** is a `.gguf` file. [stories15M-q4_0.gguf](https://huggingface.co/ggml-org/models-moved/resolve/499bc8821c6b12b4e53c5bffcb21ec206f212d81/tinyllamas/stories15M-q4_0.gguf) (18 MB) is a toy that writes children's stories. Put it into `models/`. In a clone of this repository, `jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model` from this folder gets it.

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs llama` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=llama&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `llama/`, or put `llama/` into `modules/` beside your program. It needs [ggml](https://github.com/PowerUser64/jai-libs/releases?q=ggml&expanded=true) beside it |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name llama --module bindings/llama --min-release-age 0`, then `jaic modules/llama/build.jai -interp -- libs llama`. Then `jacket run`, or compile with `-import_dir modules/llama/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these.

| Call | What it does |
|---|---|
| `open_llama_model(path, options)`, `close` | Loads a model, and reports progress if you like. It has `description`, `vocabulary_size`, `embedding_size`, `training_context`, `parameters` and `size_bytes` |
| `open_llama_context(*model, options)`, `close`, `clear`, `set_threads`, `set_abort` | A context, which holds the text so far |
| `make_sampler(options)`, `make_sampler(steps)`, `close`, `reset`, `sampler_seed` | How the next token is chosen |
| `generate(*ctx, *sampler, prompt, options)`, `free_generation` | Gives the `text`, the `tokens`, and why it stopped. With `user` and `on_token`, it calls you for each token |
| `decode(*ctx, tokens)`, `sample(*sampler, *ctx)` | The same, step by step |
| `apply_chat_template(template, messages, add_assistant, model)`, `model_chat_template`, `llama_chat_templates()` | A conversation as a prompt |
| `embed(*ctx, text, normalize)` | An embedding, from a context with `embeddings = true` |
| `tokenize`, `detokenize`, `token_piece`, `beginning_of_text`, `end_of_text`, `is_end_of_generation` | Tokens |
| `metadata(model, key)`, `llama_version()` | A value of the model's file, and `"1.0.0"` |

| `Llama_Context_Options` | Meaning |
|---|---|
| `context_size` | How many tokens it holds. It's rounded up to a multiple of 256 |
| `threads`, `batch_threads`, `batch_size`, `micro_batch_size` | How it computes |
| `flash_attention`, `kv_type` | Memory against accuracy |
| `embeddings`, `pooling` | For `embed` |

| `Llama_Sampler_Options` | Meaning |
|---|---|
| `temperature` | 0 or less always takes the likeliest token |
| `top_k`, `top_p`, `min_p` | Leave out unlikely ones |
| `repeat_penalty`, `repeat_last`, `frequency_penalty`, `presence_penalty` | Against repetition |
| `seed` | `LLAMA_RANDOM_SEED` for another one each time |

## Good to know

- **`generate` goes on from what the context holds.** So calls one after another continue a text, and `clear(*ctx)` starts a new one.
- **A full context** fails with `.CONTEXT_FULL`. Clear it, or open a larger one.
- **Chat templates** are those that llama.cpp knows, by name or by the model's own text. It doesn't run others, and they fail with `.INVALID_INPUT`. `""` is the model's own.
- **The same seed** can give other text on another processor or compiler, as with llama.cpp itself.
- **Order:** close contexts before their model. A context keeps a pointer to its `Llama_Model`, which must stay where it is. Closing twice is safe.
- **Threads:** use a context from one thread at a time. Several contexts of one model can run on several threads. `on_token` runs on yours, and returning `false` stops. `set_abort(*ctx, *flag)` stops when the flag becomes true.
- **Errors** are a `Llama_Error`, with a `kind` to branch on. `error_text(error)` gives one line.
- **Memory:** what's returned comes from `context.allocator`. llama.cpp keeps its own, and `close` frees it.
- **Logging** is ggml's, to stderr. `set_ggml_log_level(.WARN)` makes it quieter.

## Limits

| Not available | |
|---|---|
| GPUs | Not built |
| Chat templates that llama.cpp doesn't know | It has no Jinja here |
| `#run` | Compile-time code can't call it |

## Examples

Run them from this folder, such as `jaic examples/generate.jai -import_dir .. -exe .build/generate && .build/generate models/stories15M-q4_0.gguf "Once upon a time" 42`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | Chat templates. It needs no model |
| [generate](examples/generate.jai) | Text, printed a token at a time |
| [chat](examples/chat.jai) | A conversation of two turns |
| [embed](examples/embed.jai) | How alike sentences are |

## The raw C API

`C :: #import "llama/c"` is `llama.h`, with a few more calls, `llama_jai_*`, that take pointers where `llama.h` passes large structs by value.

## Testing

The tests compare generated text, token for token, with llama.cpp's own programs, on two small models, and also samplers, embeddings and chat templates. They and the examples pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

A program that you distribute must come with the notices in [vendor/licenses/](vendor/licenses/). Models have licenses of their own.

| Part | License | File |
|---|---|---|
| llama.cpp, by the ggml authors | MIT | `LICENSE-llama.cpp`, `NOTICE-llama.cpp.txt` |
| Its tables from the Unicode Character Database | Unicode License v3 | `Unicode-LICENSE.txt` |
| ggml | MIT | `LICENSE-ggml`, `NOTICE-ggml.txt` |
| On Linux: libstdc++ and libgcc | GPL-3.0 with the GCC Runtime Library Exception | `libstdc++-COPYING3`, `libstdc++-COPYING.RUNTIME` |
| On Linux: older parts of those | Their own notices | `libstdc++-more-notices.txt` |
| On Linux: libstdc++'s name demangler | GPL-2.0-or-later, with a permission to link it | `libstdc++-more-notices.txt` |
| On ARM64 Linux: arithmetic for 128-bit floats in libgcc | LGPL-2.1-or-later, with a permission to link it | `libgcc-soft-fp.txt`, `LGPL-2.1.txt` |

**Packages up to b12359 don't have** `libstdc++-more-notices.txt`, `libgcc-soft-fp.txt`, `Unicode-LICENSE.txt` and `LGPL-2.1.txt`.

The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
