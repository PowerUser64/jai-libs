# audio-plugin for Jai

Audio plugins in pure Jai. You write one struct, whose fields marked `@Param` are the plugin's parameters, and a `process` procedure; one line exports it, and a three-line build script makes a `.clap` a host can load. No C or C++ is compiled or linked into a plugin.

The core knows no plugin format. It's modelled on CLAP: a descriptor, parameters, audio ports, events at sample offsets, and saved state. A thin adapter per format turns that format's calls into calls on the core. CLAP is the only adapter so far; VST3, AU (v2) and VST2 are meant to follow without authors changing their code.

## Quick start

`gain.jai`:

```jai
#import "audio-plugin";

Gain :: struct {
    INFO :: Plugin_Info.{id = "org.example.gain", name = "Gain", vendor = "Example", features = .["utility"]};

    gain_db: float = 0; @Param(name=Gain,min=-60,max=24,unit=dB)

    process :: (using gain: *Gain, block: *Process_Block) {
        amplitude := db_to_amplitude(gain_db);
        for channel: 0..block.outputs.count - 1 {
            for i: 0..block.frames - 1  block.outputs[channel][i] = block.inputs[channel][i] * amplitude;
        }
    }
}

#insert #run export_plugin(Gain, .{formats = .[.CLAP]});
```

`build.jai`, beside it:

```jai
#import "audio-plugin/build";
#run build_plugin(.{source = "gain.jai", name = "Gain"});
```

```sh
jaic build.jai -import_dir path/to/jai-libs/libs      # writes Gain.clap
```

`Gain.clap` is the shared library, renamed, on Linux and Windows, and a bundle folder with an `Info.plist` on macOS. The full example is [examples/gain](examples/gain/gain.jai). From this folder:

```sh
jaic examples/gain/build.jai -import_dir ..
jacket test
```

## Getting it into a project

`libs/audio-plugin` needs `bindings/clap` beside it, in the same jai-libs layout: `build_plugin` adds both `libs/` and `bindings/` to the plugin's import path itself. So:

1. Clone jai-libs and point your build script at it: `jaic build.jai -import_dir path/to/jai-libs/libs`.
2. Or copy `libs/audio-plugin/` and `bindings/clap/` into one folder and pass that folder, plus `import_dirs` in `Plugin_Build` if you move them apart.

## What you need

Jacket 0.44.0 and the platform's linker: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio Build Tools on Windows. A plugin needs only libc and libm at run time on Linux (checked with `ldd`), and the C runtime on Windows.

## Writing a plugin

Inside the struct:

