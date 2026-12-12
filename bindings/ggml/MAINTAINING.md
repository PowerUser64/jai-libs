# Maintaining ggml

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/ggml in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/ggml). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive from source, in about 10 minutes. `jobs=N` sets how many compilers run at once (4) | See below |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |

| Platform | What building needs |
|---|---|
| Linux | GCC (`cc`, `c++`), `ld`, `objcopy`, `ar`. On ARM64 also `g++-12` |
| macOS | Xcode Command Line Tools |
| Windows | A Visual Studio prompt, `llvm-objcopy` and `llvm-nm` |

With `JAI_LIBS_CCACHE=1`, compiles go through `ccache`. The top of the script says how to build for another platform. Publish ggml before whisper and llama.

## How it's built

`tools/build_libs.jai` replaces ggml's CMake. It sets the flags that upstream's files would for a static CPU build: `GGML_NATIVE=OFF`, no OpenMP, BLAS, Accelerate, llamafile or KleidiAI, and repacking on.

### The versions of the CPU code

ggml's CPU code is compiled for one set of instructions at a time. Upstream's `GGML_CPU_ALL_VARIANTS` makes a shared library for each, and loads the best. Here they're all in the archive, with their names hidden from each other, and `tools/cpu_dispatch.c` picks one with upstream's own scoring code. So the choice is the one that upstream would make.

| Platform | Versions, by upstream's names |
|---|---|
| linux-x64, macos-x64 | x64, sse42, sandybridge, haswell, skylakex, icelake, zen4, alderlake, sapphirerapids |
| windows-x64 | x64, sse42, sandybridge, haswell, skylakex, icelake, alderlake. Upstream leaves the other two out for MSVC |
| linux-arm64 | armv8.0_1, armv8.2_1 (dotprod), armv8.2_2 (with fp16), armv8.6_1 (with SVE and i8mm) |
| macos-arm64 | apple_m1, apple_m2_m3 |

Left out, for size or because GCC 11 or CI's Xcode can't build them: ivybridge, piledriver, cannonlake, cascadelake, cooperlake, armv8.2_3, armv8.6_2, those of armv9.2, and apple_m4. A machine that would use one of them gets the next one down.

| Platform | How the names are hidden |
|---|---|
| Linux | Each version becomes one object with two global names. Then all of it, with libstdc++, libgcc_eh and libgcc, becomes one object in which only `ggml_*` and `gguf_*` are global |
| macOS | The same, with `ld -r -exported_symbols_list` |
| Windows | COFF can't hide names, so `llvm-objcopy` gives those of each version a prefix, `ggml_jai_<variant>_` |

### GCC's mistake on ARM64

On linux-arm64, `ggml-cpu/arch/arm/repack.cpp` is compiled with `g++-12`. GCC 10 and 11 get `vld1_s8_x4` wrong at any optimization level, so that a llama model with Q8_0 weights gives garbage from the first token. Upstream's own build with GCC 11 does too. The rest stays on GCC 11, as GCC 12's unwinder would raise the glibc that programs need from 2.32 to 2.35. The test `every_cpu_variant_multiplies_quantized_weights` fails on an archive with GCC 11's code.

## Shared by whisper and llama

whisper.cpp 1.9.6 and llama.cpp b12359 both ship ggml 1.0.0, byte for byte. So one archive serves both, and a program with both has one ggml. Their archives hold only their own code, built with the headers in `vendor/include`.

| Platform | How they find ggml |
|---|---|
| macOS, Windows | Their `c/link.jai` links this archive too. The linkers search every archive, in any order |
| Linux | The linker looks only in what comes after, and the order isn't ours to choose. So each of their archives also has a copy of this one's object. The linker takes one copy only. Their `tests/linking.jai` checks that it's the same, byte for byte, so rebuild them when this archive changes |

If they ever need different versions, each archive can get a private ggml, hidden in the way that the CPU versions are.

## Adding GPU backends

They register where the CPU does, and appear in `ggml_devices()`. whisper and llama already pass `use_gpu` and `gpu_layers` on. Adding one means compiling its sources with `GGML_USE_<NAME>` for `ggml-backend-reg.cpp`, and linking its runtime. Metal would need only macOS's frameworks, with `GGML_METAL_EMBED_LIBRARY`. Its results differ slightly from the CPU's, so the tests would need references of its own.

## How it was checked

- **`tests/api.jai`:** the version, devices, the choice of the CPU code (the best score, and the basic one runs everywhere), and matrix products by every version that runs, in F32 and F16, with one thread and three, exactly as Jai's own. Also zero values, a second `close`, an unknown version, and logging.
- **`tests/linking.jai`,** on Linux: the program's stack isn't executable, and it needs no shared libstdc++, libgcc_s or ggml.
- **Beside the others:** one program links this with every other binding in the repository, and runs.
