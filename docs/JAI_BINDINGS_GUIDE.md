# Writing statically linked, cross-platform C/C++ bindings in Jai with jacket

For engineers and agents writing `jai-bindings/$LIBRARY` (blake3, sqlite, sherpa-onnx, ffmpeg, faust, LLVM-for-libfaust). This file is self-sufficient: you need no other context.

**Tags.** Every claim carries one of these:

| Tag | Meaning |
|---|---|
| **[verified]** | Ran on this machine: Linux x86-64 (CachyOS), jacket **release v0.44.0**. Working code is in `/projects/jai-bindings/.scratch/research/`. |
| **[docs]** | Read in jacket's docs or source. Not run. |
| **[inferred]** | My reasoning from the above. Treat as a hypothesis to test. |

**Paths.** `/projects/jai-bindings/.scratch/` was the author's local scratch space and isn't in this repository, so the example code it refers to won't exist on your machine. The finished bindings in `bindings/` are the working examples to read instead. Where this guide's layout or paths differ from them, [MAKING_BINDINGS.md](MAKING_BINDINGS.md) and the bindings are current: the repository was restructured after this research, and is now `jai-libs`.

**What has not been run.** Nothing here ran on macOS or Windows, or on a real GitHub Actions runner. Those parts are [docs] or [inferred], and CI is the first place they will be tested. A Windows cross-link under wine was attempted but not run: fetching the third-party llvm-mingw toolchain was blocked by this environment's permission layer.

---

## 0. The answers that drive every decision

1. **"No compiler dependency" is only partly achievable.** Consumers need no C/C++ *compiler*, because we ship prebuilt archives. They do need a **linker driver**, because jaic has no linker of its own. On Linux that is `cc`, on macOS Xcode's `ld`, on Windows `link.exe` or clang/lld-link or MinGW. This is true for hello world too, so it is a jacket requirement, not something a binding adds. With an empty PATH: `error[cli-failure]: no linker for x86_64-unknown-linux-gnu` [verified]. Only `-interp` works without a linker [verified], and it needs shared libraries.
2. **jaic cannot compile C.** There is no bundled clang and no C frontend. `BuildCpp` runs the system `cc`/`c++`. So: prebuilt static libraries per platform, built in CI, vendored or downloaded by a Jai script (section 4).
3. **One merged `.a` per binding, per platform.** jaic's link line is bad at dependent archives (section 3.3).
4. **C++ libraries need the C++ runtime merged into the archive.** The link line never adds it, and `-static-libstdc++` does not help. Use static **libc++ everywhere**, since mixing libc++ and libstdc++ fails with duplicate symbols (section 3.4).
5. **Develop against the release archive, not the checkout build** (section 0.1).
6. **Run the generator as a program (`jaic generate.jai -interp`), not from `#run`.** `#run` fails in 0.44.0, and the raw output needs patching (section 2).

### 0.1 Which toolchain to use

The release is now v0.45.0; the table below is from when it was v0.44.0, and the checkout column still holds. Two "0.44.0"s existed and they differ:

| | `jacket/target/release` (checkout) | Release archive `v0.44.0` |
|---|---|---|
| Commit | `bbd909eb9`, **656 commits after the tag** yet still reports 0.44.0 | `6d6b0041` |
| Finds stdlib by itself | No: `cannot find the standard library`. Needs `JAIC_STDLIB=/projects/jai-bindings/jacket/stdlib` | Yes |
| `native-libs/` (libclang, mbedTLS, generator helper) | **None** | Yes (331 MB on Linux x64) |
| `Bindings_Generator` | Fails: ``foreign procedure `gp_environment` is not available here (library `generator_platform` was not found...)``. Works with `JAIC_NATIVE_LIBS=<release>/native-libs/linux-x64` | Works |
| `Extensions/Http` native build | Fails: `/usr/lib/libmbedx509.so.9: error adding symbols: DSO missing from command line`, because it picks up the system mbedTLS | Works |
| Generator options | Has `infer_macro_enums`, `bit_enums_are_flags`, `c_enum_integers`, `bind_referenced_system_types`, `bind_function_like_macro_uses` | **Does not have them** |

All [verified]. The `docs/` in the checkout describe HEAD, so some of it does not match 0.44.0. For example, `stdlib/Process/run.jai` and `stdlib/BuildCpp/cpp.jai` exist only at HEAD. When docs and release disagree, read `<release>/stdlib/`.

Local setup used for this guide [verified]:

```sh
. /projects/jai-bindings/.scratch/research/env.sh
# sets REL=.scratch/research/toolchain/jacket-linux-x64, puts it on PATH, sets XDG_CACHE_HOME inside .scratch
```

`~/.local/bin/jacket` is a broken self-referencing symlink. Leave it alone.

---

## 1. Language essentials for binding authors

Everything below compiled and ran under Cranelift (default), `-backend llvm`, `-o`, and `-interp` with identical output, except where noted [verified: `t12_lang/lang.jai`, `t01_static_c/raw.jai`].

### 1.1 Modules

```jai
#import "Basic";                        // Basic.jai or Basic/module.jai
Sqlite :: #import "sqlite";             // named: Sqlite.open(...)
C :: #import,file "c.jai";              // relative to this file; a private module scope
#load "other.jai";                      // same namespace, relative to the loading file
```

- Search order: `<importing file's dir>/modules`, then `-import_dir`/`-I`, then the stdlib [docs]. `modules/` next to the main file and `-import_dir .` both worked [verified].
- Each `-import_dir` is relative to the current directory. `#load` and `#library` paths are relative to the file that wrote them, so a module stays relocatable [verified: built the same module from two different working directories].
- `#scope_file`, `#scope_module` and `#scope_export` control visibility. `#scope_file` names are invisible to `M.name` [docs].
- `#module_parameters(FLAG := false)(PROGRAM_WIDE := false);` then `M :: #import "M"(FLAG = true);`. Different values give different instances **with distinct types** [docs].

### 1.2 Foreign declarations

```jai
mini :: #library "vendor/linux-x64/libmini";     // next to this file: picks mini.a, libmini.a, then .so
libm :: #system_library "m";                     // same as #library,system "m"
tool :: #library,no_dll "lib/foo";               // static only; compile-time calls are a clear error
keep :: #library,link_always "lib/foo";          // linked even if no symbol references it (must be named)

mini_create :: (out: **mini_ctx, name: *u8) -> mini_status #foreign mini;
renamed     :: (a: s32) -> s32 #foreign mini "c_real_name";
mini_sum    :: (n: s32, args: ..Any) -> s32 #foreign mini;       // C variadic
counter: s32 #elsewhere mini;                                    // extern global: NOT `#foreign`
```

- **`#foreign_library` and `#foreign_system_library` are rejected**: `error[foreign-library-directive]`. Use `#library` and `#system_library` [docs].
- The library name must be a **string literal**. `#library NAME` gives `error[parse-expected-token]` [verified]. So per-platform selection needs an `#if` chain (section 1.8).
- The flags that exist are `system`, `link_always`, `no_dll` [docs: `sema/decls.rs`].

### 1.3 Callbacks and context

`#c_call` procedures have no implicit `context`. Anything that allocates, prints or logs needs one. All three patterns below worked, including a callback on a thread **created by C with pthread_create** [verified]:

```jai
log_fn :: #type (user: *void, level: s32, msg: *u8) #c_call;      // a function-pointer type

// A: fresh context. Safe on any thread: use this when C may call from its own thread.
on_log :: (user: *void, level: s32, msg: *u8) #c_call {
    new_context: #Context;
    push_context new_context {
        s := cast(*Sink) user;
        array_add(*s.lines, sprint("%:%", level, to_string(msg)));
    }
}

// B: restore the caller's context through user data. Only when C calls back synchronously on the caller's thread.
on_log_caller :: (user: *void, level: s32, msg: *u8) #c_call {
    s := cast(*Sink) user;
    push_context s.caller_context.* { /* same allocator, logger, #add_context fields */ }
}

// C: a typed wrapper around any Jai procedure. The ergonomic form to expose to users.
with_each :: (user: *$T, f: (u: *T, level: s32, msg: string)) {
    Thunk :: struct { u: *T; f: type_of(f); ctx: *#Context; }
    thunk := Thunk.{user, f, *context};
    tramp :: (raw: *void, level: s32, msg: *u8) #c_call {
        t := cast(*Thunk) raw;
        push_context t.ctx.* { t.f(t.u, level, to_string(msg)); }
    }
    direct(tramp, *thunk);
}
```