| | |
|---|---|
| `INFO :: Plugin_Info.{...}` | Required. `id` (unique, reverse-domain), `name`, `vendor`; optionally `version`, `description`, `url`, `manual_url`, `support_url`, `kind` (`.EFFECT`, `.INSTRUMENT`, `.NOTE_EFFECT`, `.ANALYZER`), `features` (more of CLAP's feature words), `audio_inputs`/`audio_outputs` (channels of the main ports, default 2 and 2), `note_input`, `note_output`, `state_version` |
| `process :: (p: *T, block: *Process_Block)` | Required. On the audio thread. `block.inputs` and `block.outputs` are `[] [] float`, one slice per channel, `block.frames` long; they may be the same memory |
| `event :: (p: *T, e: *Event)` | Optional. On the audio thread, at the event's sample: notes, note expressions, MIDI, and parameter changes after the field has its new value |
| `activate :: (p: *T, sample_rate: float64, max_frames: int)`, `deactivate :: (p: *T)` | Optional. On the main thread. Allocate here |
| `reset :: (p: *T)` | Optional. On the audio thread: clear voices and delay lines |

Fields with a `@Param` note are parameters. A float is continuous; an integer, bool or enum is stepped, and an enum shows its values by name. The field's initializer is the default. The note takes comma-separated items with no spaces: `name=Output_Gain` (an underscore is a space; the default is the field name in title case), `min=`, `max=` (required for integers; 0 and 1 for floats), `unit=dB`, `digits=2`, `id=7`, and the words `hidden`, `readonly`, `bypass` and `no_automation`. A bad note stops the build with a message naming the field.

**Sample-accurate events.** `process` is called once for each stretch between events, so a parameter change or note lands on its own sample: `block.offset` says where the stretch starts in the host's block. `send_event(block, event, time)` sends a note or MIDI event back to the host.

**Parameter ids** default to the FNV-1a hash of the field's name, so renaming a field changes its id, which breaks saved automation and states. Give `id=` to rename safely.

**State** is the parameters' values, by id, in the layout described at the top of [state.jai](state.jai): `"JAPS"`, a format number, the plugin's `state_version`, a count, then an id and a float64 per parameter, all little-endian. A later version of a plugin can add, remove or reorder parameters and still load an earlier state; a state from a higher `state_version` is refused. Fields without `@Param` aren't saved.

**Threads.** The adapter gives each host call a context of its own, with its own temporary storage. On the audio thread, `context.allocator` is an allocator that stops the plugin, printing what allocated, if `process` or `event` allocates, resizes or frees. Set `audio_allocation_policy` to `.REPORT` (print once, carry on), `.COUNT` or `.ALLOW` to change that; `.STOP` is the default so it's found while developing. Parameter values cross between threads as atomic 64-bit stores, so neither thread sees a torn value, and a value the main thread sets (a loaded state) reaches the struct at the start of the audio thread's next block.

**Limits now:** one plugin per library; one main audio port in and out, 32-bit floats, up to 32 channels; no GUI, latency, tail, transport, presets, note names, voice info or parameter modulation yet. `export_plugin` must be in the program's main file or a file it `#load`s, not in an imported module (see Jacket limits below).

## The adapter interface

Everything an adapter uses is in [instance.jai](instance.jai), [params.jai](params.jai), [events.jai](events.jai) and [state.jai](state.jai); an adapter never sees the author's type.

- `Plugin_Class`: what `make_plugin_class(T)` builds from the author's struct at compile time: `info: Plugin_Info`, `params: [] Param_Info` (id, name, unit, range, default, flags, kind, digits, enum names), and the author's procedures erased to `*void` (`create`, `destroy`, `process`, and the optional `handle_event`, `activate`, `deactivate`, `reset`, null when absent).
- `Plugin_Instance`: one instance. On the main thread: `create_instance(class)`, `destroy_instance`, `activate(instance, sample_rate, max_frames)`, `deactivate`, `request_param(instance, index, value)`, `save_state(instance, *bytes)`, `load_state(instance, bytes) -> error`. On any thread: `param_value(instance, index)`. Conversions: `param_to_text`, `text_to_param`, `clamp_param`, `find_param(params, id)`.
- One host block on the audio thread: `runner := begin_block(instance, frames, inputs, outputs, *output, steady_time)`, then for each event in time order `advance(*runner, time)` and `deliver(*runner, *event)`, then `finish_block(*runner)`. Channels are `[] *float`; a null or missing one reads as silence or writes to scratch. `deliver_event(instance, *event)` applies an event outside a block (CLAP's `flush`). Output events go through an `Event_Output` the adapter fills: `{data, push}`.
- Contexts: wrap each host call in `with_main_context(#code {...})` or `with_audio_context(instance, #code {...})`.
- Exporting: `export_plugin` writes `__AUDIO_PLUGIN_TYPE :: T;` and `#load`s `export_class.jai` and one `<format>/export_<format>.jai` per format. That file declares the format's exported entry procedures with `#program_export`, calling into the adapter module, and any data symbols with `exported_data_asm` (below). The adapter module itself (`audio-plugin/clap`) holds the format's structs and callbacks.

A new format needs: a `Plugin_Format` member, a case in `export_plugin`, `<format>/export_<format>.jai`, the adapter module, and packaging in `build_plugin`.

## What the other formats will need

Read from their SDKs' headers and the code here, not yet built or run:

- **VST3** (from steinbergmedia/vst3_c_api): one exported procedure, `GetPluginFactory`, plus `InitDll`/`ExitDll` on Windows, `ModuleEntry`/`ModuleExit` on Linux and `bundleEntry`/`bundleExit` on macOS, all functions, so no data symbol. COM-style objects with vtables, reference counting and `queryInterface` by 16-byte ids, for the component, edit controller, audio processor and streams; a 16-byte class id per plugin, which can be derived from `INFO.id` by hashing or given as a new `Plugin_Info` field with a default. Parameters are normalised 0 to 1 with per-block point queues (`IParamValueQueue`), which map onto `advance`/`deliver`; the controller and processor are separate objects, which the atomic values already allow. A `.vst3` bundle folder on every platform (`Contents/x86_64-linux/`, `Contents/x86_64-win/`, `Contents/MacOS/`), and `moduleinfo.json`. Validate with pluginval.
- **AU v2** (macOS system frameworks): exported factory function named in the bundle's `Info.plist` `AudioComponents` entry, with four-character type, subtype and manufacturer codes (new `Plugin_Info` fields with defaults); a `.component` bundle with `-bundle` linking is usual, though a dynamic library may do; `AudioUnitGetProperty`/`SetProperty`/`Render` callbacks with Core Audio's types bound from the system headers, parameters as `AudioUnitParameterValue` with ramps, and state as a property list (this layout's bytes can go in as data). Validate with `auval`.
- **VST2** (from Xaymar's clean-room vst2sdk): one exported function, `VSTPluginMain` (and `main` on macOS), returning an `AEffect` struct the plugin owns, whose `dispatcher` handles opcodes; parameters are 0 to 1 floats with no sample offsets, so events land at block starts unless MIDI's `deltaFrames` are used; state as a chunk (`effGetChunk`), which can be this layout. A plain shared library, `.dll`/`.so`, or a `.vst` bundle on macOS.

All three take this core as it is; the format-specific parts are their entry points, packaging, and normalising parameter values, which `Param_Info` has the range for.

## Jacket limits met, and how they're handled

Found in Jacket 0.44.0, both the release and the source checkout, with the evidence:

- **`#program_export` on a variable is accepted and ignored.** `#program_export "x" x: s32 = 5;` gives no exported symbol, and the variable is dropped or kept as a local, mangled symbol (`my_entry.g18`). In Jacket's source, `crates/jaic-syntax/src/parser/directive_stmt.rs` sets the export flag only on procedure literals (`mark_program_export`), and `crates/jaic/src/sema/decls.rs` always builds a variable's `ir::Global` with `export: None`. CLAP's `clap_entry` is a `const` struct, so it's written instead as module assembly (`@Module_Asm`), a pure-Jai feature: [exported_data.jai](exported_data.jai) emits a table of 32-bit words and pointers to `#program_export` procedures, with the object format's directives (ELF `.data.rel.ro` and `.type`, Mach-O `__DATA,__const` with a leading underscore, COFF `.rdata` with `/EXPORT:clap_entry,DATA` in `.drectve`). Module assembly needs the LLVM backend; Jacket falls back to it automatically for a program that has some.
- **`#program_export` procedures from an `#insert` or an imported module aren't exported**, unless something calls them: only declarations in the program's own files are roots. So `export_plugin` writes `#load` lines rather than the procedures themselves, and the loaded files hold the exports.
- **The default backend at `-O0` (Cranelift on x64 Linux) writes code the linker refuses in a shared library** (`relocation R_X86_64_PC32 ... can not be used when making a shared object; recompile with -fPIC`). `build_plugin` builds optimized, which uses LLVM; module assembly forces LLVM anyway.
- **On macOS a dynamic library is linked with `-shared`, which is `-dynamiclib`, not `-bundle`**, and the link line can't be changed to `-bundle`. CLAP's loaders use `dlopen` or `CFBundle`, both of which load a dynamic library inside a bundle.
- **`OS` in compile-time code is always the host's**, even with `-target` or a workspace's `os_target` set, so cross-compiling a plugin would emit the wrong assembly. Build each platform on that platform, as CI does.

## How it was checked

`jacket test` here runs:

- `tests/core.jai`, in-process with no adapter: parameters from notes (names, ranges, defaults, kinds, flags, enum names, ids), clamping, rounding and text both ways, reading and writing fields of every kind, state bytes against a layout written out by hand (ids are FNV-1a of the field names and the doubles are `struct.pack('<d')`, both from Python), loading older, partial, truncated, newer and foreign states, a block split at three events with each stretch's offset, length and parameter value checked, main-thread requests reaching the audio thread, and the audio allocator counting an allocation and a free.
- `tests/clap.jai`, through the test host in `host/`, on `Gain.clap` and `tests/probe/Probe.clap`, both built by the test: the descriptor and features, the parameter's id, name, range, default and flags, -6.0206 dB halving a ramp within 1e-6 (10^(-6.0206/20) = 0.49999999501), automation points at samples 100 and 300 landing exactly there, in place, text conversions ("-6.02 dB"), state bytes equal to the documented ones, a round trip through streams that move one or three bytes at a time, bad states refused with nothing changed, the probe's five parameters of every kind, notes, MIDI and a parameter change landing on their samples, a NOTE_END sent back at the note off's sample, and a separate program that loads the probe, makes it allocate in `process`, and is stopped with the message on stderr.
- `tests/shared_library/`, run in CI: a minimal Jai shared library exporting a procedure and a data symbol, loaded with `dlopen`/`LoadLibraryW`, both read and the values checked.

clap-validator 0.4.1 (commit `152b982`) runs in CI on both plugins: the release build on four platforms, and on linux-arm64 the same commit built with cargo. In CI run 47630525896, on all five platforms, neither plugin failed any of the 44 tests:

| | Gain.clap: passed, warnings, skipped | Probe.clap: passed, warnings, skipped |
|---|---|---|
| linux-x64 | 32, 1, 11 | 36, 0, 8 |
| linux-arm64 | 33, 0, 11 | 36, 0, 8 |
| macos-arm64 | 33, 0, 11 | 36, 0, 8 |
| macos-x64 | 33, 0, 11 | 35, 1, 8 |
| windows-x64 | 31, 1, 12 | 34, 1, 9 |

Every warning is `process-audio-denormals`: on x64 the plugin took 1.8 to 3.3 times as long on denormal input, because nothing sets the CPU's flush-to-zero mode yet. Doing that needs `#asm` on x64 and something else on arm64, where Jacket has no `#asm`; it's not done. Gain.clap's skips are for what it doesn't offer: `preset-discovery-crawl`, `-descriptor-consistency` and `-load` (no preset discovery), `process-audio-double-out-of-place` and `-in-place` (no 64-bit audio), `process-note-out-of-place-basic`, `-inconsistent` and `-wildcard` (an effect takes no notes), and `layout-audio-ports-activation`, `layout-audio-ports-config` and `layout-configurable-audio-ports` (those extensions aren't offered). Windows skips `scan-rtld-now` too, which is for Unix only.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran here: tests, gain example, clap-validator, on Jacket 0.44.0; tests also on the source checkout. And in CI |
| linux-arm64, macos-arm64, macos-x64, windows-x64 | Ran in CI (run 47630525896): the shared-library check, the gain build, all tests including the test host, clap-validator on both plugins |

On macOS, the `.clap` bundle's executable is a dynamic library, not an `MH_BUNDLE`, and isn't code-signed beyond the linker's own ad-hoc signature on arm64. clap-validator loads it.

## Testing in a DAW

Not done by us: we haven't loaded these plugins in any DAW. To try one:

1. Build it: `jaic examples/gain/build.jai -import_dir ..` from this folder, on the platform you'll test.
2. Copy `examples/gain/Gain.clap` (a folder on macOS) to the CLAP folder: `~/.clap` on Linux, `~/Library/Audio/Plug-Ins/CLAP` on macOS, `C:\Program Files\Common Files\CLAP` on Windows.
3. In a CLAP host (Bitwig Studio, REAPER, FL Studio 2024 or later, Studio One 6.5 or later), rescan plugins and add "Jai Gain" from "jai-libs" to an audio track.
4. Check: the level drops by 6 dB at Gain -6.02; automating Gain moves the level smoothly and at the right place; saving and reopening the project restores the value; the host's plugin scanner reports no errors.

Report what host, version and platform you used, and what happened.

## License

MIT, like the rest of the repository. CLAP itself is MIT (see [bindings/clap](../../bindings/clap/README.md)). clap-validator, which CI downloads to run beside the plugins and never links, is MIT too.
