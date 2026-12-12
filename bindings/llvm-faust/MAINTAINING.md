# Maintaining llvm-faust

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/llvm-faust in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/llvm-faust). Packages leave out `tools/` and `tests/`.

## Commands

Run them from this folder.

| Command | What it does |
|---|---|
| `jacket test` | Runs the tests |
| `jaic tools/build_libs.jai -interp` | Downloads upstream's prebuilt archives and joins them into one. Nothing is compiled |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai` from `vendor/include`. It needs libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |

| Platform | What `build_libs` needs |
|---|---|
| Linux | `tar`, `xz`, `ar`, `nm`, `objcopy`, and `cc`, to find `libstdc++.a`, `libgcc_eh.a` and `libgcc.a` |
| macOS | `tar`, `xz`, `libtool` |
| Windows | `lib` from a Visual Studio prompt |

- **glibc:** `-- libstdcxx=<file>`, `libgcc_eh=<file>` and `libgcc=<file>` choose the parts of GCC's runtime, which decide what glibc programs need. Publish from Ubuntu 22.04 (GCC 11).
- **The other Linux:** `-- platform=linux-arm64`, from any Linux.
- **The headers** in `vendor/include` are upstream's, and those of `llvm-c` are the same on all five platforms.
- **To publish,** run the `publish-prebuilts` workflow with `lib=llvm-faust`, the version and `mode=release`.

## C++ runtime

| Platform | Upstream's compiler | Runtime | How it's provided |
|---|---|---|---|
| Linux | GCC 14, manylinux_2_28 | libstdc++, with the `__cxx11` ABI | Joined into the archive and renamed |
| macOS | AppleClang 17, for 10.15 | libc++ | The system's, by `#system_library "c++"` in `c/link.jai` |
| Windows | MSVC 19.44 | MSVCRT and msvcprt, `/MD` | `/DEFAULTLIB` in the objects |

A program on Linux can't normally hold both libstdc++ and a static libc++, as both define `std::exception` and others. So every name that `libstdc++.a`, `libgcc_eh.a` and `libgcc.a` define begins with `lfcxx_` in this archive, and so do LLVM's few plain C globals, such as `Cleanup` and `EmbedDebug`. `LLVM*` and `llvm::` stay as they are.

**Exceptions:** after 23.1.3-4, the archive also has GCC's unwinder, and the JIT tells that copy about the code that it compiles. The system's copy, in `libgcc_s`, doesn't know that code. So an exception of the system's C++ runtime can't pass through it.

**Arithmetic that a processor lacks:** on Linux, `c/runtime_helpers.jai` and `jit_helpers.jai` give compiled code the archive's own copies of what LLVM calls for it.

**Your own C++ beside it,** if it uses LLVM's C++ API: compile it with libstdc++ and the `__cxx11` ABI, and apply the table of names to your objects:

```sh
objcopy --redefine-syms=lib/linux-x64/cxx_runtime.map in.o out.o
```

## Why not at compile time

A shared library of LLVM ends the process as it loads, with `CommandLine Error: Option 'o' registered more than once!`. So there's none, and one beside the archive is never loaded. A call in `#run` stops the build with an error that says so. For the raw C API and with `-interp`, the compiler's own error names `,no_dll`.
