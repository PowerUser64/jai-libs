# Maintaining onnxruntime

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/onnxruntime in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/onnxruntime). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/build_libs.jai -interp -- force` | Downloads the static build of ONNX Runtime and makes the archive from it | See below |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include` | libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |

## Where ONNX Runtime comes from

Nothing is compiled from ONNX Runtime's source here. The archives repackage csukuangfj's [onnxruntime-libs](https://github.com/csukuangfj/onnxruntime-libs/releases/tag/v1.28.2), static builds of 1.28.2 that the CI of [onnxruntime-build](https://github.com/csukuangfj/onnxruntime-build) makes from Microsoft's source. They're the files that sherpa-onnx 2.0.3 links. `tools/build_libs.jai` checks their SHA-256.

| Platform | File |
|---|---|
| linux-x64 | `onnxruntime-linux-x64-static_lib-1.28.2-glibc2_17.zip` |
| linux-arm64 | `onnxruntime-linux-aarch64-static_lib-1.28.2-glibc2_17.zip` |
| macos-arm64 | `onnxruntime-osx-arm64-static_lib-1.28.2.zip` |
| macos-x64 | `onnxruntime-osx-x86_64-static_lib-1.28.2.zip` |
| windows-x64 | `onnxruntime-win-x64-static_lib-MD-Release-1.28.2.tar.bz2` |

- **Why not from source:** Microsoft's repository couldn't be reached when this was made, and a build takes hours and 10 to 20 GB for each platform.
- **The cost:** no XNNPACK, as these builds have only the CPU. Microsoft publishes no static builds. The version is older than the newest, as sherpa-onnx 2.0.3 uses this one.

| Platform | What the script does | Needs |
|---|---|---|
| Linux | Joins what `OrtJaiGetApiBase` reaches with `libstdc++.a`, `libgcc_eh.a` and `libgcc.a`, and hides every other name | `cc`, `ld`, `objcopy`, `ar`, `g++` |
| macOS | `ld -r -exported_symbol _OrtJaiGetApiBase`, then `libtool -static` | Xcode Command Line Tools |
| Windows | Takes the `/MD` library as it is, and adds `entry.obj` | `tar`, and `cl` and `lib` from a Visual Studio prompt |

- **`tools/entry.c`** exports `OrtGetApiBase` as `OrtJaiGetApiBase`, so that this binding never reaches another ONNX Runtime by name.
- **glibc:** the objects were compiled for 2.17. The published archives are joined on Ubuntu 22.04 with its libstdc++, and link with 2.32 and later. `tools/compat_glibc.c` supplies `__xstat` and others, which newer ones no longer link.
- **The stack** isn't executable: some of ONNX Runtime's assembly doesn't say so, and the build marks the result.
- **Windows:** the objects also name `dbghelp`, `setupapi`, `pathcch`, `dxgi` and `d3d12` of the Windows SDK.
- **The size of `OrtApi`** is compared with version 28 of the header, so a header of another version doesn't compile.

**Adding another provider,** such as CUDA, means its struct of options and a constructor. `Ort_Provider_Kind` has the names already.

## With sherpa-onnx

| Platform | sherpa-onnx's archive | This archive | In one program |
|---|---|---|---|
| Linux | Hides all but its C API | Hides all but `OrtJaiGetApiBase` | Two copies |
| macOS | ONNX Runtime's names are global | Hides all but `_OrtJaiGetApiBase` | Two copies |
| Windows | Has no ONNX Runtime, and links this archive | ONNX Runtime's names are global | **One copy, this one** |

- **Upgrading on Windows:** sherpa-onnx 2.0.3 asks for version 28 of the C API, which any 1.x from 1.28 on has. A newer sherpa-onnx may need a newer one, and its README says which. If Microsoft built a version with a newer Visual Studio, programs have to be linked with at least that, sherpa-onnx's too.
- **Why they share it there:** both archives once held the same 887 objects, and the linker took each from whichever came first, which tied the two bindings to one build. Giving sherpa-onnx a renamed copy would double the code in programs, and its download would stay at 900 MB.
- **On linux-arm64,** sherpa-onnx's archive refers strongly to `_ZTHN3re25hooks7contextE`, which nothing defines, because objcopy of binutils 2.38 turned a weak reference into a strong one. Beside a second RE2, linking failed. So this archive gives its own weak references to absent C++ names private names (`OrtJaiWeak.*`).
- **The check:** `tools/check_with_sherpa.jai` runs both in turn and at once, and CI does that on every platform.

## How it was checked

| What | How |
|---|---|
| Models written byte by byte in Jai: sums, products, `Softmax`, and one for each type | Against results computed in Jai, and the bits of `float16` |
| Eight of ONNX's tests, from [onnx 1.18.0](https://github.com/onnx/onnx/tree/v1.18.0/onnx/backend/test/data/node), in `tests/data/onnx_node` (Apache-2.0) | The outputs that come with them |
| Errors | Wrong names, shapes and types, missing inputs, models that are damaged, empty or have unknown operators, missing files and providers |
| Threads | One session from two threads, and two sessions on two, 200 runs each |
| Linking, on Linux | The program needs no shared C++ runtime or ONNX Runtime, and its stack isn't executable |

Also zero and closed values, and a second `close`. XNNPACK is compared with the CPU if a build has it. This one hasn't, so it has never run.
