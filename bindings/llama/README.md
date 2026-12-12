# llama for Jai

Bindings for [llama.cpp](https://github.com/ggml-org/llama.cpp) b12359 (its version 1.0.0): running large language models stored as GGUF. Load a model, tokenize and detokenize, generate text with a chain of samplers (temperature, top-k, top-p, min-p, penalties, a seed) while streaming each token to your procedure, format conversations with chat templates, and compute embeddings, with control over the context (KV cache) size and threads. It runs on the [ggml](../ggml/) binding, which it shares with [whisper](../whisper/). CPU only for now. Linked statically.

## Quick start

The archives aren't in git. Download them once, from the repository root (this also gets ggml's), then a small model, from this folder:

```sh
jaic build.jai -interp -- libs llama                                          # from the repository root
jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model      # stories15M-q4_0.gguf (18 MB), stories260K.gguf
```

To build the archive instead, from this folder: `jaic tools/build_libs.jai -interp`, which also gets ggml's.

```jai
#import "Basic";
#import "ggml";
#import "llama";

main :: () {
    model, error := open_llama_model("models/stories15M-q4_0.gguf");
    defer close(*model);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    ctx:, error = open_llama_context(*model, .{context_size = 1024});
    defer close(*ctx);

    sampler := make_sampler(.{temperature = 0.8, top_k = 40, top_p = 0.95, seed = 42});
    defer close(*sampler);
    result:, error = generate(*ctx, *sampler, "Once upon a time", .{max_tokens = 100});
    defer free_generation(*result);
    print("%\n", result.text);
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Examples: `hello.jai` (chat templates, no model), `generate.jai` (streams tokens; greedy without a seed), `chat.jai` (a two-turn conversation through a chat template, keeping the context between turns), `embed.jai` (cosine similarity of sentences).

```sh
jaic examples/generate.jai -import_dir .. -exe examples/generate.bin
examples/generate.bin models/stories15M-q4_0.gguf "Once upon a time" 42
jacket test
```

## Getting it into a project

1. Copy `bindings/llama/` and `bindings/ggml/` into `modules/` beside your program, with their archives in `lib/`. They need nothing else.
2. Or point at them: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name llama --module bindings/llama`, and the same for `ggml`, then `jacket run`.

## What you need

