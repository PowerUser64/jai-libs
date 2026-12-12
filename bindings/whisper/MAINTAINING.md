# Maintaining whisper

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/whisper in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/whisper). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests. Those with a model are skipped without `models/`, or the folder in `WHISPER_MODELS` | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source, and ggml's if it's missing | As for [ggml](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/ggml/MAINTAINING.md#commands) |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |

## How it's built

whisper.cpp's two library sources and `tools/whisper_jai.cpp` are compiled as its CMake would, with ggml's headers. On Linux, the archive also has a copy of ggml's object, for [this reason](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/ggml/MAINTAINING.md#shared-by-whisper-and-llama). So build it again whenever ggml's archive changes: `tests/linking.jai` fails until you do. Publish it after ggml.

## How it was checked

Upstream's `whisper-cli` was built from the same release, with its own ggml and `GGML_CPU_ALL_VARIANTS`. `tests/golden.jai` has its output and the commands, for the same model, recording and 4 threads.

| What | Must be |
|---|---|
| Greedy (`-bs 1`) | Both segments' text, and their times to the millisecond |
| Greedy, every token (`-ojf`) | Each token's ID, text, start and end, and its probability within 0.002. The program prints six digits, and versions of the CPU code round differently |
| Beam search (`-bs 5`), a word per segment (`-ml 1 -sow`), no times (`-nt`) | The same |
| Tokens | The IDs of whisper-cli's transcript, and back to the same text |

Also checked: callbacks and stopping, two threads at once, a model from memory, bad input, missing files and zero values.

The recording is `samples/jfk.wav` of whisper.cpp, eleven seconds of John F. Kennedy's inaugural address of 1961. It's a work of the US government, so it's in the public domain. It's downloaded, and not in the repository.