`push_context` needs a block; `push_context ctx run();` is rejected [docs]. Add your own fields with `#add_context user_tag: s32;` [verified].

### 1.4 Strings

`string` is `{count, data}` and **not NUL-terminated**.

| From | To | How |
|---|---|---|
| Jai `string` | C (scoped) | `temp_c_string(s)` |
| Jai `string` | C (owned) | `to_c_string(s)`, then `free` |
| Jai literal | C | Passes directly as `*u8` (`create(*c, "hi")`, `"lit".data`) |
| C string | Jai (borrowed) | `to_string(p)` |
| C pointer + length | Jai (borrowed) | `to_string(p, n)` |
| Borrowed | Owned | `copy_string(s)` |

Gotcha: `to_string(c_ptr)` resolves unqualified, but **`B.to_string(c_ptr)` with `B :: #import "Basic"` fails** with `no overload of to_string matches` [verified]. Call it unqualified.

### 1.5 Arrays and views

`[N] T`, `[..] T` (dynamic) and `[] T` (view). All have `.data` and `.count`, and fixed and dynamic arrays convert to a view [verified]:

```jai
fixed: [3] s32 = .[1,2,3];  dyn: [..] s32;  array_add(*dyn, 4, 5);  view: [] s32 = fixed;
sum_arr_c(view.data, xx view.count);      // (const int *p, size_t n) becomes one [] parameter in the wrapper
```

Use `xx` for autocasts. Narrowing is otherwise an error (`implicit-narrowing`) [docs].

### 1.6 Overloads, polymorphism, macros: the toolkit for nice APIs

All used in the working `sqlite` module, `t11_repo/jai-bindings/sqlite/sqlite/module.jai` [verified]:

