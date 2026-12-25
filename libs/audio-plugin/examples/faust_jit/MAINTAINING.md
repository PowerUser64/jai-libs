# Maintaining Faust JIT

For people who change this plugin, or want to know how it works and was checked. To use it, see [README.md](README.md).

| Command, from this folder | What it does |
|---|---|
| `jaic ../../../../build_new.jai - test audio-plugin in=faust_jit` | Builds the plugin and runs the tests on it. The folder is a project of its own, so audio-plugin's tests don't need Faust |
| `jaic tools/validate.jai -interp` | Runs clap-validator (at commit 1ca4c22f), pluginval at strictness 10 with its GUI tests, Steinberg's validator, and `auval -v aufx 9z6c Jail` on macOS |

## How it fits into audio-plugin

Parameters are usually `@Param` fields, known when the plugin is built. A Faust program's controls are known only when it's compiled. So a plugin can have this inside its struct:

```jai,ignore
runtime_params :: () -> [] Param_Info;
```

- **When:** `make_plugin_class` calls it once for each loaded library, in a main-thread context of its own, before there's an instance. Its parameters come after the `@Param` ones (`join_runtime_params` in `params.jai`).
- **What it gives:** each is described as a `@Param` note would be, and names a place in the struct by `offset`, here in `values: [64] float32`. So the core handles it as a field: between threads, at its exact sample, in saved state, in every format and in the generic editor.
- **Bad entries** are left out with a message on standard error: no name, an empty range, a default outside it, a place outside the struct, or an ID that's taken.
- **It isn't about Faust:** a script, a model or a preset can use it too.
- **One list for each library,** not for each instance: the formats' adapters read one list, and hosts of Audio Units and VST3 don't expect it to change. Saving the program in a project would need a list for each instance.

`create_instance` sets every parameter's place to its default, and `Plugin_Build` has `link_args`, for this plugin.

**On the audio thread,** `process` writes the parameters into the program's controls and calls `compute`. Nothing there locks or allocates, and the allocator for that thread would stop the plugin if something did.

## Why the compiled program isn't kept between instances

libfaust keeps them in a global table. When the host unloads the library, the table's destructor deletes what's left after LLVM's own globals are gone, and crashes (`GDBJITRegistrationListener::notifyFreeingObject`, from `dsp_factory_table`'s destructor). That was seen in 7 of 15 runs of clap-validator, which unloads the plugin after each test. Compiled programs now live only as long as instances, and 10 runs since had no crash. While another instance is open, libfaust gives back the existing one.

## Size

The build links with `--gc-sections`. On Linux it also strips names (`-s`) and hides the archive's (`--exclude-libs,ALL`). Only the nine entry points are exported, so a host with another LLVM can't mix them up.

| Platform | One format |
|---|---:|
| linux-x64 | 76.0 MiB |
| linux-arm64 | 68.6 MiB |
| macos-arm64 | 76.2 MiB |
| macos-x64 | 81.1 MiB |
| windows-x64 | 58.3 MiB |

## How it was checked

`tests/faust_jit.jai` copies the built plugin beside each test program, so that each copy compiles its own as it loads. Expected values were worked out in Python.

| Program | What's checked |
|---|---|
| The built-in one | Its three parameters, and its tone filter at four frequencies against its formula, within 2e-4 |
| `comb.dsp` | Its parameters and their IDs, its response at 6, 12 and 18 kHz, a change of gain exactly at sample 100, the saved state byte for byte, and loading it into another instance |
| `comb_changed.dsp`, with one control removed and one added | Loading comb's state: gain is restored, the removed one skipped, and the new one at its default |
| `mono.dsp` | No parameters, and each channel exactly a quarter of its own input |
| `broken.dsp` | It loads without parameters, the error file names the mistake, and the sound passes through bit for bit |

Also through VST3 and the Audio Unit: one frequency each. `tests/runtime_params.jai`, in audio-plugin's own tests, checks `runtime_params`: bad entries, the order, defaults, changes inside a block, and the saved bytes.

**In CI,** on all five platforms: these tests, clap-validator on the plugin and on the broken case, pluginval on the VST3 build and on macOS the Audio Unit, Steinberg's validator (47 of 47), and `auval` on both Macs. The broken case has no parameters, so clap-validator skips `param-conversions` there. Its release 0.4.1 divided by zero in that test.
