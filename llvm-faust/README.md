# LLVM for Jai

Bindings for the C API of [LLVM](https://llvm.org) 23.1.3, as prebuilt by the Faust project ([`llvm-23.1.3-1`](https://github.com/grame-cncm/faust/releases/tag/llvm-23.1.3-1)). Build IR from Jai, verify and optimize it, write object files for any compiled-in target, or JIT-compile a function and call it. LLVM is linked statically. Targets: X86, AArch64, ARM and WebAssembly.

## Quick start

The archive is too big to commit (about 145 MB on macOS, 230 MB on Linux, 525 MB on Windows), so there is one extra step, once:

```sh
cd path/to/jai-bindings/llvm-faust
jaic tools/fetch.jai -exe tools/fetch.bin && tools/fetch.bin
```

**Until the archives are published this reports that `tools/prebuilts.sha256` has no entry for your platform.** Build the archive from upstream's release instead (see [Maintainers](#maintainers) for what that needs):

```sh
jaic tools/build_libs.jai -interp
```

Then:

```jai
#import "Basic";
#import "llvm-faust";

Add :: #type (a: s32, b: s32) -> s32 #c_call;

main :: () {
    jit := jit_create();
    defer dispose(*jit);
    ctx := jit.llvm_context;

    m := module_create(ctx, "demo");
    defer dispose(m);
    b := builder_create(ctx);
    defer dispose(b);

    i32 := int_type(ctx, 32);
    add := add_function(m, "add", function_type(i32, .[i32, i32]));
    position_at_end(b, append_block(ctx, add, "entry"));
    build_ret(b, build_add(b, function_param(add, 0), function_param(add, 1)));

    assert(verify_module(m) == "");
    print("%", print_ir(m));

    jit_add_module(*jit, *m);
    native_add := jit_lookup(*jit, "add", Add);
    print("%\n", native_add(40, 2));    // 42
}
```

```sh
jaic main.jai -import_dir path/to/jai-bindings/llvm-faust -exe main && ./main
```

`-import_dir` names the folder that contains the `llvm-faust/` module. Run the examples and tests from this folder:

```sh
jaic examples/hello.jai -import_dir . -exe examples/hello.bin && ./examples/hello.bin
jaic examples/loop.jai -import_dir . -exe examples/loop.bin && ./examples/loop.bin
jaic examples/emit_object.jai -import_dir . -exe examples/emit_object.bin && ./examples/emit_object.bin
jacket test
```

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C++ compiler, CMake, or a system LLVM.

The programs you build depend at run time only on what the system provides: on Linux, libc, libm and `libgcc_s`, with **glibc 2.32 or newer** because of the embedded libstdc++. macOS adds the system `libc++`, and Windows the Visual C++ runtime DLLs (`/MD`).

Archives are for `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`. Any other target stops with a compile error. So far the examples and tests have run on linux-x64 and on linux-arm64 under QEMU; macOS and Windows have only been compile-checked. `#run` and `-interp` can't call into a static archive, so use LLVM from a compiled program.

### Size and link time

Only the parts of LLVM you reach are linked. Measured on linux-x64, including jaic's compile:

| Program | Link and compile | Executable | With `-link_arg -Wl,--gc-sections` |
|---|---|---|---|
| `llvm_version()` only | 0.3 s | 9 MB | |
| IR building, verifying, printing | 0.6 s | 20 MB | |
| Native object emission | 1.0 s | 50 MB | |
| JIT (`examples/hello.jai`) | 1.1 s | 54 MB | 41 MB, or 35 MB with `-link_arg -s` as well |
| `init_all_targets`, cross-compiling | 1.3 s | 69 MB | 55 MB |

`--gc-sections` works and is safe here; a module cannot pass it for you, so it is your choice on the command line.

## API

Handles are the C API's pointers, under the names `Llvm_Context`, `Llvm_Module`, `Llvm_Type`, `Llvm_Value`, `Llvm_Block`, `Llvm_Builder` and `Llvm_Target_Machine`. `dispose` works on all of them and ignores null. Procedures that can fail return an error string last, empty on success. Returned strings and bytes are in temporary storage; `copy_string` what you keep.

| Area | Calls |
|---|---|
| Contexts, modules | `context_create`, `module_create`, `print_ir` (module, value or type), `parse_ir` (text or bitcode), `write_bitcode`, `link_modules`, `module_function` |
| Verifying | `verify_module -> error`, `verify_function -> bool` |
| Types | `void_type`, `int_type(ctx, bits)`, `bool_type`, `float_type`, `double_type`, `ptr_type`, `function_type(ret, params, variadic)`, `struct_type`, `array_type`, `vector_type` |
| Constants | `const_int`, `const_uint`, `const_real`, `const_null`, `const_string` |
| Functions | `add_function`, `function_param`, `function_param_count`, `set_linkage`, `set_name`, `get_name`, `append_block` |
| IR builder | `builder_create`, `position_at_end`, `insert_block`; `build_add`, `build_sub`, `build_mul`, `build_sdiv` and friends; `build_fadd` and friends; `build_icmp`, `build_fcmp`, `build_select`, `build_phi` + `add_incoming`, `build_alloca`, `build_load`, `build_store`, `build_gep`, `build_call`, `build_ret`, `build_br`, `build_cond_br`, casts such as `build_zext` and `build_si_to_fp` |
| Targets | `init_native_target`, `init_all_targets`, `host_triple`, `host_cpu`, `host_cpu_features`, `target_machine_create(triple, cpu, features, opt, reloc, code_model)`, `configure_module` |
| Optimizing | `optimize(module, "default<O2>", target_machine)` |
| Object files | `emit_object_file(tm, module, path)`, `emit_to_memory(tm, module, assembly = false)`, `object_symbols(bytes)` |
| JIT (ORC LLJIT) | `jit_create`, `jit.llvm_context`, `jit_add_module(*jit, *module)`, `jit_lookup(*jit, name, Proc_Type)`, `jit_lookup_address`, `jit_define_symbol(*jit, name, proc)`, `dispose(*jit)` |
| Errors | `take_error(LLVMErrorRef) -> string`, `take_message(*u8) -> string`; each frees what it is given |

Handing a module to the JIT nulls your variable, so `defer dispose(m)` stays correct. Disposing the JIT frees all its code. JIT-compiled code finds libc by itself; for your own `#c_call` procedures use `jit_define_symbol`.

Everything else in the headers is in `C`, with LLVM's prefix dropped: `LLVMBuildFreeze` is `C.BuildFreeze`. `C` covers Core, Analysis, BitReader, BitWriter, Comdat, DebugInfo, Disassembler, Error, ErrorHandling, ExecutionEngine (MCJIT), IRReader, LLJIT, LLJITUtils, Linker, Object, Orc, OrcEE, Support, Target, TargetMachine and PassBuilder. `lto.h` isn't bound, since upstream ships libLTO only as a shared library.

Importing plainly is meant to be safe: wrappers use `Llvm_` type names and `build_` prefixes, and raw names stay inside `C`.

## C++ runtime

LLVM is C++, and upstream built it with a different runtime on each OS:

| Platform | Upstream's compiler | Runtime | How it is provided |
|---|---|---|---|
| Linux | GCC 14, manylinux_2_28 | libstdc++ (`__cxx11` ABI) | `libstdc++.a` is merged into the archive and renamed (below) |
| macOS | AppleClang 17, deployment target 10.15 | libc++ | The system's, by `#system_library "c++"` in `link.jai` |
| Windows | MSVC 19.44 | MSVCRT and msvcprt, `/MD` | `/DEFAULTLIB` directives in the objects |

On Linux, a program can't normally hold both libstdc++ and a static libc++, because both define `std::exception` and friends. So every symbol `libstdc++.a` defines is prefixed `lfcxx_` in every object of the archive, along with LLVM's few bare C globals such as `Cleanup` and `EmbedDebug`. This archive then can't clash with any other library's C++ runtime; `LLVM*` and `llvm::` names stay as they are.

The rename table is at `llvm-faust/lib/<platform>/cxx_runtime.map` on Linux. To put C++ that uses LLVM's C++ API next to this archive, compile it with libstdc++ (and the `__cxx11` ABI) and apply the table to your objects: `objcopy --redefine-syms=cxx_runtime.map in.o out.o`.

## Maintainers

Only needed when upgrading LLVM. Our scripts are in Jai; upstream's prebuilt archives are simply downloaded and merged, and nothing is compiled. `build_libs` uses tools from your system to do this:

| Platform | Needs |
|---|---|
| Linux | `tar`, `xz`, `ar`, `nm`, `objcopy`, and `cc` to locate `libstdc++.a` |
| macOS | `tar`, `xz`, `libtool` |
| Windows | `lib.exe` from a Visual Studio developer prompt |

```sh
jaic tools/build_libs.jai -interp     # fetch upstream's pinned release, write llvm-faust/lib/<host>/
jaic tools/generate.jai -interp       # regenerate llvm-faust/c.jai from vendor/include; also needs llvm-nm and a C compiler
```

`-- libstdcxx=<file>` picks the `libstdc++.a` to embed, which sets the glibc floor: publish from ubuntu-22.04 (GCC 11). `-- platform=linux-arm64` merges the other Linux platform from a Linux host. `vendor/include` is copied from upstream's release, and the `llvm-c` headers there are identical on all five platforms. To publish, run the `publish-prebuilts` workflow with `lib=llvm-faust`, `version=23.1.3-1` and `mode=release`.

LLVM is under the Apache License 2.0 with LLVM Exceptions. libstdc++ is under the GPL with the GCC Runtime Library Exception, which allows this use.
