# ggml for Jai

Bindings for [ggml](https://github.com/ggml-org/ggml) 1.0.0, the tensor library under whisper.cpp and llama.cpp. This binding is first of all the **one ggml that the [whisper](../whisper/) and [llama](../llama/) bindings share**, so that a program can use both; on its own it tells you what ggml runs on, picks the fastest CPU code for the machine, sets up logging for all three, and gives the raw C API for building and computing graphs yourself. CPU backend only for now, designed so GPU backends can be added without changing the API. Linked statically, with ggml's C++ runtime hidden inside the archive on Linux.

## Quick start

The archive isn't in git (about 18 MB on Linux). Download it once, from the repository root; it's checked against `tools/prebuilts.sha256`:

```sh
jaic build.jai -interp -- libs ggml
```

To build it instead, from this folder: `jaic tools/build_libs.jai -interp`, which takes a C/C++ compiler and about 10 minutes.

```jai
#import "Basic";
#import "ggml";

main :: () {
    print("ggml % on the % CPU variant\n", ggml_version(), ggml_cpu_variant());
    for ggml_devices() print("%: %\n", it.name, it.description);
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

`examples/hello.jai` also multiplies two matrices with a ggml graph through the raw API. Run it and the tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && examples/hello.bin
jacket test
```

## Getting it into a project

1. Copy this folder, `bindings/ggml/`, into `modules/` beside your program, with its archive in `lib/`. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name ggml --module bindings/ggml`, then `jacket run`.

## What you need

Jacket and a platform linker. No CMake, no compiler, no ggml package.

| Platform | At run time | C++ runtime |
|---|---|---|
| Linux | `libc` and `libm`, glibc 2.32 or later | Static and private: libstdc++, libgcc_eh and libgcc are inside the archive, and every symbol but ggml's C API is hidden |
| macOS | system `libc++` | The system's |
| Windows | the Visual C++ runtime DLLs (`/MD`), as for every C++ binding here | Microsoft's |

No OpenMP (ggml's own thread pool is used), no BLAS, no Accelerate, no files beside the program.

## API

| Call | Purpose |
|---|---|
| `ggml_version()`, `ggml_commit()` | `"1.0.0"`, `"417a024b"` |
| `ggml_devices()` | Every device, as `Ggml_Device`: name, description, backend, `Ggml_Device_Type`, memory |
| `ggml_cpu_variants()`, `ggml_cpu_variant()` | The CPU builds in the archive, their scores on this machine, and the one in use |
| `prefer_ggml_cpu_variant(name)` | Use another variant, before ggml starts |
| `ggml_cpu_features()` | What the CPU backend in use was built with, as ggml reports it |
| `open_backend(device)`, `open_cpu_variant_backend(name)`, `set_threads`, `close` | A `Ggml_Backend` to compute on: the default device, or any one CPU variant |
| `set_ggml_log_level(level)`, `use_ggml_context_logger(level)` | Logging for ggml, and for whisper.cpp and llama.cpp when those bindings are used; process-wide |

**Lifetime.** `close(*backend)` is safe twice and on a zero value. **Memory**: ggml allocates with `malloc` and `new`; lists returned here come from `context.allocator`, and device names are static. **Logging**: by default everything goes to stderr, as upstream does; `set_ggml_log_level(.WARN)` quiets it, `use_ggml_context_logger()` sends it to `context.logger`, with levels mapped to `.ERROR`, `.WARNING`, `.VERBOSE_ONLY` and `.VERY_VERBOSE_ONLY`. Messages may come from ggml's threads. This binding logs nothing itself.

**The raw C API**: `C :: #import "ggml/c";` has ggml.h, ggml-alloc.h, ggml-backend.h, gguf.h and ggml-opt.h. `device.handle` and `backend.handle` pass straight to it. ggml-cpu.h isn't there: the CPU backend's functions are private to each variant, and are reached through the registry, `ggml_backend_reg_get_proc_address(reg, "ggml_backend_set_n_threads")`, as whisper.cpp and llama.cpp reach them.

**Changed after 1.0.0:** `C.ggml_tensor.ggml_backend_buffer` is `C.ggml_backend_buffer`, as in C. `C.ggml_backend_buffer_t` is the same as before.

**Compile time**: `#run` can't call into ggml; the library is linked `,no_dll`.

## CPU variants: SIMD dispatch without shared libraries

ggml's CPU code is compiled for one instruction set at a time. Upstream's answer, `GGML_CPU_ALL_VARIANTS`, builds the CPU backend once per instruction-set level as a shared library and loads the best one the machine supports, which needs `dlopen` and files next to the program. Here every variant is compiled into the archive instead, each made private so that their identical names never meet, and [tools/cpu_dispatch.c](tools/cpu_dispatch.c) picks one at run time with upstream's own scoring code (`cpu-feats.cpp`, compiled without the variant's instruction-set flags, exactly as upstream does). The choice is the same one upstream would make.

