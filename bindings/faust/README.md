# Faust for Jai

Bindings for [libfaust](https://github.com/grame-cncm/faust) 2.95.5, the compiler for the Faust audio DSP language. Give it Faust source as a string at run time and get back a program you can run on buffers of samples, JIT-compiled by LLVM or run by Faust's interpreter. libfaust and LLVM are linked statically, and Faust's standard library (`stdfaust.lib`, `oscillators.lib` and the rest) is compiled in.

## Quick start

The archive is too big to commit (it holds all of LLVM), so there is one extra step, once:

```sh
cd path/to/jai-libs/bindings/faust
jaic tools/fetch.jai -exe tools/fetch.bin && tools/fetch.bin
```

To build the archive from source instead, which takes some minutes, run `jaic tools/build_libs.jai -interp` (see [Maintainers](#maintainers) for what that needs).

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
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

## Getting it into a project

1. Copy this folder, `bindings/faust/`, into `modules/` beside your program. It needs nothing else, but it needs its archive in `lib/`, which a fresh checkout doesn't have: a missing archive stops the build and says what to run.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`. `-import_dir` names the folder that contains the `faust/` module: `bindings/` in a clone of this repo.
3. Or with Jacket: `jacket dep add <this repository> --name faust --module bindings/faust`, then `jacket run`.

Run the examples and tests from this folder:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jaic examples/sine_wav.jai -import_dir .. -exe examples/sine_wav.bin && ./examples/sine_wav.bin   # writes sine.wav
jaic examples/params.jai -import_dir .. -exe examples/params.bin && ./examples/params.bin
jacket test
```

## What you need

Jacket and a platform linker, the same things a Jai hello world needs: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio build tools on Windows. You don't need a C++ compiler, CMake, LLVM, or an installed Faust, at build time or at run time.

The programs you build depend at run time only on what the system provides: on Linux, libc and libm. With packages up to 2.95.5-4 they need `libgcc_s` too, so they don't link with the official Jai compiler. **glibc 2.32 is the floor**, set by the embedded libstdc++; an archive built on ubuntu-22.04 uses that system's headers, so expect it to need up to glibc 2.35. macOS adds the system `libc++` and needs macOS 12, and Windows the Visual C++ runtime DLLs (`/MD`).

Archives are for `linux-x64`, `linux-arm64`, `macos-arm64`, `macos-x64` and `windows-x64`; any other target stops with a compile error. The archives are built on each platform by the `publish-prebuilts` workflow, and the tests and examples run in CI on all five, on native runners (`faust` workflow, run 48230972815; and integration run 48505388574, on Jacket 0.45.0).

### Not at compile time

Faust can't be called from `#run` or `-interp`. Unlike the other bindings here, a shared build beside the archive doesn't help: a `libfaust.so` aborts as soon as it loads, with `CommandLine Error: Option 'o' registered more than once!`, because LLVM's options get registered twice. So `c/link.jai` always uses `,no_dll`, and a `.so` next to the archive is ignored. A compile-time call stops the build, at your `#run`, with `faust.compile_factory: libfaust can't run at compile time, so call this from a compiled program, not from #run`. Under `-interp`, or calling the raw API from `#run`, you get the compiler's own error, naming the function and the `,no_dll` library. To use Faust's output at compile time, render it once from a compiled program and `#run` over the file it writes.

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
| Tools | `faust_version`, `FAUST_VERSION`, `faust_machine_target`, `faust_runnable_target`, `faust_expand_source`, `faust_translate(source, "c")`, `faust_sha1`, `faust_embedded_libraries`, `faust_embedded_library` |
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

### Which CPU the JIT compiles for

libfaust compiles for the CPU LLVM names, with all of that name's features. LLVM names AMD CPUs (and many Intel ones) mostly by family and model, so a machine with AVX-512 hidden, as on many cloud VMs, is still `znver4` and would crash with an illegal instruction when the code runs. So on x64 the compile procedures, given `target` `""`, use `faust_runnable_target()`: LLVM's name if CPUID and XCR0 (what the OS saves) show that this machine has everything it implies, otherwise the best of `x86-64-v3`, `x86-64-v2` and `x86-64`. A CPU LLVM names but this binding doesn't list (older or low-power ones, and those after Zen 5 and Meteor Lake) also gets one of those, which loses only LLVM's tuning for it. Elsewhere, libfaust's own choice stands.

To override it, pass any `target`, "triple:cpu": `faust_machine_target()` is libfaust's own choice. The raw C API has no such check. It runs when compiling, never in `compute`. A factory's `sha_key` and `factory_target` reflect the target it was really built for.

### Threads and global state

libfaust keeps one global compiler state (`gGlobal`) for each compile, and global tables of factories. Upstream's API isn't thread safe unless `startMTDSPFactories` has been called first, and that call itself isn't safe to race. This binding handles both, so you don't have to do anything for the following to be true, as tested with several threads:

- `compile_dsp`, `compile_factory`, `create_dsp`, `close` and the other calls that use the factory tables can be made from any thread at any time. They take libfaust's global lock, so compiles run one at a time and block each other for as long as they take.
- `compute`, `set_param` and `get_param` take no lock and don't allocate (up to 64 channels), so they can run on an audio thread while another thread compiles. One instance must be used by one thread at a time, as with any mutable object, apart from single `float32` parameter writes from a control thread.
- There's no required order of calls and no init or shutdown call.
- Don't cancel a thread that compiles, with `pthread_cancel`. libfaust could be left holding its lock, and on Linux its C++ frames belong to the archive's own copy of GCC's runtime, which the system's way of ending a thread doesn't know.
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
| Linux | GCC 11's libstdc++ headers | The libstdc++ 11 and libgcc embedded in llvm-faust's archive, with its unwinder | Renamed with the `lfcxx_` prefix; libfaust's objects are put through the same table |
| macOS | AppleClang | System libc++ | `#system_library "c++"` |
| Windows | MSVC, `/MD` | MSVCRT and msvcprt | `/DEFAULTLIB` directives in the objects |

On Linux, libfaust's own symbols are also prefixed, with `lfaust_`, apart from its C API and anything with LLVM in its name, so its C++ classes (`Node`, `Tree`) and globals can't clash with those of another library. That renaming isn't done on macOS or Windows.

If you build a plugin or another shared library with this, export only its own entry points, for example with a linker version script. Otherwise its `LLVM*` and `lfcxx_*` names are exported too, and where two plugins do that, one can end up calling into the other's copy.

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
jaic tools/build_libs.jai -interp     # write lib/<host>/, running llvm-faust's tools/build_libs.jai as needed
jaic tools/generate.jai -interp       # regenerate c/module.jai from vendor/include; also needs llvm-nm and a C compiler
```

The compiler must use libstdc++ 11's headers: GCC 13 and later's `<iostream>` needs `std::ios_base_library_init`, which the embedded library doesn't have, and the build stops with a clear error if that happens. To build on a machine with another compiler, unpack `libstdc++-11-dev` from Ubuntu 22.04 and use zig: `-- gcc11=<dir>` compiles with `zig c++` against `<dir>/usr/include` for glibc 2.32. With it, `-- platform=linux-arm64` cross-builds. Other options: `work=`, `jobs=`, `libstdcxx=`. See the top of the script.

`vendor/include` is copied from upstream's release, along with `tools/shim/faust_jai.h`. `tools/shim/faust_jai.cpp` is compiled into the archive. The build changes one upstream file: `compiler/parser/sourcereader.cpp` falls back to the embedded libraries when a file isn't found; the script stops if upstream moves that code. To publish, run the `publish-prebuilts` workflow with `lib=faust`, `version=2.95.5` and `mode=release`.

## License

libfaust is under the **LGPL 2.1 or later**. This binding links it statically. For a program that contains the library, section 6 of the LGPL asks, among other things, for terms that "permit modification of the work for the customer's own use", and gives as one way to comply that you provide the library's source and your program "as object code and/or source code, so that the user can modify the Library and then relink to produce a modified executable containing the modified Library". Read all of it in `vendor/LICENSE-faust.txt`. LLVM is under the Apache License 2.0 with LLVM Exceptions, with parts under BSD, ISC, Unicode and MIT terms. On Linux the archive has libstdc++ and, after 2.95.5-4, libgcc, under the GPL with the GCC Runtime Library Exception, whose section 1 says: "You have permission to propagate a work of Target Code formed by combining the Runtime Library with Independent Modules, even if such propagation would otherwise violate the terms of GPLv3, provided that all Target Code was generated by Eligible Compilation Processes. You may then convey such a combination under terms of your choice, consistent with the licensing of the Independent Modules". Its name demangler has terms of its own, the GPL 2 or later with a permission to link it: see `libstdc++-more-notices.txt`. So has libgcc's arithmetic for 128-bit and 16-bit floating point, the LGPL 2.1 or later with such a permission: see `libgcc-soft-fp.txt`. [vendor/licenses/](vendor/licenses/) has these texts: `LLVM-LICENSE.TXT`, `LLVM-third-party.txt`, `libstdc++-COPYING3`, `libstdc++-COPYING.RUNTIME`, `libstdc++-more-notices.txt` and `libgcc-soft-fp.txt`. A program you distribute should carry them, and `Faust-third-party.txt`, which says which licenses the library functions and parts of the compiler are under, and the texts that it names: `STK-4.3.md`, `LGPL-3.0.txt`, `GPL-3.0.txt` and `AGPL-3.0.txt`. Packages up to 2.95.5-3 have only LLVM's license, libstdc++'s two texts and Faust's own.

**The library functions that a Faust program uses have licenses of their own.** Many of the embedded libraries carry an exception that says of the compiled code that it "has no obligation to be LGPL or GPL", and many functions declare STK-4.3 or MIT. Faust 2.95.5's libraries declare these others on individual functions, and this binding keeps them as upstream ships them:

| Declared license | Functions |
|---|---|
| **AGPL-3.0-only** (2) | `ba.processArray`, `ba.tabulateNd` |
| **GPL-3.0-only** (33) | `co.`: `ratio2strength`, `strength2ratio`, `peak_compression_gain_mono_db`, `peak_compression_gain_N_chan_db`, `FFcompressor_N_chan`, `FBcompressor_N_chan`, `FBFFcompressor_N_chan`, `RMS_compression_gain_mono_db`, `RMS_compression_gain_N_chan_db`, `RMS_FBFFcompressor_N_chan`, `RMS_FBcompressor_peak_limiter_N_chan`, `peak_compression_gain_mono`, `peak_compression_gain_N_chan`, `RMS_compression_gain_mono`, `RMS_compression_gain_N_chan`, `peak_expansion_gain_N_chan_db`, `peak_expansion_gain_mono_db`, `expander_N_chan`, `expanderSC_N_chan`, `limiter_lad_N`, `limiter_lad_mono`, `limiter_lad_stereo`, `limiter_lad_quad`, `limiter_lad_bw`. `ba.`: `parallelOp`, `parallelMax`, `parallelMin`, `parallelMean`, `parallelRMS`. `re.`: `vital_rev`, `kb_rom_rev1`. `dm.`: `vital_rev_demo`, `kb_rom_rev1_demo` |
| **GPL-2.0-or-later** (2) | `dm.jprev_demo`, `dm.greyhole_demo` |
| **GPL-3.0**, by a comment on their section of basics.lib, with nothing declared per function (9) | `ba.slidingReduce`, `slidingSum`, `slidingSump`, `slidingMax`, `slidingMin`, `slidingMean`, `slidingMeanp`, `slidingRMS`, `slidingRMSp` |

Others declare the LGPL with no mention of the exception: `it.frdtable` and `it.frwtable` (LGPL-3.0-only), the five `ja_` hysteresis functions and `dm.ja_transformer_demo` (LGPL-2.1-only), and `dm.freeverb_demo`, `dm.vocoder_demo` and all of tonestacks.lib (LGPL-2.1-or-later). The eight functions of dx7.lib and its parts declare Apache-2.0. basics.lib's and compressors.lib's file headers do carry the exception, alongside the declarations above; how the two combine for a program you distribute is a legal question this README doesn't answer. A function under one license can call one under another: `si.softmax` calls `ba.parallelMax`. Nothing here stops you using them, and tests may, but no build step warns you about them yet.

**Files and functions that state no license.** This is what I found by searching the 51 files for license and copyright lines. It can't be shown to be all.

- **mi.lib,** mass-interaction models, which `stdfaust.lib` names, as it does most libraries. It has `declare copyright "2018-2020 GRAME / GIPSA-Lab"`. In upstream's repository of the libraries, commit 8dba3217 (2019-06-20, "Adding license terms and sources to mi.lib") put the MIT License into it, and commit af35b764 (2020-04-30, "Updating mi.lib and making it a standard library") took it out.
- **tubes.lib,** amplifier tubes, says that it's "from the Guitarix project". The sources conflict: its predecessor, `tube.lib`, declared `license "LGPL"` when it came into Faust's repository (commit fead0106, 2013-10-27). Guitarix's `COPYING` says that the code written for it is under "GPL version 2 or later", and `tools/tube_transfer.py` there, which makes the tables, has the notice of the GPL, version 2 or later. So does `valve.h`, which came with the tables in that commit of 2013: "Copyright (C) 2009, 2010 Hermann Meyer, James Warden, Andreas Degert, Copyright (C) 2011 Pete Shorthose".
- **motion.lib,** for motion sensors, states no license or copyright for the file. Four functions declare MIT: `mo.motionEnvelopeRange`, `motionEnvelopeUD`, `totalAccelRange` and `totalAccelUD`. The other 24 definitions declare none, and 17 of them name Christophe Lebreton as author. It came into upstream's repository with commit b185a9d1 (2025-12-14).
- **dx7presets/dx7_brass.syx.lib** was made from a preset file for Yamaha's DX7, as the folder's README says. It states no copyright either. **It will be left out of a later version of this package.** That needs a new archive, so this one still has it. No other library file imports it.
- **Contributed functions.** Some libraries have a section, outside of GRAME's with the LGPL header, that says: "All contributions below should indicate both the contributor and terms of license." These there, or after it, declare no license: `os.polyblep`, `polyblep_saw`, `polyblep_square` and `polyblep_triangle` (author Jacek Wieczorek), `re.springreverb` (Daniel Leonov), `si.rev` (Yann Orlarey) and `ve.oneVocoderBand` (Romain Michon). Neither do two environments that hold the code of others: `CZ` in oscillators.lib, ported by Bart Brouns from Mike Moser-Booth's, whose callers such as `os.CZsaw` declare STK-4.3, and `jp_gh_rev` in reverbs.lib, whose callers `re.jpverb` and `re.greyhole` declare MIT.
- **Single functions** in files that otherwise declare a license for each function: `clip`, `_clip`, `softclipEnv`, `_wavefold` and the helpers that start with `R` in aanl.lib; `_ScaleCurve`, `ScaleLevel`, `ScaleVelocity`, `ScaleRate`, `scaleoutlevel` and `q24_to_linear` in dx7/env.lib; two rate tables in dx7/lfo.lib; and some helpers in filters.lib and wdmodels.lib, most with names that start with `_`.

**What the GPL and AGPL ask, in their own words.** The texts are [GPL-3.0.txt](vendor/licenses/GPL-3.0.txt) and [AGPL-3.0.txt](vendor/licenses/AGPL-3.0.txt). "Convey" is their word for giving a copy to someone else.

- **If you don't give the program to anyone,** section 2 of both lets you "make, run and propagate covered works that you do not convey, without conditions so long as your license otherwise remains in force". AGPL's section 13, below, is the exception to look at.
- **If you distribute a program that is based on such a function,** section 5(c) says: "You must license the entire work, as a whole, under this License to anyone who comes into possession of a copy." Section 6 lets you convey it in compiled form "provided that you also convey the machine-readable Corresponding Source under the terms of this License". Section 10 says: "You may not impose any further restrictions on the exercise of the rights granted or affirmed under this License." GPL-2.0-or-later lets you choose version 2's terms or a later version's: version 2's are in its sections 2 and 3.
- **If people use it over a network,** AGPL's section 13 adds: "if you modify the Program, your modified version must prominently offer all users interacting with it remotely through a computer network (if your version supports such interaction) an opportunity to receive the Corresponding Source of your version". That's for `ba.processArray` and `ba.tabulateNd`.
- **If you link this archive and use none of these functions,** the program still holds their source text, as data: all 51 library files are in the archive. For source text passed on unchanged, section 4 asks you to "keep intact all notices" and to "give all recipients a copy of this License along with the Program". The texts in `vendor/licenses/` are there for that. Section 5 says that including a covered work in an "aggregate" "does not cause this License to apply to the other parts of the aggregate". It calls a compilation that if the other works are "separate and independent", "not by their nature extensions of the covered work", and "not combined with it such as to form a larger program".

These questions are for a lawyer, and this README doesn't answer them: whether code that Faust compiled from a GPL function is a work based on it, and what follows if a function calls one under another license; what applies to what states no license; whether library text inside your program is an aggregate; and whether it changes anything that your program compiles the Faust code itself, on the user's machine.

**To check a program,** look at the "meta" list in `factory_json(factory)`, which names the declared license of each function it used, directly or not, as `"basics.lib/parallelMax:licence": "GPL-3.0-only"`. Upstream spells it both `license` and `licence`, so search for `GPL`, and pass over `LicenseRef-LGPL-2.1-or-later-with-Faust-exception`. The `.ll` file from `libs/audio-plugin/tools/faust_aot.jai` holds the same JSON. **That list can't show the `sliding` functions:** nothing is declared on them, so `ba.slidingSum` reports nothing. Search your own program for them, and for what calls them: `fi.avg_rect` declares STK-4.3 and calls `ba.slidingMean`, and `an.abs_envelope_rect`, `an.ms_envelope_rect` and `an.rms_envelope_rect` call `fi.avg_rect`, and those reach other functions in analyzers.lib and debug.lib. `faust_embedded_library` gives each file's text, so you can read what's declared and what calls what; this paragraph isn't a complete list of callers.

The counts come from the library text in the linux-x64 and linux-arm64 archives; the checks ran on linux-x64. This is a summary, not legal advice.
