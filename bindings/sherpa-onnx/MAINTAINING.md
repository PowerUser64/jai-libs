# Maintaining sherpa-onnx

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/sherpa-onnx in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/sherpa-onnx). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does |
|---|---|
| `jacket test` | Runs the tests, without a network. Those whose model isn't there say so and are skipped |
| `jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model all` | Gets every model that the tests use, 460 MB |
| `jaic tools/build_libs.jai -interp -- force` | Makes the archive for this computer from upstream's. It takes a minute |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include/c-api.h`. It needs libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `jaic tools/make_shared.jai -interp` | Makes the shared library for `#run`, 37 MB, on Linux. It needs Zig, or `cc` with `-- local`, for this machine only |

| Variable for the tests | Meaning |
|---|---|
| `SHERPA_ONNX_MODELS` | A folder with the models, other than `models/` |
| `JAI_LIBS_REQUIRE_TEST_MODELS` | Set, as in CI: a missing model is a failure |

## How it's built

Nothing is compiled from upstream's source. k2-fsa publishes static builds for all five platforms, with ONNX Runtime in them, and `tools/build_libs.jai` downloads the pinned one (20 to 95 MB), checks it by SHA-256 and merges it. The archives have 74 to 110 MB.

| Platform | Needs | What happens |
|---|---|---|
| Linux | `tar`, `bzip2`, `cc`, `ld`, `objcopy`, `ar`, and a `g++` to find `libstdc++.a` | `ld -r` joins what the C API reaches with `libstdc++.a`, `libgcc_eh.a` and `libgcc.a` into one object. Then every symbol but the C API is made local |
| macOS | `tar`, Xcode Command Line Tools | `libtool -static` merges upstream's archives. The program links the system's libc++, Foundation and CoreFoundation |
| Windows | `tar`, and a Visual Studio prompt | `lib.exe` merges upstream's `/MD` archives without `onnxruntime.lib`. The script checks that no ONNX Runtime symbol is defined, and gets the onnxruntime binding's archive |

- **The C++ runtime on Linux** is inside and hidden, so programs can also link libraries with libc++ or their own libstdc++.
- **`-z noexecstack`** keeps ONNX Runtime's assembly files, which don't say whether they need an executable stack, from making the object ask for one. The official Jai compiler's linker refuses an archive that does, as those up to 2.0.3-5 do on Linux x64.
- **glibc:** upstream's Linux objects are built on 2.17, and `tools/compat_glibc.c` has `__xstat` and the like, which newer ones don't let you link. The published archives are made on Ubuntu 22.04, so they're expected to need 2.34.
- **Cross-building for Linux:** see the top of the script.

## Why Windows uses the other binding's ONNX Runtime

A private copy needs symbols that are made local. `ld -r` and `objcopy` do that on Linux, and `ld -r -exported_symbol` on macOS, where the onnxruntime binding hides its own copy. COFF archives have no local symbols, and MSVC's tools can't hide them. So two copies in one program would collide, or the linker would take some objects from each without a word.

So [c/link.jai](c/link.jai) links `../onnxruntime/lib/windows-x64/onnxruntime.lib`. What has to match:

| What | Why |
|---|---|
| ONNX Runtime 1.28 or a later 1.x | sherpa-onnx 2.0.3 asks for version 28 of the C API, through `OrtGetApiBase`, the only name of ONNX Runtime's that its objects refer to. Newer releases of ONNX Runtime keep the older versions of the C API, and older ones give none. A newer sherpa-onnx may ask for a newer one, which the onnxruntime binding then needs |
| `/MD` | Both use the runtime DLLs |
| Visual Studio | At least as new as the newest that built the objects. ONNX Runtime's also ask for `d3d12`, `dxgi`, `dbghelp`, `setupapi` and `pathcch`, which are in the Windows SDK |

`tests/linking.jai` checks on Windows that this archive defines no ONNX Runtime symbol, that the other defines `OrtGetApiBase`, and that both bindings report the same version. So every test that runs a model on Windows runs on the onnxruntime binding's.

## Publishing

Run the workflow `publish-prebuilts` with `lib: sherpa-onnx`, the version that's in `jai-libs.toml` and `tools/fetch.jai`, and `mode: release`. The number after the last `-` counts this repository's packages of one sherpa-onnx. `mode: build` builds, tests and packs the same, and publishes nothing. The release fills in `tools/prebuilts.sha256`, which `tools/fetch.jai` checks against.

The README's steps between `<!-- official: ... -->` and `<!-- official: end -->` are run word for word by `.github/official-release/try.sh`, with Jacket in the official compiler's place.