Jacket and a platform linker, as for [ggml](../ggml/README.md#what-you-need).

## API

| Call | Purpose |
|---|---|
| `open_llama_model(path, options)`, with `on_progress` optionally; `close` | A `Llama_Model`: `description`, `vocabulary_size`, `embedding_size`, `training_context`, `parameters`, `size_bytes` |
| `metadata(model, key)` | A GGUF metadata value, such as `"general.architecture"` |
| `tokenize(model, text, add_special, parse_special)`, `detokenize(model, tokens, ...)`, `token_piece` | Tokens, both ways |
| `beginning_of_text`, `end_of_text`, `is_end_of_generation` | Special tokens |
| `open_llama_context(*model, options)`, `close`, `clear`, `set_threads`, `set_abort` | A `Llama_Context`: its KV cache (`size`, `used`) |
| `make_sampler(options)`, `make_sampler(steps)`, `close`, `reset`, `sampler_seed` | A `Llama_Sampler`: the usual chain from options, or exactly the steps you list |
| `generate(*ctx, *sampler, prompt, options)`, and with `user, on_token` | A `Llama_Generation`: `text`, `tokens`, `prompt_tokens`, why it `stop`ped |
| `decode(*ctx, tokens)`, `sample(*sampler, *ctx)` | The loop, by hand |
| `apply_chat_template(template, messages, add_assistant, model)`, `model_chat_template`, `llama_chat_templates()` | Chat formatting |
| `embed(*ctx, text, normalize)` | A pooled embedding, from a context opened with `embeddings = true` |
| `llama_version()` | `"1.0.0"` |

`Llama_Context_Options`: `context_size` (tokens the KV cache holds; llama.cpp rounds it up to a multiple of 256), `batch_size`, `micro_batch_size`, `threads`, `batch_threads`, `flash_attention`, `kv_type` (the cache's element type, F16 by default), `embeddings`, `pooling`. `Llama_Sampler_Options`: `temperature` (0 or below is greedy), `top_k`, `top_p`, `min_p`, `repeat_penalty` with `repeat_last`, `frequency_penalty`, `presence_penalty`, `seed` (`LLAMA_RANDOM_SEED` for a different one each time). The chain is penalties, top-k, top-p, min-p, temperature, then a seeded random pick.

**Generating** decodes the prompt after what the context already holds and continues from there, so successive calls continue one text (that's how `chat.jai` adds turns); `clear(*ctx)` starts over. The beginning-of-text token is added only when the context is empty. `on_token(user, piece, token) -> bool` runs on your thread, in your context, for each token; return false to stop.

**Chat templates.** llama.cpp doesn't run Jinja here: `llama_chat_apply_template` recognizes a template, by name (`"chatml"`, `"llama3"`, `"gemma"`... `llama_chat_templates()` lists them) or by matching a Jinja text against the ones it knows, and formats the conversation itself. An unknown template fails with `.INVALID_INPUT`. `""` means the model's own.

**Errors** are `Llama_Error` values: `.NOT_FOUND`, `.INVALID_MODEL`, `.INVALID_INPUT`, `.CONTEXT_FULL` (decode found no room: `clear` the context or open a bigger one), `.ABORTED`, `.FAILED`, with llama.cpp's `code` and a message.

**Threads and aborting.** One thread at a time per context; contexts of one model may run on several threads. `set_abort(*ctx, *flag)` stops decoding when the flag becomes true; it's read from ggml's worker threads.

**Lifetime.** `close` on models, contexts and samplers, and `free_generation`, are safe twice and on zero values. Close contexts before their model; a context keeps a pointer to its `Llama_Model`, which must stay in place.

**Memory.** llama.cpp allocates models (memory-mapped by default), contexts and samplers itself; token lists, text, generations and embeddings returned here come from `context.allocator`.

**Logging** is ggml's: `set_ggml_log_level(.WARN)` or `use_ggml_context_logger()` covers llama.cpp too.

**The raw C API**: `C :: #import "llama/c";`, llama.h plus a few `llama_jai_*` calls that take pointers where llama.h passes big structs by value, and one that fills a batch.

**Changed after b12359:** `C.ggml_tensor.ggml_backend_buffer` is `C.ggml_backend_buffer`, as in C. `C.LLAMA_DEFAULT_SEED` is a `u32`, as in C, and was a plain number. Arithmetic with it wraps at 32 bits, so `C.LLAMA_DEFAULT_SEED + 1` is 0: write `(cast(int) C.LLAMA_DEFAULT_SEED) + 1`.

## How it was checked

Against upstream, built in a scratch folder from the same release tarball with its bundled ggml (identical to ggml 1.0.0) and `GGML_CPU_ALL_VARIANTS`, with the default 4 threads ([tests/golden.jai](tests/golden.jai); the two oracle programs are in [tools/oracle](tools/oracle)):

- greedy generation: 64 tokens from stories15M and 32 from stories260K, **token for token** what `llama-simple` gives (its source with one line added to print ids), and the same text;
- sampling on fixed logits, with no model: token for token what upstream's own samplers pick (`tools/oracle/sampler_ids.cpp`), for four chains covering penalties, top-k, top-p, min-p, typical, temperature and a seeded pick. Upstream built with libstdc++ and with libc++ agree, and the Windows archive, built with MSVC's library, and the macOS ones, on Apple's libc++ and libm, pass the same list. What a seed gives on a real model isn't compared with a list, since it depends on the compiler and instruction set in upstream's own builds too (see `tests/sampler.jai`); there, a seed replays, the chain written step by step agrees, and another seed doesn't;
- the prompt's tokens are what `llama-tokenize` gives; tokenizer round trips of plain and Unicode text;
- the mean-pooled, normalized embeddings of three sentences within 1e-4 of upstream's (upstream's `llama-embedding` asserts on this model at b12359, so the oracle calls libllama as it would), and of a fourth within 0.005, since it sits on a rounding tie that upstream's own builds land on either side of (see `tests/golden.jai`); like sentences are closer than unlike ones;
- chat templates: upstream's own cases from `tests/test-chat-template.cpp` (its conversation, chatml and gemma, by Jinja text and by name), and its invalid template;
- streaming, stopping from the callback, a full context, the abort flag, loading progress and stopping it, vocabulary-only loading, zero values.

Model tests skip, saying so, without `models/` (or `LLAMA_MODELS`). The models are Andrej Karpathy's TinyStories llama2.c models, MIT, as GGUF from ggml's model repository; they're downloaded, not committed.

## Platforms

| Platform | What has run |
|---|---|
| linux-x64, linux-arm64, macos-arm64, macos-x64, windows-x64 | Tests with the models and examples, run by CI on Jacket 0.45.0, against archives built there (`ggml` workflow, run 48433634308) |
| linux-x64 | Also tests with the models and examples locally, and the combined program with every binding |

## Maintainers

```sh
jaic tools/build_libs.jai -interp     # build lib/<host>/, getting ggml's archive first if it's missing; `-- force`, `jobs=N`
jaic tools/generate.jai -interp       # regenerate c/module.jai from vendor/include; needs llvm-nm
```

`src/` and `src/models/` (177 sources) and [tools/llama_jai.cpp](tools/llama_jai.cpp) are compiled as llama.cpp's CMake would, against ../ggml/vendor/include. On Linux the archive's second member is a copy of ggml's object, so rebuild it whenever ggml's archive changes; `tests/linking.jai` fails until you do. Publish after ggml, with `lib: llama`, `version: b12359`, `mode: release`.

## License

llama.cpp is MIT ([vendor/licenses/LICENSE-llama.cpp](vendor/licenses/LICENSE-llama.cpp)), copyright the ggml authors, and so is ggml. libllama compiles no third-party code; `unicode-data.cpp` is generated from the Unicode Character Database, under the Unicode License v3 ([vendor/licenses/Unicode-LICENSE.txt](vendor/licenses/Unicode-LICENSE.txt)). It asks that its notice "appear with all copies of the Data Files or Software" or "in associated Documentation". llama.cpp's `vendor/` folder (cpp-httplib, nlohmann/json, miniaudio, stb) serves its tools and isn't built. The oracle program `tools/oracle/simple_ids.cpp` is llama.cpp's `examples/simple/simple.cpp`, MIT, with marked changes. On Linux the archive also contains libstdc++ and libgcc, under the GPL with the GCC Runtime Library Exception. Their texts, and older notices of Hewlett-Packard and Silicon Graphics in `libstdc++-more-notices.txt`, are in [vendor/licenses/](vendor/licenses/). Two parts of them have terms of their own, with a permission to link them: libstdc++'s name demangler, under the GPL 2 or later (`libstdc++-more-notices.txt`), and on linux-arm64 arithmetic for 128-bit floating point numbers in libgcc, under the LGPL 2.1 or later (`libgcc-soft-fp.txt`, `LGPL-2.1.txt`). Packages up to b12359 don't have these notices.