```jai
bind :: (s: Stmt, i: s32, v: int)     { C.bind_int64(s.handle, i, v); }             // overloads
bind :: (s: Stmt, i: s32, v: float64) { C.bind_double(s.handle, i, v); }
bind :: (s: Stmt, i: s32, v: string)  { C.bind_text(s.handle, i, v.data, cast(s32) v.count, TRANSIENT); }

bind_all :: (s: Stmt, args: ..Any) {                                                // typed varargs
    for a, n: args {
        i := cast(s32) (n + 1);
        if a.type == type_info(int)          bind(s, i, (cast(*int) a.value_pointer).*);
        else if a.type == type_info(string)  bind(s, i, (cast(*string) a.value_pointer).*);
    }
}

column :: (s: Stmt, i: s32, $T: Type) -> T {                                        // polymorphism
    #if T == int         return C.column_int64(s.handle, i);
    else #if T == string return to_string(C.column_text(s.handle, i), C.column_bytes(s.handle, i));
}

for_expansion :: (r: Rows, body: Code, flags: For_Flags) #expand {                  // `for row: rows(*q)`
    `it_index := 0;
    while C.step(r.s.handle) == C.ROW { `it := r.s.*; #insert body; it_index += 1; }
    C.reset(r.s.handle);
}
```

**`for_expansion` needs a plain import.** With `Sqlite :: #import "sqlite"` you get ``error[namespaced-for-expansion]: `for_expansion` is not in scope here``, help `add using Sqlite` [verified]. So wrapper-layer names must be safe to import plainly (section 6.1).

### 1.7 Errors and cleanup

jacket has no exceptions. Idiom: multiple returns with the error last, and `defer` for cleanup.

```jai
db, err := open(":memory:");
if err.code { log_error("%", err.message); return; }
defer close(*db);
```

Print `Error` structs as data. Do not make users compare C integers. `main` cannot return a value (`main-returns-value`); use `exit(1)` [docs].

### 1.8 `#if OS`, CPU, enums, structs

```jai
#if OS == .LINUX && CPU == .X64        lib :: #library,no_dll "lib/linux-x64/libsqlite3";
else #if OS == .MACOS && CPU == .ARM64 lib :: #library,no_dll "lib/macos-arm64/libsqlite3";
else #assert(false, "no prebuilt library for this OS and CPU");   // a friendly unsupported-target error
```

```jai
Flags :: enum_flags u32 { READ; WRITE; EXEC; }      // prints as `READ | EXEC`
Mode  :: enum s32 { A = 1; B = 5; }                 // `enum_names(Mode)`, `cast(Mode) 5`
Layout :: struct { c: u8; s: s16; i: s32; d: float64; f: float32; tail: [3] u8; }
#assert size_of(Layout) == 24;                      // natural alignment matched C here
```

Generated structs add `#align N` to the first field. Unions use `union { ... }`, `#overlay(a) b: T;` overlays members, `member: T #align 64;` aligns one member. `S :: struct #align 64` is rejected [docs].

### 1.9 How jacket differs from the Jai beta

jacket is an independent implementation of Jai with a stricter surface. The full table is `jacket/docs/language/rejected-constructs.md`. The ones that bite binding authors:

| Not accepted | Write |
|---|---|
| `#foreign_library`, `#foreign_system_library` | `#library`, `#system_library` |
| `Callback :: (s32) -> s32;` (`bare-procedure-type`) | `Callback :: #type (s32) -> s32 #c_call;` |
| `#place a; b: T;` | `#overlay(a) b: T;` |
| `.{1, 2}` where trailing fields have defaults | `.{a = 1, b = 2}` |
| `for x: .[1,2,3]` | `for x: s64.[1,2,3]` |
| A program declaration named like an import's export: the program's own silently wins on 0.45.0, and it's `declaration-hides-import` on the source checkout | Rename, or put it in a module. Bindings hit this: stripped names such as `free` collide with `Basic.free` [verified] |
| `` `name `` backticks in macros: a deprecation warning in the program's own files, silent in libraries | `return,invoker`, `defer,scope(caller)` |
| `get_command_line_arguments()` under `-interp` with no `--` | Returns an empty array, so check `count` [verified] |

Also: **`cast(T) a << n` is `cast(T)(a << n)`**. A warning (`cast-shift-precedence`) tells you the bits are lost. Write `(cast(u32) a) << n` [verified]. `-interp` and `#run` use the **main file's folder** as the working directory, not the shell's [verified], so pass absolute paths or `set_working_directory(#filepath)`. A native binary keeps the shell's. Without `-exe`, the executable lands next to the source, not in the cwd [verified].

---

## 2. Bindings generator

### 2.1 What it is and what it needs

Module **`Bindings_Generator`**, written in Jai over libclang. Header in, `.jai` out. Runtime needs [verified unless marked]:

| Need | Satisfied by | When missing |
|---|---|---|
| `libclang.so`/`.dll` | **Bundled** in `native-libs/<platform>/`. On macOS it comes from the selected Xcode instead [docs] | Fails naming the searched dirs |
| `libgenerator_platform` | Bundled in the release | `gp_environment ... not available here` |
| A C compiler (`clang` or `cc`) on PATH | Yours. Used only to ask for system include dirs | `no C compiler found...`, then `'stddef.h' file not found` |
| `llvm-nm` on PATH | Yours. Used **only when `libraries` names a static `.a`**, to list its symbols | `reading the symbols of ...libmini.a needs llvm-nm, which was not found` |
| Apple SDK when targeting macOS from elsewhere | `DEVELOPER_TOOLS_APPLE_SDK_ROOT` | `configure DEVELOPER_TOOLS_APPLE_SDK_ROOT for Apple libc headers` |

Consumers never run it. Commit its output. So only maintainers and CI need these tools.

### 2.2 Minimal working generator

`t05_generator/generate2.jai` [verified]:

```jai
main :: () {
    set_working_directory(#filepath);
    options: Generate_Bindings_Options;
    array_add(*options.libraries, .{filename = "vendor/linux-x64/libmini", identifier = "mini"});
    array_add(*options.include_paths, "vendor");
    array_add(*options.source_files, "vendor/mini.h");
    array_add(*options.strip_prefixes, "mini_");
    array_add(*options.strip_prefixes, "MINI_");
    options.footer = "// handwritten footer goes here\n";
    if !generate_bindings(options, "generated.jai") { print("generation failed\n"); exit(1); }
}
#import "Basic";
#import "Bindings_Generator";
```

```sh
jaic generate.jai -interp     # also fine: jaic generate.jai && ./generate
```

From `mini.h` this produced working structs, unions, bitfield helpers (`get_a`, `set_c`), a `visit_fn` `#c_call` type, enums, variadics (`..Any`), an opaque `ctx :: struct {}`, and the `#assert` layout checks [verified: `t05_generator/use.jai`].

**Do not call it from `#run` in 0.44.0.** It fails [verified], and setting `context.logger` or calling `log` first does not help:

```
error: in a procedure called from C: cannot suspend compile-time body dependency `forward_to_outer_logger`
across a native callback or managed thread (at .../internal/basic/logging.jai:44:27)
```

### 2.3 Options that matter

Field names are from the release's `generation-options.jai`:

| Option | Default | Use |
|---|---|---|
| `source_files`, `include_paths`, `system_include_paths` | | Headers. Empty `system_include_paths` are asked of `cc` as **C** |
| `extra_clang_arguments` | | `-DFOO`, `--target=...`, `-x c++`, `-std=c++17` |
| `libraries` (`.{filename, identifier}`), `system_libraries`, `library_search_paths` | | Symbols are checked against these. See the warning below |
| `generate_library_declarations` | `true` | `false` when `link.jai` owns the `#library` lines |
| `generated_library_path_prefix` | `""` | Prefix for the written library path |
| `strip_prefixes` | | Strip `sqlite3_`. Run first on the C names |
| `strip_enum_prefixes`, `auto_detect_enum_prefixes`, `alias_original_enum_names` | true | `MINI_OK` becomes `.OK`, with a `MINI_OK :: OK` alias |
| `strip_flags` | `FUNCTIONS_WITH_VALIST \| SYMBOLS_WITH_UNKNOWN_FOREIGN_LIBS` | Also `CONSTRUCTORS`, `DESTRUCTORS`, `INLINED_FUNCTIONS` |
| `visitor`, `visitor_with_data`, `visitor_data` | | Per-declaration edits (section 2.4) |
| `header`, `footer` | | Literal text |
| `generate_compile_time_struct_checks` | `true` | Layout `#assert`s. **Keep on if it compiles**; see 2.5 |
| `generate_printf_wrappers`, `generate_bitfield_helpers`, `generate_vtable_helpers` | true | |
| `c_enum_emulation` | false | Enums as plain integers |
| `path_fragments_to_treat_as_non_system_paths`, `system_types_to_include` | | Bind things under system dirs |
| `flatten_namespaces` | | C++ namespace to file scope |
| `log_stripped_declarations`, `log_unsupported` | true, false | Read these logs once per library |
| `os`, `cpu` + module param `TARGET_OS` | host | Target selection (section 5.4) |

**Warning: always put the path in `filename`.** With `filename = "libsqlite3"` plus `library_search_paths`, the name is tried "as given" first, so the generator silently matched the **system** `libsqlite3.so` and wrote `#library "libsqlite3"` [verified]. With `filename = "lib/linux-x64/libsqlite3"` it wrote the correct `#library,no_dll` line.

`generate_bindings(options)` (no path) returns a `String_Builder` so you can post-process the text [verified].

### 2.4 Visitor

```jai
fix :: (decl: *Declaration, parent: *Declaration) -> Declaration_Visit_Result {
    // Omit a declaration
    if decl.kind == .FUNCTION && begins_with(decl.name, "sqlite3_mutex") decl.decl_flags |= .OMIT_FROM_OUTPUT;
    // Fix the extern-global bug (section 2.5)
    if decl.kind == .DECLARATION && !parent && decl.name == "mini_global_counter" {
        decl.foreign_name = decl.name;
        decl.library = find_lib_for_foreign_name(decl.name);
    }
    // Turn a C enum into enum_flags
    if decl.kind == .ENUM && decl.name == "mini_flags" { en := cast(*Enum) decl; en.flags |= .IS_ENUM_FLAGS; }
    return .RECURSE;
}
```

All [verified: `t05_generator/g7.jai`, `t09_sqlite/generate.jai`]. Rename with `decl.output_name = "x"`.

### 2.5 Known generator bugs in 0.44.0 [verified]

| Bug | Symptom | Fix |
|---|---|---|
| **`extern` globals lose `#elsewhere`** | `global_counter: s32;` is a new zeroed Jai global. **Reads 0 where C has 42, with no error.** Also at HEAD. In sqlite this hits `version`, `temp_directory`, `data_directory` | Visitor above, or hand-write `#elsewhere`. **Grep every generated file for this** |
| Nested struct in a checked struct | `#assert(size_of(file.io_methods_1) == 152)`: `type file has no constant member` (`sqlite3.h`) | `generate_compile_time_struct_checks = false` |
| Jai keywords as parameter names | `` `context` is a keyword and cannot be declared `` in function-pointer fields (`onnxruntime_c_api.h`), then the same for `type_info` and `is_constant`. The visitor does not reach these parameter names | Post-process the builder's text; working loop in `t13_large/fix_ort.jai`, over `context`, `type_info`, `is_constant`, `size_of`, `type_of`, `code_of`, `initializer_of`, `align_of`, `offset_of`. Full word list: `crates/jaic-syntax/src/lexicon.rs` |
| Function-like macros dropped | `#define X MAKE(1,2)` omitted, `SQLITE_TRANSIENT` "unsupported" | Hand-write: `TRANSIENT :: cast(C.destructor_type) cast(*void) -1;` |
| `FILE` not bound | `unknown identifier FILE` (ffmpeg's `av_hex_dump`). `system_types_to_include` pulls in `_IO_FILE` and fails further on | `footer = "FILE :: struct {}\n"` |
| Headers under `/usr/include` count as system | Included headers omitted: `unknown identifier CodeModel`, `AVClass` | Vendor headers into your repo and use `include_paths` |
| Multiple shared libs | Symbols attributed to the first library that resolves them via its deps: `av_log_set_callback` bound to `libavformat`, then `DSO missing from command line`. Irrelevant with one merged static archive | Merged archive |

Dropped by policy: `va_list` functions (logged), and callbacks with `va_list` become `*void` (`log_set_callback :: (callback: *void /* function containing va_list omitted */)`).

### 2.6 Large headers [verified: `t13_large/`]

All real headers, generated with bundled libclang, compiled in Jai, called a function at runtime:

| Headers | Output | Time (`-interp`) | Runtime check |
|---|---|---|---|
| `llvm-c/{Core,ExecutionEngine,Target,TargetMachine}.h` | 3,373 lines, 881 `#foreign` | 1.1 s | `GetVersion` printed `llvm 23.1.5` |
| `libav{format,codec,util}`, `libswscale` | 11,949 lines, 454 `#foreign` | 27 s (17 s as a native generator) | `version_info` printed `n9.1` |
| `onnxruntime_c_api.h` | 10k lines (API table of function pointers) | ~1 s | `GetApiBase().GetVersionString()` printed `ort 1.29.0`, after the keyword post-processing below |
| `sqlite3.h` | ~5,000 lines, 271 `#foreign` | 5 s | Full round-trip with statements and callbacks |

### 2.7 C++ [verified: `t14_cpp/`]

- Works for plain classes, overloads, virtuals. Pass `-x c++`. Output has `#cpp_method` members bound to **mangled** names (`"_ZN4acme6WidgetC1Ei"`), so it is ABI-specific: generate once per platform family (Itanium vs MSVC). A `Widget` with constructor, destructor, virtual (`w.vtable.twice(*w)`), struct return and default argument all ran correctly.
- **STL in the translation unit kills it.** A header with `#include <string>` did not finish: still running after about 7 minutes in `-interp` when I stopped it, and 150 s native (killed), logging floods of `unsupported native model type`. Do not point the generator at STL-using C++ headers.
- The system-include probe asks for **C** paths only, so C++ standard headers fail: `'stdlib.h' file not found`. Set `system_include_paths` from `clang++ -E -x c++ /dev/null -v`.
- `generate_bridge(options, "bridge.cpp")` writes `extern "C"` adapters; compiling them is your job. Output looked right; I did not compile it.
- Refused for vtables: multiple or virtual inheritance, variadic methods, by-value records with a user constructor or destructor [docs].

**Recommendation: bind C APIs.** blake3, sqlite, ffmpeg, sherpa-onnx (`c-api.h`), LLVM (`llvm-c`) all have one, and faust has a C interface too [inferred, check before starting]. If a piece has none, write a small `extern "C"` shim, add it to the archive, and bind the shim. Do not bind STL-heavy C++ directly.

---

## 3. Linking with `#library`

### 3.1 How it works

`jaic` writes objects (Cranelift unoptimized, LLVM for `-o`), then runs **the system `cc`** as linker driver [verified: `Linker /usr/bin/cc 16.2.1` under `-verbose`]. On macOS it runs Xcode's `ld` directly for host executables; on Windows `link.exe`, else clang/lld-link, or MinGW for `*-windows-gnu` [docs]. **jacket ships no linker, no libc dev files, no CRT objects** [docs + verified].

Link line [verified, captured with a `-linker` wrapper]:

```
cc <objects> -o <out> [link_always archives] [referenced archives] -lm <extra -link_arg args>
```

To see it yourself, use a logging wrapper: `t02_static_cpp/fakecc.sh`, run with `jaic x.jai -linker $PWD/fakecc.sh`. It prints only on failure, since jaic captures output.

### 3.2 Archive selection

For `#library "dir/name"` relative to the declaring file [docs: `linker.rs`; Unix verified]:

| Linker | Tried in order |
|---|---|
| Unix | `name.a`, `libname.a`, `name.so/.dylib`, `libname.so/.dylib` (shared adds rpath) |
| MSVC | `name.lib`, `libname.lib` |
| MinGW | `name.lib`, `name.a`, `libname.a`, `name.dll.a`, `libname.dll.a`, `name.dll` |

**Static wins over shared** when both exist. So naming the file `libfoo.a` on Unix and `foo.lib` on Windows lets one spelling `#library "lib/<plat>/foo"` work for all [verified for Unix: `#library "vendor/cppthing"` found `libcppthing.a`; Windows is docs].

`-interp` and `#run` load the **shared** form only:

- `.a` only: ``foreign procedure `mini_create` is not available here``.
- `,no_dll`: `` `mini_sum` cannot be called while compiling: library ... has no dynamic library``.

So a binding using only `.a` cannot be called at compile time, and `jacket test --interp` fails [all verified]. `#library,no_dll` exists and is right for static-only bindings [verified]. A missing library is a clear error listing all paths and filenames tried [verified].

System libs: `#system_library,link_always "pthread";` renders `-lpthread`. On macOS, frameworks render as `-framework X`; on Windows `#system_library "kernel32"` is `kernel32.lib` and CRT/POSIX names (`m`, `pthread`, `libc`) are dropped [docs]. `raylib-jai/raylib/module.jai` shows the per-OS pattern.

The result on Linux is a dynamic link against libc and libm only, and the archive's code is inside the binary [verified: `ldd` shows `libm`, `libc`, the loader; `nm` shows the symbols]. Fully static glibc also works: `-link_arg -static` [verified for hello world].

### 3.3 Multiple archives are a trap [verified: `t03_order/`]

`libfoo.a` depends on `libbar.a`, Jai only calls `foo_get`:

| Declaration | Result |
|---|---|
| `libfoo`, `libbar`; Jai references only foo | **`undefined reference to bar_get`**: `libbar` is dropped because no `#foreign` names it |
| `libbar` declared first | Same |
| `libbar` as `,link_always` | **Same failure**: link_always archives are emitted **first**, before `libfoo`, and GNU `ld` resolves left to right |
| Both referenced from Jai and used | Works, because the Jai object itself pulls the needed member. Do not rely on it |
| `-link_arg $PWD/v/libbar.a` | Works, extra args come last. But it is a flag on the consumer's command line |

Modules cannot add link args for their importers. `additional_linker_arguments` lives in the **build metaprogram's** options [docs].

**Rule: merge everything into one archive per platform.** `ld` iterates inside a single archive, so order stops mattering. This is what makes LLVM's 100+ archives and ffmpeg's six workable [inferred for those; verified for merged archives below].

Merge commands:

```sh
# Linux (GNU ar MRI script) [verified]
printf 'create libfoo_all.a\naddlib libfoo.a\naddlib libbar.a\nsave\nend\n' | ar -M
# macOS [inferred]: libtool -static -o libfoo_all.a libfoo.a libbar.a
# Windows [inferred]: lib.exe /OUT:foo_all.lib foo.lib bar.lib
```

Compile every object with **`-fPIC`**. A non-PIC archive prints `warning: creating DT_TEXTREL in a PIE` [verified], since the default output is PIE.

### 3.4 C++ static libraries [verified: `t02_static_cpp`, `t04_cxx_merged`, `t21_two_cxx`]

jaic links with `cc`, **never adds a C++ runtime**, so:

| Attempt | Result |
|---|---|
| Nothing | `undefined reference to ... __gxx_personality_v0`, `typeinfo for std::exception`, ... |
| `#system_library,link_always "stdc++"` | Works; dynamic `libstdc++.so.6` dependency |
| `-link_arg -lstdc++` | Works; dynamic |
| `-link_arg -static-libstdc++ -link_arg -static-libgcc -link_arg -lstdc++` | Links, but **still dynamic** on libstdc++ and libgcc_s |
| `-link_arg -l:libstdc++.a` | Works; static. Needs libstdc++.a on the consumer, and a consumer flag |
| Vendored `libstdc++.a` as `#library,link_always` next to the code | **Fails**: link_always comes first (3.3) |
| **libstdc++.a merged into one archive with the code** | **Works.** Fully self-contained for C++; `ldd` shows `libm`, `libgcc_s`, `libc` |
| **libc++.a + libc++abi.a merged, code built with `clang++ -stdlib=libc++`** | **Works.** Exceptions, STL, RTTI ran. 3.4 MB archive, 999 KB exe |
| Two bindings both merged with libc++ | **Works** in one program |
| One merged with libc++, one with libstdc++ | **Fails**: `multiple definition of std::bad_exception::~bad_exception()` |

**Rules for sherpa-onnx, faust, LLVM:**

1. Build everything with one C++ runtime. Use static **libc++ on Linux**, merged into each archive.
2. Keep exceptions and `_Unwind_*` in mind: the result still needs `libgcc_s.so.1` at run time, supplied by `cc` on the link line [verified].
3. macOS: the system `libc++` is always present, so `#system_library,link_always "c++"` costs nothing [inferred; jacket's own ImGui binding does `link_cpp :: #library,system,link_always "c++"` on macOS, docs].
4. Windows: jaic's MSVC links use the **DLL CRT (`/MD`)**, so build prebuilts with `/MD` [docs]. The MSVC C++ runtime then comes from `/DEFAULTLIB` directives in the objects [inferred].

jacket avoids the problem for its own C++ libs by building without exceptions, RTTI or the runtime [docs: `native-libs.md`]. That is an option only for small libraries.

---

## 4. Compiling C without a system compiler

### 4.1 It is not possible

- `jaic`/`jacket` **cannot compile C or C++**. There is no bundled clang, no `zig cc`-style feature, no C frontend [docs + source: `crates/jaic-native/src/link.rs`; `prerequisites.md`; `toolchain-discovery.md`: "Jacket ships no linker... uses the installed `cc`, `ld`, `ld.lld`, `lld-link`, `link.exe`, `wasm-ld`"].
- `libclang.so` is bundled, but only for parsing headers. Its C API has no object output [inferred].
- `BuildCpp` runs the host's `cc`/`c++`/`ar` (`CC`, `CXX`, `AR` respected). Cross-OS: `BuildCpp cross-OS toolchains are unavailable` [docs].
- `jacket toolchain add <triple>` fetches a sysroot (pinned Debian packages) or builds compiler builtins **with an installed clang**, using `curl` and `tar` [docs + verified for sysroot].

### 4.2 Consumer requirements, stated plainly

| Platform | Consumer must have | Who has it already |
|---|---|---|
| Linux | `cc` driver (gcc or clang) with libc dev files (`build-essential`-ish) | GitHub `ubuntu-*` [inferred]. Fails on minimal containers [verified message] |
| macOS | Xcode or Command Line Tools (`ld`, SDK, `libclang_rt.osx.a`); `dsymutil` for optimized debug builds [docs] | GitHub `macos-*` [inferred] |
| Windows | Visual Studio build tools + Windows SDK, or clang + lld-link, or MinGW | GitHub `windows-*` [inferred] |
| `-interp` only | Nothing, but needs `.so`, `.dylib` or `.dll`, not static | |

Tell users this in every README: **"You need Jacket and a platform linker (the same things hello world needs). You do not need CMake, Make, Python, a compiler for the wrapped library, or any system package of it."**

**Experimental, Linux only [verified but do not ship without more work].** A consumer without gcc/clang can link using `ld.lld` plus jacket's own sysroot:

```sh
jacket toolchain add x86_64-unknown-linux-gnu      # 59 MB, needs curl and tar; lands in jacket's cache
mkdir -p $SR/lib64 && ln -sf ../lib/x86_64-linux-gnu/ld-linux-x86-64.so.2 $SR/lib64/ld-linux-x86-64.so.2
jaic hello.jai -linker $PWD/lld-cc.sh              # t15_nocc/lld-cc.sh: wraps ld.lld with crt1/crti/crtn from the sysroot
```

With an otherwise empty PATH this linked and ran hello and the `mini` static-lib program. On its own it is a dead end: `PATH` with only `ld.lld` still gives `no linker for x86_64-unknown-linux-gnu`, and plain `-linker ld.lld` gives `unable to find library -lm`. macOS has no equivalent ("it cannot be redistributed, so build for macOS on a Mac") and Windows would need the MSVC or MinGW libraries [inferred]. Not recommended now; noted so nobody re-researches it.

### 4.3 The realistic design: prebuilt static libraries

```
CI (maintainers, has compilers)                 Consumer (has jacket + linker)
  build job per OS/CPU, driven by a Jai script    jaic app.jai -import_dir jai-bindings/sqlite
  ├─ compile with cc/clang/MSVC                     ├─ module's link.jai picks lib/<plat>/...
  ├─ merge to a single .a/.lib                      └─ cc links the vendored archive
  ├─ smoke test                                   
  └─ commit (small) or release asset (big)        
```

Vendored vs downloaded, by size and GitHub's 100 MB per-file hard limit:

| Library | Plan | Basis |
|---|---|---|
| sqlite | Commit `lib/<plat>/`. 1.7 MB per platform | [verified] for Linux x64 with FTS5 |
| blake3 | Commit. Small, C + SIMD | [inferred] |
| ffmpeg | Release asset or LFS. Tens of MB; build with a minimal `configure` | [inferred] |
| sherpa-onnx + onnxruntime | Release asset | [inferred] |
| faust + LLVM | Release asset. Very large; limit LLVM to needed targets | [inferred] |

### 4.4 What a Jai script can do without curl or tar

All **[verified]**, working code in `t22_fetchlibs/fetch_libs.jai`, including **under `-interp` with `PATH` empty**:

| Capability | Module | Result |
|---|---|---|
| HTTPS + redirects (GitHub release assets; HTTP/2 negotiated) | `Extensions/Http` (+ `Extensions/Tls`, mbedTLS in native-libs) | Works. 404 is a response. Native builds link mbedTLS statically |
| Gzip / inflate | `Extensions/Deflate` | Works |
| TAR, TAR+gzip, ZIP (read and write) | `Extensions/Archive` | Works; zip and tgz of the same tag extracted identically |
| **zstd, xz, bzip2** | | **Absent.** `Archive_Format` is only ZIP, TAR, TAR_GZIP. Repack upstream archives as `.tar.gz` in CI |
| SHA-256 | `internal/crypto/sha` | **Private**: `error[module-standard-library-internal]`, also through `#import,file`. Use the ~40-line implementation in `fetch_libs.jai`, checked against `sha256sum` |
| Run processes | `Process` (`run_command`, `create_process`...) | Captures output, exit code, timeout. Missing program is `FAILED_TO_LAUNCH`, -1. Works in `#run` |
| File ops | `File`, `File_Utilities` | |
| Compile C from Jai | `BuildCpp` | `build_cpp_static_lib(...)` from `#run` built sqlite in 29 s (`t09_sqlite/build_lib.jai`) |

**Traps [verified]:**

- **Networking fails inside `#run`**: `error during compile-time execution: fiber_switch to a fiber that is running`. Use `-interp` or a native tool, or spawn one (section 4.5).
- `read_some` is documented as unlimited, but a **body with a known length over `max_response_size` (64 MiB) is refused**: `the body is 89524717 bytes, more than the limit of 67108864`. Set `max_response_size` on the request.
- `extract()` needs the destination to **already exist** (`cannot open extraction directory`), and **returns UNSUPPORTED on Windows** in 0.44.0 [docs: source]. `fetch_libs.jai` writes entries itself. It must then reject unsafe paths itself, and it does.
- Default `Archive_Limits` are 1 GiB archive, 256 MiB per entry, 1 GiB total: raise them for LLVM. It inflates fully into memory, so budget RAM for the unpacked size.
- `-interp` is slow for this work:

| Task | `-interp` | Native `-o` |
|---|---|---|
| SHA-256, 2.8 MB | 2.57 s (~1.1 MB/s) | 0.017 s |
| Unpack ZIP, 2.8 MB | 3.07 s | 0.038 s |
| Gunzip + index TAR, 185 MB `.tar.gz` | 144 s | 1.6 s |
| Full 90 MB `.tar.gz`: download, hash, unpack | not run | 11.8 s total (10.4 s download) |

So for big archives, **compile the fetcher first**, which costs a link the consumer can already do anyway.

### 4.5 Fetch on first import

A module can fetch its archive at import time [verified: `t16_autofetch/`]. `#library` is resolved at **link** time, after `#run`s, so an archive that a `#run` creates is found:

```jai
// module.jai
#scope_file
#import "Basic"; #import "File_Utilities"; #import "Process";
#run {
    path := tprint("%lib/linux-x64/libmini.a", #filepath);        // #filepath ends with '/'
    if file_exists(path) return;
    r := run_command("jaic", tprint("%fetch_lib.jai", #filepath), "-interp", "--", path);
    assert(r.type == .EXITED && r.exit_code == 0, "fetch failed: %", r);
}
mini :: #library,no_dll "lib/linux-x64/libmini";
```

Caveats: it also runs under `-check` [verified], and it assumes `jaic` on PATH (`compiler_get_base_path` exists but I did not test it). jacket's own principle is "builds never touch the network" [docs], so **default to an explicit step** for big libraries:

```sh
jaic jai-bindings/ffmpeg/tools/fetch.jai -interp      # README's one extra line
```

Offer `#import "ffmpeg"(AUTO_FETCH = true)` as opt-in if wanted, keep pinned URLs and SHA-256 in the module, and do not fetch when the file exists.

---

## 5. Cross-platform

### 5.1 Targets

| Target | `-os`/`-cpu` | Check | Native build |
|---|---|---|---|
| linux x64 | default here | [verified] | [verified] |
| linux arm64 | `-target aarch64-unknown-linux-gnu`; `-cpu arm64` alone is refused | [verified] | Cross-linked after `jacket toolchain add aarch64-unknown-linux-gnu`, using tools already installed here: produced an ARM aarch64 ELF, not run [verified] |
| macos arm64, x64 | host on a Mac | [verified `-check` from Linux] | No cross-link: `no linker for aarch64-apple-darwin; it cannot be redistributed, so build for macOS on a Mac` [verified] |
| windows x64 | `-os windows` | [verified `-check`] | Needs MinGW from Linux: `no linker for x86_64-pc-windows-gnu`. Not run. Native needs MSVC [docs] |
| windows arm64 | `-os windows -cpu arm64` | [verified `-check`] | [docs] Native, or llvm-mingw |
| wasm | `-os wasm` | | Not relevant to these libs |
| musl | `-target x86_64-unknown-linux-musl` | | `no Linux C library for ...musl`; needs `-sysroot` [verified] |

Refused: `error[cli-usage]: native cross-compilation is only supported for -os windows and -os wasm; pass -target <triple> for others` [verified]. `#run` code still runs on the build host with `OS` the host's [docs]. Release archives exist for Linux x64/arm64, macOS arm64/x64, Windows x64/arm64 [verified via `gh release view`].

Backends: Cranelift does unoptimized x86-64 builds and hands LLVM what it cannot do; LLVM does optimized builds, MinGW and arm64 Windows [docs]. Foreign calls and struct ABI matched between Cranelift, LLVM, and the interpreter on Linux x64 [verified].

**Consequence for CI: test on each real host; there is no shortcut.** `-check` for all targets is a cheap gate [verified], but does not exercise the linker or ABI.

### 5.2 Installing in GitHub Actions

Release **`v0.45.0`** is the only upstream release [verified, `gh release list -R matteopolak/jacket`, published 2026-12-07]; upstream rewrote its history and v0.44.0 is gone. This repository's CI gets Jacket from its own unmodified mirror, `.github/actions/setup` and `mirror-jacket.yml`. `matteopolak/setup-jacket` has tags `v1`, `v1.0.0`, `v1.1.0` [verified]. It downloads the matching archive, checks `SHA256SUMS`, puts the unpacked release folder on PATH, and sets `JAIC_STDLIB`; runner mapping covers all six platforms [verified by reading its scripts]. Not run on an actual runner. With `tools: all` (the default) the whole release folder goes on PATH, so `jacket` is available too, though the action's docs only list the four tools.

```yaml
name: ci
on: [push, pull_request]

jobs:
  bindings:
    strategy:
      fail-fast: false
      matrix:
        # the runners jacket's own release-smoke workflow uses
        os: [ubuntu-24.04, ubuntu-24.04-arm, macos-15, macos-15-intel, windows-2025]
        lib: [blake3, sqlite]
    runs-on: ${{ matrix.os }}
    steps:
      - uses: actions/checkout@v4
      - uses: matteopolak/setup-jacket@v1
        with:
          version: 0.45.0
      - run: jaic --version
      - name: Build and run the example
        shell: bash
        working-directory: jai-bindings/${{ matrix.lib }}
        run: |
          jaic examples/hello.jai -import_dir . -exe hello
          ./hello
      - name: Tests
        shell: bash
        working-directory: jai-bindings/${{ matrix.lib }}
        run: jacket test
```

For supply-chain pinning use a commit: tag objects `v1.1.0` is `f6109092f03d39a084fc7208d6e087e0a0f6908c`, `v1` is `22f1c3427ecc9d25d325e00821f645d9eb76d306`. These are **annotated tag object SHAs** [verified]; resolve to the commit with `gh api repos/matteopolak/setup-jacket/git/tags/<sha>` before pinning.

Alternatives:

```sh
# Linux/macOS, without the action. [The checkout's install.sh verified on Linux with both dirs overridden: installed 0.44.0, `jacket --version` and `jaic -print_stdlib` correct. The hosted URL was not fetched.]
curl -fsSL https://jacket.matteopolak.com/install.sh | JAI_VERSION=0.45.0 sh     # JAI_INSTALL_DIR, JAI_BIN_DIR move it
# Windows [docs]
irm https://jacket.matteopolak.com/install.ps1 | iex
```

Or download the archive directly: `gh release download v0.45.0 -R matteopolak/jacket -p jacket-linux-x64.tar.gz` [verified]; archives are `jacket-{linux-x64,linux-arm64,macos-arm64,macos-x64}.tar.gz` and `jacket-windows-{x64,arm64}.zip`, with `SHA256SUMS` beside them. `linux-x64` is 177 MB; the top folder is `jacket-linux-x64/`.

Pin the project: `jacket.toml`'s `[toolchain] version = "0.45.0"` makes other releases refuse to build [docs].

### 5.3 Prebuilt-building job

```yaml
  prebuilts:
    if: github.event_name == 'workflow_dispatch'
    strategy:
      matrix:
        include:
          - {os: ubuntu-22.04,     plat: linux-x64}      # oldest available: sets the glibc floor [inferred]
          - {os: ubuntu-22.04-arm, plat: linux-arm64}
          - {os: macos-15,         plat: macos-arm64}
          - {os: macos-15-intel,   plat: macos-x64}
          - {os: windows-2025,     plat: windows-x64}
    runs-on: ${{ matrix.os }}
    steps:
      - uses: actions/checkout@v4
      - uses: matteopolak/setup-jacket@v1
        with: {version: 0.45.0}
      - shell: bash
        run: jaic jai-bindings/${{ inputs.lib }}/tools/build_libs.jai     # Jai script drives cc/cmake/make
      - uses: actions/upload-artifact@v4
        with: {name: "${{ inputs.lib }}-${{ matrix.plat }}", path: "jai-bindings/${{ inputs.lib }}/*/lib/${{ matrix.plat }}"}
```

Not run. Considerations:

- **glibc floor [inferred]**: an archive compiled against a new glibc may reference symbols that older glibc lacks (`__isoc23_*`, versioned symbols). Build on the oldest runner or a container; check with `nm -u lib.a | grep -E '__isoc2|_chk'`. On my GCC 16 / sqlite build, this showed only `__stack_chk_fail` [verified].
- macOS: set `MACOSX_DEPLOYMENT_TARGET` when building prebuilts [docs: honored by the link].
- Windows: compile with `/MD`; build ffmpeg with care, as MSVC and MinGW `.a` differ. jaic's native Windows target is MSVC, so **archives must be MSVC-built, or MSVC-linkable** [inferred].
- Upstream build systems like `./configure` or CMake still run in CI from the Jai script through `run_command`. "Build systems written in Jai" holds for what we author, not for upstream's own [inferred].

### 5.4 Generated declarations per platform [verified: `t20_targets/`]

C `long` and `wchar_t` differ. From one header on a Linux host with `--target`:

| | `long` | `unsigned long` | `wchar_t` | `size_t` |
|---|---|---|---|---|
| linux-x64 | `s64` | `u64` | `s32` | `u64` |
| windows-x64 | **`s32`** | **`u32`** | **`u16`** | `u64` |
| linux-arm64 | `s64` | `u64` | **`u32`** | `u64` |
| macos-arm64 | needs `DEVELOPER_TOOLS_APPLE_SDK_ROOT` | | | |

So when a header uses `long`, `wchar_t`, or platform `#ifdef`s, **one generated file per platform**, as the stdlib itself does for Windows [docs]:

```jai
B :: #import "Bindings_Generator"(TARGET_OS = BINDINGS_OS);
...
o: B.Generate_Bindings_Options;
o.os = BINDINGS_OS; o.cpu = BINDINGS_CPU;
array_add(*o.extra_clang_arguments, "--target=x86_64-pc-windows-msvc");
```

```sh
jaic g.jai -interp -add 'BINDINGS_OS :: Operating_System_Tag.WINDOWS; BINDINGS_CPU :: CPU_Tag.X64; ...'
```

Layout checks in the generated file catch mismatches at compile time.

`-add` constants, `TARGET_OS` and the triple worked for a header needing only `<stddef.h>`. A header including real libc from another OS needs that OS's headers (mingw, SDK), so **run the generator on each CI host** when in doubt. C++ bindings must be per-ABI regardless.

Keep Windows in `declarations/windows.jai`-style files; `#if OS == .WINDOWS #load "c_windows.jai"; else #load "c_unix.jai";`.

---

## 6. Build system and repo layout

### 6.1 Recommended layout

The research version of this layout, tested end to end in `.scratch/research/t11_repo/`, nested the module in a folder of the same name. This repository has since flattened it: one folder is both the module and everything around it [verified: every binding's tests, examples and CI on the release toolchain].

```
bindings/$LIBRARY/                # THE MODULE. -import_dir bindings makes it importable by name
├── module.jai                    # ergonomic API
├── raw.jai                       # imports c/ as the private C: see "The raw module" in MAKING_BINDINGS.md
├── c/module.jai                  # generated raw bindings. Never edited
├── c/link.jai                    # #if chain of #library lines; footer-loaded by c/module.jai
├── lib/
│   ├── linux-x64/lib$LIBRARY.a
│   ├── linux-arm64/lib$LIBRARY.a
│   ├── macos-arm64/lib$LIBRARY.a
│   ├── macos-x64/lib$LIBRARY.a
│   └── windows-x64/$LIBRARY.lib
├── tests/                        # jacket test
├── examples/hello.jai            # built with -import_dir ..
├── tools/                        # maintainer-only
│   ├── generate.jai              # jaic tools/generate.jai -interp
│   ├── build_libs.jai            # drives cc/cmake, merges archives
│   └── fetch.jai                 # for big libraries: URL + SHA-256 per platform
├── vendor/include/               # pinned headers for the generator
├── jacket.toml                   # entry = example, import-path = [".."], [test] paths = ["."]
└── README.md                     # one-line import, what you need (Jacket + linker), license of the wrapped library
```

Why this split [verified to work; alternatives failed]:

- **Generated code in a private sub-module (`C :: #import,file "c/module.jai"`).** `#load`ing raw names into the module and importing plainly creates clashes (`free`, `exec`, `close` all stripped). Loaded into a program instead, the program's declarations silently win on 0.45.0, and it's `declaration-hides-import` on the source checkout. A sub-module keeps `Sqlite.C.exec` reachable and the top-level clean.
- **`#library` in `c/link.jai`, loaded by the generator's `footer`.** `c/module.jai`'s `#foreign` needs the library name in its own scope. `generate_library_declarations = false` keeps generation host-independent.
- **Top-level API is plain-importable** so `for row: rows(*q)` works (section 1.6).

`t11_repo/jai-bindings/sqlite/tools/generate.jai` is the template:

```jai
main :: () {
    set_working_directory(tprint("%/..", #filepath));
    o: Generate_Bindings_Options;
    array_add(*o.libraries, .{filename = "sqlite/lib/linux-x64/libsqlite3", identifier = "sqlite3_lib"});
    o.generate_library_declarations = false;
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/sqlite3.h");
    array_add(*o.strip_prefixes, "sqlite3_");
    array_add(*o.strip_prefixes, "SQLITE_");
    o.generate_compile_time_struct_checks = false;      // see section 2.5
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "sqlite/c.jai") exit(1);
}
```

Consumer code, which compiled and ran against the static archive [verified]:

```jai
#import "Basic";
#import "sqlite";
main :: () {
    db, err := open(":memory:");
    assert(err.code == 0, err.message);
    defer close(*db);
    exec(db, "create table people(name text, age int);");
    ins := prepare(*db, "insert into people values (?1, ?2)");
    defer finish(*ins);
    bind_all(ins, "ada", 36);  step(ins); reset(ins);
    bind_all(ins, "alan", 41); step(ins);
    q := prepare(*db, "select name, age from people order by age desc");
    defer finish(*q);
    for row: rows(*q) print("[%] % is %\n", it_index, column(row, 0, string), column(row, 1, int));
    print("raw: %\n", to_string(C.libversion()));
}
```

Output: `[0] alan is 41`, `[1] ada is 36`, and a 1.9 MB exe with only libc and libm dynamic.

### 6.2 Importing a local module

| Way | Result |
|---|---|
| `jaic app.jai -import_dir jai-libs/bindings` | [verified] |
| `modules/` next to the main file | [verified] |
| `jacket.toml` `[project] import-path = ["jai-libs/bindings"]`, then `jacket run` | [verified in the research layout: `t11_repo/jacket.toml`] |
| Build metaprogram `options.import_path` (copy existing, append) | [verified: `t18_build/build.jai`] |
| `jacket dep add owner/repo` (git submodule under `modules/`) | [docs]. Natural distribution for separate repos. Note: submodule clones vendored binaries too |

### 6.3 `jacket.toml` [verified]

```toml
[project]
entry = "examples/hello.jai"     # string or array
import-path = ["."]

[test]
paths = ["sqlite"]

[toolchain]
version = "0.45.0"               # other releases refuse this project [docs]
```

`name`/`version` belong in `[package]`: `unknown setting project.name` under `[project]` [verified]. `jacket build` and `jacket run` write to `target/out/host/<profile>/`; `jacket test` needs a project or test root [verified]. `jacket new app` writes `jacket.toml`, `build.jai`, `main.jai` [verified].

### 6.4 `jacket test` [verified: 3 tests passed]

- Library layout: `Name/module.jai`, `Name/tests/`. The parent folder becomes an import folder, so tests `#import "Name"`.
- `tests/x.jai` with a sibling `x.stdout`, `x.stderr` or `x.exit` is a **golden test**, built and run alone.
- All other `tests/*.jai` are **unit test files** loaded into **one program**:

```jai
#import "Basic";
#import "Extensions/Testing";
#import "sqlite";

reports_errors :: (t: *Test) {
    db := open(":memory:"); defer close(*db);
    e := exec(db, "nonsense");
    expect(e.code != 0);
    expect(e.message.count > 0);
    free(e.message);
} @test
```

Note the form: `(t: *Test) { ... } @test`, with `expect`, `require`, `expect_equal`. The context allocator **fails tests on a leak** [docs]. Native runs pass; `--interp` fails for `,no_dll` libraries, as expected [verified]. Also `tests/compile_fail/` and doc-comment examples (a ```` ```jai ```` block in a library doc comment becomes a test) [docs].

### 6.5 Build metaprograms

Most examples need none: `jaic app.jai -import_dir ...`. When you do [verified: `t18_build/build.jai`]:

```jai
#import "Basic";
#import "Compiler";
#run build();
build :: () {
    set_build_options_dc(.{do_output = false});                 // this workspace only drives the build
    release := array_find(get_build_options().compile_time_command_line, "release");
    w := compiler_create_workspace("app");
    o := get_build_options(w);
    o.output_executable_name = "app";
    o.output_path = "bin";
    if release set_optimization(*o, .OPTIMIZED);
    new_paths: [..] string;
    array_add(*new_paths, ..o.import_path);
    array_add(*new_paths, tprint("%../t11_repo/jai-bindings/sqlite", #filepath));
    o.import_path = new_paths;
    set_build_options(o, w);
    add_build_file("app.jai", w);
}
```

```sh
jaic build.jai            # debug
jaic build.jai - release  # words after a lone `-` go to the metaprogram
```

Useful fields: `additional_linker_arguments`, `use_custom_link_command`, `minimum_os_version`. `Extensions/Build_Profile` gives `apply_build_profile(*options)` and `add_linker_arguments` [docs]. `jaic` honors or errors rather than dropping options silently [docs].

`tools/build_libs.jai` is the same mechanism: `#run { build_cpp_static_lib("lib/linux-x64/libsqlite3", src, extra = .["-O2", "-fPIC", "-DSQLITE_OMIT_LOAD_EXTENSION"]); }`, plus `run_command("ar", ...)` for merging [verified: `t09_sqlite/build_lib.jai` and `Process`]. `raylib-jai/generate.jai` is a real example of a Jai-driven build, though it has its own hand-written header parser rather than `Bindings_Generator` [verified].

### 6.6 Tools

`jailint` and `jaifmt` run on bindings [verified]. Generated `c.jai` gave 743 `broken_doc_link` warnings from C doc comments, so lint-exclude generated files (`[lint] exclude`), or set `try_to_preserve_comments = false` [inferred for the second]. `jaifmt --check` flags hand-written code; run it, and format generated files if you want clean diffs.

---

## 7. Gotchas

### Binding-relevant behavior, ABI [verified unless marked]

| Topic | Status |
|---|---|
| Struct by value (8-byte floats, mixed, 32-byte `double`s, 24-byte return) | Works on Cranelift, LLVM, `-o`, interpreter |
| Struct return from Jai callback into C (`cb_big`) | Works |
| Variadics via `..Any` | Works. `float32`, `s8`, `s16` are promoted correctly; string data must be `"x".data` (NUL-terminated literal). `long double` varargs: compile error [docs] |
| `va_list` functions | Stripped by the generator. Wrap in C, or bind by hand |
| `va_list` **callback** (`av_log_set_callback`) | Works: type the parameter `vl: *void`, pass to `vsnprintf(buf, n, fmt, vl)`, register with `xx on_log`. Linux x64 only tested. Other ABIs [inferred: array or pointer form on each; test on CI, or use a C shim for safety] |
| Bitfields | Helper procs `get_a`/`set_a`, field `__bitfield`. Correct against C at run time. No `offsetof` checks |
| Unions, anonymous unions in structs | Works, layout matched C |
| Opaque types | `ctx :: struct {}`. Pointers only |
| Callbacks from foreign threads | Work with a fresh `#Context` |
| Function-like macros, `SQLITE_TRANSIENT` | Not bound. Hand-write |
| `extern` globals | **Silent bug**, section 2.5 |
| Enum signedness | C enums became `enum u32` here; fine for `MINI_ERR = 7`. Check negative-valued enums, as in `AVERROR` [inferred] |
| Bit-flag enums | Plain `enum` unless a visitor sets `IS_ENUM_FLAGS` |
| Name clashes | Stripped names collide with `Basic`, keywords, etc. Use a sub-module |

### Tooling, environment

1. **Linker needed for every native build**, section 4.2.
2. **`,link_always` goes first on the link line**, so it cannot serve archive dependencies.
3. **Unreferenced libraries are dropped**, so a dependency-only `#library` needs `link_always`, which then links first. Merge archives.
4. **`-interp` and `#run` cannot call static libraries.** Ship a `.so` as well only if compile-time use is a feature.
5. **The checkout build is not the release**, section 0.1.
6. **The generator silently prefers a same-named system library** when `filename` has no path, section 2.3.
7. `rm` on this machine is aliased to `trash` and fails on this volume. Use `command rm` in scripts.
8. zsh treats `echo ====` as filename expansion. Avoid in scripted output.
9. Everything macOS- and Windows-specific in this guide is unverified locally. Budget time for the first CI run.
10. `docs/` describes HEAD; the release's `stdlib/` is the truth.

### Library-by-library warnings [inferred, from the above]

| Library | Watch for |
|---|---|
| blake3 | Per-arch SIMD sources (`.S`, `.asm`). `BuildCpp` compiles per-OS. Disable with `BLAKE3_NO_*` defines at first if needed |
| sqlite | `SQLITE_TRANSIENT`/`STATIC` by hand. `sqlite3_version` extern. `-DSQLITE_OMIT_LOAD_EXTENSION` avoids `dlopen`; otherwise link `-ldl` on old glibc |
| ffmpeg | `av_log` callback with `va_list`. `FILE` in signatures. `AVERROR` macros are function-like. Six archives to merge; `configure` needs `make` and `bash` in CI; **MSVC-linkable output on Windows is the hard part**. `-disable-everything` + selected components, no system libs. Check license flags |
| sherpa-onnx | Use `c-api.h`. C++ inside (onnxruntime): libc++ merged. Audio I/O deps must be off. Big archives: release asset |
| LLVM + faust | Hundred-plus archives: one merged archive per platform. Enable only the targets you need. Raise `Archive_Limits`; budget RAM for unpack. Same C++ runtime as faust. Test link time and exe size early, and test `-o` |

---

## 8. Quick start: new binding checklist

1. `. /projects/jai-bindings/.scratch/research/env.sh`, or install a release; `jacket --version`.
2. Copy `bindings/chromaprint` to `bindings/$LIBRARY`, the binding written to the Conventions from the start.
3. Vendor pinned headers to `vendor/include/`.
4. Write `tools/build_libs.jai`: compile with `-fPIC`, merge to one archive at `lib/<plat>/lib$LIBRARY.a`. For C++: libc++ merged.
5. Write `tools/generate.jai`: `filename` with path; `footer` loads `link.jai`; `generate_library_declarations = false`. Run with `jaic tools/generate.jai -interp`.
6. `grep -nE '^[a-z_0-9]+: ' c/module.jai` for extern globals missing `#elsewhere`. Fix with a visitor.
7. Hand-write macros (`TRANSIENT`), and resolve keyword clashes by post-processing.
8. Write `module.jai`: `open`/`close`, `Error` returns, overloads, `..Any`, `for_expansion`, `$T`.
9. `jaic examples/hello.jai -import_dir ..`, then `ldd`, and `nm | grep yourlib_`.
10. `jacket test`. `jaic examples/hello.jai -import_dir .. -check -os windows` etc. as a cheap gate.
11. Add the library to the CI matrix. Run on all hosts; only then call it cross-platform.

---

## 9. Example index

Under `/projects/jai-bindings/.scratch/research/`:

| Path | Shows |
|---|---|
| `env.sh` | Toolchain environment |
| `toolchain/jacket-linux-x64/` | Release v0.44.0 |
| `t00_hello/` | Linker failure with empty PATH; `-interp` without linker |
| `t01_static_c/` | `mini` C library, hand-written bindings, `.a` link, `-interp`, `no_dll`, missing-library message |
| `t02_static_cpp/` | C++ `.a` link attempts, `fakecc.sh` link-line wrapper |
| `t03_order/` | Multi-archive link order failures |
| `t04_cxx_merged/` | Merged libc++ and libstdc++ archives |
| `t05_generator/` | Minimal generator, generated output, `#run` failure, extern-global bug and visitor fix (`g7.jai`) |
| `t08_fetch/` | HTTPS + archive; `#run` failure; `Process`; inflate timing |
| `t09_sqlite/` | Real sqlite: Jai-fetched, `BuildCpp`-built, generated |
| `t10_cwd/` | Working directory behavior |
| `t11_repo/` | **Template layout**: `jai-bindings/sqlite`, plus a consumer project |
| `t12_lang/` | Language and ABI matrix, callbacks, foreign threads |
| `t13_large/` | LLVM-C, ffmpeg, onnxruntime headers; `va_list` callback; keyword post-processing |
| `t14_cpp/` | C++ generator, vtable use, bridge, STL failure |
| `t15_nocc/` | Linking without gcc: failures, and the `lld-cc.sh` experiment |
| `t16_autofetch/` | Module fetching its archive on import |
| `t17_ctfe/` | Compile-time calls into static libraries |
| `t18_build/` | Build metaprogram |
| `t20_targets/` | Per-target generated declarations |
| `t21_two_cxx/` | Two C++ archives in one program |
| `t22_fetchlibs/` | **`fetch_libs.jai`**: download, SHA-256, unpack, all pure Jai |
