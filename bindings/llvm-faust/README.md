# llvm-faust

Jai bindings for the C API of [LLVM](https://llvm.org) 23.1.3: make code from Jai, optimize it, write object files, or compile a function while your program runs and call it. It's the LLVM that [faust](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/faust) uses, [built by the Faust project](https://github.com/grame-cncm/faust/releases/tag/llvm-23.1.3-1), for X86, AArch64, ARM and WebAssembly. You can use it without Faust.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | Apache-2.0 with the LLVM exception, with other parts: [details](#license) |
| **At run time** | On Linux the C library (glibc 2.32 or later), on macOS the system's libc++, on Windows the Visual C++ runtime |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

The compiled library takes 145 MB of disk on macOS, 250 MB on Linux and 525 MB on Windows. [Programs](#size) take 9 to 80 MB.

## Quick start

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
    print("%\n", native_add(40, 2));   // 42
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs llvm-faust` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=llvm-faust&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `llvm-faust/`, or put `llvm-faust/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name llvm-faust --module bindings/llvm-faust --min-release-age 0`, then `jaic modules/llvm-faust/build.jai -interp -- libs llvm-faust`. Then `jacket run`, or compile with `-import_dir modules/llvm-faust/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these. Handles are LLVM's pointers, named `Llvm_Context`, `Llvm_Module`, `Llvm_Type`, `Llvm_Value` and so on.

| Area | Calls |
|---|---|
| Contexts and modules | `llvm_context_create`, `module_create`, `print_ir`, `parse_ir`, `write_bitcode`, `link_modules`, `module_function`, `close(*x)` |
| Checking | `verify_module`, `verify_function` |
| Types | `void_type`, `int_type(ctx, bits)`, `bool_type`, `float_type`, `double_type`, `ptr_type`, `function_type`, `struct_type`, `array_type`, `vector_type` |
| Constants | `const_int`, `const_uint`, `const_real`, `const_null`, `const_string` |
| Functions | `add_function`, `function_param`, `function_param_count`, `set_linkage`, `set_name`, `get_name`, `append_block` |
| Instructions | `builder_create`, `position_at_end`, `insert_block`, and `build_...`: `build_add`, `build_fadd`, `build_icmp`, `build_phi` with `add_incoming`, `build_load`, `build_gep`, `build_call`, `build_cond_br`, `build_zext` and the rest |
| Optimizing | `optimize(module, "default<O2>", target_machine)` |
| Targets | `llvm_init_native_target`, `llvm_init_all_targets`, `llvm_host_triple`, `llvm_host_cpu`, `llvm_host_cpu_features`, `llvm_target_machine_create`, `configure_module` |
| Object files | `emit_object_file(tm, module, path)`, `emit_to_memory(tm, module, assembly = false)`, `object_symbols(bytes)` |
| Compiling and calling | `llvm_jit_create`, `jit_add_module`, `jit_lookup(*jit, name, Proc_Type)`, `jit_lookup_address`, `jit_define_symbol(*jit, name, proc)` |
| Choices for these | `Llvm_Int_Predicate` (`.SLE`), `Llvm_Real_Predicate` (`.OLT`), `Llvm_Linkage` (`.INTERNAL`), `Llvm_Code_Gen_Opt` (`.AGGRESSIVE`), `Llvm_Reloc_Mode` (`.PIC`), `Llvm_Code_Model` (`.SMALL`) |
| Errors of the raw C API | `llvm_take_error`, `llvm_take_message` |

Compiled code finds the C library's functions by itself. For your own `#c_call` procedures, use `jit_define_symbol`. **On Linux,** it also finds what LLVM calls where a processor has no instruction, such as dividing 128-bit integers: `llvm_jit_create` provides those. If your module or `jit_define_symbol` has a procedure of the same name, that one is used.

**On Windows,** this library doesn't bring them. So `jit_lookup` gives an error for code that divides 128-bit integers, for example, unless your module has the procedure, such as `__udivti3`. **It has to have the form that LLVM calls there, or the results are wrong without an error:** it gets the addresses of both numbers, and returns the result in `xmm0`. In LLVM's language that's `define <2 x i64> @__udivti3(ptr %a, ptr %b)`. On macOS, nobody has tried which of them the system has.

## Who owns what

`close(*x)` frees a context, module, builder, target machine or JIT, and sets your variable to null. It's safe twice, and on what a failed call returned.

- **Close modules and builders before their context,** as `defer` does if you make them in that order. A context frees its modules, so **a module that's closed after its context crashes.**
- **Other copies of a handle aren't set to null.** So close through one variable.
- **`jit_add_module(*jit, *m)` and `link_modules(dest, *source)` take the module** and set your variable to null, also when they fail after they began. After a failed link, `dest` can be half changed: close it.
- **If they refuse at once,** the module stays yours: for a null module, a closed JIT, a module of another context, or one linked into itself.
- **`jit.llvm_context` belongs to the JIT.** Build modules in it, and don't close it: that's refused with an assertion. `close(*jit)` frees it with all compiled code, so **procedures from `jit_lookup` can't be called any more.**

| What you get | Comes from |
|---|---|
| `write_bitcode`, `emit_to_memory`, `object_symbols` | `context.allocator`. Free them with `array_free` |
| `print_ir`, `get_name`, `llvm_host_...`, errors | Temporary storage |
| Contexts, modules and compiled code | LLVM's own memory |

## Good to know

- **Errors** are text that comes last, empty if all is well. A null handle gives an error that says what's null, or fails an assertion. If you compile assertions out, such calls do nothing and return null.
- **Messages:** LLVM's warnings while linking go to stderr.
- **On Linux, don't throw through compiled code.** Jai can't throw. But if compiled code calls C++ of your own through `jit_define_symbol`, **an exception that has to pass through the compiled code ends the program.** Catch it before it returns there. From such a procedure, `backtrace` shows nothing above the compiled code, and `pthread_exit` ends the thread without visiting the frames above it.

## Limits

| Not available | State |
|---|---|
| `#run` and `-interp` | Compile-time code can't call it, even with a shared library |
| Another LLVM in the same program | It clashes, as `LLVM*` and `llvm::` names are global. faust's is the same one, and works beside this |
| `lto.h` | Upstream has it only as a shared library |

## Size

Only the parts of LLVM that you use are linked. Measured on Linux x64:

| Program | Compiled and linked in | Size | With `-link_arg -Wl,--gc-sections` |
|---|---:|---:|---:|
| `llvm_version()` alone | 0.3 s | 9 MB | |
| Making, checking and printing code | 0.6 s | 21 MB | |
| Writing object files for this machine | 1.5 s | 52 MB | 39 MB |
| Compiling and calling ([hello](examples/hello.jai)) | 1.3 s | 56 MB | 44 MB, and 38 MB with `-link_arg -s` too |
| `llvm_init_all_targets`, for other machines | 1.8 s | 73 MB | 58 MB |

`--gc-sections` is safe here.

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | A function that's made, compiled and called |
| [loop](examples/loop.jai) | A function with a loop |
| [emit_object](examples/emit_object.jai) | An object file |

## The raw C API

It's in `llvm-faust/c`, without LLVM's prefix: `LLVMBuildFreeze` is `C.BuildFreeze`. Handles pass straight to it.

```jai,ignore
C :: #import "llvm-faust/c";
frozen := C.BuildFreeze(b, value, "frozen".data);
```

It covers Core, Analysis, BitReader, BitWriter, Comdat, DebugInfo, Disassembler, Error, ErrorHandling, ExecutionEngine, IRReader, LLJIT, LLJITUtils, Linker, Object, Orc, OrcEE, Support, Target, TargetMachine and PassBuilder.

## C++ runtime

On Linux, the archive has its own libstdc++ and GCC runtime, whose names begin with `lfcxx_`, so it can't clash with another library's. On macOS it uses the system's libc++, and on Windows Microsoft's runtime (`/MD`). [MAINTAINING.md](MAINTAINING.md#c-runtime) says how to put C++ code of your own beside it.

## Testing

The tests make, optimize, compile and call functions, write object files, and try what's said above about closing. They and the examples pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) says how the library is made. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

A program that you distribute should come with these, from [vendor/licenses/](vendor/licenses/):

| Part | License | File |
|---|---|---|
| LLVM | Apache-2.0 with the LLVM exception | `LLVM-LICENSE.TXT` |
| Code from other projects in LLVM: regular expressions, copying of strings, xxHash, Unicode, MD5, and on Windows a header for finding Visual Studio | BSD-3-Clause, Henry Spencer's terms, ISC, BSD-2-Clause, Unicode, public domain, MIT | `LLVM-third-party.txt` |
| On Linux: libstdc++, and after 23.1.3-4 libgcc | GPL-3.0 with the GCC Runtime Library Exception | `libstdc++-COPYING3`, `libstdc++-COPYING.RUNTIME` |
| On Linux: older parts of libstdc++, by Hewlett-Packard and Silicon Graphics | Their own notices | `libstdc++-more-notices.txt` |
| On Linux: libstdc++'s name demangler | GPL-2.0-or-later, with a permission to link it | `libstdc++-more-notices.txt` |
| On Linux, after 23.1.3-4: libgcc's arithmetic for 128-bit and 16-bit floats | LGPL-2.1-or-later, with a permission to link it into other programs | `libgcc-soft-fp.txt`, `LGPL-2.1.txt` |

The exception for GCC's runtime says in its section 1: "You have permission to propagate a work of Target Code formed by combining the Runtime Library with Independent Modules, even if such propagation would otherwise violate the terms of GPLv3, provided that all Target Code was generated by Eligible Compilation Processes. You may then convey such a combination under terms of your choice, consistent with the licensing of the Independent Modules".

**Packages up to 23.1.3-3 have only `LLVM-LICENSE.TXT`, and those up to 23.1.3-4 don't have the demangler's notice.** The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
