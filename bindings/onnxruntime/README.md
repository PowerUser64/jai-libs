# onnxruntime

Jai bindings for [ONNX Runtime](https://onnxruntime.ai) 1.28.2, Microsoft's engine for running machine-learning models that are saved as ONNX. Open a model, make tensors from Jai slices, run it, and read the results. It runs on the CPU only.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT, with parts under Apache-2.0, BSD, MPL-2.0 and others: [details](#license) |
| **At run time** | On Linux the C library (glibc 2.32 or later), on macOS the system's libc++ and Foundation, on Windows the Visual C++ runtime |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

The download is large: about 65 MB on Linux and macOS, and 840 MB on Windows. Programs grow by about 35 MB on Linux.

## Quick start

```jai,no_run
#import "Basic";
#import "onnxruntime";

main :: () {
    session, error := open_session("model.onnx");
    defer close(*session);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    for session.inputs print("input %: % %\n", it.name, it.element_type, it.shape);

    x := float32.[1, 2, 3, 4, 5, 6];
    input:, error = make_tensor(x, shape = .[2, 3]);   // It borrows x.
    defer close(*input);

    outputs:, error = run(session, .[.{"X", input}]);
    defer close(*outputs);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    y:, error = tensor_data(outputs[0], float32);      // A view into the output.
    print("% %\n", outputs[0].shape, y);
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs onnxruntime` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=onnxruntime&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `onnxruntime/`, or put `onnxruntime/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name onnxruntime --module bindings/onnxruntime --min-release-age 0`, then `jaic modules/onnxruntime/build.jai -interp -- libs onnxruntime`. Then `jacket run`, or compile with `-import_dir modules/onnxruntime/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these, with examples.

| Call | What it does |
|---|---|
| `open_session(path, options)`, `open_session(bytes, options)` | Loads a model |
| `session.inputs`, `session.outputs`, `find_value_info` | Names, types and shapes. A size that's open is -1, with a name such as `"batch"` |
| `make_tensor(data, shape, copy = false)` | A tensor from a slice. **It borrows `data`** unless `copy = true` |
| `make_tensor(strings, shape)` | A tensor of text, always copied |
| `run(session, inputs, output_names = .[])` | Runs it, and gives the outputs that you name, or all |
| `tensor_data(tensor, T)`, `tensor_strings(tensor)`, `element_count` | Reads a tensor: in place, or a copy of its text |
| `make_io_binding`, `bind_input`, `bind_output`, `run(*binding)`, `bound_outputs` | Binds tensors once and runs many times |
| `available_providers()`, `provider_name(kind)` | What this build can run on |
| `onnxruntime_version()`, `set_onnxruntime_log_level(level)`, `use_onnxruntime_context_logger()` | The library |
| `close(*x)` | For sessions, tensors, lists of outputs, and bindings |

Tensors can be made of `float32`, `float64`, `float16`, `s8`, `u8`, `s16`, `u16`, `s32`, `u32`, `s64`, `bool` and text.

`Ort_Session_Options` sets the number of threads, how much the model is optimized, and what it runs on:

```jai,ignore
options := Ort_Session_Options.{
    intra_op_threads = 4,
    graph_optimization = .ALL,
    providers = .[cpu_provider(use_arena = true)],
};
```

## Good to know

- **Borrowed data:** a tensor made without `copy` reads your slice, so keep that for as long. `tensor_data` is good until the tensor is closed.
- **Errors** are an `Ort_Error`, with ONNX Runtime's own code as its `kind`. A wrong name, shape or type is `.INVALID_ARGUMENT`, a missing input is `.FAIL`, and a damaged model is `.INVALID_PROTOBUF`. `error_text(error)` gives one line.
- **`close`** is safe twice, and on a value that's zero or failed. Outputs can outlive their session.
- **Threads:** several threads can `run` one session at once.
- **Memory:** lists, names and shapes come from `context.allocator`. What `tensor_strings` gives is one allocation, for `array_free`. ONNX Runtime has its own allocators for the rest.
- **Logging:** warnings and errors go to stderr. `use_onnxruntime_context_logger()` sends them to `context.logger`, for the whole process and also from ONNX Runtime's threads.

## Limits

| Not available | State |
|---|---|
| GPUs and other accelerators, and XNNPACK | Not in this build. Asking for one fails with `.NOT_IMPLEMENTED`. It never falls back to the CPU silently |
| bfloat16, 8-, 4- and 2-bit floats, 4- and 2-bit integers, complex numbers | They can be looked at, but not made or read |
| Model metadata, custom operators, sparse tensors, run options | Only in the raw C API |
| `#run` | Compile-time code can't call it |

**`float16` on Linux x64:** arithmetic with it in your own Jai code can make the program need `libgcc_s.so.1`. That's Jacket's `float16`. Passing such slices through this binding converts nothing.

## With sherpa-onnx in the same program

[sherpa-onnx](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/sherpa-onnx) works beside this. On Linux and macOS, each has its own ONNX Runtime. **On Windows they share this one,** so there it has to be new enough for both, and whichever starts first sets the logger. [MAINTAINING.md](MAINTAINING.md#with-sherpa-onnx) has the details.

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | A tiny model that's in the program itself |
| [inspect](examples/inspect.jai) | What a model takes and gives, and one run on zeros: `.build/inspect model.onnx` |

## The raw C API

`C :: #import "onnxruntime/c"` has ONNX Runtime's names. `onnxruntime_api()` gives its table of functions, `session.handle` is an `OrtSession*`, and `tensor.value` an `OrtValue*`.

## Testing

The tests run small models and compare with results that Jai computes, and eight of ONNX's own tests with the outputs that come with them. They and the examples pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) has the details, and says where the compiled code comes from. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

A program that you distribute must come with the notices below, and say where Eigen's source is.

| Part | License | Where the text is |
|---|---|---|
| ONNX Runtime | MIT | [LICENSE-onnxruntime](vendor/LICENSE-onnxruntime), and more copyright lines in `onnxruntime-more-copyrights.txt` |
| ONNX, Abseil, FlatBuffers | Apache-2.0 | [ThirdPartyNotices.txt](vendor/ThirdPartyNotices.txt), `onnx-NOTICE` |
| Protocol Buffers (lite), RE2 | BSD-3-Clause | ThirdPartyNotices.txt |
| cpuinfo | BSD-2-Clause | ThirdPartyNotices.txt |
| **Eigen** | MPL-2.0 | ThirdPartyNotices.txt |
| nlohmann/json, Microsoft GSL, SafeInt, date | MIT | ThirdPartyNotices.txt |
| Boost (Mp11) | BSL-1.0 | ThirdPartyNotices.txt |
| Notices that ThirdPartyNotices.txt leaves out | Various | `onnxruntime-dependencies-more-notices.txt` |
| On Linux: libstdc++ and libgcc | GPL-3.0 with the GCC Runtime Library Exception | `libstdc++-COPYING3`, `libstdc++-COPYING.RUNTIME`, `libstdc++-more-notices.txt` |
| On Linux: libstdc++'s name demangler | GPL-2.0-or-later, with a permission to link it | `libstdc++-more-notices.txt` |
| On ARM64 Linux: arithmetic for 128-bit floats in libgcc | LGPL-2.1-or-later, with a permission to link it | `libgcc-soft-fp.txt`, `LGPL-2.1.txt` |

Files without a link are in [vendor/licenses/](vendor/licenses/). **Packages up to 1.28.2-3 don't have the notices of the last two rows.** **Those up to 1.28.2-2 have only** `LICENSE-onnxruntime` and `ThirdPartyNotices.txt`. The parts in the table were found in the Linux archive's symbols. ThirdPartyNotices.txt also lists parts that a build for the CPU doesn't contain.

**Eigen's source:** the MPL-2.0 asks that you tell the people who get your program how to get it. ONNX Runtime 1.28.2 uses [this one](https://github.com/eigen-mirror/eigen/archive/1d8b82b0740839c0de7f1242a3585e3390ff5f33/eigen-1d8b82b0740839c0de7f1242a3585e3390ff5f33.zip). Its thread pool has a changed copy of Eigen's, in `include/onnxruntime/core/platform/` of [ONNX Runtime's source](https://github.com/microsoft/onnxruntime/tree/v1.28.2).

The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
