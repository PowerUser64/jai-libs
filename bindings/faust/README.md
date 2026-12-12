# faust

Jai bindings for [libfaust](https://github.com/grame-cncm/faust) 2.95.5, the compiler of the Faust language for audio. Give it a Faust program as text while your own program runs, and get something that plays or processes samples. LLVM compiles it to machine code, or Faust's interpreter runs it. Faust's standard library is built in.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | **LGPL-2.1-or-later, and some of Faust's library functions are GPL or AGPL**: [details](#license) |
| **At run time** | On Linux the C library (glibc 2.35 or later is enough), and up to 2.95.5-4 also `libgcc_s`, on macOS 12 the system's libc++, on Windows the Visual C++ runtime |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

**Programs grow by 80 to 105 MB,** as they hold nearly all of libfaust and LLVM. The download has about 70 MB. On Linux, `-link_arg -Wl,--gc-sections -link_arg -s` makes that 80 MB in place of 105 MB for a small program on x64. It's safe here.

## Quick start

```jai
#import "Basic";
#import "faust";

main :: () {
    dsp, error := compile_dsp(#string END
        import("stdfaust.lib");
        freq = hslider("freq[unit:Hz]", 440, 20, 8000, 1);
        process = os.osc(freq) * 0.5;
    END);
    if error { print("%\n", error); exit(1); }
    defer close(*dsp);

    set_param(*dsp, "freq", 880);

    samples: [512] float32;
    compute(*dsp, .[], .[samples]);   // No inputs, and one output.
    print("% %\n", samples[0], samples[1]);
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
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs faust` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=faust&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `faust/`, or put `faust/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name faust --module bindings/faust --min-release-age 0`, then `jaic modules/faust/build.jai -interp -- libs faust`. Then `jacket run`, or compile with `-import_dir modules/faust/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these. Samples and parameters are `float32`.

**Compiling and running**

| Call | What it does |
|---|---|
| `compile_dsp(source, sample_rate, options, name, backend, target, opt_level)`, `close(*dsp)` | Compiles a Faust program, and gives a `Faust_Dsp` |
| `compute(*dsp, inputs, outputs)` | Runs it on a block, with a slice for each channel |
| `render(*dsp, frames)`, `alloc_channels`, `free_channels` | Runs it into new memory |
| `dsp.num_inputs`, `dsp.num_outputs`, `dsp.sample_rate` | |
| `init(*dsp, rate)`, `clear_state`, `reset_params`, `clone` | Starts again, or copies it |

**Parameters**

| Call | What it does |
|---|---|
| `set_param(*dsp, name, value, clamp = true)`, `get_param(*dsp, name)` | `name` is a label (`"freq"`), a path (`"/synth/osc/freq"`) or the end of one (`"osc/freq"`) |
| `find_param(*dsp, name)`, then `set_param(param, value)`, `get_param(param)` | The same without searching. Use it for every block |
| `dsp.params`, `dsp.ui`, `dsp.metadata`, `meta_value`, `is_group`, `is_input_control` | All controls, groups and metadata, with ranges and units |

**Factories** are compiled programs that you can make many instances of, and save:

| Call | What it does |
|---|---|
| `compile_factory`, `compile_factory_from_file`, `create_dsp(factory, rate)`, `retain`, `close` | |
| `save_bitcode`, `load_bitcode`, `save_ir`, `load_ir`, `save_machine_code`, `load_machine_code` | To files. `write_...` and `read_...` use memory |
| `sha_key`, `factory_name`, `factory_json`, `factory_libraries`, `factory_warnings`, `factory_target`, `factory_from_sha_key`, `all_factory_keys` | About them |
| `faust_lib_context`, `compile_factory_from_signals`, `compile_factory_from_box` | From signals and boxes of the raw C API |

**Tools:** `faust_version`, `faust_expand_source`, `faust_translate(source, "c")`, `faust_sha1`, `faust_machine_target`, `faust_runnable_target`, `faust_embedded_libraries`, `faust_embedded_library`.

`Faust_Backend.INTERPRETER` has the same calls. It needs no executable memory, and is much slower. It has bitcode only, and `load_bitcode` wants its files to end in `.fbc`.

## Good to know

- **Audio threads:** `compute`, `set_param` and `get_param` take no lock and don't allocate, for up to 64 channels. So they can run there while another thread compiles. Compiling is slow: compiling a program that imports `stdfaust.lib` and computing two seconds of sound took about 50 ms together.
- **Threads:** compile, create and close from any thread. These calls wait for each other. Use an instance from one thread at a time, except that another may set single parameters. **Don't end a thread that compiles with `pthread_cancel`:** libfaust could be left holding its lock.
- **The same source and options** give back the same factory, so compiling again is cheap.
- **Names that match two controls** are refused. Values are limited to the control's range unless `clamp = false`. Meters can be read and not set.
- **Faust's own libraries** need no files. Files in the working folder, and in folders given as `options = .["-I", "folder"]`, come first. An installed Faust, and `FAUST_LIB_PATH`, are ignored. **After 2.95.5-4, `dx7presets/dx7_brass.syx.lib` isn't there:** [why](LIBRARY_LICENSES.md#files-that-are-left-out). Its instruments didn't compile with this version of Faust.
- **The processor:** on x64, the code is compiled for what this machine really has, as some virtual machines hide features of their processor. `target`, as `"triple:cpu"`, overrides that. The raw C API has no such check, and **can crash there with an illegal instruction.**
- **Errors** are text that comes last, empty if all is well, in temporary storage. Something that's zero or closed gives an error or `false`, or fails an assertion that says so. Closing is safe twice, and in any order.
- **Messages:** Faust prints some warnings to stderr, and there's no way to redirect them.

| What you get | Comes from | Free it with |
|---|---|---|
| `Faust_Dsp`, `Faust_Factory` | libfaust, and `context.allocator` for lists in them | `close` |
| Text, such as `factory_json` and `faust_translate` | `context.allocator` | `free` |
| Lists, such as `factory_libraries` | `context.allocator`, as one block | `array_free` |
| `render`, `alloc_channels` | `context.allocator`, as one block | `free_channels` |
| `dsp.ui`, `find_param`'s result, `meta_value` | Borrowed until the `Faust_Dsp` is closed | Nothing |

## Limits

| Not available | State |
|---|---|
| `-double`, `-quad`, `-fx` | They give an error. libfaust would take them and read your `float32` as `float64`, which gives garbage |
| Sound files (`soundfile`) | They're listed in `dsp.ui`, but not loaded. The program reads silence |
| `#run` and `-interp` | Compile-time code can't call it, even with a shared library. Write a file once, and read that in `#run` |
| Another LLVM in the same program | It clashes. [llvm-faust](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/llvm-faust) is the same one, and works beside this |

## C++ runtime and other libraries

| Platform | C++ runtime |
|---|---|
| Linux | GCC 11's libstdc++ and, after 2.95.5-4, libgcc, inside the archive, with names of its own (`lfcxx_`). libfaust's names begin with `lfaust_`, but for its C API and what has LLVM in its name |
| macOS | The system's libc++ |
| Windows | Microsoft's, `/MD` |

**In a plugin or another shared library,** export only its own entry points, for example with a linker version script. Otherwise its `LLVM*` and `lfcxx_*` names are exported too, and two plugins that do that can end up calling into each other's copy.

**On macOS and Windows, libfaust's C++ names aren't hidden,** and could clash with another library's classes of the same name, such as `Node` and `Tree`.

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | A program, compiled and run |
| [params](examples/params.jai) | Its controls |
| [sine_wav](examples/sine_wav.jai) | A tone, written to `sine.wav` |

There's also [an audio plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin/examples/faust_jit) that compiles Faust while it runs.

## The raw C API

It's in `faust/c`, with upstream's names, and an instance's `handle` passes straight to it. If you use it alone, call `C.faustjai_start()` first.

```jai,ignore
C :: #import "faust/c";

{
    faust_lib_context();   // Until the end of this block. Other threads wait to compile.
    out := C.CsigMul(C.CsigInput(0), C.CsigReal(0.5));
    factory, error := compile_factory_from_signals("half", .[out]);
    defer close(*factory);
}
```

`CisSigGen1`, `CoxSoundfileAux`, `CisBoxPatternMatcher` and `CisBoxPatternVar` aren't there, as upstream declares them without defining them for C.

## Testing

The tests compile programs and compare the sound with known results, with the interpreter's, and on several threads. They and the examples pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) says how to build the library from source.

## License

**Three things need your attention before you distribute a program with this.** This is a summary, and not legal advice.

1. **libfaust is under the LGPL, version 2.1 or later, and it's linked statically.** For a program that contains it, section 6 of the LGPL asks, among other things, for terms that "permit modification of the work for the customer's own use". One way that it gives is to provide the library's source, and your program "as object code and/or source code, so that the user can modify the Library and then relink to produce a modified executable containing the modified Library". Read all of it in [LICENSE-faust.txt](vendor/LICENSE-faust.txt).
2. **The functions of Faust's library that your Faust code uses have licenses of their own.** Many have an exception for compiled code, or are under STK-4.3 or MIT. Others declare the LGPL without that exception. **And 46 are under the GPL or AGPL,** such as many compressors and limiters in `co.`, `ba.tabulateNd`, `ba.parallelMax`, `ba.slidingSum` and `re.vital_rev`. Those licenses can ask that your whole program is under them, with its source. The AGPL also has a condition for programs that people use over a network. Other files and functions state no license at all. **[LIBRARY_LICENSES.md](LIBRARY_LICENSES.md) lists them, and says how to check a program.**
3. **The text of all 50 library files is inside the archive,** and so in your program, whichever you use.

A program that you distribute should also come with these, from [vendor/licenses/](vendor/licenses/):

| Part | License | File |
|---|---|---|
| Faust's library functions, and parts of its compiler | Various | `Faust-third-party.txt`, `STK-4.3.md`, `LGPL-3.0.txt`, `GPL-3.0.txt`, `AGPL-3.0.txt` |
| LLVM | Apache-2.0 with the LLVM exception, with parts under BSD, ISC, Unicode and MIT terms | `LLVM-LICENSE.TXT`, `LLVM-third-party.txt` |
| On Linux: libstdc++, and after 2.95.5-4 libgcc | GPL-3.0 with the GCC Runtime Library Exception | `libstdc++-COPYING3`, `libstdc++-COPYING.RUNTIME` |
| On Linux: libstdc++'s name demangler, and older notices | GPL-2.0-or-later with a permission to link it, and others | `libstdc++-more-notices.txt` |
| On Linux, after 2.95.5-4: libgcc's arithmetic for 128-bit and 16-bit floats | LGPL-2.1-or-later, with a permission to link it into other programs | `libgcc-soft-fp.txt`, and the LGPL's text in [LICENSE-faust.txt](vendor/LICENSE-faust.txt) |

The GCC Runtime Library Exception is what lets you use libstdc++ and libgcc in a program under other terms. Its section 1 says: "You have permission to propagate a work of Target Code formed by combining the Runtime Library with Independent Modules, even if such propagation would otherwise violate the terms of GPLv3, provided that all Target Code was generated by Eligible Compilation Processes. You may then convey such a combination under terms of your choice, consistent with the licensing of the Independent Modules".

**Packages up to 2.95.5-3 have only LLVM's license, libstdc++'s first two texts, and Faust's own.** The source of Faust, without [two files](LIBRARY_LICENSES.md#files-that-are-left-out), is on the [same release](https://github.com/PowerUser64/jai-libs/releases?q=faust&expanded=true) as the packages, as `faust-<version>-source.tar.gz`. The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