| Platform | Variants (upstream's names) |
|---|---|
| linux-x64, macos-x64 | x64, sse42, sandybridge, haswell, skylakex, icelake, zen4, alderlake, sapphirerapids |
| windows-x64 | x64, sse42, sandybridge, haswell, skylakex, icelake, alderlake (upstream leaves zen4 and sapphirerapids out under MSVC) |
| linux-arm64 | armv8.0_1, armv8.2_1 (dotprod), armv8.2_2 (+fp16), armv8.6_1 (+SVE, i8mm) |
| macos-arm64 | apple_m1, apple_m2_m3 |

Left out to keep the archive smaller, or because Ubuntu 22.04's GCC 11 and the CI Xcode can't build them: ivybridge, piledriver, cannonlake, cascadelake, cooperlake, armv8.2_3, armv8.6_2, the armv9.2 (SME) ones and apple_m4. A machine that would have used one gets the next one down. How each is made private:

- **Linux**: each variant is `ld -r`'d into one object with only its two entry points global; then the base, the dispatcher, the variants, libstdc++, libgcc_eh and libgcc are joined into one object in which only `ggml_*` and `gguf_*` stay global.
- **macOS**: the same, with `ld -r -exported_symbols_list`.
- **Windows**: COFF can't make a symbol local, so each variant's defined symbols get a prefix of their own (`ggml_jai_<variant>_`) with `llvm-objcopy --redefine-syms`, applied to all of that variant's objects so references between them stay intact.

The tests run a matrix product on every variant the machine can run, in F32 and F16 with one and three threads, and compare each value with Jai's own product.

## Shared by whisper and llama

whisper.cpp 1.9.6 and llama.cpp b12359 both ship ggml 1.0.0: their `ggml/` folders are byte for byte ggml's `v1.0.0` tag (checked by tree hash; llama.cpp tags that commit `v1.0.0` too). So one archive serves both, and a program that uses both has one ggml, one backend registry and one log hook. Their archives hold only their own code, built against [vendor/include](vendor/include), with these platform details:

| Platform | How whisper and llama find ggml |
|---|---|
| macOS, Windows | Their `c/link.jai` links this archive too. ld64 and link.exe search every archive on the line, in any order |
| Linux | GNU ld resolves an archive's references only against what comes after it, and Jacket's archive order isn't one a binding chooses. So each of their archives carries a copy of this archive's one object as a second member. ld pulls a member only to define a symbol that is still undefined, and every copy defines the same symbols, so a program ends up with exactly one ggml, whichever archive supplies it. Their `tests/linking.jai` checks the copy is this archive's object, byte for byte |

Nothing here clashes with the other bindings: `ggml_*` and `gguf_*` are the only global names on Linux and macOS, and on Windows the C++ runtime is the shared `/MD` one. ggml isn't in the integration test (`tests/integration/all_bindings.jai`), so CI doesn't link it with every other binding in one program.

If a future whisper.cpp and llama.cpp need different ggml versions, the fallback is a private ggml inside each archive, made exactly as the CPU variants are here: local symbols on Linux and macOS, and on Windows a prefix per copy with `llvm-objcopy`, since COFF can't hide them.

## GPU backends

ggml's backends (Vulkan, Metal, CUDA, ROCm...) register with the same registry the CPU does, and appear in `ggml_devices()`; the whisper and llama bindings already pass `use_gpu` and `gpu_layers` through. Adding one means compiling its sources into this archive with `GGML_USE_<NAME>` on `ggml-backend-reg.cpp`, and linking its runtime: no API change.

**Metal on macOS** would need nothing beyond system frameworks: with `GGML_METAL_EMBED_LIBRARY`, upstream embeds the shader source into the library and compiles it at run time, so no `.metallib` file ships, and the frameworks are Metal, MetalKit and Foundation. It isn't in this build: it needs the Objective-C sources compiled and the embedded shader assembled, which is left for a later version, and its results differ slightly from the CPU's, so the tests would need their own reference.

## How it was checked

- `tests/api.jai`: version, devices, the variant choice (the chosen one has the highest score, the baseline runs everywhere), features, every runnable variant's matrix products against Jai's (exact, since the inputs are small integers), backends' zero values and double `close`, an unknown variant, logging to `context.logger` (a failed `ggml_backend_load` is logged and captured).
- `tests/linking.jai` (Linux): the test program's stack isn't executable, and it needs no libstdc++, libgcc_s or ggml shared library.
- whisper's and llama's tests compare with upstream's own programs, on this archive.

## Platforms

| Platform | What has run |
|---|---|
| linux-x64, linux-arm64, macos-arm64, macos-x64, windows-x64 | Tests and examples, and whisper's and llama's tests with the models, run by CI on Jacket 0.45.0, against archives built there (`ggml` workflow, run 48433634308) |
| linux-x64 | Also tests and examples locally (glibc 2.44, GCC 16) |

## Maintainers

```sh
jaic tools/build_libs.jai -interp            # build lib/<host>/; `-- force` to rebuild, `jobs=N` (default 4)
jaic tools/generate.jai -interp              # regenerate c/module.jai from vendor/include; needs llvm-nm
```

The script replaces ggml's CMake: it lists the sources and sets the flags `ggml/src/CMakeLists.txt` and `ggml/src/ggml-cpu/CMakeLists.txt` would for a static CPU build (`GGML_NATIVE=OFF`, OpenMP, BLAS, Accelerate and llamafile off, repacking on), per variant. Tools: `cc`, `c++` (GCC), `ld`, `objcopy`, `ar` on Linux; Xcode Command Line Tools on macOS; a Visual Studio prompt plus `llvm-objcopy` and `llvm-nm` on Windows. With `JAI_LIBS_CCACHE=1` (the publish workflow sets it), compiles go through `ccache`. Cross-building for Linux takes `target=`, `cc=`, `cxx=`, `ld=`, `objcopy=`, `ar=` and `runtime=`, as the top of the script says. Publish with the `publish-prebuilts` workflow, `lib: ggml`, `version: 1.0.0`, `mode: release`, before whisper and llama.

On linux-arm64 the script compiles `ggml-cpu/arch/arm/repack.cpp` with `g++-12`, and stops if it's missing. GCC 10 and 11 get `vld1_s8_x4` wrong, at any optimization level: `val[1]` and `val[3]` come back as zeros and `val[2]` holds `val[1]`. ggml's `armv8.6_1` variant uses it for Q8_0 weights with fewer than 4 rows left, so a llama model's output layer gives garbage from the first token. The same happens with upstream's own build under GCC 11. Everything else stays on GCC 11, since GCC 12's unwinder would raise the glibc that programs need from 2.32 to 2.35. `every_cpu_variant_multiplies_quantized_weights` fails on an archive with GCC 11's copy.

## License

ggml is MIT ([vendor/licenses/LICENSE-ggml](vendor/licenses/LICENSE-ggml)), copyright the ggml authors; the headers in `vendor/include` are ggml's, MIT. The compiled sources include the YaRN RoPE code in `ops.cpp`, MIT (Jeffrey Quesnelle and Bowen Peng). Nothing else third-party is compiled: llamafile's sgemm and KleidiAI are off. On Linux the archive also contains libstdc++ and libgcc, under the GPL with the GCC Runtime Library Exception. Their texts, and older notices of Hewlett-Packard and Silicon Graphics in `libstdc++-more-notices.txt`, are in [vendor/licenses/](vendor/licenses/). Two parts of them have terms of their own, with a permission to link them: libstdc++'s name demangler, under the GPL 2 or later (`libstdc++-more-notices.txt`), and on linux-arm64 arithmetic for 128-bit floating point numbers in libgcc, under the LGPL 2.1 or later (`libgcc-soft-fp.txt`, `LGPL-2.1.txt`). Packages up to 1.0.0 don't have these notices.
