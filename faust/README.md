# Faust for Jai

Bindings for [libfaust](https://github.com/grame-cncm/faust) 2.95.5, the compiler for the Faust audio DSP language. Give it Faust source as a string at run time and get back a program you can run on buffers of samples, JIT-compiled by LLVM or run by Faust's interpreter. libfaust and LLVM are linked statically, and Faust's standard library (`stdfaust.lib`, `oscillators.lib` and the rest) is compiled in.

## Quick start

The archive is too big to commit (it holds all of LLVM), so there is one extra step, once:

```sh
cd path/to/jai-bindings/faust
jaic tools/fetch.jai -exe tools/fetch.bin && tools/fetch.bin
```

**Until the archives are published this reports that `tools/prebuilts.sha256` has no entry for your platform.** Build the archive from source instead, which takes some minutes (see [Maintainers](#maintainers) for what that needs):

```sh
jaic tools/build_libs.jai -interp
```

Then:

```jai
#import "Basic";
#import "faust";

main :: () {
    dsp, error := compile_dsp(#string END
        import("stdfaust.lib");
        freq = hslider("freq[unit:Hz]", 440, 20, 8000, 1);
        process = os.osc(freq) * 0.5;
    END);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*dsp);

    set_param(*dsp, "freq", 880);

    samples: [512] float32;
    compute(*dsp, .[], .[samples]);
    print("% %\n", samples[0], samples[1]);
}
```

```sh
jaic main.jai -import_dir path/to/jai-bindings/faust -exe main && ./main
```

## Getting it into a project

1. Copy `faust/` (the inner folder, holding `module.jai`) into `modules/` beside your program. It needs nothing else, but it needs its archive in `faust/lib/`, which a fresh checkout doesn't have: a missing archive stops the build and says what to run.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-bindings/faust`. `-import_dir` names the folder that contains the `faust/` module.
3. Or with Jacket: `jacket dep add <this repository> --name faust --module faust/faust`, then `jacket run`.

Run the examples and tests from this folder:

```sh
jaic examples/hello.jai -import_dir . -exe examples/hello.bin && ./examples/hello.bin
jaic examples/sine_wav.jai -import_dir . -exe examples/sine_wav.bin && ./examples/sine_wav.bin   # writes sine.wav
jaic examples/params.jai -import_dir . -exe examples/params.bin && ./examples/params.bin
jacket test
```

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C++ compiler, CMake, LLVM, or an installed Faust, at build time or at run time.

The programs you build depend at run time only on what the system provides: on Linux, libc, libm and `libgcc_s`. **glibc 2.32 is the floor**, set by the embedded libstdc++; an archive built on ubuntu-22.04 uses that system's headers, so expect it to need up to glibc 2.35. macOS adds the system `libc++` and needs macOS 12, and Windows the Visual C++ runtime DLLs (`/MD`).

Archives are for `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`; any other target stops with a compile error. So far the examples and tests have run on linux-x64 and on linux-arm64 under QEMU, with the archive built by the `gcc11=` path below; macOS and Windows have only been compile-checked, and their archives have never been built.

### Not at compile time

Faust can't be called from `#run` or `-interp`. Unlike the other bindings here, a shared build beside the archive doesn't help: a `libfaust.so` aborts as soon as it loads, with `CommandLine Error: Option 'o' registered more than once!`, because LLVM's options get registered twice. So `faust/c/link.jai` always uses `,no_dll`, and a `.so` next to the archive is ignored. A compile-time call stops the build, at your `#run`, with `faust.compile_factory: libfaust can't run at compile time, so call this from a compiled program, not from #run`. Under `-interp`, or calling the raw API from `#run`, you get the compiler's own error, naming the function and the `,no_dll` library. To use Faust's output at compile time, render it once from a compiled program and `#run` over the file it writes.

### Size and link time

A program that calls libfaust pulls in nearly all of it, including every compiled-in LLVM target (X86, AArch64, ARM, WebAssembly), because libfaust initializes them all to allow cross-compiling factories. So the size barely depends on what you call. Measured on linux-x64, including jaic's compile:

| Flags | Compile and link | Executable |
|---|---|---|
| none | 1.9 s | 103 MB |
| `-link_arg -Wl,--gc-sections` | 1.9 s | 89 MB |
| `-link_arg -Wl,--gc-sections -link_arg -s` | 1.8 s | 78 MB |

The archive is 264 MB on linux-x64 and 249 MB on linux-arm64, about 70 MB compressed. Of that, 31 MB is libfaust and the libraries; the rest is `llvm-faust`. At run time `examples/hello.jai` takes 15 ms start to finish. Compiling a program that imports `stdfaust.lib` and rendering two seconds of audio takes 50 ms.

`--gc-sections` works and is safe here. A module cannot pass it for you, so it is your choice on the command line.

## API

Procedures that can fail return an error string last, empty on success, in temporary storage. `close(*x)` works on instances and factories, ignores zero values, is safe twice, and zeroes what it's given, so `defer close(*dsp)` is right whether or not compiling worked.

| You get | From | You release it with |
|---|---|---|
| `Faust_Dsp`, `Faust_Factory` | libfaust's own memory, plus `context.allocator` for `dsp.ui`, `dsp.params` and `dsp.metadata` | `close(*x)`, under any allocator |
| Strings: `sha_key`, `factory_json`, `write_bitcode`, `faust_translate` and the rest | `context.allocator`, so `,, temp` works | `free`, or nothing under `,, temp` |
| Lists: `factory_libraries`, `factory_warnings`, `all_factory_keys`, `faust_embedded_libraries` | `context.allocator`, as one block | `array_free`, which frees the strings too |
| `render`, `alloc_channels` | `context.allocator`, as one block | `free_channels` |
| `faust_version`, `faust_embedded_library` | Static | Nothing |
| `dsp.ui`, `dsp.metadata`, `find_param`'s item, `meta_value` | Borrowed from the `Faust_Dsp` | Nothing; they last until it's closed |

libfaust's own allocations can't come from `context.allocator`: `setCMemoryManager` isn't used by the JIT.

Calling something on a zero or closed `Faust_Factory` or `Faust_Dsp` fails clearly: `create_dsp` and `clone` return an error, `compute` and `save_bitcode` return false, and calls with no way to report it, like `sha_key` and `init`, fail an assertion such as `faust.sha_key: this Faust_Factory isn't open`. So do LLVM-only saves on an interpreter factory.

| Area | Calls |
|---|---|
| One call | `compile_dsp(source, sample_rate, options, name, backend, target, opt_level) -> Faust_Dsp, error` |
| Audio | `compute(*dsp, inputs: [][] float32, outputs: [][] float32) -> bool`, `compute(*dsp, frames, in: **float32, out: **float32)`, `render(*dsp, frames)`, `alloc_channels`, `free_channels` |
| Instance | `dsp.num_inputs`, `dsp.num_outputs`, `dsp.sample_rate`, `init(*dsp, rate)`, `clear_state`, `reset_params`, `clone` |
| Parameters | `set_param(*dsp, name, value, clamp = true) -> bool`, `get_param(*dsp, name) -> value, found`, `find_param(*dsp, name) -> *Faust_Ui_Item`, then `set_param(param, value)` and `get_param(param)` |
| Interface | `dsp.ui` (all groups and widgets in order), `dsp.params` (those with values), `dsp.metadata`; each item has `kind`, `label`, `path`, `depth`, `init`, `min`, `max`, `step`, `zone`, `metadata`, `url`; `meta_value(item.metadata, "unit")`, `is_group`, `is_input_control` |
| Factories | `compile_factory`, `compile_factory_from_file`, `create_dsp(factory, rate)`, `retain`, `factory_from_sha_key`, `all_factory_keys`; `sha_key`, `factory_name`, `factory_json`, `factory_libraries`, `factory_warnings`, `factory_compile_options`, `factory_target`, `factory_dsp_code` |
| Saving | `write_bitcode`/`read_bitcode`, `save_bitcode`/`load_bitcode`; `write_ir`/`read_ir`, `save_ir`/`load_ir`; `write_machine_code`/`read_machine_code`, `save_machine_code`/`load_machine_code`. The interpreter has bitcode only. |
| Tools | `faust_version`, `FAUST_VERSION`, `faust_machine_target`, `faust_expand_source`, `faust_translate(source, "c")`, `faust_sha1`, `faust_embedded_libraries`, `faust_embedded_library` |
| Signals and boxes | `faust_lib_context`, `compile_factory_from_signals`, `compile_factory_from_box`, with `C.CsigMul`, `C.CboxSeq` and so on from the raw API |

`set_param` takes a label (`"freq"`), a full path (`"/synth/osc/freq"`) or the end of a path (`"osc/freq"`). A name that matches two controls is refused rather than guessed. It searches linearly, so for per-block changes keep what `find_param` returns. Values are clamped to the declared range unless you pass `clamp = false`. Meters can be read and not set.

Compiling the same source with the same options gives back the same factory with another reference, and that is what makes a second `compile_dsp` of a program cheap. An instance holds its own reference to its factory, so factories and instances can be closed in any order. Samples and parameters are `float32`. `-double`, `-quad` and `-fx` return an error: libfaust accepts them through its C interface and then reads your `float32` buffers as `float64`, which gives garbage with no message.

`Faust_Backend.INTERPRETER` has the same API and gave results within rounding of the JIT in the tests. It needs no executable memory, and runs far more slowly.

An interpreter factory's bitcode file has to end in `.fbc` for `load_bitcode` to read it, which upstream enforces with an error. `save_bitcode` writes any name.

### The raw C API

It's private to the module, so that plain imports stay clean, and `C`, `version` and similar stay yours to use. To reach it, import it under a name you choose. It's the same module, so `dsp.handle` passes straight to it:

```jai
C :: #import "faust/c";
print("%\n", C.getNumInputsCDSPInstance(dsp.handle));
```

Everything else in upstream's C headers is there, with upstream's names: `C.setCMemoryManager`, `C.registerCForeignFunction`, `C.CsigFConst`. The headers declare four procedures that upstream doesn't define with C linkage (`CisSigGen1`, `CoxSoundfileAux`, `CisBoxPatternMatcher`, `CisBoxPatternVar`), so those aren't bound.

Soundfiles aren't wrapped: a `soundfile` primitive shows up in `dsp.ui` with its `url`, but this binding loads nothing into it. The program runs and reads silence (seen on the JIT).

### The standard library

`import("stdfaust.lib")` needs nothing on disk: the 51 `.lib` files of Faust 2.95.5 are data in the archive, so a program keeps working when it is moved to another machine. Files on disk are looked for first, in the working directory and in folders you pass as `options = .["-I", "folder"]`, so your own libraries work as usual and can replace an embedded one. Faust's usual system folders such as `/usr/share/faust` and `FAUST_LIB_PATH` are ignored, so an installed Faust of another version can't change what your program compiles to.

### Threads and global state

libfaust keeps one global compiler state (`gGlobal`) for each compile, and global tables of factories. Upstream's API isn't thread safe unless `startMTDSPFactories` has been called first, and that call itself isn't safe to race. This binding handles both, so you don't have to do anything for the following to be true, as tested with several threads:

- `compile_dsp`, `compile_factory`, `create_dsp`, `close` and the other calls that use the factory tables can be made from any thread at any time. They take libfaust's global lock, so compiles run one at a time and block each other for as long as they take.
- `compute`, `set_param` and `get_param` take no lock and don't allocate (up to 64 channels), so they can run on an audio thread while another thread compiles. One instance must be used by one thread at a time, as with any mutable object, apart from single `float32` parameter writes from a control thread.
- There's no required order of calls and no init or shutdown call.
- `faust_lib_context()` holds the global lock until the end of the block it's called in, and calls that would wipe the state being built in it return an error. Without it, `createLibContext` from one thread would corrupt a compile on another. Scopes don't nest; a second one on a thread fails an assertion. Building a factory from signals or boxes outside a scope returns an error.

```jai
C :: #import "faust/c";

{
    faust_lib_context();
    out := C.CsigMul(C.CsigInput(0), C.CsigReal(0.5));
    factory, error := compile_factory_from_signals("half", .[out]);
    defer close(*factory);
}
```

If you call the raw API directly, call `C.faustjai_start()` first. Upstream's compile also runs on a helper thread it starts itself, with a larger stack.

Faust prints some warnings to stderr, such as for a `factory_from_sha_key` that finds nothing. There is no hook to route these.

## C++ runtime and other libraries

libfaust is C++ that uses LLVM's C++ API, so it has to share a C++ runtime with the LLVM in [`llvm-faust`](../llvm-faust/README.md). This archive is that binding's archive plus libfaust's objects, merged:

| Platform | Compiler | Runtime | How it is provided |
|---|---|---|---|
| Linux | GCC 11's libstdc++ headers | The libstdc++ 11 embedded in llvm-faust's archive | Renamed with the `lfcxx_` prefix; libfaust's objects are put through the same table |
| macOS | AppleClang | System libc++ | `#system_library "c++"` |
| Windows | MSVC, `/MD` | MSVCRT and msvcprt | `/DEFAULTLIB` directives in the objects |

On Linux, libfaust's own symbols are also prefixed, with `lfaust_`, apart from its C API and anything with LLVM in its name, so its C++ classes (`Node`, `Tree`) and globals can't clash with those of another library. That renaming isn't done on macOS or Windows.

`LLVM*` and `llvm::` names stay global, so you can't link a *different* LLVM into the same program. You can import `llvm-faust` alongside this module: the objects are identical, so whichever archive comes first provides them.

## Maintainers

Only needed when upgrading. Our scripts are in Jai; **Faust's own CMake build is driven from `tools/build_libs.jai`**, and nobody but maintainers and CI runs that path.

| Platform | Needs |
|---|---|
| All | `jaic` and `cmake` on PATH; `ninja` if you have it, else `make` or `nmake`; about 3 GB of disk |
| Linux | g++ 11 as `c++` (ubuntu-22.04's default), `tar`, `xz`, `ar`, `nm`, `objcopy` |
| macOS | Xcode Command Line Tools, `tar`, `xz` |
| Windows | A Visual Studio developer prompt, for `cl` and `lib`; the system's `tar.exe` |

```sh
jaic tools/build_libs.jai -interp     # write faust/lib/<host>/, running llvm-faust's tools/build_libs.jai as needed
jaic tools/generate.jai -interp       # regenerate faust/c/module.jai from vendor/include; also needs llvm-nm and a C compiler
```

The compiler must use libstdc++ 11's headers: GCC 13 and later's `<iostream>` needs `std::ios_base_library_init`, which the embedded library doesn't have, and the build stops with a clear error if that happens. To build on a machine with another compiler, unpack `libstdc++-11-dev` from Ubuntu 22.04 and use zig: `-- gcc11=<dir>` compiles with `zig c++` against `<dir>/usr/include` for glibc 2.32. With it, `-- platform=linux-arm64` cross-builds. Other options: `work=`, `jobs=`, `libstdcxx=`. See the top of the script.

`vendor/include` is copied from upstream's release, along with `tools/shim/faust_jai.h`. `tools/shim/faust_jai.cpp` is compiled into the archive. The build changes one upstream file: `compiler/parser/sourcereader.cpp` falls back to the embedded libraries when a file isn't found; the script stops if upstream moves that code. To publish, run the `publish-prebuilts` workflow with `lib=faust`, `version=2.95.5` and `mode=release`.

## License

libfaust is under the **LGPL 2.1 or later**. This binding links it statically, so if you distribute a program built with it, the LGPL's terms for that apply to you: in short, recipients must be able to relink your program against a modified libfaust, for example from your object files. Its full text is in `vendor/LICENSE-faust.txt`. Code generated by the compiler from your own programs isn't covered by this. The Faust libraries embedded in the archive are mostly under the LGPL with an exception for compiled output, or under STK, MIT and similar terms; each file states its own license (`embedded_library` shows the text). LLVM is under the Apache License 2.0 with LLVM Exceptions. libstdc++ is under the GPL with the GCC Runtime Library Exception, which allows this use.
