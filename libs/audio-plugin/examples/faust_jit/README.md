# Faust JIT

An audio plugin that compiles a [Faust](https://faust.grame.fr) program when the host loads it, as CLAP, VST3 and, on macOS, Audio Unit. Put your `FaustJit.dsp` beside the plugin, and its sliders and buttons become the plugin's parameters. Without one, it uses [the one that's built in](FaustJit.dsp): a soft drive, a tone control and a level. It's an example of [audio-plugin](../../README.md), with libfaust and LLVM from [faust](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/faust).

- **Read [the license part](#license-read-this-before-giving-a-build-to-anyone) before you give a build to anyone.**
- **It's untested in DAWs.** It passes the formats' validators in CI. [What to try](TESTING_IN_A_DAW.md) is a list for those who'd like to.
- **It's large:** 58 to 81 MiB for each format. If the program is fixed, [faust_lowpass](../faust_lowpass/lowpass.jai) compiles it when the plugin is built, and has about 1 MB.

## Build

From `libs/audio-plugin`, in a clone of [jai-libs](https://github.com/PowerUser64/jai-libs), with Jacket and a linker:

```sh
jaic ../../build.jai -interp -- libs faust           # once: downloads libfaust and LLVM, about 70 MB
jaic examples/faust_jit/build.jai -import_dir ..     # FaustJit.clap, FaustJit.vst3, and FaustJit.component on macOS
```

## Parameters from the program

| In Faust | In the plugin |
|---|---|
| `hslider`, `vslider`, `nentry` | A parameter with its range, default and `[unit:...]`. It has steps if its step is 1, its range and default are whole numbers, and it has no scale |
| `checkbox`, `button` | 0 or 1. A button is a switch here |
| `hbargraph`, `vbargraph`, `soundfile` | Nothing |

- **Names** are the controls' labels, or their paths if two labels are the same.
- **At most 64 controls** become parameters.
- **Scales:** `[scale:log]` and `[scale:exp]` become the parameter's scale, so the host's knobs and automation follow it. One that can't work, such as log with a lowest value of 0, stays linear.
- **IDs:** hosts keep automation and saved values by ID. It's `[id:n]` in the label, if it's there, and otherwise made from the path. **To rename a control and keep its automation, give it `[id:n]`.**

## Your own program

`FaustJit.dsp` is looked for beside the plugin's library file, then in a bundle's `Contents/Resources/`, and then beside the bundle. Files that it imports come from its folder, or from Faust's library, which is built in. CLAP and VST3 plugins in their own folders each need a copy.

| What happens | Result |
|---|---|
| You change the file | Nothing, until the host loads the plugin again |
| A control stays | It keeps its saved value, limited to its new range, and its automation |
| A control is gone | Its value is skipped, and its automation points at nothing |
| A control is new | It has its default |
| **The program doesn't compile** | The plugin has no parameters and passes the sound through. Faust's message is in `FaustJit.error.txt` beside the file, which goes away when the program compiles again. It's on standard error too |

The program itself isn't saved in a project. Neither is its sound so far, such as an echo.

**Channels:** the plugin is stereo. A program with one input and one output runs once for each channel. Further inputs get silence, further outputs are dropped, and a single output goes to both sides. More than 64 inputs or outputs are refused.

## When it compiles

- **When the host loads it,** on the main thread, and so also when a host scans its plugins. The built-in program took about 15 ms on Linux x64.
- **When it's activated,** again, from the text that was read before. About 9 ms.
- **Never on the audio thread.**

[MAINTAINING.md](MAINTAINING.md) says how this fits into audio-plugin, whose `runtime_params` any plugin can use that learns its parameters only when it's loaded. It also has the tests.

## License: read this before giving a build to anyone

The source here is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE), and so is [FaustJit.dsp](FaustJit.dsp), which uses only `maths.lib` of Faust's libraries: LGPL, with an exception for compiled code. **A built plugin is a different matter.** It contains:

| Part | License | If you distribute the plugin |
|---|---|---|
| **libfaust** | LGPL-2.1-or-later ([text](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/faust/vendor/LICENSE-faust.txt)) | Section 6 applies: see below |
| LLVM | Apache-2.0 with the LLVM exception | Keep its notice |
| libstdc++, on Linux | GPL-3.0 with the GCC Runtime Library Exception, which permits this | Keep its notices |
| **Faust's 51 library files,** as text | Each its own: LGPL with Faust's exception, STK-4.3, MIT and others, **for some functions GPL or AGPL, and some state none** ([list](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/faust/README.md#license)) | You distribute them too. Keep their notices |
| The font Noto Sans | SIL Open Font License 1.1 | Keep its notice |
| audio-plugin, with the headers of CLAP and VST3 | MIT, and BSD-3-Clause for VST3's | Keep their notices: see [audio-plugin](../../README.md#license) |

**The build writes license texts into `FaustJit-licenses/`. Give that folder along.** It has those of libfaust, LLVM, libstdc++, the font, audio-plugin and the headers of CLAP and VST3. It has what comes with [faust](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/faust), **and that isn't all:** the notices of other projects' code in LLVM are missing, and licenses that Faust's library files name. Compare it with the list above, and add what's missing. **It isn't enough for libfaust:** see below.

**For libfaust, you have to give those who get the plugin:**

- libfaust's license and copyright notices,
- the source of the libfaust that you used (Faust 2.95.5, with [one change](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/faust/README.md)), or a written offer of it,
- a way to link the plugin again with a changed libfaust: the plugin's object files, or its source, and the means to link them, which are Jacket and the build script.

You may not forbid them to reverse engineer it for debugging such changes.

That's why this is an example to build yourself, and **there's no built copy to download.** Faust's source is on the same release of this repository as the compiled library, as `faust-<version>-source.tar.gz`. This is a summary, and not legal advice.
