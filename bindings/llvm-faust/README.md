# LLVM for Jai

Bindings for the C API of [LLVM](https://llvm.org) 23.1.3, as prebuilt by the Faust project ([`llvm-23.1.3-1`](https://github.com/grame-cncm/faust/releases/tag/llvm-23.1.3-1)). Build IR from Jai, verify and optimize it, write object files for any compiled-in target, or JIT-compile a function and call it. LLVM is linked statically. Targets: X86, AArch64, ARM and WebAssembly.

## Quick start

The archive is too big to commit (about 145 MB on macOS, 230 MB on Linux, 525 MB on Windows), so there is one extra step, once:

```sh
cd path/to/jai-libs/bindings/llvm-faust
jaic tools/fetch.jai -exe tools/fetch.bin && tools/fetch.bin
```

To build the archive from upstream's release instead, run `jaic tools/build_libs.jai -interp` (see [Maintainers](#maintainers) for what that needs). If you forget, the compiler tells you what to run.

Then:

```jai
#import "Basic";
#import "llvm-faust";

Add :: #type (a: s32, b: s32) -> s32 #c_call;

main :: () {
    jit := llvm_jit_create();
    defer close(*jit);
    ctx := jit.llvm_context;

    m := module_create(ctx, "demo");
    defer close(*m);
    b := builder_create(ctx);
    defer close(*b);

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

## Getting it into a project

1. Copy this folder, `bindings/llvm-faust/`, with its fetched archive, into `modules/` beside your program. It needs nothing else, and plain `jaic main.jai` finds it.
2. Or: `jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main`. `-import_dir` names the folder that contains the `llvm-faust/` module: `bindings/` in a clone of this repo.
3. Or: `jacket dep add <repo> --name llvm-faust --module bindings/llvm-faust`, then `jacket run`. Fetch the archive in the clone, as it isn't committed.

Run the examples and tests from this folder:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jaic examples/loop.jai -import_dir .. -exe examples/loop.bin && ./examples/loop.bin
jaic examples/emit_object.jai -import_dir .. -exe examples/emit_object.bin && ./examples/emit_object.bin
jacket test
```

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C++ compiler, CMake, or a system LLVM.

The programs you build depend at run time only on what the system provides: on Linux, libc and libm, with **glibc 2.32 or newer** because of the embedded libstdc++. With packages up to 23.1.3-4 they need `libgcc_s` too, so they don't link with the official Jai compiler. macOS adds the system `libc++`, and Windows the Visual C++ runtime DLLs (`/MD`).

Archives are for `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`. Any other target stops with a compile error. The tests and examples ran on all five, on native runners, on Jacket 0.45.0, in integration run 48505388574. 

**LLVM doesn't run at compile time.** A shared build aborts as it loads (`CommandLine Error: Option 'o' registered more than once!`), so this binding has none and never loads one, even if a `.so` sits beside the archive. Calling it in `#run` stops the build with an error that says so, and the raw `C` API gets the compiler's own error about `,no_dll`. So does `-interp`. Use LLVM from a compiled program.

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

Handles are the C API's pointers, under the names `Llvm_Context`, `Llvm_Module`, `Llvm_Type`, `Llvm_Value`, `Llvm_Block`, `Llvm_Builder` and `Llvm_Target_Machine`. Procedures that can fail return an error string last, empty on success.

| Area | Calls |
|---|---|
| Contexts, modules | `llvm_context_create`, `module_create`, `print_ir` (module, value or type), `parse_ir` (text or bitcode), `write_bitcode`, `link_modules -> error`, `module_function`, `close(*x)` |
| Verifying | `verify_module -> error`, `verify_function -> bool` |
| Types | `void_type`, `int_type(ctx, bits)`, `bool_type`, `float_type`, `double_type`, `ptr_type`, `function_type(ret, params, variadic)`, `struct_type`, `array_type`, `vector_type` |
| Constants | `const_int`, `const_uint`, `const_real`, `const_null`, `const_string` |
| Functions | `add_function`, `function_param`, `function_param_count`, `set_linkage`, `set_name`, `get_name`, `append_block` |
| IR builder | `builder_create`, `position_at_end`, `insert_block`; `build_add`, `build_sub`, `build_mul`, `build_sdiv` and friends; `build_fadd` and friends; `build_icmp`, `build_fcmp`, `build_select`, `build_phi` + `add_incoming`, `build_alloca`, `build_load`, `build_store`, `build_gep`, `build_call`, `build_ret`, `build_br`, `build_cond_br`, casts such as `build_zext` and `build_si_to_fp` |
| Targets | `llvm_init_native_target`, `llvm_init_all_targets`, `llvm_host_triple`, `llvm_host_cpu`, `llvm_host_cpu_features`, `llvm_target_machine_create(triple, cpu, features, opt, reloc, code_model)`, `configure_module` |
| Optimizing | `optimize(module, "default<O2>", target_machine)` |
| Object files | `emit_object_file(tm, module, path)`, `emit_to_memory(tm, module, assembly = false)`, `object_symbols(bytes)` |
| JIT (ORC LLJIT) | `llvm_jit_create`, `jit.llvm_context`, `jit_add_module(*jit, *module)`, `jit_lookup(*jit, name, Proc_Type)`, `jit_lookup_address`, `jit_define_symbol(*jit, name, proc)`, `close(*jit)` |
| Enums | `Llvm_Int_Predicate` (`.SLE`), `Llvm_Real_Predicate` (`.OLT`), `Llvm_Linkage` (`.INTERNAL`), `Llvm_Code_Gen_Opt` (`.AGGRESSIVE`), `Llvm_Reloc_Mode` (`.PIC`), `Llvm_Code_Model` (`.SMALL`) |
| Raw errors | `llvm_take_error(Llvm_Error) -> string`, `llvm_take_message(*u8) -> string`; each frees what it is given |

### Who owns what

`close(*x)` frees a context, module, builder, target machine or JIT and nulls your variable. It's safe twice, on a null handle, and on what a failed call returned, so `defer close(*x)` right after making something is always correct:

- **It takes a pointer because it nulls the variable you pass.** It can't null other copies, so close through one variable. Passing handles by value to helpers is fine, as long as the helper doesn't close them.
- **Close modules and builders before their context**, as `defer` does in creation order. A context frees the modules in it, so a module closed after its context crashes.
- **`jit_add_module(*jit, *m)` and `link_modules(dest, *source)` take the module and null your variable,** so a `defer close(*m)` from earlier then does nothing. This holds when they fail after starting, as on a clashing definition. After a failed link, `dest` may be half changed, so close it rather than use it.
- **Refused calls leave the module yours:** a null module, a closed JIT, a module from another context, or linking a module into itself. These return an error and don't touch your variable, so `defer close(*m)` still frees it.
- **`jit.llvm_context` belongs to the JIT.** Build modules in it, and don't close it: that's refused with an assert. `close(*jit)` frees it along with all compiled code, so procedures from `jit_lookup` stop being callable, and any modules still in it are freed too.

A null handle fails clearly: procedures returning an error string say what's null, and the rest assert with the procedure's name. Bad parameter indexes, values that aren't functions, and `jit_lookup` with a type that isn't a `#c_call` procedure are caught too, the last at compile time. If you compile asserts out, those calls do nothing and return null.

### Memory

LLVM allocates its contexts, modules and compiled code with its own C++ allocator, not `context.allocator`.

| What | Comes from | Release |
|---|---|---|
| `write_bitcode`, `emit_to_memory`, `object_symbols` | `context.allocator`, so `,, temp` works | `array_free`. `object_symbols` is one block, strings included |
| `print_ir`, `get_name`, `llvm_host_*`, error strings | Temporary storage; `copy_string` what you keep | Nothing |

LLVM's warnings while linking go to stderr, and its other diagnostics stay inside it. `link_modules` returns its errors.

JIT-compiled code finds libc by itself; for your own `#c_call` procedures use `jit_define_symbol`. It also finds what LLVM calls where a processor has no instruction, such as dividing 128-bit integers: on Linux `llvm_jit_create` gives it the archive's own copies of those ([c/runtime_helpers.jai](c/runtime_helpers.jai), [jit_helpers.jai](jit_helpers.jai)). A procedure of the same name in your module comes first.

**On Linux, don't throw through compiled code.** The system can't look through it: only the archive's own copy of GCC's runtime can (see "C++ runtime"). If a procedure given to `jit_define_symbol` is C++ of yours, catch what it throws before it returns, or the program ends. From such a procedure `backtrace` shows nothing above the compiled code, and `pthread_exit` ends the thread without visiting the frames above it.

### The raw API

The C API isn't visible from a plain import. Write `C :: #import "llvm-faust/c";`, which is the module this one uses, so handles pass straight to it. LLVM's prefix is dropped: `LLVMBuildFreeze` is `C.BuildFreeze`. `C` covers Core, Analysis, BitReader, BitWriter, Comdat, DebugInfo, Disassembler, Error, ErrorHandling, ExecutionEngine (MCJIT), IRReader, LLJIT, LLJITUtils, Linker, Object, Orc, OrcEE, Support, Target, TargetMachine and PassBuilder. `lto.h` isn't bound, since upstream ships libLTO only as a shared library.

**Changed after 23.1.3-3,** in the raw module:

- Parameters that had the name of their own type have another: `ContextRef` is `Context`, and `Linkage`, `UnnamedAddr`, `ChecksumKind` and `CodeModel` have `The` in front. Only calls that name them have to change: `C.SetLinkage(g, Linkage = l)` is `C.SetLinkage(g, TheLinkage = l)`.
- Some enum values print a shorter name: `C.AtomicOrdering.AtomicOrderingAcquire` prints `Acquire`. Both names work in code, and `enum_names` lists both, so it isn't a count of the values.

Importing plainly is safe alongside other libraries: types are prefixed `Llvm_`, anything callable with no arguments is prefixed `llvm_`, and the rest overloads on its first parameter.

## C++ runtime

LLVM is C++, and upstream built it with a different runtime on each OS:

| Platform | Upstream's compiler | Runtime | How it is provided |
|---|---|---|---|
| Linux | GCC 14, manylinux_2_28 | libstdc++ (`__cxx11` ABI) | `libstdc++.a`, `libgcc_eh.a` and `libgcc.a` are merged into the archive and renamed (below) |
| macOS | AppleClang 17, deployment target 10.15 | libc++ | The system's, by `#system_library "c++"` in `c/link.jai` |
| Windows | MSVC 19.44 | MSVCRT and msvcprt, `/MD` | `/DEFAULTLIB` directives in the objects |

On Linux, a program can't normally hold both libstdc++ and a static libc++, because both define `std::exception` and friends. So every symbol that `libstdc++.a`, `libgcc_eh.a` and `libgcc.a` define is prefixed `lfcxx_` in every object of the archive, along with LLVM's few bare C globals such as `Cleanup` and `EmbedDebug`. This archive then can't clash with any other library's C++ runtime; `LLVM*` and `llvm::` names stay as they are.

**Exceptions stay inside the archive.** After 23.1.3-4 it has GCC's unwinder too, which walks the stack when C++ throws, and the JIT tells that copy about the code it compiles. The system's copy, in `libgcc_s`, doesn't know that code. Jai can't throw, so this matters only for C++ of your own, called by compiled code through `jit_define_symbol`: an exception of the system's C++ runtime that has to pass through compiled code isn't caught above it, and ends the program.

The rename table is at `lib/<platform>/cxx_runtime.map` on Linux. To put C++ that uses LLVM's C++ API next to this archive, compile it with libstdc++ (and the `__cxx11` ABI) and apply the table to your objects: `objcopy --redefine-syms=cxx_runtime.map in.o out.o`.

## Maintainers

Only needed when upgrading LLVM. Our scripts are in Jai; upstream's prebuilt archives are simply downloaded and merged, and nothing is compiled. `build_libs` uses tools from your system to do this:

| Platform | Needs |
|---|---|
| Linux | `tar`, `xz`, `ar`, `nm`, `objcopy`, and `cc` to locate `libstdc++.a`, `libgcc_eh.a` and `libgcc.a` |
| macOS | `tar`, `xz`, `libtool` |
| Windows | `lib.exe` from a Visual Studio developer prompt |

```sh
jaic tools/build_libs.jai -interp     # fetch upstream's pinned release, write lib/<host>/
jaic tools/generate.jai -interp       # regenerate c/module.jai from vendor/include; also needs llvm-nm and a C compiler
```

`-- libstdcxx=<file>`, `libgcc_eh=<file>` and `libgcc=<file>` pick the parts of GCC's runtime to embed, which set the glibc floor: publish from ubuntu-22.04 (GCC 11). `-- platform=linux-arm64` merges the other Linux platform from a Linux host. `vendor/include` is copied from upstream's release, and the `llvm-c` headers there are identical on all five platforms. To publish, run the `publish-prebuilts` workflow with `lib=llvm-faust`, `version=23.1.3-1` and `mode=release`.

## License

| Part | License | Text, in [vendor/licenses/](vendor/licenses/) |
|---|---|---|
| LLVM | Apache-2.0 with LLVM Exceptions | `LLVM-LICENSE.TXT` |
| Code from other projects in LLVM: regular expressions and their string copying, xxHash, Unicode conversions and character names, MD5, and on Windows a header for finding Visual Studio | BSD-3-Clause and Henry Spencer's terms, ISC, BSD-2-Clause, Unicode, public domain, MIT | `LLVM-third-party.txt` |
| libstdc++ and, after 23.1.3-4, libgcc, in the Linux archives | GPL-3.0 with the GCC Runtime Library Exception, whose section 1 says: "You have permission to propagate a work of Target Code formed by combining the Runtime Library with Independent Modules, even if such propagation would otherwise violate the terms of GPLv3, provided that all Target Code was generated by Eligible Compilation Processes. You may then convey such a combination under terms of your choice, consistent with the licensing of the Independent Modules". Parts have notices of Hewlett-Packard and Silicon Graphics too, and its name demangler has terms of its own: the GPL 2 or later, with a permission to link it. So has libgcc's arithmetic for 128-bit and 16-bit floating point: the LGPL 2.1 or later, with such a permission. Packages up to 23.1.3-4 don't have the demangler's notice | `libstdc++-COPYING3`, `libstdc++-COPYING.RUNTIME`, `libstdc++-more-notices.txt`, `libgcc-soft-fp.txt`, `LGPL-2.1.txt` |

A program you distribute should carry LLVM's license and the notices in `LLVM-third-party.txt`, and on Linux those of libstdc++ and libgcc. Packages up to 23.1.3-3 have only `LLVM-LICENSE.TXT`.
