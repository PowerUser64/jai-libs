# Building

What `build_plugin` writes and refuses, and the official Jai compiler. For the rest, see [GUIDE.md](GUIDE.md).

## What a build makes

`build_plugin` in `audio-plugin/build` compiles the plugin once, as a library that has every format's entry points, and puts it into each format's place:

| File | What it is |
|---|---|
| `<name>.clap` | The library under another name on Linux and Windows, and a bundle folder on macOS |
| `<name>.vst3` | A bundle folder on every platform |
| `<name>.lv2` | A folder on every platform |
| `<name>.component` | The Audio Unit, a bundle folder. Only on macOS |
| `<name>`, or `<name>.exe` | [The standalone program](STANDALONE.md), compiled for itself |
| `<name>-licenses/` | The text of the font's license, which goes along with the plugin |

It finds `libs/` and `bindings/` of a clone by itself, and looks there first. **So don't give a module of your own the name of one of these,** such as `font`: your plugin would get this one. `import_dirs` in `Plugin_Build` adds folders, if you've moved the libraries apart, and `link_args` adds arguments for the linker, as `-link_arg` takes them.

**On Linux, a plugin that calls what none of its libraries has fails its build,** and the message names it. The linker doesn't mind, and a host can't load such a plugin, or crashes when it makes the call. The build says nothing if it can't know which files the loader will take, such as when the plugin names folders of its own for them. `check_symbols = false` in `Plugin_Build` turns this off, for a plugin that uses something of its host's. [build/symbols.jai](build/symbols.jai) has the rules.

## Building again

`build_plugin` writes the files it names over what was there. It deletes no folder, so a bundle keeps what you or another system's build put in it.

**Files of an older build can stay in a bundle.** A `.vst3` can hold one binary for each system and processor, such as `Contents/aarch64-linux` beside `Contents/x86_64-linux`. A build writes its own system's binary and `moduleinfo.json`, so the others are then older than what `moduleinfo.json` says, and a host on such a system loads the old one. Build on every system before you ship the bundle, or delete the bundle first. A format you no longer export, or a plugin you renamed, leaves its old bundle behind too. If a Mac's signature covers files you no longer want, delete the bundle yourself first.

**What can't be written stops the build**, with a compile error, so the build script fails even if it doesn't look at `build_plugin`'s result. Every file of every format is checked before the first is written, so after a refusal the last build's files are all still there. A full disk or a file in use can still stop it half way, so can a `codesign` that fails for another reason than those below (such as a colour or an old resource fork that Finder put on a file), and on Windows so can a folder you have no permission to write in, which only shows when the build tries. These are refused:

- a bundle, or a folder inside one, that is a symbolic link (or a junction on Windows). Nothing is written or deleted through a link. A link in the place of a single file is replaced, and what it points at stays. Your `output_dir` itself may be a link;
- a file where a folder goes, and the other way round;
- on Linux and macOS, a folder you have no permission to write in, or on a read-only disk;
- a `name` that isn't a plain file name: with a `/` or `\`, `.`, `..`, or with a control character. Spaces, dots, quotes and letters of any language are fine, as far as the system has them. Say where the files go with `output_dir`;
- another build of the same plugin at work in the same output folder;
- on macOS, what `codesign` signs no bundle with: anything beside `Contents`, and an unsigned file right in `Contents` or anywhere in its folders for programs (`MacOS`, `Frameworks`, `PlugIns`, `Helpers` and a few more). `codesign` takes every file there for a program, and a folder there with a dot in its name for a bundle. Put it into `Contents/Resources`, or sign it if it is a program.

**A script that builds several plugins stops at the first that fails.** On Jacket the error ends the `#run`, so `build_plugin` doesn't return and the plugins after it aren't built. What was built before stays. To build the others anyway, give each plugin a script of its own.

The work folder, `.build/<name>` in the output folder, follows the same rules for the files that this library writes there, and can't be a link either. The compiler's own object files are there too, and it writes those in its own way. The rules are in [build/bundle.jai](build/bundle.jai).

## The official Jai compiler

**On Linux x64, the gain example works there** as CLAP, VST3 and LV2: through the test host, its sound is right, and it saves its state. Another plugin, with a level and a switch, has the right name, parameters, sound and saved state as CLAP. As VST3 it opens and processes, and its LV2 is built but wasn't loaded. The library's own tests of the core and of editors pass too.

| What | State with the official compiler |
|---|---|
| A plugin with code that Faust generated | Was built, but didn't load: `undefined symbol: tanf`, as the math library wasn't linked. `tools/faust_aot.jai` now writes its name into `faust/dsp.jai`, and the examples have it, but that's untested there. If your copy of that file is older, add `#if OS == .LINUX faust_dsp_m :: #system_library,link_always "libm";` |
| Editor windows, real DAWs, the standalone program | Untested |
| Windows and macOS | Untested |

Where the compilers need different code, `#if #exists(BUILD_OS)` chooses, since only Jacket has that name:

| What | Jacket | The official compiler |
|---|---|---|
| `clap_entry`, which is data | Module assembly | `#program_export` on a variable. Probes showed that such a struct is found with `dlsym` and its procedures work, and that a constant's procedures are null |
| What else a library exports | Nothing but three procedures that the assembly points at | Its run-time support too, and what more isn't known. On Linux `build_plugin` gives the linker a list of the entry points, so nothing else is exported. **That hides what you mark `#program_export` yourself**: see below |
| The library's file name | `build_plugin` gives the whole name, except on Windows | The compiler appends `.so`, `.dylib` or `.dll` |
| The Audio Unit's view factory class | Module assembly | The same text, assembled with `cc` and given to the linker. clang assembles it for both kinds of Mac. Linking and loading it needs a Mac |
| The CPU's floating-point mode, x64 ([dsp](https://github.com/PowerUser64/jai-libs/blob/trunk/libs/dsp/float_mode.jai)) | LLVM's intrinsics | Inline assembly |

**To export something of your own on Linux there**, give the linker a list of your own as well: a file with `{ global: my_procedure; };`, and `link_args = .["--version-script=/path/to/that/file"]`. lld takes both lists together. That was tried with lld 23.1.5, on a C library and on a plugin that Jacket built with that compiler's branches forced on. It hasn't been tried with the official compiler or another lld. On Jacket it isn't needed: your `#program_export`s are exported there.
