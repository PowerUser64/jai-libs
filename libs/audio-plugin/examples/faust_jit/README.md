# Faust JIT: an effect that compiles Faust when it loads

An audio plugin (CLAP, VST3, VST 2, and AU on macOS) whose DSP is a [Faust](https://faust.grame.fr) program compiled at run time by libfaust's LLVM JIT, which is linked in from [bindings/faust](../../../../bindings/faust/README.md). Put a `FaustJit.dsp` beside the plugin and the plugin compiles it when the host loads it; its sliders, number entries, checkboxes and buttons become the plugin's parameters, with their names, ranges, defaults and units. Without one, it compiles the [FaustJit.dsp](FaustJit.dsp) built into it: a soft drive, a tone control and an output level.

That's what the [ahead-of-time Faust example](../faust_lowpass/lowpass.jai) can't do: there, the program is fixed when the plugin is built, and its one parameter is a `@Param` field written by hand to match. Here, the program and its parameters are whatever the file says on the user's machine. The cost is size (about 78 MB a plugin, below) and the LGPL obligations of distributing libfaust (below).

## Building and trying it

It needs bindings/faust's archive, which holds libfaust and LLVM (about 70 MB to download, once):

```sh
cd bindings/faust && jaic tools/fetch.jai -exe tools/fetch.bin && tools/fetch.bin     # once
cd libs/audio-plugin
jaic examples/faust_jit/build.jai -import_dir ..          # writes FaustJit.clap, .vst3, the VST 2 build, .component
cd examples/faust_jit && jacket test                       # its tests, through the test host
```

This folder is its own test root (its `jacket.toml`), so `jacket test` in `libs/audio-plugin` doesn't need the archive.

## How it fits the framework

The framework makes parameters from `@Param` fields at compile time, and every format adapter reads them from the plugin's `Plugin_Class` when the host loads the library. A Faust program's controls are known only once it's compiled, so the core has one addition: a plugin may have

```jai
runtime_params :: () -> [] Param_Info;
```

inside its struct. `make_plugin_class` calls it once per loaded library, in a main-thread context of its own, before any instance exists, and appends what it returns after the `@Param` ones ([join_runtime_params](../../params.jai)). Each run-time parameter is described as a `@Param` note would be, and still names a place in the struct by `offset`, here an element of `values: [64] float32`, so the core reads and writes it exactly as a field: the same atomics between threads, sample-accurate changes (a block is split at each event), saved state, and every adapter and the generic editor see it without change. A bad entry (no name, an empty range, a default outside it, a place outside the struct, an id taken) is left out with a message on standard error instead of stopping the host. Plugins without the procedure are unchanged. It isn't Faust-specific: anything that learns its controls at load time (a script, a model file, a preset) can use it.

Two other small changes: `create_instance` now sets every parameter's place to its default (for fields that's their initializer already), and `Plugin_Build` has `link_args`.

The list is per loaded library, not per instance: the formats' adapters read one list for the class, and VST 2 and the AU and VST3 hosts don't expect an instance's parameter count to change. So one program per plugin file, chosen when the host loads it.

## When compiling happens

- **At load**, on the host's main thread, from the first call into the library (CLAP's `init`, VST3's `GetPluginFactory`, VST 2's `VSTPluginMain`, the AU factory), so a host's plugin scan compiles it too. It takes about 15 ms for the built-in program on linux-x64 (measured: load and compile 16 ms, create and activate 11 ms).
- **At activate**, on the main thread, the same source again, to make the instance's Faust DSP. libfaust gives back the existing factory while another instance is open; otherwise it compiles again, about 9 ms. The source is the text read at load, so a file changed after loading has no effect until the host loads the plugin again.
- **Never on the audio thread.** `process` writes the parameter values into the DSP's controls and calls its `compute`, which doesn't lock or allocate; the audio-thread allocator would stop the plugin if anything did.

Why the factory isn't kept between instances: libfaust keeps live factories in a global table whose destructor, run when the host unloads the library, deletes what's left after LLVM's own globals are gone, and crashes (`GDBJITRegistrationListener::notifyFreeingObject` from `llvm::MCJIT::~MCJIT`, from `dsp_factory_table`'s destructor in `__cxa_finalize` under `dlclose`; seen in 7 of 15 clap-validator runs, which unload the plugin after each test). With factories living only as long as instances, nothing is left at unload: 0 crashes in 10 runs since.

