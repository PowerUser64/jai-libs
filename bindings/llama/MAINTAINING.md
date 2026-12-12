# Maintaining llama

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/llama in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/llama). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests. Those with a model are skipped without `models/`, or the folder in `LLAMA_MODELS` | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source, and ggml's if it's missing. `jobs=N` sets how many compilers run at once | As for [ggml](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/ggml/MAINTAINING.md#commands) |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |

## How it's built

177 sources in `src/` and `src/models/`, and `tools/llama_jai.cpp`, are compiled as llama.cpp's CMake would, with ggml's headers. On Linux, the archive also has a copy of ggml's object, for [this reason](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/ggml/MAINTAINING.md#shared-by-whisper-and-llama). So build it again whenever ggml's archive changes: `tests/linking.jai` fails until you do. Publish it after ggml. llama.cpp's `vendor/` folder serves its tools, and isn't built.

## How it was checked

Upstream was built from the same release, with its own ggml and `GGML_CPU_ALL_VARIANTS`. The programs that give the expected values are in `tools/oracle`, and the values in `tests/golden.jai`.

| What | Must be |
|---|---|
| Greedy generation, 64 tokens of stories15M and 32 of stories260K | Token for token what `llama-simple` gives, with one line added that prints IDs |
| Four chains of samplers on fixed numbers, without a model | Token for token what upstream's samplers pick. libstdc++, libc++ and MSVC's library agree |
| A seed on a real model | Repeats itself, and another seed differs. It isn't compared with upstream's, as upstream's own builds differ: see `tests/sampler.jai` |
| Tokens of the prompt | What `llama-tokenize` gives, and back to the same text |
| Embeddings of three sentences | Within 1e-4 of upstream's. `llama-embedding` fails on this model at b12359, so a program calls the library as it would |
| The embedding of a fourth | Within 0.005, as it's on a tie of rounding where upstream's own builds differ |
| Chat templates | Upstream's own cases for its conversation, chatml and gemma, and its invalid template |

Also checked: streaming, stopping from the callback, a full context, the abort flag, loading progress, models with only a vocabulary, and zero values.

The models are Andrej Karpathy's TinyStories models for llama2.c, under the MIT License, from ggml's repository of models. They're downloaded, and not in this repository. `tools/oracle/simple_ids.cpp` is llama.cpp's `examples/simple/simple.cpp`, MIT, with marked changes.
