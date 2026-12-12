# onnxruntime for Jai

Bindings for [ONNX Runtime](https://onnxruntime.ai) 1.28.2, Microsoft's engine for running machine-learning models saved as ONNX. Open a model, make tensors from Jai slices, run it, and read the outputs as typed slices. CPU only for now; the execution-provider API is ready for GPU and NPU providers. Linked statically, with ONNX Runtime and its C++ runtime hidden inside the archive.

## Quick start

The archive for your platform is too big to commit (about 65 MB on Linux and macOS, 840 MB on Windows), so there is one extra step: get it once, from this folder.

```sh
jaic tools/fetch.jai -exe .build/fetch && .build/fetch
```

```jai
#import "Basic";
#import "onnxruntime";

main :: () {
    session, error := open_session("model.onnx");
    defer close(*session);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    for session.inputs print("input %: % %\n", it.name, it.element_type, it.shape);

    x := float32.[1, 2, 3, 4, 5, 6];
    input:, error = make_tensor(x, shape = .[2, 3]);   // borrows x
    defer close(*input);

    outputs:, error = run(session, .[.{"X", input}]);
    defer close(*outputs);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    y:, error = tensor_data(outputs[0], float32);       // a view into ONNX Runtime's output
    print("% %\n", outputs[0].shape, y);
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Without the archive, the compile stops and says how to get it. Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && examples/hello.bin
jaic examples/inspect.jai -import_dir .. -exe examples/inspect.bin && examples/inspect.bin model.onnx
jacket test
```

`hello` needs nothing: its model, a `MatMul` and an `Add` with a symbolic batch size, is 196 bytes held in the program. `inspect` prints what any `.onnx` file takes and gives and runs it once on zeros.

## Getting it into a project

1. Copy this folder, `bindings/onnxruntime/`, into `modules/` beside your program, with its archive fetched into `lib/`. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name onnxruntime --module bindings/onnxruntime`, then `jacket run`.

## What you need

Jacket and a platform linker, the same things a Jai hello world needs. You don't need CMake, Python, a C++ compiler, or any ONNX Runtime package.

| Platform | At run time | C++ runtime |
|---|---|---|
| Linux | `libc` and `libm`, nothing else | Static and private: libstdc++ and its unwinder are inside the archive, and every symbol but the entry point is hidden |
| macOS | system `libc++`, Foundation, CoreFoundation | The system's, always present |
| Windows | the Visual C++ runtime DLLs (`/MD`), as for every C++ binding here. ONNX Runtime's objects also name `dbghelp`, `setupapi`, `pathcch`, `dxgi` and `d3d12` from the Windows SDK | Microsoft's |

One thing outside this archive can still bring in `libgcc_s` on Linux: Jai code doing `float16` arithmetic or casts on x86-64 calls libgcc's half-float helpers (`__extendhfsf2`, `__truncsfhf2`), which Ubuntu 22.04's GCC 11 `libgcc.a` lacks, so the linker takes them from the system's `libgcc_s.so.1`. That is Jacket's `float16`, not ONNX Runtime: passing `float16` slices through this binding converts nothing, and the tests compare half values as bits for this reason.

Programs grow by about 35 MB on Linux, since ONNX Runtime is inside them. The published Linux archives are merged on Ubuntu 22.04 and need nothing newer than its glibc 2.35 (no `__isoc23_*`); the ONNX Runtime objects inside were compiled against glibc 2.17. Their stack note is non-executable: some of ONNX Runtime's assembly objects have none, so the build marks the merged object itself.

## API

Everything from `#import "onnxruntime"`. The doc comments in [module.jai](module.jai) have the details and runnable examples, and `jacket doc` renders them.

| Call | Purpose |
|---|---|
| `open_session(path, options)`, `open_session(bytes, options)` | Load a model from a file or from memory, as an `Ort_Session` |
| `session.inputs`, `session.outputs`, `find_value_info` | Names, `Ort_Value_Kind`, `Ort_Element_Type`, and shapes as `Ort_Dimension`s: a size, or -1 with a symbol such as `"batch"` |
| `make_tensor(data, shape, copy = false)` | A tensor from a `[] T` of `float32`, `float64`, `float16`, `s8`, `u8`, `s16`, `u16`, `s32`, `u32`, `s64` or `bool`. It **borrows** `data` unless `copy = true` |
| `make_tensor(strings, shape)` | A string tensor, always copied |
| `run(session, inputs, output_names = .[])` | Run with named inputs; returns the named outputs, or all of them |
| `tensor_data(tensor, T)`, `tensor_strings(tensor)`, `element_count` | Read a tensor: a typed view in place, or a copy of its strings |
| `make_io_binding`, `bind_input`, `bind_output`, `run(*binding)`, `bound_outputs` | IO binding: bind once, run many times, optionally into your own output tensor |
| `available_providers()`, `provider_name(kind)` | What this build can run on |
| `onnxruntime_version()`, `set_onnxruntime_log_level(level)`, `use_onnxruntime_context_logger()` | The library |
| `close(*x)` | For sessions, tensors, output lists and bindings |

Element types: `float16` is Jacket's built-in half type, and `bool` is one byte as in ONNX. Other ONNX types (bfloat16, the 8-, 4- and 2-bit floats and ints, complex) can be inspected but not made or read through `make_tensor` and `tensor_data`; the compiler says so at the call.

**Errors** are values: an `Ort_Error` with a `kind` that is ONNX Runtime's own error code (`.INVALID_ARGUMENT`, `.NO_SUCH_FILE`, `.INVALID_PROTOBUF`, `.INVALID_GRAPH`, `.NOT_IMPLEMENTED`, `.FAIL`...), the number itself in `code`, and the message, in temporary storage. `error_text(error)` gives one line. A wrong input name, shape or element type fails with `.INVALID_ARGUMENT`; a missing input with `.FAIL` ("Missing Input"), which is how ONNX Runtime reports it; a corrupt model with `.INVALID_PROTOBUF`.

**Lifetime.** `close(*x)` zeroes `x` and is safe twice and on a zero or failed value, so `defer close(*x)` works straight after any `open_session`, `make_tensor`, `run` or `make_io_binding`. Output tensors outlive their session. A zero or closed session, tensor or binding gives `.INVALID_ARGUMENT`, never a crash.

**Memory.** ONNX Runtime allocates sessions, tensors it makes and run outputs with its own allocators (C++ `new` and its CPU arena), not `context.allocator`, and offers no hook this binding uses. What this binding hands you comes from `context.allocator`: `session.inputs` and `outputs` and their names, tensor `shape`s, the list `run` returns, `available_providers`, and `tensor_strings`, which is one allocation for `array_free`. `tensor_data` is borrowed from the tensor until `close`. Error messages are temporary.

**Threads.** `run` may be called on one session from several threads at once; the tests do, from two. ONNX Runtime starts once per process, on first use, from any thread.

**Logging.** ONNX Runtime's log goes to stderr, one line per message, at `.WARNING` and above unless you call `set_onnxruntime_log_level`. `use_onnxruntime_context_logger()` sends it to `context.logger` instead, process-wide, with levels mapped to `.ERROR`, `.WARNING`, `.VERBOSE_ONLY` and `.VERY_VERBOSE_ONLY`; messages can arrive on ONNX Runtime's own threads. This binding logs nothing itself.

### Execution providers

```jai
options := Ort_Session_Options.{
    intra_op_threads = 4,
    graph_optimization = .ALL,
    providers = .[xnnpack_provider(threads = 4), cpu_provider(use_arena = true)],
};
session, error := open_session("model.onnx", options);
```

`providers` is a list of `Ort_Provider`, best first. Each is a struct with an `Ort_Provider_Kind` and a typed options struct per kind (`cpu`, `xnnpack`), plus `extra`, key-value pairs passed to ONNX Runtime as they are. The enum already names `CUDA`, `TENSORRT`, `ROCM`, `MIGRAPHX`, `DIRECTML`, `COREML`, `VITIS_AI`, `QNN`, `OPENVINO` and `WEBGPU`, so adding a build with one of them means adding its options struct and constructor, with no change to existing code. Asking for a provider this build lacks fails with `.NOT_IMPLEMENTED` and names what the build has; it never falls back to the CPU silently. The CPU provider is always added last by ONNX Runtime.

**This build has the CPU provider only.** `available_providers()` returns `[.CPU]`. XNNPACK isn't in it: see [Where ONNX Runtime comes from](#where-onnx-runtime-comes-from).

### The raw C API

`C :: #import "onnxruntime/c";` gives the generated declarations, with ONNX Runtime's names. `onnxruntime_api()` returns the `OrtApi` function table, `session.handle` is an `OrtSession*` and `tensor.value` an `OrtValue*`, so anything this binding doesn't wrap (model metadata, custom operators, sparse tensors, run options) is one step away.

**Changed after 1.28.2-2:** some enum values of the raw module print a shorter name: `C.OrtMemType.OrtMemTypeDefault` prints `Default`. Both names work in code, and `enum_names` lists both, so it isn't a count of the values.

### Compile time

`#run` can't call into ONNX Runtime: the library is linked `,no_dll`, so it can never silently load some system `libonnxruntime`. There is no shared build for compile-time use.

## With sherpa-onnx in the same program

[sherpa-onnx](../sherpa-onnx/) has its own copy of ONNX Runtime 1.28.2 inside its archive on Linux and macOS, and uses this binding's on Windows. Both bindings work in one program; [tools/check_with_sherpa.jai](tools/check_with_sherpa.jai) runs sherpa-onnx's recognizer and this binding's models alternately and at the same time, and the workflow runs it on every platform. How the two copies stay apart differs by platform:

| Platform | sherpa-onnx's archive | This archive | In one program |
|---|---|---|---|
| Linux | Every symbol but its C API hidden | Every symbol but `OrtJaiGetApiBase` hidden | Two independent copies |
| macOS | ONNX Runtime fully global (`libtool -static`): `_OrtGetApiBase` and 46,000 `onnxruntime::` symbols | Every symbol but `_OrtJaiGetApiBase` made local by `ld -r -exported_symbol` | Two independent copies |
| Windows | No ONNX Runtime at all: its archive leaves it out, and its `c/link.jai` links this archive | ONNX Runtime fully global (COFF archives can't hide symbols), plus `OrtJaiGetApiBase` | **One shared copy**, this binding's |

One trap was found and handled on linux-arm64: sherpa-onnx's published archive refers *strongly* to `_ZTHN3re25hooks7contextE`, the TLS init function of RE2's `hooks::context`, which nothing defines. objcopy in binutils 2.38 turned the weak reference strong; alone it's harmless, since the final link drops the code using it, but beside a second RE2 that keeps that code, the link failed with "undefined reference to TLS init function for re2::hooks::context". So this archive renames its weak references to absent C++ symbols to private names (`OrtJaiWeak.*`), and keeps them weak, and the two link.

On Windows, then, sherpa-onnx runs on this binding's ONNX Runtime, and the two can be upgraded separately as long as this one stays new enough for sherpa-onnx: sherpa-onnx 2.0.3 refers to ONNX Runtime only through `OrtGetApiBase` and asks for version 28 of the C API, which any 1.x from 1.28 on provides. A newer sherpa-onnx may need a newer one; its README says which. Upgrading this binding to a version Microsoft built with a newer Visual Studio means linking with at least that Visual Studio, for sherpa-onnx users on Windows too. [sherpa-onnx's README](../sherpa-onnx/README.md#onnx-runtime-on-windows) has the details, and its `tests/linking.jai` checks the archives: no ONNX Runtime symbol in sherpa-onnx's, `OrtGetApiBase` in this one.

Earlier both Windows archives held the same 887 ONNX Runtime objects, byte for byte, and the linker took each from whichever came first, which tied the two bindings to one build. The other way out, giving sherpa-onnx a private copy by renaming its 236,000 ONNX Runtime symbols in every object (llvm-objcopy's `--redefine-syms` works on COFF), was not taken: the objects' linker directives (`/alternatename`) name symbols too and would need rewriting, it doubles the ONNX Runtime in programs using both, and sherpa-onnx's download would stay at 900 MB.

Sharing also means one ONNX Runtime environment on Windows: whichever binding starts ONNX Runtime first sets its logger, so `use_onnxruntime_context_logger()` may not see messages there if sherpa-onnx started first.

## Where ONNX Runtime comes from

The archives repackage csukuangfj's [onnxruntime-libs](https://github.com/csukuangfj/onnxruntime-libs/releases/tag/v1.28.2) static builds of ONNX Runtime 1.28.2, built from Microsoft's source by [onnxruntime-build](https://github.com/csukuangfj/onnxruntime-build)'s CI. They are the same files sherpa-onnx 2.0.3 links, pinned by SHA-256 in [tools/build_libs.jai](tools/build_libs.jai):

| Platform | File |
|---|---|
| linux-x64 | `onnxruntime-linux-x64-static_lib-1.28.2-glibc2_17.zip` |
| linux-arm64 | `onnxruntime-linux-aarch64-static_lib-1.28.2-glibc2_17.zip` |
| macos-arm64 | `onnxruntime-osx-arm64-static_lib-1.28.2.zip` |
| macos-x64 | `onnxruntime-osx-x86_64-static_lib-1.28.2.zip` |
| windows-x64 | `onnxruntime-win-x64-static_lib-MD-Release-1.28.2.tar.bz2` |

Nothing is compiled from ONNX Runtime's source here, for two reasons. Microsoft's repository (`github.com/microsoft/onnxruntime`) was unreachable when this was made, returning 404 for the repository, its tags and its source archives, so there was no source to build. A from-source build takes 10-20 GB and hours per platform.

The cost is **no XNNPACK**: these builds have the CPU provider only, and Microsoft publishes no static builds. Version 1.28.2 is three minor versions behind csukuangfj's newest, 1.31.0, and ONNX Runtime's newest on PyPI, 1.32.0; it's pinned to the same version sherpa-onnx 2.0.3 uses, though on Windows sherpa-onnx would run on any 1.x from 1.28 on (above).

## Platforms

| Platform | What has run |
|---|---|
| linux-x64 | Tests, examples and the sherpa-onnx check, locally (glibc 2.44) and in CI (Ubuntu 22.04), with archives built both ways; the combined program with every binding here, locally |
| linux-arm64 | In CI (Ubuntu 22.04); locally, cross-built, with the tests and the sherpa-onnx check under qemu (all but one test, which needs `jacket test`'s temporary folder) |
| macos-arm64, macos-x64, windows-x64 | Tests, examples and the sherpa-onnx check in CI, with archives built in CI. Nothing local |

XNNPACK has run nowhere: no build here has it.

## How it was checked

- **Models written byte by byte.** [tests/models.jai](tests/models.jai) writes ONNX protobuf in Jai: an `Add`, a `MatMul` + `Add` with known weights and a symbolic batch, a `Softmax`, and one-operator models for every element type. Outputs are checked against values computed in Jai: sums, products, `exp`, and float16 bit patterns from Jai's own rounding.
- **ONNX's own node tests.** Eight of ONNX's backend tests from [onnx/onnx v1.18.0](https://github.com/onnx/onnx/tree/v1.18.0/onnx/backend/test/data/node) are vendored in `tests/data/onnx_node` (Apache-2.0, see its LICENSE): add with broadcasting, matmul, gemm, softmax, cast to float16, argmax (int64), not (bool) and a string normalizer, compared with the outputs ONNX ships.
- **Errors:** a wrong input name, shape and element type, a missing input, an unknown output, corrupt and empty models, an unknown operator, a dangling output, a missing file, missing providers, bad options.
- **Zero values and a second `close`** for every type, and closed values.
- **Threads:** one session run from two threads at once, and two sessions on two threads, 200 runs each, all checked.
- **XNNPACK** is tested against the CPU provider when a build has it; this one doesn't, so that test checks the `.NOT_IMPLEMENTED` error and then skips.
- **Linking,** on Linux, by [tests/linking.jai](tests/linking.jai) on the test program itself: its `DT_NEEDED` entries name no C++ runtime or ONNX Runtime, no shared ONNX Runtime or libstdc++ is loaded, and its stack isn't executable. `ldd` on the examples agrees.

## Maintainers

Only needed when upgrading ONNX Runtime or building an archive yourself. Consumers never run these.

```sh
jaic tools/build_libs.jai -interp   # download and merge the static build into lib/<host>/; `-- force` to rebuild
jaic tools/generate.jai -interp     # regenerate c/module.jai from vendor/include; needs cc and llvm-nm
```

| Platform | Tools | What happens |
|---|---|---|
| Linux | `cc`, `ld`, `objcopy`, `ar`, `g++` (for finding `libstdc++.a`) | `ld -r` joins what `OrtJaiGetApiBase` reaches with `libstdc++.a`, `libgcc_eh.a` and `libgcc.a`, then every other symbol is made local. See the script for cross-building |
| macOS | Xcode Command Line Tools | `ld -r -exported_symbol _OrtJaiGetApiBase`, then `libtool -static` |
| Windows | `tar`, `cl` and `lib.exe`, from a Visual Studio developer prompt | The `/MD` library as it is, plus `entry.obj` |

[tools/entry.c](tools/entry.c) is the only C here: it exports `OrtGetApiBase` as `OrtJaiGetApiBase`, so this binding never reaches another copy of ONNX Runtime by name. The objects were built on glibc 2.17, and [tools/compat_glibc.c](tools/compat_glibc.c) supplies `__xstat` and friends, which newer glibc no longer lets you link. `OrtApi`'s size is asserted against version 28 of the header, so a header from another version fails to compile rather than calling the wrong function.

To publish, run the `publish-prebuilts` workflow with `lib: onnxruntime`, `version: 1.28.2` and `mode: release`. That fills in `tools/prebuilts.sha256`, which `tools/fetch.jai` checks against.

## License

ONNX Runtime is MIT ([vendor/LICENSE-onnxruntime](vendor/LICENSE-onnxruntime)). The archives also contain, under their own licenses, as listed in ONNX Runtime's [ThirdPartyNotices.txt](vendor/ThirdPartyNotices.txt) (the file at its tag v1.28.2):

| Component | License |
|---|---|
| ONNX | Apache-2.0 |
| Protocol Buffers (lite) | BSD-3-Clause |
| Abseil | Apache-2.0 |
| RE2 | BSD-3-Clause |
| cpuinfo | BSD-2-Clause |
| FlatBuffers | Apache-2.0 |
| Eigen | MPL-2.0 |
| nlohmann/json | MIT |
| Microsoft GSL | MIT |
| SafeInt | MIT |
| HowardHinnant/date | MIT |
| Boost (Mp11) | BSL-1.0 |

**Notices that ThirdPartyNotices.txt leaves out** are in [vendor/licenses/](vendor/licenses/): `onnxruntime-dependencies-more-notices.txt` (Lucent's in RE2, Florian Loitsch's and Björn Hoehrmann's in nlohmann/json, the authors of date, libc++'s in WIL on Windows, and Arm's Compute Library, for a function that ONNX Runtime's source has and these archives don't), `onnx-NOTICE`, and `onnxruntime-more-copyrights.txt` (copyright lines of ONNX Runtime's own files). A program you distribute should carry them too.

**Eigen's source:** section 3.2 of the MPL-2.0 asks whoever distributes a program with it to "inform recipients of the Executable Form how they can obtain a copy of such Source Code Form". ONNX Runtime 1.28.2 pins this one in its `cmake/deps.txt`: https://github.com/eigen-mirror/eigen/archive/1d8b82b0740839c0de7f1242a3585e3390ff5f33/eigen-1d8b82b0740839c0de7f1242a3585e3390ff5f33.zip. Its thread pool has a changed copy of Eigen's, in `include/onnxruntime/core/platform/` of https://github.com/microsoft/onnxruntime/tree/v1.28.2.

These were found in the Linux archive's symbols; the notices file lists more that a CPU build doesn't contain (MKL, TensorRT parsers, sentencepiece and others). On Linux the archives also contain libstdc++ and libgcc, under the GPL with the GCC Runtime Library Exception ([vendor/licenses/](vendor/licenses/) has both texts, and `libstdc++-more-notices.txt`, its older notices). Two parts of them have terms of their own, with a permission to link them: libstdc++'s name demangler, under the GPL 2 or later (`libstdc++-more-notices.txt`), and on linux-arm64 arithmetic for 128-bit floating point numbers in libgcc, under the LGPL 2.1 or later (`libgcc-soft-fp.txt`, `LGPL-2.1.txt`). Packages up to 1.28.2-3 don't have these notices. The headers in `vendor/include` are ONNX Runtime's, MIT. The test data in `tests/data/onnx_node` is ONNX's, Apache-2.0.