A mono program (one input, one output) runs as two instances, one per channel. Otherwise inputs and outputs map one to one onto the plugin's stereo ports; extra program inputs read silence, extra outputs are dropped, a single output goes to both channels. The ports are fixed at two in and two out, since `Plugin_Info` is compile-time; a program with more than 64 inputs or outputs is refused.

## Parameters from the program

| Faust | Parameter |
|---|---|
| `hslider`, `vslider`, `nentry` | Continuous, with the control's range, default and `[unit:...]`; stepped when its step is 1 and its range and default are whole numbers; digits shown from the step |
| `checkbox`, `button` | Stepped, 0 or 1 (a button is momentary in Faust, a switch here) |
| `hbargraph`, `vbargraph`, `soundfile` | Not parameters: the core has no plugin-written values yet, and the binding loads no soundfiles |

Names are the control's label, or its path below the top group when two labels are the same. Order is Faust's interface order, which sorts a group's controls by label. At most 64 controls become parameters. `[scale:log]` is ignored: hosts map the range linearly.

**Ids.** A control's id is `[id:n]` in its label if given, else the FNV-1a hash of its path (`/FaustJit/group/label`). Hosts keep automation and saved values by id.

## When the program changes

The user edits `FaustJit.dsp` and the host loads the plugin again (restarting the host, or its "rescan" or "reload plugin"):

- **Saved state** holds values by parameter id (the core's layout in [state.jai](../../state.jai)). A control whose id is the same (same path, or same `[id:n]`) gets its saved value back, clamped to its new range; a control that's gone is skipped; a new one starts at its default. Nothing is refused for being from another program. The test `a_changed_program_keeps_what_it_can_of_a_state` checks this.
- **Automation** follows the id too: a lane for a control that's still there keeps working, and a lane for a removed one points at a parameter the plugin no longer has, which hosts show as missing or drop. To rename a control without losing either, give it `[id:n]`.
- **The program's state** (delay lines, filter memories) starts from silence: it isn't saved.
- Within one load nothing changes, so a host never sees a parameter list change under it.

The plugin's own `state_version` doesn't change with the program. Keeping the source in the saved state, so a project carries its program, would need a parameter list per instance, which the adapters don't support yet; it isn't done.

## A program that doesn't compile

The plugin still loads, with no parameters, and passes sound through unchanged. Faust's message goes to standard error and to `FaustJit.error.txt` beside the `.dsp` (since hosts rarely show a plugin's standard error), which is deleted the next time it compiles. For example:

```
.../FaustJit.dsp didn't compile:
FaustJit:2 : ERROR : undefined symbol : oops
```

## Where `FaustJit.dsp` is looked for

Beside the library file, then for a library inside a bundle (`FaustJit.vst3/Contents/x86_64-linux/FaustJit.so`, `FaustJit.clap/Contents/MacOS/FaustJit`) in the bundle's `Contents/Resources/` and beside the bundle. The library finds its own path with `dladdr`, or `GetModuleHandleExW` and `GetModuleFileNameW` on Windows. Imports are looked for in the `.dsp`'s folder, then in Faust's standard library, which is built into the archive. Each format's copy looks beside itself, so with CLAP and VST3 installed in their own folders, each needs its own `FaustJit.dsp`.

## Size

