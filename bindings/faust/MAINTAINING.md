# Maintaining faust

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/faust in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/faust). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does |
|---|---|
| `jacket test` | Runs the tests |
| `jaic tools/build_libs.jai -interp` | Builds the archive from source, and llvm-faust's if it's needed. Some minutes |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include`. It needs libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |

| Platform | What building needs |
|---|---|
| All | `cmake`, `ninja` (or `make`, or `nmake`), and about 3 GB of disk |
| Linux | g++ 11 as `c++`, which is Ubuntu 22.04's, `tar`, `xz`, `ar`, `nm`, `objcopy` |
| macOS | Xcode Command Line Tools, `tar`, `xz` |
| Windows | A Visual Studio prompt, and the system's `tar.exe` |

To publish, run the `publish-prebuilts` workflow with `lib=faust`, the version and `mode=release`.

## How it's built

`tools/build_libs.jai` runs Faust's own CMake build. This archive is [llvm-faust](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/llvm-faust)'s with libfaust's objects added, as libfaust uses LLVM's C++ API and has to share its C++ runtime. On Linux, after 2.95.5-4, that includes libgcc with its unwinder.

- **The compiler has to use libstdc++ 11's headers.** Those of GCC 13 and later need `std::ios_base_library_init`, which the embedded library doesn't have. The build stops with a clear error then. Elsewhere, unpack `libstdc++-11-dev` from Ubuntu 22.04, and give `-- gcc11=<dir>`: that compiles with `zig c++` for glibc 2.32. With it, `-- platform=linux-arm64` builds for that. Other options are `work=`, `jobs=` and `libstdcxx=`: see the script's top.
- **glibc:** the archive needs 2.32, for `__libc_single_threaded`, which the embedded libstdc++ uses: programs link with 2.32 and not with 2.31. It's built on Ubuntu 22.04, so a new one can need up to 2.35.
- **Two files of upstream's are deleted before building:** `LEFT_OUT_FILES` in `tools/build_libs.jai` lists them, and `source_without` in `jai-libs.toml` does it for the source archive. Both lists have to agree.
- **One file of upstream's is changed:** `compiler/parser/sourcereader.cpp` falls back to the embedded libraries when a file isn't found. The script stops if upstream moves that code. `tools/shim/faust_jai.cpp` is compiled in.
- **Names:** see [README.md](README.md#c-runtime-and-other-libraries). `LLVM*` and `llvm::` stay global. llvm-faust's objects are identical, so whichever archive comes first provides them.

| Size | Value |
|---|---|
| The archive on linux-x64, and on linux-arm64 | 281 MB and 267 MB. 35 MB of it is libfaust and the libraries |
| `examples/hello.jai` on linux-x64, without options | 105 MB, compiled and linked in 2 to 3 s |
| With `-link_arg -Wl,--gc-sections` | 91 MB |
| With `-link_arg -s` as well | 80 MB |
| `examples/hello.jai`, start to finish | About 30 ms |

Its size hardly depends on what a program calls: libfaust initializes every target that LLVM is built for (X86, AArch64, ARM, WebAssembly), so that factories can be compiled for other machines.

## Why not at compile time

A `libfaust.so` ends the process as soon as it loads, with `CommandLine Error: Option 'o' registered more than once!`, because LLVM's options get registered twice. So `c/link.jai` always uses `,no_dll`, and a `.so` beside the archive is ignored. A call in `#run` stops the build with `faust.compile_factory: libfaust can't run at compile time, so call this from a compiled program, not from #run`. With `-interp`, or for the raw API in `#run`, the compiler's own error names the function.

## Which processor it compiles for

LLVM names AMD processors, and many of Intel's, by family and model, and libfaust compiles for all that the name implies. A machine with AVX-512 hidden, as many virtual machines in the cloud, is still `znver4`, and the code would crash. So on x64, an empty `target` uses `faust_runnable_target()`:

| This machine | Target |
|---|---|
| Has all that LLVM's name implies, by CPUID and XCR0 (what the system saves) | LLVM's name |
| Hasn't, or the binding doesn't list that name (older or low-power ones, and those after Zen 5 and Meteor Lake) | The best of `x86-64-v3`, `x86-64-v2` and `x86-64` |

Elsewhere, libfaust's own choice stands, which `faust_machine_target()` gives. This runs when compiling, and never in `compute`. `sha_key` and `factory_target` are those of the target that was really used.

## Threads

libfaust has one global state for compiling (`gGlobal`), and global tables of factories. Its API isn't safe for threads unless `startMTDSPFactories` was called, and that call isn't safe to race. The binding handles both. `faust_lib_context()` holds libfaust's lock to the end of its block, since `createLibContext` from one thread would corrupt a compile on another. Calls that would wipe the state being built return an error, and a second scope on a thread fails an assertion. libfaust compiles on a helper thread of its own, with a larger stack.

`setCMemoryManager` isn't used by the JIT, so libfaust's own memory can't come from `context.allocator`.
