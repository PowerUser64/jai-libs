# ggml

Jai bindings for [ggml](https://github.com/ggml-org/ggml) 1.0.0, the library that computes with tensors for whisper.cpp and llama.cpp. [whisper](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/whisper) and [llama](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/llama) share it, and that's its main use. By itself, it says what ggml runs on, picks the fastest code for the processor, sets up logging for all three, and gives the raw C API for computing with your own graphs. It runs on the CPU only.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT, and on Linux GPL-3.0 with the GCC Runtime Library Exception for the C++ runtime: [details](#license) |
| **At run time** | On Linux the C library (glibc 2.32 or later), on macOS the system's libc++, on Windows the Visual C++ runtime |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "ggml";

main :: () {
    print("ggml % on the % CPU variant\n", ggml_version(), ggml_cpu_variant());
    for ggml_devices() print("%: %\n", it.name, it.description);
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs ggml` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=ggml&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `ggml/`, or put `ggml/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name ggml --module bindings/ggml --min-release-age 0`, then `jaic modules/ggml/build.jai -interp -- libs ggml`. Then `jacket run`, or compile with `-import_dir modules/ggml/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these.

| Call | What it does |
|---|---|
| `ggml_version()`, `ggml_commit()` | `"1.0.0"` and `"417a024b"` |
| `ggml_devices()` | Every device, with its name, description, backend, type and memory |
| `ggml_cpu_variants()`, `ggml_cpu_variant()` | The versions of the CPU code, their scores on this machine, and the one in use |
| `prefer_ggml_cpu_variant(name)` | Uses another one. Call it before anything else of ggml |
| `ggml_cpu_features()` | What the one in use was built with |
| `open_backend(device)`, `open_cpu_variant_backend(name)`, `set_threads`, `close` | A `Ggml_Backend` to compute on |
| `set_ggml_log_level(level)`, `use_ggml_context_logger(level)` | Logging, also of whisper and llama, for the whole process |

## Good to know

- **Logging:** everything goes to stderr unless you change it. `set_ggml_log_level(.WARN)` makes it quieter, and `use_ggml_context_logger()` sends it to `context.logger`. Messages can come from ggml's own threads.
- **Processors:** the archive has the CPU code several times, for different instruction sets, and picks the best one when it starts, as upstream would.
- **Memory:** lists come from `context.allocator`, and names of devices are static. ggml's own state comes from `malloc`, and `close` frees it. Closing twice is safe.

## Limits

| Not available | State |
|---|---|
| GPUs: Vulkan, Metal, CUDA, ROCm | Not built. They could be added without changing the API |
| `#run` | Compile-time code can't call it |
| The functions of `ggml-cpu.h` | Get them from the registry, with `ggml_backend_reg_get_proc_address` |
| OpenMP, BLAS, Accelerate | Not used. ggml has its own threads |

## Examples

[hello](examples/hello.jai) also multiplies two matrices with the raw API: `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

## The raw C API

`C :: #import "ggml/c"` has `ggml.h`, `ggml-alloc.h`, `ggml-backend.h`, `gguf.h` and `ggml-opt.h`. `device.handle` and `backend.handle` pass straight to it.

## Testing

The tests multiply matrices with every version of the CPU code that the machine can run, and compare with Jai's own results. whisper's and llama's tests compare with upstream's programs. All of them and the example pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

A program that you distribute must come with the notices in [vendor/licenses/](vendor/licenses/):

| Part | License | File |
|---|---|---|
| ggml, by the ggml authors | MIT | `LICENSE-ggml` |
| The YaRN RoPE code in it, by Jeffrey Quesnelle and Bowen Peng | MIT | `NOTICE-ggml.txt` |
| On Linux: libstdc++ and libgcc | GPL-3.0 with the GCC Runtime Library Exception | `libstdc++-COPYING3`, `libstdc++-COPYING.RUNTIME` |
| On Linux: older parts of those, by Hewlett-Packard and Silicon Graphics | Their own notices | `libstdc++-more-notices.txt` |
| On Linux: libstdc++'s name demangler | GPL-2.0-or-later, with a permission to link it | `libstdc++-more-notices.txt` |
| On ARM64 Linux: arithmetic for 128-bit floats in libgcc | LGPL-2.1-or-later, with a permission to link it | `libgcc-soft-fp.txt`, `LGPL-2.1.txt` |

**Packages up to 1.0.0 don't have** `libstdc++-more-notices.txt`, `libgcc-soft-fp.txt` and `LGPL-2.1.txt`.

The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