libfaust brings all of LLVM, and nearly all of it is kept however little is called (see bindings/faust's README). The build links with `--gc-sections` everywhere, and on Linux strips symbols (`-s`) and hides the archive's symbols from the library's exports (`--exclude-libs,ALL`), so only the nine plugin entry points are exported and a host with another LLVM loaded can't have its symbols bound in place of this one's.

| Platform | One format's copy | Measured |
|---|---|---|
| linux-x64 | 76.0 MiB (77,752 KiB; 78,470,840 bytes here) | CI run 47648576748, and here |
| linux-arm64 | 68.6 MiB (70,224 KiB) | CI run 47648576748 |
| macos-arm64 | 76.2 MiB (78,044 KiB) | CI run 47648576748 |
| macos-x64 | 81.1 MiB (83,012 KiB) | CI run 47648576748 |
| windows-x64 | 58.3 MiB (61,170,688 bytes) | CI run 47649464027 |

The Unix CI figures are `du -sk` of each `.clap` (a bundle on macOS); the `.vst3`, VST 2 and `.component` builds are within a few KiB of them.

Every format is a copy of the same library: CLAP, VST3 and VST 2 side by side are three copies. Compare 1.0 MB for the ahead-of-time lowpass (`Lowpass.clap`, 1,036,640 bytes on linux-x64, nearly all of it the framework and its editor).

## License: read this before giving a build to anyone

The source here is MIT, like the repository; so is [FaustJit.dsp](FaustJit.dsp), written for this example, which uses only `maths.lib` (`ma.SR`, `ma.PI`, `ma.tanh`) from Faust's libraries, under the LGPL with Faust's exception for compiled code. The test programs in `tests/` are MIT too.

A built plugin is a different matter. It contains, statically linked:

- **libfaust, LGPL-2.1-or-later** ([its text](../../../../bindings/faust/vendor/LICENSE-faust.txt)). If you distribute the plugin, LGPL 2.1 section 6 applies: you must give recipients libfaust's license and copyright notices, the source of the libfaust you used (Faust 2.95.5, with the one change bindings/faust makes, in its README) or a written offer of it, and a way to relink the plugin against a modified libfaust, which for a static link means providing the plugin's own object files (or its source, which is in this repository) and the means to link them again (here: Jacket and the build script). You may not forbid reverse engineering for debugging such changes.
- **LLVM**, Apache-2.0 with LLVM Exceptions: keep its notice.
- **libstdc++** on Linux (GPL with the GCC Runtime Library Exception, which permits this); the system libc++ on macOS and the MSVC runtime on Windows, which aren't included.
- **Faust's 51 library files** (`stdfaust.lib` and the rest), embedded as data, each under its own terms: LGPL with Faust's exception, STK-4.3, MIT and others, and for some functions GPL or AGPL, [listed here](../../../../bindings/faust/README.md#license). Distributing the plugin distributes them, so keep their notices (`faust_embedded_library` gives each file's text).

That's why this is an example and not a plugin we ship: **we don't share a built copy of it for now**, and building it is the user's act. This folder holds source only, under MIT, and lives under `libs/audio-plugin/examples/` with the others for that reason. libfaust's own archive is published separately, on this repository's releases, with upstream's source on the same release as `faust-<version>-source.tar.gz`; `bindings/faust/tools/fetch.jai` downloads the archive. This is a summary, not legal advice.

## How it was checked

`tests/faust_jit.jai`, through the test host, builds the plugin and makes a folder per test program in `.build/cases/`, each with copies of the plugin's CLAP, VST3 and VST 2 builds and the program as `FaustJit.dsp` beside them, so each copy compiles its own program as it loads. Independent values were worked out in Python:

- The built-in program's three parameters (ids 1 to 3 from `[id:n]`, names, ranges, defaults, text), and its one-pole tone filter against `|H| = (1 - p) / |1 - p e^-jw|`, p = exp(-2 pi fc / SR): 0.99927 and 0.94246 at 1 and 10 kHz with Tone at 20 kHz, 0.70761 and 0.24533 at 1 and 4 kHz with Tone at 1 kHz, within 2e-4, from a Hann-windowed DFT of a second of quiet sine (so tanh is linear).
- [tests/comb.dsp](tests/comb.dsp), y[n] = g (x[n] + x[n-d]) / 2, so |H(f)| = g |cos(pi f d / SR)|: its two parameters (ids FNV-1a of `/FaustJit/gain` and `/FaustJit/delay`, delay stepped and gain not), 0.92388, 0.70711 and 0.38268 at 6, 12 and 18 kHz; with d = 2 and gain -6.0206 dB, 0.35355 at 6 kHz and nothing at 12 kHz; a gain change at sample 100 of a block of DC landing exactly on sample 100 (1 before, 0.5 from it); the state equal to bytes written out by hand, and loading into another instance.
- [tests/comb_changed.dsp](tests/comb_changed.dsp), the same with `delay` removed and `mix` added, loading comb's state: gain restored, delay skipped, mix back to its default, and the sound as that says.
- [tests/mono.dsp](tests/mono.dsp), `process = *(0.25)`: no parameters, each channel exactly a quarter of its own input.
- [tests/broken.dsp](tests/broken.dsp), `process = oops;`: the plugin loads with no parameters, `FaustJit.error.txt` names `oops`, and both channels pass through bit for bit.
- The comb's response at 12 kHz through the VST3 and VST 2 hosts, and on macOS the built-in program at 10 kHz through the AU host.

[tests/runtime_params.jai](../../tests/runtime_params.jai), in the framework's own tests, checks the core addition: bad entries left out, the rest joined after the fields, defaults set at creation, a request and a split block reaching them, and the state bytes.

CI ([.github/workflows/audio-plugin-faust-jit.yml](../../../../.github/workflows/audio-plugin-faust-jit.yml)) also runs, through [tools/validate.jai](tools/validate.jai): clap-validator on `FaustJit.clap` and on the broken case (less `param-conversions`, which in clap-validator 0.4.1 divides by zero for a plugin with no parameters: `4000usize.div_ceil(param_info.len())` in `tests/plugin_instance/params.rs`, a bug of the validator's that later versions avoid by skipping the test); pluginval at strictness 10 with its GUI tests on the VST3, VST 2 (not on linux-arm64, which has only a source-built pluginval) and AU builds; Steinberg's validator on the VST3; and `auval -v aufx 9z6c Jail`.

**In CI run 47649464027, on all five platforms** (linux-x64, linux-arm64, macos-arm64, macos-x64, windows-x64): the example's tests and the framework's (23 passed, 2 skipped) passed; clap-validator failed none of its tests on `FaustJit.clap` (33 passed and 11 skipped; 32 and 12 on Windows, which skips `scan-rtld-now`) or on the broken case; pluginval at strictness 10 with its GUI tests passed the VST3 build everywhere, the VST 2 build everywhere but linux-arm64, and the `.component` on both Macs; Steinberg's validator passed 47 of 47 tests on all five; and `auval -v aufx 9z6c Jail` printed AU VALIDATION SUCCEEDED on both Macs. The run before it (47648576748) passed the same on the four others; Windows failed to compile there for a missing declaration, fixed since.

Locally on linux-x64 (Jacket 0.44.0, and the tests also on the source checkout): the tests passed; clap-validator passed `FaustJit.clap` (33 passed, 11 skipped, no warnings) and the broken case (30 passed, 13 skipped); pluginval at strictness 10 with GUI tests passed the VST3 and VST 2 builds under Xvfb.

## Testing in a DAW

Not done by us: we haven't loaded this plugin in any DAW.

1. Build it as above, on the platform you'll test.
2. Install one format, as in [Testing in a DAW](../../README.md#testing-in-a-daw) with FaustJit in place of Gain: `FaustJit.clap` to the CLAP folder, the `FaustJit.vst3` folder to the VST3 folder, or on macOS `FaustJit.component` to `~/Library/Audio/Plug-Ins/Components` (then `killall -9 AudioComponentRegistrar`; `auval -v aufx 9z6c Jail` should pass).
3. Add "Jai Faust JIT" from "jai-libs" to an audio track. Check: it shows Drive, Level and Tone, in its editor and the host's generic controls; Tone at 1000 Hz darkens the sound; Drive at 24 dB distorts it; automation and a saved project behave as for the gain example. The host's scan takes a few tens of milliseconds longer than for other plugins, since it compiles.
4. Your own program: copy `FaustJit.dsp` beside the installed plugin (beside `FaustJit.clap`, `FaustJit.vst3` or `FaustJit.component`, in the same folder; not inside a macOS bundle, whose signature it would break), change it, e.g. add `wet = hslider("Wet", 1, 0, 1, 0.01);`, and make the host load the plugin again (restart it, or REAPER's "Clear cache/re-scan" then re-add). The new control should appear as a parameter.
5. Change the program in a project that uses the plugin, keeping one control's label, removing another: reopen the project. The kept control should keep its value and automation; the removed one's automation is lost or shown as missing.
6. Break the program (`process = oops;`), reload: the plugin should load, pass sound through, have no parameters, and `FaustJit.error.txt` beside the `.dsp` should hold Faust's message.
7. Load two instances, and the CLAP and VST3 builds in one project, to check one LLVM doesn't disturb another.

Report the host, its version, the platform, and what happened.
