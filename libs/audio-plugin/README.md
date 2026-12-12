# audio-plugin for Jai

Audio plugins in pure Jai. You write one struct, whose fields marked `@Param` are the plugin's parameters, and a `process` procedure; one line exports it, and a three-line build script makes a `.clap`, and VST3, LV2 and Audio Unit plugins if asked, that a host can load. No C or C++ is compiled or linked into a plugin.

The core knows no plugin format. It's modelled on CLAP: a descriptor, parameters, audio ports, events at sample offsets, and saved state. A thin adapter per format turns that format's calls into calls on the core. CLAP, VST3, LV2 and Audio Units (v2, macOS) have adapters.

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

#insert #run export_plugin(Gain, .{formats = .[.CLAP, .VST3]});
```

`build.jai`, beside it:

```jai
#import "audio-plugin/build";
#run build_plugin(.{source = "gain.jai", name = "Gain"});
```

```sh
jaic build.jai -import_dir path/to/jai-libs/libs      # writes Gain.clap and Gain.vst3
```

`Gain.clap` is the shared library, renamed, on Linux and Windows, and a bundle folder with an `Info.plist` on macOS. `Gain.vst3` is a bundle folder on every platform (see [VST3](#vst3)). Both come from the one library, which exports both formats' entry points. The full example is [examples/gain](examples/gain/gain.jai). From this folder:

```sh
jaic examples/gain/build.jai -import_dir ..
jacket test
```

## Getting it into a project

`libs/audio-plugin` needs `libs/dsp`, `libs/font`, `bindings/clap`, `bindings/vst3`, `bindings/lv2` and `bindings/audio-unit` beside it, and `bindings/miniaudio` with its archive for a standalone build, in the same jai-libs layout: `build_plugin` adds both `libs/` and `bindings/` to the plugin's import path itself. So:

1. Clone jai-libs and point your build script at it: `jaic build.jai -import_dir path/to/jai-libs/libs`.
2. Or copy `libs/audio-plugin/`, `libs/dsp/` (its decibel helpers and floating-point mode come from there), `libs/font/` (the editors' text), `bindings/clap/`, `bindings/vst3/`, `bindings/lv2/`, `bindings/audio-unit/` and, for a standalone build, `bindings/miniaudio/` into one folder and pass that folder, plus `import_dirs` in `Plugin_Build` if you move them apart. `Plugin_Build.link_args` passes more linker arguments, as `-link_arg` takes them.

## What you need

Jacket 0.45.0 (for the official Jai compiler, see [below](#the-official-jai-compiler)) and the platform's linker: `cc` on Linux, Xcode Command Line Tools on macOS, Visual Studio Build Tools on Windows. A plugin needs only libc and libm at run time on Linux (checked with `ldd`), and the C runtime on Windows.

## Writing a plugin

Inside the struct:

| | |
|---|---|
| `INFO :: Plugin_Info.{...}` | Required. `id` (unique, reverse-domain), `name`, `vendor`; optionally `version`, `description`, `url`, `manual_url`, `support_url`, `kind` (`.EFFECT`, `.INSTRUMENT`, `.NOTE_EFFECT`, `.ANALYZER`), `features` (more of CLAP's feature words), `audio_inputs`/`audio_outputs` (channels of the main ports, default 2 and 2), `sidechain_inputs` (see [Sidechain](#sidechain)), `note_input`, `note_output`, `midi_controllers` (see [VST3](#vst3)), `state_version` |
| `process :: (p: *T, block: *Process_Block)` | Required. On the audio thread. `block.inputs` and `block.outputs` are `[] [] float`, one slice per channel, `block.frames` long; they may be the same memory |
| `event :: (p: *T, e: *Plugin_Event)` or `(p: *T, e: *Plugin_Event, block: *Process_Block)` | Optional. On the audio thread, at the event's sample: notes, note expressions, MIDI, and parameter changes after the field has its new value, whoever made them: the host, the editor or a loaded state (those two at the start of the next block). So a plugin can work out its coefficients here. With the third parameter, the hook can `send_event(block, ...)` straight away, at the event's own sample, which is what a MIDI effect wants |
| `activate :: (p: *T, sample_rate: float64, max_frames: int)`, `deactivate :: (p: *T)` | Optional. On the main thread. Allocate here |
| `setup :: (p: *T)`, `teardown :: (p: *T)` | Optional. On the main thread, when the instance is made and destroyed: for what lasts across activations, such as a worker thread or a loaded sample. A host may load a state before it ever activates |
| `reset :: (p: *T)` | Optional. On the audio thread: clear voices and delay lines |
| `save_state :: (p: *T, out: *[..] u8)`, `load_state :: (p: *T, bytes: [] u8, version: u32) -> error: string`, `migrate_state :: (version: u32, saved: *Plugin_Saved_State)` | Optional. On the main thread: what a state holds besides parameters, and bringing an older one up to date. See [State](#state-beyond-parameters) |
| `latency :: (p: *T, sample_rate: float64) -> int` | Optional. On the main thread: how many samples the output lags the input, for hosts to compensate. See [Latency](#latency) |
| `PRESETS :: Plugin_Preset(T).[.{"Warm", .{cutoff = 800}}, ...]` | Optional. Factory presets, listed for the host and in the generic editor. See [Presets](#presets) |
| `runtime_params :: () -> [] Param_Info` | Optional. Parameters known only at run time, such as a program's controls loaded from a file, after the `@Param` ones. Called once per loaded library on the main thread, before any instance; each names a place in the struct by `offset`, which the core treats as a field. Bad entries are left out with a message. See `join_runtime_params` in [params.jai](params.jai) and [examples/faust_jit](examples/faust_jit/README.md) |

**Upgrading: floats can be modulated.** CLAP hosts offer modulation for every float parameter of a plugin that's built anew, with no change to its source. A field that's read outside of `process` and `event` can then have a host's offset in it: see [Modulation](#modulation), or turn it off with `@Param(no_modulation)`.

**Upgrading: events were renamed.** `Event`, `Event_Kind` and `Note` are now `Plugin_Event`, `Plugin_Event_Kind` and `Plugin_Note`, so a plugin's `event :: (p: *T, e: *Event)` stops compiling until it says `*Plugin_Event`. The old names clashed with the stdlib: `Input` exports an `Event`, and `Extensions/Http` an `Event` and an `Event_Kind`, so with both imported, which one a plain name meant depended on import order. `Note` was as generic, so it took the prefix too. The fields and enum members are unchanged.

Fields with a `@Param` note are parameters. A float is continuous; an integer, bool or enum is stepped, and an enum shows its values by name. The field's initializer is the default. The note takes comma-separated items with no spaces: `name=Output_Gain` (an underscore is a space; the default is the field name in title case), `min=`, `max=` (required for integers; 0 and 1 for floats), `unit=dB`, `digits=2`, `id=7`, `group=Filter`, and the words `hidden`, `readonly`, `bypass`, `no_automation`, `no_modulation` and `per_voice` (see [Modulation](#modulation) for the last two). A `float` field's `min` and `max` are taken as the floats it can hold (`min=0.7` is 0.6999999881), and that is the range every format advertises, so a default or preset at either end is in range and a host reads it back within the range, at exactly 0 or 1 normalized. An end or default no float can hold (`max=1e39`, infinite as a float) stops the build, and leaves a run-time parameter out. A bad note stops the build with a message naming the field.

**Groups and arrays.** A field that's a struct with `@Param` fields, or a fixed array of one, takes `@Param_Group`, or `@Param_Group(name=Band)`: `bands: [8] Band; @Param_Group(name=Band)` is an 8-band equalizer's parameters, written once. In the array, `gain` of `bands[2]` has the name "Band 3 Gain", the group "Band 3", and the field name `bands_2_gain`, which is what `knob` takes, what its id hashes and its LV2 symbol, so a band's parameters stay put as long as the array and field names do. A struct field with `@Param` fields inside and no `@Param_Group` stops the build, rather than leaving them out. `group=` on a single parameter does the same for one. Where it shows: CLAP's `module` path, which hosts draw as folders, and headings in the generic editor. VST3's units, LV2's port groups and AU's clumps aren't written yet, which is why the name carries the group.

**Meters.** A `readonly` parameter is one the plugin writes in `process`: `reduction_db: float; @Param(readonly,min=0,max=60,unit=dB)`. It's published after each block, clamped to its range (a NaN shows its default), and the editor redraws when it changes, so a widget or `ui.host.value` shows it. VST3 hosts see it through `getParamNormalized` and LV2 hosts as a control output. **CLAP hosts don't see it at all: it's left out of CLAP's parameter list.** CLAP's `get_value` must give the current value at any time, and clap-validator's param-set tests (0.4.1) fail any listed value that moves with nobody asking, so a meter can't be listed honestly. Not automatable, and not in a state. For anything larger than a number (a waveform, a spectrum) use `Spsc_Ring` or `Seqlock` from [libs/realtime](../realtime/README.md) and `request_redraw`; see [Controls of a plugin's own](#controls-of-a-plugins-own).

**Parameter scales.** `scale=` says how the 0 to 1 of a host's automation lane, a generic editor and the plugin's own knobs maps onto a float parameter's range, so a frequency can feel even across its octaves:

| Note | Value at normalized n | Half way | Needs |
|---|---|---|---|
| (none) or `scale=linear` | min + n (max - min) | the arithmetic mean | |
| `scale=log` | min (max / min)^n | sqrt(min max): 632.46 Hz for 20 to 20000 Hz | min above 0 |
| `centre=1000` (or `scale=skew,centre=1000`; `center=` too) | min + (max - min) n^k, k set so half way is the centre | exactly the centre | min < centre < max |
| `scale=exp` | n = (e^v - e^min) / (e^max - e^min), Faust's `[scale:exp]` | finer near max | |

For example `cutoff: float = 1000; @Param(min=20,max=20000,unit=Hz,scale=log)`. A scale other than linear on an integer, bool or enum, `scale=log` with min 0 or below, `scale=skew` without a centre, a centre outside the range, or `centre=` with another scale stops the build with a message naming the field; a run-time parameter (`runtime_params`, which has the same `scale` and `centre` fields) with one is left out, with the reason. `param_to_normalized` and `param_from_normalized` in [params.jai](params.jai) are the one mapping every format and the GUI use: exact inverses to rounding, increasing, min and max exactly at 0 and 1, and without a context, so they run on the audio thread. A stepped parameter takes equal shares of 0 to 1, one per value, as the VST3 SDK does (with s steps, min + k for n in [k/(s+1), (k+1)/(s+1))), and k steps up is at k/s.

What each format does with it:

- **VST3**: normalized values go through the curve, both ways: `ParameterInfo.defaultNormalizedValue`, `getParamNormalized`/`setParamNormalized`, `normalizedParamToPlain`/`plainParamToNormalized`, `getParamStringByValue`/`getParamValueByString` and the audio thread's parameter queues. So host automation lanes, generic editors and controller mappings are logarithmic for a log parameter. Continuous parameters keep `stepCount` 0.
- **CLAP**: parameters are plain values (min, max, default and every event), so nothing changes, and CLAP has no way to tell a host about a curve: `clap_param_info_flags` in `ext/params.h` (CLAP 1.2.11, in bindings/clap, and the same on CLAP's `main` and `next` branches) has only stepped, periodic, hidden, read-only, bypass, automatable, modulatable, requires-process and enum, and no draft extension under `ext/draft/` describes one (`mini-curve-display` draws a response curve for the host, not a knob mapping). A CLAP host's own lanes and generic sliders are linear in the plain value; the plugin's editor is logarithmic.
- **Audio Units**: values are plain too; a log parameter gets `kAudioUnitParameterFlag_DisplayLogarithmic` (1 << 22; bindings/audio-unit's layout tool hasn't yet checked this constant against the SDK on a Mac), which generic views use. Apple's square-root, squared, cubed, cube-root and exponential display flags aren't set: Apple's headers don't give their formulas, so none can be said to match a skew or Faust's exp.
- **LV2**: ports hold plain values too; a log parameter's port gets `lv2:portProperty pprops:logarithmic`, which hosts' generic sliders can use. LV2 has no property for a skew or Faust's exp, so those stay linear in a host's own controls, and the plugin's editor keeps the curve.
- **The GUI**: knobs and sliders point at, drag through and wheel through normalized values (a notch is 0.02 of the travel), so half a knob's travel on a 20 to 20000 Hz log parameter is 632.46 Hz.
- **State** keeps plain values, so adding or changing a scale changes no saved state: a project saved before loads to the same values.
- **Faust**: `[scale:log]` and `[scale:exp]` on a slider become the parameter's scale, both in examples/faust_jit (from libfaust's UI metadata; such a slider is continuous even with step 1, and one the core can't take, such as log with min 0, stays linear, with a message) and in tools/faust_aot (`Faust_Control.scale` in the generated `dsp.jai`, which the lowpass's and reverb's `#run` checks compare with their `@Param` notes). The metadata changes only the JSON string Faust embeds: the regenerated archives' code is identical, instruction for instruction, on all five platforms.

**Sample-accurate events.** `process` is called once for each stretch between events, so a parameter change or note lands on its own sample: `block.offset` says where the stretch starts in the host's block. `send_event(block, event, time)` sends a note or MIDI event back to the host. It costs little: on linux-x64, a stereo biquad and gain through CLAP took 8.1 us for a 512-sample block with no automation, 8.2 with a point every 64 samples, 9.3 with one every 16, and 58 with one on every sample, against the block's 10,667 us at 48 kHz. Smoothing fits this: `set_target` on a [dsp](../dsp/README.md) `Smoother` at the top of each `process`, then `tick` per sample, follows every change.

**A procedure in the struct hides one of the same name elsewhere.** Inside the struct, `process(*filter, input, output)` finds the plugin's own `process`, not dsp's, and the compiler says "too many arguments". Likewise `reset`. Import with a name (`Dsp :: #import "dsp"; Dsp.process(...)`), or call them from a procedure outside the struct, as examples/synth does. The lifetime hooks are `setup` and `teardown`, not `init` and `deinit`, so dsp's and realtime's `init` stay reachable. And `cast` binds looser than `<<`: write `(cast(int) e.midi[2]) << 7` for a pitch bend, or the byte is shifted first and lost.

**Transport.** `block.transport` says where the host's timeline is at the stretch's first sample: a `Plugin_Transport`: `known`, `playing`, `recording`, `looping`, `tempo`, `beats` (quarter notes from the song's start), `seconds`, `bar_start`, `loop_start`, `loop_end`, `numerator` and `denominator`, each with what `has_tempo`, `has_beats`, `has_seconds` and `has_time_signature` say the host gave. `beats` and `seconds` move with the stretches while playing, in the `event` hook's block as well, and `beat_at(block, i)` gives a sample's beat: a synced LFO or arpeggiator needs no more. `has_bar` and `has_loop` say whether `bar_start` and the loop's ends are known. CLAP gives it through `clap_process.transport`, with transport events within a block honoured from their own sample; VST3 through `ProcessContext`, whose parts the plugin asks for in `getProcessContextRequirements`. LV2 and Audio Units don't yet: `known` stays false there (LV2's needs an atom port on every plugin that wants it, and AU's the host callbacks).

### Modulation

A CLAP host can add an offset to a parameter while it plays, such as an LFO's, and leave the parameter's value alone. Every float can be modulated, unless it says `@Param(no_modulation)`, `no_automation` or `readonly`. Integers, bools and enums can't.

**For the whole plugin there's nothing to do.** In `process` and `event`, a parameter's field holds what should be heard: the value plus the offset, within the parameter's range, from the sample where it changed. An `event` hook gets a `PARAM` with it. The value itself stays: it's what a state saves, what the host reads back and what an editor sets, and `param_value(block.instance, index)` gives it. So:

- **A field read outside of `process` and `event`** can have the offset in it. In an editor, ask the widgets or `ui.host.value`. `modulated_value(ui, "gain_db")` is the value with the offset.
- **The offset is in the parameter's own unit**, whatever its `scale`. For a cutoff in Hz, an offset of 1000 is a lot at 200 Hz and little at 10,000. A cutoff in semitones, as in [the synth](#the-synth), moves by as much everywhere.
- **It isn't saved,** and it ends when the host deactivates the plugin. A reset leaves it, as it leaves the values. The `event` hook isn't told when it ends. So a plugin that works out coefficients in `event` has to do it in `activate` too, as it does for values that a host changes while the plugin isn't active.

**For one note:** a plugin that takes notes can mark a parameter `@Param(per_voice)`. Hosts may then send offsets for single notes, keys and channels, which the `event` hook gets as `PARAM_MOD` events. Keep a `Voice_Modulation` in each voice:

```jai,ignore
cutoff: float = 100; @Param(min=24,max=136,per_voice)

voice_count :: (s: *Synth) -> count: int, capacity: int { return s.voices, MAX_VOICES; }     // used now, and at most: hosts keep voices of their own by it

event :: (using s: *Synth, e: *Plugin_Event) {
    if e.kind == {
        case .NOTE_ON;   start_voice(s, e.note);        // with a new Voice_Modulation
        case .PARAM_MOD; for * v: voices if v.active && matches(v, e.note) set_voice_offset(*v.modulation, e);
        ...
    }
}
// In process:
key := voice_value(block, *v.modulation, "cutoff");
```

- **A voice's own offset takes the place of the one for all voices.** The host has already added that one to it, as CLAP's `events.h` says. `voice_value` does this, and keeps to the parameter's range.
- **It goes with its voice.** A note that starts, or takes another's voice, needs a new `Voice_Modulation`.
- **Send `NOTE_END` when a voice has ended,** and not for a note whose key has started again with the same note id: the host would end the new one's modulation.
- It's for notes that sound. An offset for a key or channel doesn't wait for a note that comes later.

[modulation.jai](modulation.jai) has the details. **In an editor,** a knob's pointer and text stay at the value, and an outer arc goes from there to the value with the offset. A slider has a line under it. An offset for one voice isn't shown.

**Other formats have no such offset.** VST3, LV2 and Audio Unit hosts send the changed value itself, as before. VST3's own way to change one note, note expression, isn't supported.

**What a real host sends hasn't been looked at yet.** This follows CLAP 1.2.11's headers, and was tested with the test host: the gain and the synth through CLAP, and the core by itself ([tests/modulation.jai](tests/modulation.jai)). No DAW has been tried.

### Sidechain

`sidechain_inputs = 2` in `INFO` gives the plugin a second audio input, for a compressor's key (up to 32 channels, and it needs a main input: a build without one, or with too many, stops with a message): `block.sidechain` is one slice per channel, `block.frames` long, silence while nothing's connected, and `block.sidechain_connected` says which:

```jai
key := ifx block.sidechain_connected then block.sidechain else block.inputs;
```

CLAP: a second input port, not marked main, named "Sidechain". VST3: a second audio bus of kind `kAux`, off by default, as hosts expect of a sidechain, turned on with `activateBus`, and `setBusArrangements` takes it with its own channel count. LV2: ports `sidechain_1`..., `lv2:isSideChain` and `lv2:connectionOptional`, after the audio outputs. Audio Units have none yet: it stays silent. More buses than this (a drum machine's outputs, multi-out) aren't there.

### State beyond parameters

A state holds the parameters; a plugin's own data, such as a sample's path or a drawn curve, goes in through two hooks:

```jai
save_state :: (using s: *Sampler, out: *[..] u8) { array_add(out, ..path); }
load_state :: (using s: *Sampler, bytes: [] u8, version: u32) -> error: string {
    if bytes.count > path.count return "the path is too long";
    ...
    return "";
}
```

Both run on the main thread, possibly while the audio thread runs, so what `load_state` changes must reach the audio thread through something safe: [libs/realtime](../realtime/README.md)'s queues, or an atomic pointer swap. `load_state` also runs for a state with no extra bytes, with `bytes` empty, so it can clear what it held. If it returns an error, the state is refused and the parameters don't change. The bytes are the plugin's own: put a version in them if their layout may change, or use the `version` passed, which is the state's `state_version`. The state layout is at the top of [state.jai](state.jai): format 2 adds the extra bytes after the values, and with `EDITOR_LIMITS` the editor's size after those; a plugin with neither still writes format 1. `readonly` parameters aren't in a state. A NaN or an infinity in a state costs only that parameter, which keeps its default, and the rest load. CLAP and VST3 load states up to 16 MB, so hold a path to a large sample rather than the sample.

**A later version of a plugin.** Values are saved by id, so added, removed and reordered parameters look after themselves. For a parameter whose meaning changed, raise `state_version` and add:

```jai
// Version 1 had `drive`, from 0 to 100; this one has `gain`, from 0 to 4.
migrate_state :: (version: u32, saved: *Plugin_Saved_State) {
    drive, found := saved_value(saved, "drive");
    if found set_saved_value(saved, "gain", drive / 25);
}
```

It's called only for a state from an earlier `state_version`, before the values go anywhere; `saved_value` reads what the state holds, including parameters this version no longer has (by field name, if its id was the default, or by id), and `set_saved_value` says what a parameter should be, clamped to its range afterwards. A state from a later version is refused.

**What hosts do with a preset** isn't the plugin's concern here: they save and restore these same bytes. Factory presets as the host's list (VST3 programs, CLAP's preset-load, AU's factory presets, LV2's pset) aren't there; a plugin can show its own in its editor, setting each parameter with `set_param`.

**Parameter ids** default to the FNV-1a hash of the field's name, so renaming a field changes its id, which breaks saved automation and states. Give `id=` to rename safely.

**State** is the parameters' values, by id, in the layout described at the top of [state.jai](state.jai): `"JAPS"`, a format number, the plugin's `state_version`, a count, then an id and a float64 per parameter, all little-endian. A later version of a plugin can add, remove or reorder parameters and still load an earlier state; a state from a higher `state_version` is refused. Fields without `@Param` aren't saved.

**Threads.** The adapter gives each host call a context of its own, with its own temporary storage. On the audio thread, `context.allocator` is an allocator that stops the plugin, printing what allocated, if `process` or `event` allocates, resizes or frees. Set `audio_allocation_policy` to `.REPORT` (print once, carry on), `.COUNT` or `.ALLOW` to change that; `.STOP` is the default so it's found while developing. Parameter values cross between threads as atomic 64-bit stores, so neither thread sees a torn value, and a value the main thread sets (a loaded state) reaches the struct at the start of the audio thread's next block.

**Denormals.** Each audio-thread block runs with the CPU flushing denormals to zero (MXCSR FTZ and DAZ on x64, FPCR FZ on arm64, set through LLVM intrinsics in [dsp's float_mode.jai](../dsp/float_mode.jai)), and the host's own mode is put back afterwards.

**Limits now:** one plugin per library; one main audio port in and out and an optional sidechain in, 32-bit floats, up to 32 channels, one channel layout per plugin; no note names yet. `export_plugin` must be in the program's main file or a file it `#load`s, not in an imported module (see Jacket limits below).

**Numbers from a host that aren't usable** stop before the plugin, in the same way in every format. A NaN for a parameter is no change: it keeps its value, and the `event` hook isn't called; an infinity is the range's end. Typed text follows: "nan" isn't a value, and "inf" is the range's end. A note's velocity is kept within 0 to 1, and is 0 if it's a NaN or infinite, so its note off isn't lost. A note expression is kept within the range [events.jai](events.jai) gives, and it or a mapped VST3 controller is dropped if it's a NaN or infinite. A beat, bar or loop that's a NaN or infinite, or a tempo outside 0 to 100,000 beats a minute, counts as not given (`has_tempo` and the others are false). A sample rate outside 1 Hz to 10 MHz is refused, and so is an editor scale that's a NaN or infinite. Audio isn't checked: what's in `inputs` is what the host sent.

**Latency.** A plugin whose output lags its input, such as a lookahead limiter or an FFT effect, says by how much with `latency :: (p: *T, sample_rate: float64) -> int`, in samples. The core asks it once per activation, after the author's `activate`, and reports that value until the next; a host that asks before activating gets the answer at the sample rate it has given. Without the procedure, a plugin reports 0, as before. Each format reports it: CLAP through the `latency` extension (offered only by plugins with the procedure); VST3 through `getLatencySamples`; an Audio Unit as `kAudioUnitProperty_Latency` in seconds, with the property's listeners told when the sample rate changes. 

**When it changes while active** (a lookahead, an FFT size, an oversampling factor), call `report_latency(block, samples)` from `process` or the `event` hook, and have `latency` return the same: if they disagree, the host is asked to restart for every report. Without a `latency` procedure, `report_latency` does nothing. CLAP asks the host to restart the plugin (`request_restart`, which is safe from any thread), and when it's activated again calls `host_latency.changed` and reports the new value. VST3 calls `restartComponent(kLatencyChanged)` on the main thread, which it needs, so from the next time the host or the editor calls in there: a pass of the editor, `setParamNormalized`, `setState` or the view's timer; a plugin automated with its editor closed in a host that does none of those waits until then. LV2's `latency` port shows it from the same `run`. An Audio Unit reports the new value at its next `Initialize`; it doesn't tell its listeners yet. [tests/latency](tests/latency/delay.jai) is a delay of floor(rate / 1000) samples that reports it, which [tests/latency.jai](tests/latency.jai) checks in the core and in every format: 48 at 48 kHz and 44 at 44.1 kHz, with an impulse coming out exactly that late; the gain example, with no procedure, still reports 0 and offers no CLAP extension. The pitch shifter in [ports/staffpad-timestretch/examples/plugin](../../ports/staffpad-timestretch/examples/plugin/README.md) uses it.

### Presets

`PRESETS`, inside the struct, lists factory presets, each a name and the struct's own fields as that preset has them:

```jai
Filter :: struct {
    INFO :: Plugin_Info.{id = "org.example.filter", name = "Filter", vendor = "Example"};

    cutoff: float = 1000;  @Param(min=20,max=20000,unit=Hz,scale=log)
    resonance: float = 0;  @Param(min=0,max=1)
    mode: Mode;            @Param
    bands: [2] Band;       @Param_Group(name=Band)

    PRESETS :: Plugin_Preset(Filter).[
        .{"Init", .{}},
        .{"Warm", .{cutoff = 800, mode = .LOW}},
        .{"Bright", .{cutoff = 9000, resonance = 0.6, bands = .[.{level = 0.25}, .{level = 1}]}},
    ];
    ...
}
```

**Checked at compile time.** A misspelled field or a value of the wrong type is the compiler's own error (`type Filter has no member cutof`), with an enum's values by name. The build also stops, naming the preset and the field, for a value outside its parameter's range (the message gives numbers to 9 significant digits), an empty or repeated name, two names that would give one LV2 URI (which the encoding below shouldn't allow), or a preset that sets a `readonly` parameter, the `bypass` parameter or a field that isn't a parameter.

**What a preset means.** A parameter it leaves out goes to its default, so a preset sounds the same whichever came before. A `readonly` parameter stays the plugin's to write, the `bypass` switch stays as the user left it, and a parameter known only at run time (`runtime_params`) goes to its default, as a preset can't name it. Only parameters: a preset sets nothing else, so what `save_state` holds, such as a loaded sample or a text note, stays as it was when a preset loads, and a preset can't ask for it to change. A plugin whose sounds need that isn't served by `PRESETS` yet. Trying to set such a field in a preset stops the build. A preset isn't stored in the state: a saved project holds the values, byte for byte the same as those values set by hand.

**A long list.** A literal of a `[150] Band` is long, so `PRESETS` may instead be `#run` of a procedure in the struct, returning `[] Plugin_Preset(T)`, with the same checks: see `tests/features/presets/many`.

**How one is applied.** From the editor, each parameter that changes is one whole gesture to the host, through the same path as `set_param`, so a CLAP host hears begin, value and end for each, however many there are, and however few events it takes a call. When the host asks for a preset, values change through the same atomics as a state load, and the host is told as its format says (below). Either way:

- the audio thread gets them at one block, before its first sample, with no allocation and no lock, and the `event` hook hears of each that changed, so a cached coefficient is right from that sample;
- a drag going on in the editor ends first, closing its gesture, and the rest of that drag does nothing until the next press;
- a preset can go on while the plugin is processing, or before it's active.

"One block" can fail when the audio thread is, at that moment, applying another change made on the main thread a few microseconds before: an editor's knob move, a host's change made through the main thread (a VST3 controller's `setParamNormalized`, an AU `SetParameter`), a state load, or another preset. Then the values it hasn't reached yet, the preset's among them, land at that block and the rest at the next. (By reading `begin_block`, `apply_requests` and the batch's `hold_requests` flag in [instance.jai](instance.jai); no test shows it.)

**In the editor.** The generic editor gets a selector under its header: `<` and `>` go round the list, the wheel over the name steps along it, and pressing the name opens a list over the rest of the editor, which the wheel scrolls if it doesn't fit, and which takes the mouse until it closes. It's 26 pixels taller for it, and at least 220 wide. A plugin with its own `editor` adds one with `preset_selector(ui, x, y, w)`, or a control of its own with `apply_preset(ui, index)`, and `current_preset(ui)`. The name shown comes from the values, so it follows automation and a loaded state, and says "Custom" when they match no preset. The mouse is all it takes; there's no text entry. It's the same editor in every format.

**What each format does:**

| | Listed for the host | Loaded by the host | The host told of the editor's choice |
|---|---|---|---|
| **CLAP** | The `preset-discovery` factory: one provider, one location of kind `CLAP_PRESET_DISCOVERY_LOCATION_PLUGIN`, whose path the header says must be null, so no files and no file type. The plugin is the container, each preset with a name and a load key, which is its name | `preset-load`'s `from_location`, then `rescan(VALUES)`, which the header says is for exactly this and doesn't record automation, then `host_preset_load.loaded`. An unknown key or another location is `on_error` and false | `loaded`, as well as the gestures |
| **Audio Units** | `kAudioUnitProperty_FactoryPresets` | `kAudioUnitProperty_PresentPreset` with a number from 0: its listeners, and each parameter's listeners, hear. A number past the end is an error; a negative number is a host's name for a user's preset, as before. The name goes in `ClassInfo` | `PresentPreset`'s listeners |
| **LV2** | `pset:Preset` in the bundle's Turtle: `manifest.ttl` and `<name>.ttl`, with each port's `pset:value`, written to 9 significant digits so it reads back as the same float. Its URI is the plugin's with `#preset-` and the name, every byte but `A-Z a-z 0-9 - . _ ~` percent-encoded, `%` too: "Bright Band" is `#preset-Bright%20Band`, and "A%20B" is `#preset-A%2520B`, not the same as "A B" | By the host, which sets the ports itself | Nothing to tell: it hears the port writes |
| **VST3** | Nothing yet: it needs a unit and a program list, which come later | | Gestures only |

What a host shows is up to it. CLAP's discovery is for a host's own browser and indexer: a host with none shows nothing but the editor's own selector, and the header leaves it free to cache what it indexed. A plugin with no `PRESETS` has none of this: no factory, no extension, no property, no selector, and the same parameter ids and state bytes as before, which `tests/golden/no_presets.txt` holds from trunk's own builds.

clap-validator 0.4.1, its last release, hangs on any plugin with two or more presets in a container: its `begin_preset` takes a lock that its `flush_preset` takes again (`src/plugin/preset_discovery/metadata_receiver.rs`), fixed upstream in 91ee840 ("Fix deadlock in the preset discovery metadata receiver"). Locally, its `preset-discovery-crawl` and `-load` time out after 45 seconds on all three preset plugins in tests/features/presets. CI builds a later commit, 1ca4c22f, for every workflow (see [tools/fetch_validator.jai](tools/fetch_validator.jai)), so validate a plugin of your own with presets with that, not the release.

## The adapter interface

Everything an adapter uses is in [instance.jai](instance.jai), [params.jai](params.jai), [events.jai](events.jai) and [state.jai](state.jai); an adapter never sees the author's type.

- `Plugin_Class`: what `make_plugin_class(T)` builds from the author's struct at compile time: `info: Plugin_Info`, `params: [] Param_Info` (id, name, unit, range, default, flags, kind, digits, enum names), and the author's procedures erased to `*void` (`create`, `destroy`, `process`, and the optional `handle_event`, `activate`, `deactivate`, `reset`, `latency`, null when absent).
- `Plugin_Instance`: one instance. On the main thread: `create_instance(class)`, `destroy_instance`, `activate(instance, sample_rate, max_frames)`, `deactivate`, `request_param(instance, index, value)`, `save_state(instance, *bytes)`, `load_state(instance, bytes) -> error`. `plugin_latency(instance, sample_rate)`. On any thread: `param_value(instance, index)`. Conversions: `param_to_text`, `text_to_param`, `clamp_param`, `find_param(params, id)`.
- One host block on the audio thread: `runner := begin_block(instance, frames, inputs, outputs, *output, steady_time)`, then for each event in time order `advance(*runner, time)` and `deliver(*runner, *event)`, then `finish_block(*runner)`. Channels are `[] *float`; a null or missing one reads as silence or writes to scratch. `deliver_event(instance, *event)` applies an event outside a block (CLAP's `flush`). Output events go through an `Event_Output` the adapter fills: `{data, push}`.
- Contexts: wrap each host call in `with_main_context(#code {...})` or `with_audio_context(instance, #code {...})`.
- Exporting: `export_plugin` writes `__AUDIO_PLUGIN_TYPE :: T;` and `#load`s `export_class.jai` and one `<format>/export_<format>.jai` per format. That file declares the format's exported entry procedures with `#program_export`, calling into the adapter module, and any data symbols in the two forms the compilers need, as [clap/export_clap.jai](clap/export_clap.jai) does. The adapter module itself (`audio-plugin/clap`) holds the format's structs and callbacks.

A new format needs: a `Plugin_Format` member, a case in `export_plugin`, `<format>/export_<format>.jai`, the adapter module, and packaging in `build_plugin`. The export file calls `#run __Audio_Plugin.note_exported_format("<FORMAT>")`, which leaves a marker beside the library while it compiles, so `build_plugin` packages only the formats the source exports.

## VST3

[vst3/module.jai](vst3/module.jai) is the adapter, on [bindings/vst3](../../bindings/vst3/README.md) (Steinberg's VST3 C API from SDK 3.8.1), and [vst3/export_vst3.jai](vst3/export_vst3.jai) exports `GetPluginFactory` and the platform's module entry and exit: `ModuleEntry`/`ModuleExit` on Linux, `bundleEntry`/`bundleExit` on macOS, `InitDll`/`ExitDll` on Windows. All are procedures, so no data symbol is needed.

- **One object, single component.** The plugin's one class is an IComponent, IAudioProcessor, IEditController and IProcessContextRequirements in one object, and `getControllerClassId` says there's no separate controller class, so hosts get the controller by querying the component. That's what the SDK's own `SingleComponentEffect` does, and what iPlug2's VST3 builds do by default, which hosts load. It keeps the processor and controller on one core instance, whose values already cross threads atomically. Steinberg's validator reports it as "Processor and edit controller united" and passes it. The cost is that a host can't run the two halves in different processes or on different machines; the class doesn't claim `kDistributable`.
- **The class id** is `Plugin_Info.vst3_class_id`, 32 hex digits, if set, and otherwise four FNV-1a hashes of `"vst3-<n>:<id>"` for n 0 to 3. Changing `id` changes it, which hosts see as a different plugin; to keep the id of a plugin released before, set `vst3_class_id`.
- **Categories.** "Audio Module Class", with subcategories "Fx", "Instrument" or "Fx|Analyzer" from `kind`, then those of `features` that VST3 has a word for ("utility" is "Tools", "stereo" is "Stereo", "reverb" is "Reverb", and so on, in `FEATURE_WORDS`).
- **Parameters** are the core's, with VST3 ids the core ids with the top bit cleared (VST3 wants them below 2^31; a clash stops the factory and says which). Values are normalized linearly over the core's `min` to `max`; stepped ones have `stepCount` = `max - min` and map back as the SDK's `RangeParameter` does, each value taking an equal share of 0 to 1. An enum is `kIsList`, `hidden` is `kIsHidden`, `readonly` is `kIsReadOnly`, `bypass` is `kIsBypass`, and anything automatable is `kCanAutomate`. Text both ways is the core's.
- **Processing.** Every point of every parameter queue and every input event is merged into one list, sorted by sample offset, and the core's runner splits the block at each, so a change lands on its own sample. VST3's linear ramp between two points of a queue becomes a step at each point. A call with no samples applies the changes only. 32-bit samples only: `canProcessSampleSize` refuses 64-bit. At most 4096 points and events per call are taken; more are dropped.
- **Events in**: note on and off, with note ids, and poly pressure as a PRESSURE expression. VST3 doesn't send MIDI controllers, pitch bend or channel pressure as events, only through an `IMidiMapping` to parameters. With `midi_controllers = true` in `INFO`, the adapter offers one: 16 channels of 130 controllers (128 CCs, channel pressure and pitch bend, 2080 in all, as nih-plug, JUCE and DPF have) as hidden parameters at the top of VST3's ids, and a point on one reaches the plugin as a `MIDI` event at its own sample, as it would in CLAP or LV2. A synth wants this: without it, the mod wheel and pitch bend never arrive in VST3. pluginval at strictness 10 took 15.9 s here on a plugin with them, against 15.7 s on the synth without. A parameter whose id falls in that range stops the factory, with a message. **Events out**, with `send_event`: note on and off, MIDI notes as VST3 notes, and MIDI controllers, channel pressure, pitch bend and program change as legacy MIDI CC events. NOTE_END and NOTE_CHOKE have no VST3 form and aren't sent.
- **Buses**: one main audio input and output, with the core's channel counts (mono, stereo, or the first n speakers), and an event input and output of 16 channels when the plugin takes or sends notes. `setBusArrangements` accepts only those arrangements, so hosts fall back to them.
- **State** is the core's bytes, unchanged, through `IComponent::getState`/`setState`, read and written in whatever pieces the stream moves. After `setState` the adapter calls the host's `restartComponent(kParamValuesChanged)`. `setComponentState` loads the same bytes again, which changes nothing; the controller has no state of its own.
- **Bundle**, from `build_plugin`: `Name.vst3/Contents/x86_64-linux/Name.so` (`aarch64-linux` on arm64), `Name.vst3/Contents/x86_64-win/Name.vst3`, or on macOS `Name.vst3/Contents/MacOS/Name` with `Info.plist` and `PkgInfo`; and `Contents/Resources/moduleinfo.json` on all, written by the plugin's own compile from the same procedures as the factory, so they agree. On macOS the executable is a dynamic library, as for CLAP.
- **Latency**: `getLatencySamples` gives the core's (see [Latency](#latency)): before `setActive`, at the rate `setupProcessing` gave.
- **Not yet**: note expression (`INoteExpressionController`), units and programs, 64-bit processing, output parameter changes for `readonly` values (hosts can read them, but aren't told), more than the main buses and one sidechain.

## Formats

Every format planned has an adapter now: CLAP, VST3, Audio Units and LV2, each described in its own section.

**VST 2 isn't supported.** Steinberg stopped licensing it in October 2018, and VST3, CLAP and LV2 cover the need.

**Upgrading from a version with VST 2:** the `.VST2` format and `Plugin_Info.vst2_id` no longer exist, so a plugin that names either stops compiling. Take them out of its `formats` and `INFO`. The files that build made (`<name>.so`, `<name>.dll`, `<name>.vst`) are no longer written, and a host project saved with one needs the plugin added again in another format.

## LV2

`.LV2` in `formats` (`export_plugin(Gain, .{formats = .[.CLAP, .VST3, .LV2]})`) makes the same library an LV2 plugin, through [lv2/](lv2/module.jai), which uses [bindings/lv2](../../bindings/lv2/README.md) (the LV2 1.18.10 headers, ISC). The library exports `lv2_descriptor` and `lv2ui_descriptor`, and `build_plugin` writes a bundle folder, the same on every platform: `Gain.lv2/` holding the library (`Gain.so`, `Gain.dylib` or `Gain.dll`), `manifest.ttl`, `Gain.ttl`, and the editor font's license, `NotoSans-OFL.txt`. The examples, the probe and the delay all export it. `libs/audio-plugin` then needs `bindings/lv2` beside it.

**The Turtle is generated**, not written by hand: the plugin's own compile writes both files ([lv2/export_lv2.jai](lv2/export_lv2.jai)) from `Plugin_Info` and the @Param list, through the same [lv2_ports](lv2/module.jai) the adapter serves, so the two can't disagree. A plugin with `runtime_params` has parameters only its running library knows: there the library exports `audio_plugin_lv2_ttl`, and `build_plugin` builds a small program, in the same compile, that loads it and has it write the files ([tests/lv2_runtime](tests/lv2_runtime/runtime.jai) is checked so). LV2 hosts read the Turtle before loading anything, so if a run-time list changes later (faust_jit's `.dsp` edited), build again; LV2's dynmanifest, which few hosts support, isn't used.

**URIs**, derived from `Plugin_Info.id` so they stay put while it does ([lv2_plugin_uri](lv2/module.jai)): the plugin is `urn:jai-libs:audio-plugin:<id>`, with any character but letters, digits, `.`, `-` and `_` percent-encoded (`urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain`); `Plugin_Info.lv2_uri` replaces it, to keep a URI released before. The editor is the plugin's URI with `#ui`, and the state property `#state`. Changing `id` changes them, which hosts see as another plugin. `lv2:minorVersion` and `lv2:microVersion` are `version`'s minor and patch: LV2 has no major version, since an incompatible plugin takes a new URI.

**Ports**, in index order: audio inputs `in_1`..., outputs `out_1`...; when the plugin takes notes, an atom input (`events_in`, an atom:Sequence supporting midi:MidiEvent, the lv2:control port); when it sends them, an atom output (`events_out`); a latency output (`latency`, lv2:reportsLatency) when it has a `latency` procedure; then a control port per parameter, named by its field (`gain_db`), or `param_<id>` for one with no field (a run-time one) or a taken name. Ranges and defaults are the parameter's; integers and enums are `lv2:integer`, enums also `lv2:enumeration` with a scale point per value, bools `lv2:toggled`, `hidden` is `pprops:notOnGUI`, `no_automation` `pprops:notAutomatic`, and `readonly` parameters are control *outputs*, which the plugin writes after each run. Units: dB, Hz, kHz, ms, s, %, bpm, cents and semitones are LV2's own; any other is a `units:Unit` of its own with a render format from `digits`. Hosts key a port by its symbol in sessions and presets, so renaming a field changes its symbol even with `id=` kept: give the field its old name back, or keep both.

**Why control ports and not patch:writable parameters.** Control ports are what every LV2 host has: Ardour, Carla, REAPER, Qtractor, jalv and lv2apply show, automate and save them, and give a generic editor for them. Parameters as `patch:writable` properties changed through atom messages would give sample-accurate changes, but hosts support them unevenly (REAPER's and older Carla's generic UIs don't show them, lv2apply can't set them), and hosts don't automate them the same way. So parameters are control ports, read at the start of each `run`: a host's change lands on the block's first sample. A port is applied only when its value changed since the last run, and it starts as seen at its `lv2:default`, so a state restored before the first run isn't overwritten by ports the host never moved; a host that later moves a port wins.

**MIDI**: events in the input sequence arrive at their frames, so `process` is split there. Note on and off become NOTE_ON and NOTE_OFF (velocity 0 is a note off), other channel messages stay MIDI; sysex and longer messages are dropped. What `send_event` sends goes into the output sequence at its frame; NOTE_END and NOTE_CHOKE have no MIDI form and are dropped. `urid:map` is a required feature only for plugins with MIDI ports; an effect lists it as optional, since without it only the state is lost (lv2apply, for one, gives no features).

**State**: the state extension, `save` storing the core's state bytes ([state.jai](state.jai), the same as every format's) as one property, `<uri>#state`, of type atom:Chunk, POD and portable; `restore` loads them and refuses another type, a missing property or bytes that aren't a state, changing nothing. Hosts save control ports beside it (lilv does), and both agree, since the state holds the values the ports gave.

**Block size**: from the options feature, `bufsz:maxBlockLength` (else `nominalBlockLength`), the size the core is activated with; without one, 4096. A longer `run` is split into stretches, events and all, so hosts that give no bound still work (`bufsz:boundedBlockLength` is optional).

**Latency** is the `latency` port, the core's value (see [Latency](#latency)) written after each run. **Tail**: LV2 has no way to report one, in 1.18.10 or in its repository since, so `tail_seconds` isn't reported in LV2; hosts work it out themselves or process until silence.

**The editor** is the same as every format's, as an LV2 UI in the plugin's own library: `ui:X11UI` on Linux, `ui:WindowsUI` on Windows, `ui:CocoaUI` on macOS, embedded in the window `ui:parent` gives, with `ui:idleInterface` (required: the host's idle calls poll the X11 window) and `ui:resize`. It talks to the plugin only through ports, so it needs no instance-access and works when a host runs it apart: it draws from values the host gives it (`port_event`, subscribed with `ui:portNotification` for every parameter), and a drag sends the new value through the host's write function, inside `ui:touch` grab and release when the host offers it. ([lv2/ui.jai](lv2/ui.jai))

**Not done**: patch-based parameters, presets (`pset:`), port groups, a latency change while active, `lv2:enabled` for the bypass (it's the inverse of the core's bypass, so the parameter stays a plain toggle), worker (not needed: nothing slow happens in `run`), sysex, CV ports, a separate UI binary (LV2 recommends one; the single library is what DPF also does, and hosts load it).

**How it was checked.** [tests/lv2.jai](tests/lv2.jai), from each plugin's own test, through the test host's LV2 side ([host/lv2.jai](host/lv2.jai)), on every platform: the bundle's files and the manifest's binary, URI and UI class for the platform; the ports parsed from the Turtle (symbols, indices, ranges, units, the probe's enum scale points, custom unit, toggles and port properties, the MIDI port); -6.0206 dB halving a ramp within 1e-6 over a 300-frame run split into blocks of 64, and in place; a port change applying from the next run's first sample; the state bytes equal to the documented ones (the port's float as a double) under `<uri>#state` as atom:Chunk, restored into an instance whose port stayed at its default (the state plays) until the host moves the port (the port wins), and a state of another type, under another key or not a state refused with nothing changed; running with no features at all, as lv2apply does, with the state answering ERR_NO_FEATURE and the probe refusing to start without urid:map; the probe's notes from MIDI at frames 40, 90, 150 and 200 (the last a note on with velocity 0) landing there, and its control change sent back at frame 220, alone; the delay's latency port reading 48 at 48 kHz and 44 at 44.1 kHz with an impulse coming out that late; a run-time parameter as a port (`param_10`) that changes the output; and the editor as this platform's UI in a window of the test host's (X11 under Xvfb on Linux, Win32, Cocoa), refusing another plugin's URI, asking `ui:resize` for 120 x 152, a 50-pixel drag writing port 4 up to 21 dB inside one touch grab and release, and after `port_event` sets -60 dB, a drag starting from there (-39 dB).

[tests/lv2_c_host/host.c](tests/lv2_c_host/host.c), on lilv, the LV2 project's own host library, which reads the Turtle as Ardour, Carla, jalv and Qtractor do: the plugins found by URI with their names, classes (UtilityPlugin, InstrumentPlugin), ports, ranges, scale points, port properties, MIDI support, extension data, latency port and the one UI of the platform's class in the same binary; then run through lilv's instances: the same -6.0206 dB halving, a 1500-frame run with a 512-frame bound, the state's documented bytes, restored with the port at its default, a bad state refused, and a state saved and restored through `lilv_state_new_from_instance` and `lilv_state_restore`, as hosts keep sessions; the probe's notes and its control change at frame 150; the delay's 48-sample latency and impulse. And lv2apply (lilv's command-line host) renders a second of stereo noise through Gain.lv2 at -6.0206 dB and Lowpass.lv2 at 2500 Hz, which [tests/lv2apply/compare.jai](tests/lv2apply/compare.jai) compares with the same input through the CLAP builds in the test host: locally the two were identical, to the bit, for both. In CI on Linux (lilv 0.24.12 from Ubuntu 22.04's apt, and lilv 0.28.0 locally): `lv2_validate`, which runs `sord_validate` against the LV2 specifications' schemas, found 0 errors in each bundle; `lv2ls` lists the seven plugins and `lv2info` reads them; the C host and the lv2apply comparisons pass, the renders identical to the bit; and **jalv** 1.6.6, a real LV2 host, loads and runs each plugin for 5 s on a JACK server with no audio device (`jackd -d dummy`), printing its controls, with no error. On macos-arm64 the lilv steps (lv2ls, lv2info, the C host, lv2apply) run with Homebrew's lilv. **They don't run on macos-x64:** Homebrew no longer builds bottles for Intel macOS, so its lilv would build from source, with Python, past the job's time limit; building lilv another way there is a follow-up before the next five-platform run. `lv2_validate` and jalv run on Linux only; Windows has no packaged LV2 tools, so there only the test host runs.

**lv2lint** 0.16.2 (built from its tag in CI, with its ELF and X11 tests, under Xvfb) passes every test on the gain, synth, lowpass, probe and delay, with these warnings: no `doap:license` (Plugin_Info has no license to give) and no `foaf:mbox` (nor a homepage where `url` is empty), and "mixing DSP and UI code in same binary is discouraged". It fails "Plugin Symbols" unless told (`-s`) that the CLAP and VST3 entry points the one library exports by design are expected, and for the Faust lowpass, the Faust-generated DSP procedures it exports; CI passes those patterns and nothing else.

## Jacket limits met, and how they're handled

Found in Jacket 0.44.0, both the release and the source checkout, with the evidence. Rechecked with small programs on Jacket 0.45.0 (release and source build) on linux-x64: the first, third and fifth still hold; the second didn't happen (a procedure in an imported module and one from a top-level `#insert` were both exported though nothing called them), but `export_plugin` still works around it; the fourth is macOS-only and wasn't rechecked.

- **`#program_export` on a variable is accepted and ignored.** `#program_export "x" x: s32 = 5;` gives no exported symbol, and the variable is dropped or kept as a local, mangled symbol (`my_entry.g18`). In Jacket's source, `crates/jaic-syntax/src/parser/directive_stmt.rs` sets the export flag only on procedure literals (`mark_program_export`), and `crates/jaic/src/sema/decls.rs` always builds a variable's `ir::Global` with `export: None`. CLAP's `clap_entry` is a `const` struct, so it's written instead as module assembly (`@Module_Asm`), a pure-Jai feature: [exported_data.jai](exported_data.jai) emits a table of 32-bit words and pointers to `#program_export` procedures, with the object format's directives (ELF `.data.rel.ro` and `.type`, Mach-O `__DATA,__const` with a leading underscore, COFF `.rdata` with `/EXPORT:clap_entry,DATA` in `.drectve`). Module assembly needs the LLVM backend; Jacket falls back to it automatically for a program that has some.
- **`#program_export` procedures from an `#insert` or an imported module aren't exported**, unless something calls them: only declarations in the program's own files are roots. So `export_plugin` writes `#load` lines rather than the procedures themselves, and the loaded files hold the exports.
- **The default backend at `-O0` (Cranelift on x64 Linux) writes code the linker refuses in a shared library** (`relocation R_X86_64_PC32 ... can not be used when making a shared object; recompile with -fPIC`). `build_plugin` builds optimized, which uses LLVM; module assembly forces LLVM anyway.
- **On macOS a dynamic library is linked with `-shared`, which is `-dynamiclib`, not `-bundle`**, and the link line can't be changed to `-bundle`. CLAP's loaders use `dlopen` or `CFBundle`, both of which load a dynamic library inside a bundle.
- **`OS` in compile-time code is always the host's**, even with `-target` or a workspace's `os_target` set, so cross-compiling a plugin would emit the wrong assembly. Build each platform on that platform, as CI does.

## The official Jai compiler

**Nothing of this library has run there yet.** It's written for both compilers, and `tests/official/libs/` holds a trial that builds the gain example as CLAP, VST3 and LV2 on linux-x64 and loads each. On Jacket that trial passes, linked with lld as that compiler links programs. Where the compilers need different code, `#if #exists(BUILD_OS)` chooses, since only Jacket has that name:

| What | Jacket | The official compiler |
|---|---|---|
| `clap_entry`, which is data | Module assembly | `#program_export` on a variable. Probes showed that such a struct is found with `dlsym` and its procedures work, and that a constant's procedures are null |
| What else a library exports | Nothing but three procedures that the assembly points at | Its run-time support too, and what more isn't known. On Linux `build_plugin` gives the linker a list of the entry points, so nothing else is exported. **That hides what you mark `#program_export` yourself**: see below |
| The library's file name | `build_plugin` gives the whole name, except on Windows | The compiler appends `.so`, `.dylib` or `.dll` |
| The Audio Unit's view factory class | Module assembly | The same text, assembled with `cc` and given to the linker. clang assembles it for both kinds of Mac. Linking and loading it needs a Mac |
| The CPU's floating-point mode, x64 ([dsp](../dsp/float_mode.jai)) | LLVM's intrinsics | Inline assembly |

**To export something of your own on Linux there**, give the linker a list of your own as well: a file with `{ global: my_procedure; };`, and `link_args = .["--version-script=/path/to/that/file"]`. lld takes both lists together. That was tried with lld 23.1.5, on a C library and on a plugin that Jacket built with that compiler's branches forced on. It hasn't been tried with the official compiler or another lld. On Jacket it isn't needed: your `#program_export`s are exported there.

Windows and macOS need the official compiler on those systems to say anything.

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

## How it was checked

`jacket test` here runs the files below. Each plugin is built by one test, named in `PLUGIN_OWNERS` in `tests/clap.jai`, with every check that needs it, whichever file the check is in: two tests building one plugin at once would clash, and `build` refuses a test that isn't the plugin's own. The gain's test runs alone (`@serial`), since it changes the X server's display scale.


- `tests/core.jai`, in-process with no adapter: parameters from notes (names, ranges, defaults, kinds, flags, enum names, ids), clamping, rounding and text both ways, reading and writing fields of every kind, state bytes against a layout written out by hand (ids are FNV-1a of the field names and the doubles are `struct.pack('<d')`, both from Python), loading older, partial, truncated, newer and foreign states, a block split at three events with each stretch's offset, length and parameter value checked, main-thread requests reaching the audio thread, the audio allocator counting an allocation and a free, and denormals flushing to zero inside a block (a denormal input times 0.5 comes out 0) but not after it, with the flag bits back as they were.
- `tests/clap.jai`, through the test host in `host/`, on `Gain.clap` and `tests/probe/Probe.clap`, each built by its own test: the descriptor and features, the parameter's id, name, range, default and flags, -6.0206 dB halving a ramp within 1e-6 (10^(-6.0206/20) = 0.49999999501), automation points at samples 100 and 300 landing exactly there, in place, text conversions ("-6.02 dB"), state bytes equal to the documented ones, a round trip through streams that move one or three bytes at a time, bad states refused with nothing changed, the probe's five parameters of every kind, notes, MIDI and a parameter change landing on their samples, a NOTE_END sent back at the note off's sample, a note on of velocity 0 ending a note and a MIDI control change coming back at its own sample, and a separate program that sets the probe's allocation switch, loads it, makes it allocate in `process`, and is stopped with the message on stderr.
- `tests/presets.jai`: factory presets in the core (values, a hook before the first sample, one block, two threads with 2000 loads and no allocation), in the generic editor with no window (arrows, wheel, list, what it covers, an interrupted drag), and through the test host: CLAP's discovery factory, `from_location`, the selector through the window system, a load during a drag, 450 parameters through a host taking 25 events a call; the same through Audio Units on macOS; tests/features/presets/names, whose presets are named with spaces, `%20`, UTF-8, quotes, a backslash, `#`, a tab, a new line and `/`, each with its own URI and label in the Turtle and each value, default and range end reading back as CLAP's float; and plugins with no presets against `tests/golden/no_presets.txt`, from trunk's builds, checked from the tests that build those plugins. In CI on Linux, [names/lilv_presets.py](tests/features/presets/names/lilv_presets.py) reads the same bundle with lilv, the LV2 project's host library, against values worked out with Python's `struct`. `tests/features/presets/bad` holds programs that mustn't compile.
- `tests/au.jai`, on macOS, run from the same two tests after the CLAP and VST3 checks, through the test host's AU side ([host/au.jai](host/au.jai)): it loads each `.component`'s library, registers its factory with `AudioComponentRegister` (or, if that fails, uses the copy CI installs), and drives it through Apple's `AudioUnitSetProperty`, `AudioUnitScheduleParameters`, `MusicDeviceMIDIEvent` and `AudioUnitRender`: the Info.plist codes (`aufx`/`zamn`/`Jail` and `aumu`/`qmys`/`Jail`, the subtypes worked out separately in Python), the parameter's name, range, flags and text, -6.0206 dB halving a ramp within 1e-6, scheduled changes at samples 100 and 300 landing there, a ramp from -60 to 0 dB over samples 64 to 192 passing -30 dB (0.0316228) at sample 128 and only rising, ClassInfo holding the documented bytes (the same as CLAP's) and restoring them in another instance, a state with another component's type and a bad one refused with nothing changed, the probe's enum names, custom unit and flags, MIDI notes at 40, 90, 150 and 200 landing there, too many frames refused, an unknown parameter refused, and denormal input coming out as zeros.
- In `tests/clap.jai` too: a denormal input through the built, optimized `Gain.clap` comes out as zeros, and the host's floating-point mode is unchanged after.
- `tests/gui.jai`, in-process with no window: the renderer and the generic editor (at 1x, 1.5x and 2x) and a custom layout against golden images, exactly, with TrueType text and, against the images from before it, with the bitmap font; QOI round trips; the deterministic sin, cos and atan2 within 1e-9 and 2e-5 of libm; and the widgets against synthetic input: a 50-pixel drag moving Gain from -6 to 12 dB (0.25 of its 72 dB), with one begin, a perform for each move and one end; a release far away still ending the gesture; a wheel notch (1.44 dB) and a step for a stepped parameter; a double click back to the default, and two clicks 600 ms apart not counting as one; a switch flipping; a read-only parameter not moving; and a value changed elsewhere asking for a redraw.
- `tests/gui_clap.jai`, from the gain's test, through real windows: the test host opens Gain's CLAP editor in a window of its own (X11 under Xvfb on Linux, Win32 on Windows, AppKit on macOS), sends mouse events through the window system (XSendEvent, SendMessage, NSEvent), and checks that a 50-pixel drag takes Gain from 0 to 21 dB, that the host got PARAM_GESTURE_BEGIN, PARAM_VALUE for each move ending at 21 and PARAM_GESTURE_END, that a wheel notch adds 1.68 dB (not on macOS), that processing then uses the value, and that the editor closes and opens again; and for VST3, that the editor's view says 120 x 152 and VST3's view takes its platform and refuses others. On macOS, `tests/au.jai` gets the AU's view as a host does, through kAudioUnitProperty_CocoaUI, NSBundle's classNamed: (which must find the class) and uiViewForAudioUnit:withSize:, and drags it the same way, checking the unit reports 21 dB.
- [tests/gui_scale.jai](tests/gui_scale.jai), the editor's scale (see [Display scale](#display-scale)): detection from made-up inputs (Xft.dpi strings with tight and loose names and comments, XSETTINGS bytes in both byte orders and cut short at every length, GDK_SCALE, GDK_DPI_SCALE and QT_SCALE_FACTOR alone and together, Windows DPIs); the host's scale winning; the custom editor's golden images at 1.25x, 1.5x and 2x (and 1x, as before); and from the gain's test, through real X11 windows under Xvfb, with the test setting the root's RESOURCE_MANAGER and acting as the XSETTINGS manager itself: CLAP's editor at Xft.dpi 144 coming up at 180 x 228 (get_size and the window), a 75-pixel drag there giving the same 21 dB as 50 pixels at 1x, Xft.dpi changed to 192 while open giving one request_resize for 240 x 304 and the window at that size, set_scale(1.25) giving 150 x 190, the window too, and a later Xft.dpi 96 leaving it; XSETTINGS Xft/DPI 120 (150 x 190), changed to 192 while open (240 x 304), and with GDK_SCALE=2 (300 x 380); VST3's getSize, window and IPlugFrame::resizeView the same way, setContentScaleFactor winning, the window following it, setContentScaleFactor(1.25) before the editor exists sizing it from the start, and, with no X server to reach, QT_SCALE_FACTOR=1.25 giving 150 x 190 and the next getSize, once the server answers with Xft.dpi 144, giving 180 x 228. On Windows it checks CLAP set_scale and VST3's setContentScaleFactor and prints the detected scale; on macOS it compares the scale the view draws at with its window's backingScaleFactor and prints both. [tests/scale_probe](tests/scale_probe/probe.jai), run in CI under Xvfb after the real `xrdb -merge` set Xft.dpi 144 and 120, and with GDK_SCALE=2 and QT_SCALE_FACTOR=1.25: both formats' editors come up at 1.5, 1.25, 2 and 1.25, with nothing set by the test.
- `tests/vst3.jai`, run from the same two tests after the CLAP checks, through the test host's VST3 half ([host/vst3.jai](host/vst3.jai), which plays a host's part only through VST3's interfaces), on `Gain.vst3` and `Probe.vst3`, built from the same sources: the bundle's layout for the platform, the factory's info and class (category, subcategories "Fx|Tools|Stereo", SDK version, cardinality), the class id against one computed in Python, moduleinfo.json agreeing with the factory, the parameter's id, title, units, default and flags, normalized values both ways ((60 - 6.0206) / 84 = 0.6426119047619048), -6.0206 dB halving a ramp within 1e-6, points at samples 100 and 300 landing exactly there, in place, a value set on the controller between blocks applying from the first sample of the next, text both ways, the same documented state bytes as CLAP's, a round trip through streams moving one or three bytes at a time with `restartComponent(kParamValuesChanged)` after it, bad states refused with nothing changed, the probe's five parameters (ids, step counts, flags, stepped values taking equal shares of 0 to 1), a parameter point and four notes queued out of order landing on their samples, and the probe stopped for allocating on the audio thread.
- `tests/bundle.jai`: what a build refuses to write, decided over a made-up file system (links at every level of a bundle, files and folders in each other's places, paths that leave the bundle), and in a folder of the test's own: files replaced, others kept, links' targets unchanged, and no file written if one can't be. `tests/build.jai`: whole builds of a small plugin, as an author starts them: what's refused, the exit code, names with dots, names that reach outside, links in the work folder, four builds at once, and on macOS a signed bundle built again with other files in it, and refused with a file where `codesign` allows only programs. `tests/bundle.jai` has the places where `codesign` allows what, and on macOS asks `codesign` about each.
- [tests/features.jai](tests/features.jai), in-process and through the test host's CLAP, VST3 and LV2 sides, on [tests/features](tests/features/features.jai) and [tests/features/resizing](tests/features/resizing/resizing.jai): the `event` hook hearing the editor and a loaded state; `readonly` values showing; format 2's bytes by hand, and migrating a hand-written version 1 state with its value clamped; `setup` and `teardown`; the transport moving 1/1500 of a beat over 16 samples at 120 bpm, and CLAP's fixed-point and VST3's context reaching the plugin; the sidechain silent until connected, and a VST3 bus off until `activateBus`; ids of nested parameters against FNV-1a from Python; VST3's mapped controller, pressure and pitch bend at their samples (0.5 is 64, and pitch bend's 0.5 is LSB 0 and MSB 64); a new latency asking for one restart in CLAP and telling `host_latency.changed` while activating, one `kLatencyChanged` on the main thread and none on the audio thread in VST3, and LV2's port following; an editor resized through `set_size` and `onSize` at scales 1 and 2, with the X window's size checked on Linux; its size in the state, by hand; a state with a NaN or an infinity by hand losing only those values; NaNs and infinities of both signs as parameters, velocities, expressions, mapped controllers, transports, sample rates and editor scales, compared by their bits; and 104 parameters set four times over from an editor arriving at a CLAP host as one begin, value and end each. [audio-plugin-features.yml](../../.github/workflows/audio-plugin-features.yml) runs clap-validator, pluginval and Steinberg's validator on both plugins, and lv2_validate and lv2info on Linux. What those can't say: whether a real host routes a sidechain, restarts on a new latency, offers a resize handle, or shows 2080 hidden parameters. None has been tried in a DAW.
- `tests/shared_library/`, run in CI: a minimal Jai shared library exporting a procedure and a data symbol, loaded with `dlopen`/`LoadLibraryW`, both read and the values checked.

clap-validator runs in CI on both plugins, at commit `1ca4c22f`, built with cargo by [tools/fetch_validator.jai](tools/fetch_validator.jai) on every platform. It still calls itself 0.4.1; the release of that name (commit `152b982`) hangs on plugins with factory presets and panics on one with no parameters. The table is from that release, in CI run 47630525896, on all five platforms, where neither plugin failed any of the 44 tests. Locally on linux-x64, 1ca4c22f gives each of the 44 tests the same result as the release on both plugins, and on every other plugin CI checks but those two cases:

| | Gain.clap: passed, warnings, skipped | Probe.clap: passed, warnings, skipped |
|---|---|---|
| linux-x64 | 32, 1, 11 | 36, 0, 8 |
| linux-arm64 | 33, 0, 11 | 36, 0, 8 |
| macos-arm64 | 33, 0, 11 | 36, 0, 8 |
| macos-x64 | 33, 0, 11 | 35, 1, 8 |
| windows-x64 | 31, 1, 12 | 34, 1, 9 |

Every warning is `process-audio-denormals`, and it's clap-validator's own time, not the plugin's. Read at the release's commit, 152b982, and unchanged at 1ca4c22f (`src/tests/plugin_instance/processing.rs`, `test_process_audio_denormals`, lines 134 to 241): it times 50 blocks of 512 samples with white noise, then 50 with denormal input, and warns if the second takes over twice as long (line 224). Both timed loops include the validator's own work on its "audio" thread (`main_thread.rs`, line 124), and in the second that work is denormal arithmetic: each input sample is `prng.random_range(-f32::MIN_POSITIVE..f32::MIN_POSITIVE)` (processing.rs line 203), which rand 0.10.0 (Cargo.lock line 443, checksum `bc266eb3...`) computes in `src/distr/uniform_float.rs` line 191 as `value0_1 * scale + low` with `scale = 2 * MIN_POSITIVE`: every product and sum is a denormal, which x64 CPUs handle slowly. That thread runs without flush-to-zero, as it should: the core sets it only for the plugin's blocks and restores the host's mode after. The noise of the first loop (`fill_white_noise`, `buffer.rs` line 312) is in -1 to 1, with no denormals.

To confirm it, CI runs the test three times on `tests/null`, a plugin that writes silence and never reads its input. In run 47635471412 it reported 4.93x, 3.97x and 4.74x on linux-x64, 3.44x, 3.22x and 3.08x on macos-x64, and once 2.31x on macos-arm64, all with nothing to do. The real plugins come out the same or lower (3.52x and 3.71x on linux-x64), and the tests show them turning denormal input into zeros. Since the warning measures the validator, nothing on our side can remove it, and the test isn't skipped. Gain.clap's skips are for what it doesn't offer: `preset-discovery-crawl`, `-descriptor-consistency` and `-load` (no preset discovery), `process-audio-double-out-of-place` and `-in-place` (no 64-bit audio), `process-note-out-of-place-basic`, `-inconsistent` and `-wildcard` (an effect takes no notes), and `layout-audio-ports-activation`, `layout-audio-ports-config` and `layout-configurable-audio-ports` (those extensions aren't offered). Windows skips `scan-rtld-now` too, which is for Unix only.

pluginval 1.0.4 (Tracktion, GPL-3.0, run as a separate program) and Steinberg's validator (vst3sdk v3.8.1_build_84, MIT, built from source in CI) run on both `.vst3` bundles, through [tools/run_pluginval.jai](tools/run_pluginval.jai) `-- vst3` and [tools/run_vst3_validator.jai](tools/run_vst3_validator.jai). On linux-arm64, which has no pluginval release, CI builds pluginval 1.0.4 from its tag with CMake; it hosts VST3 without any Steinberg SDK.

- pluginval at strictness level 10, its highest, GUI tests included, which runs every test it has at several sample rates and block sizes, including parameters fuzzed while processing and set from other threads. Nothing is left out for either plugin. The probe's switch for allocating in `process` is an environment variable read when it activates ([tests/probe/allocate_switch.jai](tests/probe/allocate_switch.jai)), not a parameter: pluginval's GUI test "Editor Automation" sets every parameter, hidden and non-automatable ones too, so a parameter that stops the plugin would be reached by it in any format. The other tests only touch what a format marks automatable, which the VST3 adapter's `kCanAutomate` (absent for `no_automation`) already controls. Run locally with the GUI tests too, pluginval passed both VST3 bundles.
- Steinberg's validator, its normal suite on both and its extensive one (`-e`) on the gain example.

In CI run 47634734283, on all five platforms (linux-x64, linux-arm64, macos-arm64, macos-x64, windows-x64): pluginval passed both bundles, and Steinberg's validator passed 47 of 47 tests on each and 537 of 537 in the extensive run on the gain example, reporting "Processor and edit controller united". On linux-arm64 the pluginval was the one built from source; elsewhere it was the release.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran here: tests, gain example, clap-validator, on Jacket 0.44.0; tests also on a source checkout of that time. And in CI |
| linux-arm64, macos-arm64, macos-x64, windows-x64 | Ran in CI (run 47630525896): the shared-library check, the gain build, all tests including the test host, clap-validator on both plugins |

The CI runs named in this section ran on Jacket 0.44.0. On Jacket 0.45.0, the tests and examples ran on all five in integration run 48505388574.

The example plugins, in CI run 47635471412 on all five platforms: the tests, including tests/examples.jai, passed; clap-validator failed none of the 44 tests on either (warnings only as above); Steinberg's validator passed both `.vst3`s on all five; pluginval at strictness 10 passed their VST3 builds and their `.component`s on both Macs; and `auval -v aufx lb9c Jail` and `auval -v aumu 665f Jail` printed AU VALIDATION SUCCEEDED on both.

VST3, in CI run 47634734283: on all five platforms the tests (including tests/vst3.jai), pluginval and Steinberg's validator passed. Locally on linux-x64, the same, with pluginval's release and a validator built here. The macOS `.vst3` is a bundle around a dynamic library, as the `.clap` is, and both validators load it.

Audio Units, in CI run 47634022025 on macos-arm64 and macos-x64: the tests, including tests/au.jai, passed; `auval -v aufx zamn Jail` and `auval -v aumu qmys Jail` printed AU VALIDATION SUCCEEDED with no warnings; and pluginval 1.0.4 at strictness 10 passed both `.component`s. An earlier run's auval warnings (the preset name not kept in ClassInfo, and processing in place reported but not done) are fixed. Whether the test host's in-process registration succeeded on the runners, or it used the installed copy, isn't recorded: the test prints it only when it fails. On Linux and Windows, `.AU` in `formats` is skipped, so the same source builds there; that ran in the same run.

Editors, in CI run 47643761603 on all five platforms: the tests passed, including tests/gui.jai's golden images (exact, as in run 47639834088), tests/gui_clap.jai's drag, gesture and reopen through real windows (Xvfb on Linux), and on both Macs tests/au.jai's view loaded through NSBundle and dragged; pluginval at strictness 10 with its GUI tests ("Editor", "Open editor whilst processing", "Editor Automation") passed every VST3 and `.component` build it ran on (`.component`s on the Macs); clap-validator, Steinberg's validator and auval passed as before. pluginval's "Editor Automation" takes 36 to 54 seconds a plugin on the macOS runners against 10 or 11 elsewhere, which is past pluginval's default 30-second timeout for a test, so the run uses `--timeout-ms 120000`. With the default, the macOS VST3 runs stalled without output (run 47642737720); this test running past the timeout is the likely cause, though that run's output doesn't show it. Since 2026-12-06, to save the slowest runner's time, CI skips pluginval's GUI tests on macos-x64 only (`PLUGINVAL_SKIP_GUI=1`, see [tools/run_pluginval.jai](tools/run_pluginval.jai)): its non-GUI tests still run there, macos-arm64 runs the GUI tests on the same Cocoa code, and the test host still opens and drags each editor on macos-x64. Runs before that date had them on all four platforms pluginval runs on.

On macOS, the `.clap` bundle's executable is a dynamic library, not an `MH_BUNDLE`, and isn't code-signed beyond the linker's own ad-hoc signature on arm64. clap-validator loads it.

## Audio Units

`.AU` in `formats` (`export_plugin(Gain, .{formats = .[.CLAP, .AU]})`) makes the same library an Audio Unit (version 2) on macOS, through [au/](au/module.jai), which uses [bindings/audio-unit](../../bindings/audio-unit/README.md). Elsewhere `.AU` is skipped, by design, so one formats list builds on every platform. On macOS `build_plugin` also writes `<name>.component`, a bundle whose Info.plist has the AudioComponents entry, and signs every bundle ad hoc with `codesign --sign -`, which arm64 Macs need before loading code. `libs/audio-plugin` then needs `bindings/audio-unit` beside it.

**Codes**, derived from Plugin_Info so they don't change while `id` and `vendor` don't (`au_codes` in au/module.jai):
- type: `aumu` for an INSTRUMENT, `aumi` for a NOTE_EFFECT, `aumf` for an effect with `note_input`, else `aufx`;
- manufacturer: the vendor's first four letters or digits, the first upper-cased and the rest lower-cased, padded with `x`: "jai-libs" gives `Jail`. Apple keeps all-lower-case codes for itself;
- subtype: FNV-1a (32-bit) of `id`, as four base-36 digits (0-9, a-z), least significant first;
- version: `major << 16 | minor << 8 | patch` from `version`; name: "Vendor: Name"; factory: `AudioPluginAUFactory`.

**What it does:** the factory and `Open`/`Close`/`Lookup`; Initialize (activating the core at the stream's sample rate and MaximumFramesPerSlice), Uninitialize, Reset; float32 non-interleaved stream formats with the plugin's channel counts; ParameterList, ParameterInfo (units: dB, Hz, %, s and ms map to Apple's, other units are custom, enums are indexed with ParameterValueStrings, `hidden` is ExpertMode, `readonly` MeterReadOnly, `no_automation` NonRealTime), ParameterStringFromValue and ValueFromString; Get/SetParameter, and ScheduleParameters with immediate events at their sample and ramps as a change every 16 samples; render pulling input through SetRenderCallback or MakeConnection, rendering in place when the host leaves the output buffers to it; MIDI for instruments and note effects, with note on and off turned into note events and the rest left as MIDI; ClassInfo as a dictionary whose `data` is the core's state bytes; PresentPreset, BypassEffect for effects, Latency (the core's, in seconds; see [Latency](#latency)) and TailTime (`tail_seconds`), property listeners and render notifications. Not done: MIDI output, more than one bus, the AudioChannelLayout properties, factory presets, AUv3. The editor is a Cocoa view: see Editors.

## Editors

Every plugin gets an editor, drawn by [audio-plugin/gui](gui/module.jai) in pure Jai: a software renderer draws immediate-mode widgets into a pixel buffer, which is copied to a native child window inside the host's. No GPU, and no graphics library: X11 on Linux, an HWND with GDI's `StretchDIBits` on Windows, an NSView with Core Graphics on macOS.

**The generic editor** is made from the @Param list: a header with the plugin's name and vendor, a [preset selector](#presets) if it has any, then a knob for each parameter, or a switch for a bool, in rows of up to four, each group starting a row of its own under its name; hidden parameters are left out and read-only ones can't be moved. It doesn't scroll: a plugin with dozens of parameters gets a very tall window, and wants a layout of its own. Knobs drag vertically (200 logical pixels for the whole range), take the wheel (2% of the range a notch, or one step for stepped parameters), and go back to the default on a double click. Each knob shows the parameter's name and its value as text.

**A layout of its own:** put `EDITOR_SIZE :: int.[width, height];` (logical pixels) and `editor :: (p: *T, ui: *Ui)` in the plugin's struct and `#import "audio-plugin/gui"`; `editor` then draws with the same widgets, `knob(ui, "field", x, y)`, `toggle`, `slider`, `label`, `fill_rect_l`, by field name. The synth does this ([synth.jai](examples/synth/synth.jai)). Read values through the widgets or `ui.host.value`, never the struct's fields, which belong to the audio thread.

**Threads.** The editor runs on the host's main thread. A widget's edit goes to the core at once, through the same atomic path as automation, and to the host as a gesture: CLAP's PARAM_GESTURE_BEGIN, PARAM_VALUE and PARAM_GESTURE_END events (kept in a slot per parameter, and sent from the next process or params.flush, which the editor asks for, so a preset of any size arrives whole: edits between two of those become one gesture with the latest value); VST3's IComponentHandler beginEdit, performEdit and endEdit; and for an Audio Unit, AUEventListenerNotify's begin and end of a gesture with AUParameterSet for the value. A timer (the host's on Linux, the window's own on Windows and macOS) redraws whenever a value changed elsewhere, from automation or the host.

**Formats.** CLAP: the `gui` extension, embedded only (no floating window), with `timer-support` on Linux. VST3: `IPlugView` from `createView("editor")`, with `IPlugViewContentScaleSupport` and, on Linux, a timer from the frame's `IRunLoop`. Audio Unit: `kAudioUnitProperty_CocoaUI`, naming the `.component` bundle and a view factory class conforming to `AUCocoaUIBase`. That class is written into the plugin's image as Objective-C metadata in module assembly, as clang would emit it ([au/view.jai](au/view.jai)), with its two methods' IMPs exported from the plugin's own program (au/export_au.jai), since Jacket exports only procedures declared there. A class made at run time through the runtime worked, but NSBundle's `classNamed:`, which hosts use to find it, didn't find it (CI run 47641335320): it finds only classes from the bundle's own image. And since every format's copy of the library has the class, a process that loads the CLAP or VST3 copy too gets two of one name (the runtime warns "implemented in both", CI run 47642112467) and NSBundle can find the wrong one; so `build_plugin` renames the class in the `.component`'s copy, one byte of its name, before signing it, and the CocoaUI property gives that name.

**HiDPI.** The editor draws at a scale, the canvas that many times larger than its logical size. macOS gives the window's backing scale to the view; CLAP's `set_scale` and VST3's `setContentScaleFactor` set it on Linux and Windows. Text is drawn from the font's outlines at the editor's scale (11 pixels per em times the scale), so it is as sharp at 150% or 200% as at 100%.

### Resizing

`EDITOR_LIMITS :: int.[min_width, min_height, max_width, max_height];` in logical pixels, beside `EDITOR_SIZE`, lets a host resize a plugin's own layout. `editor` then draws to `ui.width` by `ui.height`, whatever they are, and the canvas, the window and the next pass follow; the host's drag handle is the only one, as the editor draws none. CLAP: `can_resize`, `get_resize_hints`, `adjust_size` and `set_size`; VST3: `canResize`, `checkSizeConstraint` and `onSize`. Sizes the host gives are in its units (pixels, or points on macOS) and the editor's scale applies as ever. The size lasts through closing and opening the editor, and is in the state, so a saved project reopens at it; a state from before has none, and leaves the size as it is. CLAP's `set_size` refuses a size outside the limits and changes nothing (`adjust_size` gives the nearest), and VST3's `onSize` takes the nearest and returns `kResultFalse`. LV2's `ui:resize` from the host and Audio Units aren't done: they keep `EDITOR_SIZE`. The generic editor has one size. Drawing costs about what the area does: see the scope figure below.

### Controls of a plugin's own

`editor` draws on the canvas with `fill_rect_l`, `fill_circle`, `draw_line`, `draw_arc` and `fill_rounded_rect`, and reads the pointer from `ui.mouse_x`, `ui.mouse_y`, `ui.pressed`, `ui.released`, `ui.mouse_down`, `ui.double_clicked` and `ui.wheel`, with `mouse_in(ui, x, y, w, h)` to test it. A one-off change is `set_param(ui, "field", value)`, a whole gesture for a button or a preset; a drag calls `ui.host.begin_edit`, `perform_edit` on each move and `end_edit` on release. State that belongs to the editor, such as what's being dragged, can live in the plugin's struct, since only `editor` touches it. For something that moves by itself, read it from a ring buffer and call `request_redraw(ui)` on each pass, which brings the next pass about 30 ms later: a scope of 800 x 400 with 799 anti-aliased line segments took 1.2 ms a frame here, drawing and `XPutImage` together, under Xvfb. Only the left button and the wheel arrive, with no modifier keys; `mouse_in` and the fields are in logical pixels whatever the scale.

**Text** is Noto Sans, drawn by [libs/font](../font/README.md) in pure Jai (TrueType outlines, kerning, an exact-area rasterizer in integer arithmetic, a glyph cache per editor), and built into the plugin, so a plugin reads no font files. Noto Sans is under the SIL Open Font License 1.1, which must go with it: `build_plugin` copies [libs/font/data/OFL.txt](../font/data/OFL.txt) to `<name>-licenses/NotoSans-OFL.txt` beside the plugin; ship it with the plugin. `label_width(ui, text)` measures a label. The fallback, `ui.text_style = .BITMAP`, is Daniel Hepper's [font8x8](https://github.com/dhepper/font8x8) (commit `8e279d2`), printable ASCII, at a whole number of pixels per font pixel, which is in the public domain, as its README and header say: it's based on Marcel Sondaar's font8x8 and IBM's public-domain VGA fonts.

**Deterministic rendering.** Shapes are anti-aliased by exact coverage at each pixel's centre, with only +, -, *, / and sqrt, which IEEE 754 rounds the same everywhere, and polynomials of its own for sin, cos and atan2 rather than libm, whose results differ between platforms. So a render is the same, pixel for pixel, on all five platforms, and the tests compare against golden images exactly (QOI files in tests/golden/; a mismatch writes the actual image as QOI and PNG beside it). That held in CI on all five platforms (run 47639834088).

**What a plugin needs at run time for its editor:** on Linux, libX11, which is loaded with dlopen when an editor first opens, so a plugin without one still loads (it just has no editor); on Windows, user32 and gdi32; on macOS, AppKit, Core Graphics and libobjc, which every Mac has.

### Display scale

The editor draws at a scale: the canvas is that many times its logical size, and input is divided by it. Where the scale comes from, first that applies ([gui/scale.jai](gui/scale.jai)):

1. **The user's own choice**, on Linux and Windows. A right click on an editor's background opens a menu with Automatic and sizes from 75% to 300%. The choice holds for every plugin built with this library: it's one number in `~/.config/jai-audio-plugins/scale` (or under `$XDG_CONFIG_HOME`), on Windows in `%APPDATA%\jai-audio-plugins\scale`. Editors read it when they open. Automatic deletes the file. `JAI_PLUGIN_SCALE=1.5` in the environment wins over it, for a try. A choice made in an open editor holds for that editor in any case, also if the file can't be written, which is then said on standard error. The standalone program has the menu too. The menu's first line says what Automatic means there and who said so, such as "Auto 100%: host", which tells you what a DAW does. "GTK" and "Qt" are their variables below, "settings" is XSETTINGS, and "unknown" is that nobody said any. See [A plugin's own control for the scale](#a-plugins-own-control-for-the-scale).
2. **The host's own value**, whenever it gives one, and from then on: CLAP `gui.set_scale` (not on macOS, where CLAP says to ignore it), VST3 `IPlugViewContentScaleSupport::setContentScaleFactor` (offered on Linux and Windows), LV2 the option `ui:scaleFactor`. A host that sends 1 gets 1.
3. **The system**, asked when the editor is made, again when it opens in the host's window, and when the platform says it changed while open:
   - **Linux (X11):** the DPI is `Xft.dpi` from the root window's RESOURCE_MANAGER property (what `XResourceManagerString` and `xrdb -query` show; the resource is fontconfig/Xft's, see `man 3 Xft` and `fonts-conf(5)`), else `Xft/DPI` from the XSETTINGS manager (in 1024ths of a dot per inch, as the [XSETTINGS registry](https://www.freedesktop.org/wiki/Specifications/XSettingsRegistry/) defines it, in the layout of the [XSETTINGS specification](https://specifications.freedesktop.org/xsettings-spec/)), else 96; the scale is the DPI over 96. Then if `GDK_SCALE` (a whole number) or `GDK_DPI_SCALE` is set, the scale is multiplied by both, as GTK scales its windows by the first and its text by the second ([GTK 3, Running GTK Applications](https://docs.gtk.org/gtk3/running.html)); otherwise, if `QT_SCALE_FACTOR` is set, by that, as Qt applies it on top of the screen's factor ([Qt, High DPI](https://doc.qt.io/qt-6/highdpi.html)). GTK's and Qt's aren't multiplied together: a desktop that exports both means one scale. If nobody says a DPI, and the environment nothing but 1, the scale is a guess from the monitor that the editor is on: its dots per inch, from RandR's pixels and millimetres, over 96 and rounded to a whole number. So 1080p at 24 inches and 1440p at 27 give 1, and 4K at 27 inches gives 2. That's for desktops that leave X11 windows alone and tell them nothing. So GTK's documented pairing, Xft.dpi 192 with GDK_SCALE=2 and GDK_DPI_SCALE=0.5, is 2, and an exported GDK_SCALE=1 keeps Xft.dpi's scale but hides QT_SCALE_FACTOR. X11 has one scale for every monitor. With no X server to ask (none, or Xvfb resetting after its last client left), the environment's scale still counts, on 96 DPI, and VST3's getSize asks again next time rather than keep that answer. A change while open is seen through PropertyNotify on the root (xrdb) and on the XSETTINGS manager's window (one that starts later isn't watched); the screen's physical size (Xvfb's `-dpi`, `DisplayWidthMM`) isn't used, since X servers commonly report 96 whatever the screen.
   - **Wayland:** plugins run under XWayland, whose X11 apps see what the compositor gives XWayland. By the compositors' own descriptions (not checked here): by default GNOME and KDE Plasma report 96 to X11 apps and the compositor stretches their windows, so the editor is drawn at 1 and comes out the right size but soft; KDE Plasma's "Legacy applications (X11): Apply scaling themselves" and GNOME's `xwayland-native-scaling` (GNOME 47 and later) instead run XWayland at the screen's pixels and set Xft.dpi to 96 times the scale (144 at 150%), which the editor follows sharply. Sway and other wlroots compositors stretch X11 windows; whatever Xft.dpi the user sets is used. Hyprland with `force_zero_scaling` leaves them at the screen's pixels and sets no Xft.dpi, so the guess from the monitor counts, or the user's choice.
   - **Windows:** `GetDpiForWindow` of the host's window over 96 (`GetDpiForSystem` before there is one; both looked up at run time, 96 on Windows before 10). That's the DPI in the host window's awareness context, so it's right in every case the plugin can't change: a per-monitor aware host gets its monitor's scale; a system-aware host the primary screen's at sign-in, with Windows stretching the window on another; a DPI-unaware host 96, with Windows stretching its whole window, editor included (soft, but the right size). A plugin can't make an unaware host's child window sharp: its window must share the parent's awareness. `WM_DPICHANGED_AFTERPARENT`, and a look at the parent's DPI on each 30 ms tick (for hosts that move between monitors without telling children), catch a change while open.
   - **macOS:** the window's `backingScaleFactor` (the main screen's before there's a window), again on `viewDidMoveToWindow` and `viewDidChangeBackingProperties`. The view's frame stays in points; the canvas is drawn at the backing scale into that frame, so one canvas pixel is one screen pixel. That was already so; the backing-change method is new.
4. Otherwise 1. The scale is clamped to 0.5 to 4.

**A host that resizes the window scales what's in it,** on Linux and Windows: every editor without `EDITOR_LIMITS` can be dragged to any size from half to four times its own, and keeps its shape (CLAP `can_resize` with an aspect ratio, VST3 `canResize` and `checkSizeConstraint`). That holds until the host says another scale or the user chooses one. Whether the edge can be dragged is up to the host. To make an editor larger, drag a corner: it takes the largest size that fits, so one edge alone can't. On macOS sizes are points, and only editors with `EDITOR_LIMITS` can be resized.

The LV2 UI does the same, and tells the host its size through `ui:resize` when it opens and when the scale changes. It can't be resized by the host.

#### A plugin's own control for the scale

The menu is part of every editor, the generic one and a plugin's own. A right click on a knob, a switch, a slider, or anything that [`mouse_in`](gui/ui.jai) was asked about doesn't open it: those are kept for the plugin, and for a host's menu for a parameter. If your `editor` asks `mouse_in` about its whole area, the menu never opens.

```jai,ignore
EDITOR_SCALE_MENU :: false;     // in your plugin's struct: no menu

editor :: (p: *My_Plugin, ui: *Ui) {
    // ui.scale is the scale that this pass is drawn at, whoever said it. user_scale() is the user's choice, or 0 for Automatic.
    if mouse_in(ui, 10, 10, 60, 20) && ui.pressed choose_user_scale(ui, 1.5);     // 0 for Automatic
}
```

`choose_user_scale` writes the same file as the menu, so it's the user's choice for all these plugins.

**Sizes reported to the host**, at that scale: CLAP `get_size` in pixels on Linux and Windows, points on macOS; VST3 `getSize` in pixels with the content scale (points on macOS). When the system's scale changes the size while the editor is open, the editor redraws at the new scale and asks the host: CLAP `host_gui.request_resize`, VST3 `IPlugFrame::resizeView`. After a host's own scale, CLAP and VST3 hosts ask for the size themselves.

**Verified where:** the detection tests and goldens run on every platform the workflow runs; on Linux, real X11 windows under Xvfb as listed in the tests above, with the scale each path gave printed in the test output. On Windows and macOS CI runs the same tests with real windows on the runner's display, which is the checks those platforms have in the list above: CLAP set_scale and VST3's setContentScaleFactor on Windows, and on macOS the scale the view draws at against its window's backingScaleFactor. A system scale that changes while the editor is open is checked on Linux only, and there's no real HiDPI screen anywhere.

**Limits:** one layout per generic editor, which scales (see [Display scale](#display-scale)) and doesn't reflow (see [Resizing](#resizing) for a layout that does); no keyboard input, text entry or tooltips; X11 only on Linux, not Wayland (hosts run plugins under XWayland); a CLAP floating window isn't offered; the scroll wheel on macOS isn't tested, since a test can't make a scroll event with a delta.

## Examples

Each exports every format (CLAP, VST3, LV2, and AU on macOS), builds with `jaic examples/<name>/build.jai -import_dir ..` from this folder, and is tested through the test host (`tests/examples.jai` and `tests/faust_reverb.jai`, run from the one shared test) and validated in CI by clap-validator, pluginval (VST3, AU), Steinberg's validator and `auval`.

| Example | What it is | AU codes |
|---|---|---|
| [gain](examples/gain/gain.jai) | One parameter in dB, on every channel | `aufx zamn Jail` |
| [faust_lowpass](examples/faust_lowpass/lowpass.jai) | Faust's `fi.lowpass(1, cutoff)`, compiled ahead of time | `aufx lb9c Jail` |
| [faust_reverb](examples/faust_reverb/reverb.jai) | Faust's `re.zita_rev1_stereo` with a dry/wet mix: six controls, stereo, 2 MB of state, a 12 s tail | `aufx u83d Jail` |
| [synth](examples/synth/synth.jai) | Up to 16 voices of sine or saw, linear attack and release, the oldest voice stolen | `aumu 665f Jail` |
| [faust_jit](examples/faust_jit/README.md) | A Faust program compiled at run time from `FaustJit.dsp` beside the plugin, its controls as parameters (`runtime_params`). Needs bindings/faust's archive, is about 78 MB, links LGPL libfaust; tested and validated by its own workflow, audio-plugin-faust-jit.yml | `aufx 9z6c Jail` |
| [denoise](examples/denoise/README.md) | RNNoise noise suppression for voice through bindings/rnnoise, one denoiser per channel, with Mix; reports its 1440-sample latency at 48 kHz and passes audio through at other rates. Needs bindings/rnnoise's archive; tested and validated by its own workflow, audio-plugin-denoise.yml | `aufx vw9c Jail` |

To try one in a DAW, follow [Testing in a DAW](#testing-in-a-daw) with its name in place of Gain: the steps for CLAP, VST3 and AU are the same.

### The Faust lowpass: Faust ahead of time

The DSP is [lowpass.dsp](examples/faust_lowpass/lowpass.dsp). Faust's JIT would put libfaust and LLVM, about 100 MB, in every plugin, so instead Faust's LLVM backend compiles it once, by maintainers, and the plugin links only what it generated:

Both steps are [tools/faust_aot.jai](tools/faust_aot.jai), which the reverb uses too: `jaic tools/faust_aot.jai -interp -- examples/faust_lowpass/lowpass.dsp` from this folder.

1. `tools/faust_aot/faust_to_ir.jai` (needs [bindings/faust](../../bindings/faust/README.md)'s archive) compiles `lowpass.dsp` with libfaust and writes `faust/lowpass.ll`, the DSP as LLVM IR, and `faust/dsp.jai`: Jai declarations for its `compute`, `instanceConstants`, `instanceClear` and `classInit`, and its state size (28 bytes) and control offsets from Faust's JSON.
2. `tools/faust_aot/ir_to_objects.jai` (needs [bindings/llvm-faust](../../bindings/llvm-faust/README.md)'s archive, and Zig for `zig ar`) compiles the IR for all five platforms from one machine and archives each, in `faust/lib/<platform>/`: about 6 KB each. They aren't in git: they're published in this repository's `audio-plugin` release, and `jaic build.jai -interp -- libs audio-plugin` fetches them.

Building the plugin then needs nothing but Jacket and a linker, like any other: no C compiler, Faust, LLVM or archives of theirs. The only things the generated code calls are `tanf` from libm (and, on Windows, the CRT's `_fltused`), which `nm` shows. The plugin's struct holds the Faust state; its `Cutoff` parameter is written into that state at the offset Faust's JSON gave before each stretch of `compute`, so automation is sample-accurate, and a `#run` stops the build if the parameter and the Faust control disagree. Two separate programs, because libfaust's archive contains its own copy of LLVM, which would clash with llvm-faust's in one program.

**License.** What's in the plugin is code the Faust compiler generated from `lowpass.dsp`. libfaust itself is LGPL-2.1-or-later, and none of it is linked. The Faust libraries the DSP imports state their terms: `fi.lowpass` and `tf1s` are "LicenseRef-STK-4.3" (the STK 4.3 license, MIT-style: its text is in filters.lib's "STK 4.3 License" section, and asks for the copyright and permission notice to go with copies), `_tanhalf` MIT, and maths.lib "LGPL-2.1-or-later-with-Faust-exception", whose exception (maths.lib, lines 50 to 58 of the copy embedded in Faust 2.95.5) reads: "As a special exception, you may create a larger FAUST program which directly or indirectly imports this library file and still distribute the compiled code generated by the FAUST compiler, or a modified version of this compiled code, under your own copyright and license. [...] In particular the resulting compiled code has no obligation to be LGPL or GPL." So nothing LGPL is in the binary, and the generated code's terms are ours (MIT here), with the STK notice kept: it's in [NOTICE](examples/faust_lowpass/NOTICE), which should go with a distributed build of this plugin.

**Checked:** its gain at 100, 1000, 4000 and 12000 Hz, from a Hann-windowed DFT of a second of sine at 48 kHz, against the analytic response of the prewarped bilinear lowpass, 1/sqrt(1 + (tan(pi f/SR)/tan(pi fc/SR))^2) (0.99505, 0.70711, 0.23761, 0.06540 at fc = 1000 Hz, from Python), within 2e-4; -3.0103 dB at its cutoff after the cutoff is moved to 4000 Hz; and -3.01 dB at its default cutoff through the VST3 and AU hosts as well.

**For your own DSP:** that reasoning holds only for the functions a DSP uses. Some of Faust's library functions declare GPL or AGPL licenses, among them `co.FFcompressor_N_chan`, `co.limiter_lad_stereo`, `re.vital_rev`, `ba.tabulateNd` and the `ba.sliding` functions. [bindings/faust's License section](../../bindings/faust/README.md#license) names them all and says how to check. The license metadata in `lowpass.ll` and `reverb.ll` lists only the Faust exception, STK-4.3 and MIT. No build step here warns about the others yet.

### The Faust reverb: a larger DSP through the same tool

[reverb.dsp](examples/faust_reverb/reverb.dsp) is Faust's `re.zita_rev1_stereo`, Julius Smith's Faust version of Fons Adriaensen's zita-rev1: the input delayed, spread over an 8-line feedback delay network with an allpass diffuser in each line and a Hadamard matrix between them, each line's loss set so the sound falls 60 dB in a given time, in two bands; then a linear dry/wet mix. It's here for what the lowpass doesn't show: six controls (Pre-delay 20 to 100 ms, Low crossover 50 to 1000 Hz, Low decay and Mid decay 1 to 8 s, HF damping 1500 to 23520 Hz, where the decay is half the mid band's, and Mix 0 to 100 %), stereo, 2 MB of state (the delay lines, sized for up to 192 kHz, allocated in `activate`), and a tail, which the plugin reports: `tail_seconds = 12.1` in its `Plugin_Info`, the longest decay falling 90 dB, given to hosts as CLAP's `tail` extension, VST3's `getTailSamples` and AU's TailTime. Pre-delay isn't latency: the dry signal isn't delayed, so the plugin reports none. Controls aren't smoothed: a jump in Mix or a decay time is a step at its sample. The dry gain is `select2(percent < 100, 0, 1 - wet)` rather than `1 - wet`: Faust computes wet as percent x 0.01f, and on arm64 LLVM fused 1 - 100 x 0.01f into one multiply-add, leaving 2.2e-8 of dry signal at Mix 100 (CI run 47647388438); Faust rewrites (100 - percent)/100 into the same form, so the select is what holds.

`jaic tools/faust_aot.jai -interp -- examples/faust_reverb/reverb.dsp` made `faust/`. Its archives, published on the `audio-plugin` release, are 22,438 bytes (linux-x64), 16,078 (linux-arm64), 14,824 (macos-arm64), 18,080 (macos-x64) and 24,332 (windows-x64): 96 KB together, with 99 KB of IR beside them. The generated code calls `expf`, `cosf`, `tanf`, `floorf` and `memset` from the C library (and `_fltused` on Windows), nothing else. The plugin struct holds one field per control, in the order of the Faust sliders, and writes them into the DSP's memory at the offsets in `faust/dsp.jai` before each stretch of `compute`; a `#run` stops the build if a parameter's name, range, default or unit differs from its slider's.

**License.** As for the lowpass, the plugin holds only code the Faust compiler generated, and nothing LGPL. The Faust library functions it uses are under STK-4.3 (the zita functions, in reverbs.lib's "jos section"; `allpass_comb`, `lowpass`, `lowpass0_highpass1` and `tf1s` in filters.lib; `smooth` in signals.lib's "jos section"), MIT (`_tanhalf`), or LGPL-2.1-or-later with the Faust exception, which leaves the compiled code's license to its author (stdfaust.lib, maths.lib, platform.lib, delays.lib, routes.lib, and the GRAME parts of signals.lib and basics.lib). Each is listed in [NOTICE](examples/faust_reverb/NOTICE), with the STK notice that should go with a distributed build. No code of zita-rev1 itself (GPL) is used: reverbs.lib's version is a Faust implementation of its design.

**Checked** (`tests/faust_reverb.jai`), against values worked out from the design as reverbs.lib documents it, not from Faust's code:

- the six parameters' names, ranges, defaults and text;
- Mix 0: the output is the input to the bit, a second of different noise on each channel;
- Mix 100: no dry signal, exactly; the response at Pre-delay 100 ms is the one at 20 ms moved 3840 samples (80 ms of input delay) later, within 1e-18 (the loops' 1e-20 offsets against denormals start at the reset, not the impulse), and exactly 0 before; its first echo comes within the longest diffusion allpass (1517 samples) of the input delay (at 646 samples, the 13.5 ms allpass);
- Mix moving from 0 to 100 at sample 300 of a block: the input exactly before it, exactly 0 after (the reverberation hasn't started);
- decay: the T60 measured from the impulse response (both channels, octave band, Schroeder integral, -5 to -35 dB) against each loop's T60 worked out from its length, the decay settings and the shelf and damping filters' formulas, which bound it since the matrix is orthogonal: with one decay time of 1, 2.5 and 8 s at 1 kHz; 6 s low and 1.5 s mid with a 500 Hz crossover at 63 Hz and at 2 kHz; and damping at 4 kHz shortening the 4 kHz band's decay to under 0.7 of the 500 Hz band's (3 s), the formula giving 1.5 s at 4 kHz itself. The tolerance is 10% outside the loops' range: a loose check of the design, while the strict check of the pipeline is the comparison with libfaust below. Measured on linux-x64: 1.059 s at 1 s (6.5% over the slowest loop's 0.994 s), 2.541 at 2.5, 8.127 at 8, 5.785 at 63 Hz (loops 5.65 to 5.93), 1.828 at 2 kHz (1.41 to 1.76). It's above the range because the loops' formula treats each allpass as a plain delay, where an allpass comb holds energy in a lossless loop of its own; 5%, the first tolerance written, failed at 1 s;
- silence into a fresh instance: exactly 0 for 4618 samples, until the 1e-20 that each loop adds against denormals (reverbs.lib line 359, `staynormal`) comes round the shortest feedback path (6136 - 1517 samples, less Faust's one-sample `~`), then under 1e-18 (3.5e-20 measured), no NaN, infinity or denormal; after a second of loud noise and a reset, the same output to the bit, so the reset clears all the state; a second of loud noise at the longest decays then 30 s of silence: the tail falls below 1e-6 (9e-11 measured), with no NaN, infinity or denormal on the way. The adapters run blocks with denormals flushed, so the last shows the output stays clean, not that the DSP would without that;
- the archives against libfaust itself (`tests/faust_aot_check`, run in CI after fetching bindings/faust's archive, as for examples/faust_jit; skipped, saying so, without it): reverb.dsp compiled at run time by libfaust's LLVM JIT and by its interpreter, and Reverb.clap, render a second of stereo noise and an impulse, with every control off its default and all six changed half way, and must agree within 1e-5 of the peak, sample for sample. They differ by 4.5e-8 (1.1e-7 of the peak) on linux-x64: not bit-exact, since the JIT targets the host CPU (fused multiply-adds) where the x64 archives target a generic one, and Faust's IR lets LLVM reassociate. Two mutations fail it: Low and Mid decay's offsets swapped in faust/dsp.jai (0.34 of the peak), and reverb.dsp's wet gain changed by 1% without regenerating the archives (3.7e-3);
- the tail reported: 580,800 samples at 48 kHz through CLAP and VST3, 12.1 s through AU;
- through the VST3 and AU hosts, at the defaults: an impulse gives 0.75 (the dry 75%) and then exactly 0 for the 960 samples of input delay, then reverberation.

### The synth

`Voices` (1 to 16) limits polyphony: a note with no free voice takes the oldest one, which is reported with a NOTE_END at the same sample. Notes come as note events or MIDI (note on with velocity 0 is a note off) at their own samples; each voice's end is reported with NOTE_END where the format has one. Its parameters: Gain (dB), Attack and Release (ms, linear), Voices, Waveform (sine or band-limited saw), and Cutoff, of a two-pole lowpass in each voice. Cutoff is in keys (69 is 440 Hz), so modulation moves it by as many semitones everywhere. At its highest, 136, the filter is open and changes nothing. A CLAP host can modulate Gain and Cutoff for each note: see [Modulation](#modulation).

**Checked:** A4, A5 and C4 at 440, 880 and 261.6256 Hz within 0.01 Hz, from interpolated zero crossings over a second (equal temperament, A4 = 440 Hz); a note on at sample 100 silent before it, at sin(2 pi 440/48000) on sample 101, and silent again from a note off at sample 300, with NOTE_END there; a 100 ms release ending 4800 samples after its note off and half way down in the middle; with two voices, a third note stealing the first, whose 261.6 Hz component then measures under 0.001 while the other two stay at 0.5; and A4 at 440 Hz through the VST3 and AU hosts. Through CLAP: offsets for a note id, a key, a channel and all voices, on the level of two notes at once, with the saved state and the host's reading of the values unchanged; a filter two octaves below one of two notes takes 24.1 dB of it and nothing of the other; a note in a stolen voice, and one of the same key that starts again, have none of the earlier note's offset.

## Testing in a DAW

**What's known from a DAW so far** (December 2026, builds of commit 0342006): in Bitwig Studio on Linux, on a Wayland desktop where editors run through X11, all eleven example and test plugins load. Every editor that was opened came up too small for the screen, which is why there's now a choice of scale: see [Display scale](#display-scale). A modulator on the gain plugin's Gain changes the sound, and the knob doesn't move with it. Formats, automation, saved projects and the other plugins' sound haven't been checked there. Nothing is known from other DAWs.

To try one:

1. Build it: `jaic examples/gain/build.jai -import_dir ..` from this folder, on the platform you'll test.
2. Copy `examples/gain/Gain.clap` (a folder on macOS) to the CLAP folder: `~/.clap` on Linux, `~/Library/Audio/Plug-Ins/CLAP` on macOS, `C:\Program Files\Common Files\CLAP` on Windows.
3. In a CLAP host (Bitwig Studio, REAPER, FL Studio 2024 or later, Studio One 6.5 or later), rescan plugins and add "Jai Gain" from "jai-libs" to an audio track.
4. Check: the level drops by 6 dB at Gain -6.02; automating Gain moves the level smoothly and at the right place; saving and reopening the project restores the value; the host's plugin scanner reports no errors.

For VST3:

1. Build as above; it writes `examples/gain/Gain.vst3`, a folder on every platform.
2. Copy the whole `Gain.vst3` folder to the VST3 folder: `~/.vst3` on Linux, `~/Library/Audio/Plug-Ins/VST3` on macOS, `C:\Program Files\Common Files\VST3` on Windows.
3. Open it in a host and rescan:
   - **REAPER** (all three platforms): Options > Preferences > Plug-ins > VST, "Re-scan", then add "Jai Gain" from the FX browser's VST3 list.
   - **Bitwig Studio** (all three): Settings > Locations, check the VST3 folder is listed, rescan, then find "Jai Gain" under jai-libs in the browser.
   - **Ableton Live** (macOS, Windows): Preferences > Plug-Ins, turn on "Use VST3 Plug-In System Folders", "Rescan", then Plug-Ins > jai-libs > Jai Gain.
   - **Cubase or Nuendo** (macOS, Windows): Studio > VST Plug-in Manager shows "Jai Gain" under Fx; if it's in the blocklist, the reason is shown there. Cubase is Steinberg's own and the strictest about VST3.
4. Check the same as for CLAP, plus: the plugin is listed under the Tools or Fx category, its one parameter shows as "Gain" in dB, and a project saved with it in one host opens with the same value in the same host.

Report what host, version and platform you used, and what happened.

**Audio Units, on macOS, in Logic Pro, GarageBand or REAPER.** Not done by us either:

1. Build as above on a Mac; you get `Gain.component` beside `Gain.clap`.
2. Copy it: `cp -R examples/gain/Gain.component ~/Library/Audio/Plug-Ins/Components/`, then `killall -9 AudioComponentRegistrar` so the system notices it.
3. Check the system sees it: `auval -v aufx zamn Jail` should end with AU VALIDATION SUCCEEDED. For the probe, an instrument, `auval -v aumu qmys Jail`.
4. Logic Pro: open Plug-in Manager (Logic Pro > Settings > Plug-in Manager), find "jai-libs: Jai Gain", and if it isn't marked as passed, select it and click "Reset & Rescan Selection". On an audio track, add it from Audio Units > jai-libs. GarageBand: add it from the track's Plug-ins area, under Audio Units. REAPER: Options > Preferences > Plug-ins > AU, then pick it from the FX browser's AU list.
5. Check, as for the other formats: Gain at -6.02 halves the level; automation moves it at the right place (Audio Units get sample offsets, so it should be exact); saving and reopening the project restores the value; for the probe on a software instrument track, notes from the keyboard or a region reach it (its output 1 shows the key).

Report the host, its version, macOS version, Mac (Intel or Apple silicon) and what happened.

### Sidechain, MIDI controllers, latency and resizing in a DAW

Not done by us. Build `tests/features/build.jai` and `tests/features/resizing/build.jai` as above and install `Features` and `Resizing`.

1. **Sidechain** (REAPER, Bitwig, Cubase for VST3; REAPER, Bitwig for CLAP): route a track to the plugin's "Sidechain" input. Output 2 (right) shows that signal instead of a steady -1 (keep the monitors off, it's full scale: watch a meter).
2. **Pitch bend and mod wheel in VST3:** the plugin sends MIDI back unchanged: put it before an instrument or a MIDI monitor, move the wheels, and see them come out. Check the host's parameter list doesn't show "MIDI 0" and so on.
3. **Latency:** change Lookahead while playing. The host should restart the plugin and show the new latency, and compensate. In VST3 with the editor closed it may wait for the next call on the main thread.
4. **Transport:** set Show to 1, and watch the Beats and Tempo values in the host's generic view (VST3) while playing, stopping and looping.
5. **Resizing:** drag `Resizing`'s window edge, from 200 x 100 to 600 x 400: the knob stays centred, and the size lasts through closing and opening the editor.

Report the host, version and platform, and what happened.

### Factory presets in a DAW

The test host and validators prove the calls. Only a host can show what it does with them. Build `tests/features/presets` (`jaic tests/features/presets/build.jai -import_dir ..`), which has four: Init, Half, Bright Band and Quiet; Half is Gain -6.02 dB and Mode Hard.

1. **The selector, anywhere.** Open the plugin's editor. Press `>`: the name goes to Half and the Gain and Mode knobs move; with a tone playing, it's 6 dB quieter at once with no click from a half-applied preset. Move Gain: the name says Custom. Press the name and pick Quiet from the list.
2. **Undo and automation.** In a host with automation write on, press `>`. It's expected to record each changed parameter as a touch, as a knob's would be. Say if the host's undo list is flooded.
3. **CLAP, a host with a preset browser (Bitwig Studio's is the one to try first).** The four presets are listed under the plugin as factory content, with no files. Loading one from the browser moves the editor's knobs and name, and the host's own parameter display. Pick one in the editor: does the browser follow?
4. **CLAP, while dragging.** Hold a knob, and load a preset from the browser with a shortcut or a second pointer if the host can: the knob stops following the mouse, and no gesture stays open.
5. **Audio Units, Logic Pro and GarageBand.** The presets are under Factory in the header's menu. Pick one: the knobs move, and the name in the menu is right. Save the project with Half loaded, then reopen it: the sound's the same, and the menu's name is Half. Logic's plugin header has its own compare and copy: say if those misbehave.
6. **LV2, Ardour or Carla.** The four are in the plugin's preset menu, and picking one moves the editor's knobs.
7. **450 parameters.** `tests/features/presets/many`: pick Ramp and see whether the host stalls. Each is a gesture from the editor.

Nothing here has been tried in a DAW.

### The lowpass's logarithmic cutoff in a DAW

Not done by us either. examples/faust_lowpass's Cutoff is `scale=log` over 20 to 20000 Hz. Build it with `jaic examples/faust_lowpass/build.jai -import_dir ..`, install `Lowpass.vst3` and `Lowpass.clap` as above, and put "Jai Faust Lowpass" on a track with a bright sound (noise, or a mix):

1. **VST3** (REAPER, Bitwig, Live, Cubase): open the host's generic controls for it (REAPER: the FX window's "UI" button; Live: the device's generic view; Cubase: "Switch to generic editor"). With the Cutoff slider at its middle it should read about 632.5 Hz, a quarter of the way about 112 Hz and three quarters about 3557 Hz, each quarter a factor of about 5.6 (linear would be 5015, 10010 and 15005 Hz). Turn the plugin's own knob half way: about 632.5 Hz too.
2. Draw an automation lane for Cutoff from bottom to top in a straight line: the sound should brighten at an even rate through the octaves, and the lane's middle should be about 632.5 Hz.
3. **CLAP** (Bitwig, REAPER): the plugin's own knob is logarithmic as in VST3, but the host's generic slider and automation lane are linear in Hz (about 10010 Hz at the middle), since CLAP can't describe a curve. A project saved in any format keeps the same Hz.
4. **AU** (Logic, on a Mac): the generic view's Cutoff slider should be logarithmic.

The reverb's Low crossover (50 to 1000 Hz) and HF damping (1500 to 23520 Hz) are logarithmic the same way: about 224 Hz and 5940 Hz at their middles.

### The reverb in a DAW

Not done by us either. Build it with `jaic examples/faust_reverb/build.jai -import_dir ..`, install `Reverb.clap`, `Reverb.vst3` or `Reverb.component` as above, put "Jai Faust Reverb" on a track with a dry, percussive sound (a snare or hand claps), and check:

1. At Mix 0 the sound is unchanged (null it against a copy of the track with one polarity flipped: silence); at 100 there's no dry sound left.
2. Pre-delay: the reverberation starts later as it goes from 20 to 100 ms; the dry sound doesn't move, and the host reports no latency (no plugin delay compensation is applied).
3. Mid decay at 1 s and then 8 s: the tail after a hit lasts about that long to fall away; Low decay above Mid decay leaves a boomy tail, and HF damping at 1500 Hz a dark one.
4. Stop sending audio (end the clip, or bypass the source) with a long decay: the tail rings out rather than being cut. Hosts that stop processing silent plugins (Cubase and Nuendo for VST3, Logic for AU, Bitwig) should keep it running for its reported 12.1 s.
5. Bouncing or rendering past the end of the clip keeps the tail (REAPER: "Tail" in the render dialog; Logic: "Include Audio Tail").
6. The editor shows six knobs, in two rows, with the names and units above; automation of Mix moves at the right place; saving and reopening the project restores all six.

Report what host, version and platform you used, and what happened.

### LV2 in a DAW

Not done by us: we haven't loaded these plugins in any DAW. LV2 is mostly a Linux format, but Ardour, Carla and REAPER load it on macOS and Windows too. To try one:

1. Build it: `jaic examples/gain/build.jai -import_dir ..` from this folder, on the platform you'll test. You get `examples/gain/Gain.lv2/`, a folder on every platform.
2. Copy the whole folder to an LV2 folder: `~/.lv2` on Linux, `~/Library/Audio/Plug-Ins/LV2` on macOS, `%APPDATA%\LV2` (or `C:\Program Files\Common Files\LV2`) on Windows. Check what the system sees, where lilv's tools are installed (`lilv-utils` on Debian and Ubuntu, `lilv` in Homebrew): `lv2ls | grep jai-libs` lists `urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain`, and `lv2info` on that URI shows its ports and its editor.
3. Open it in a host and rescan:
   - **Ardour** (Linux, macOS, Windows): Window > Plugin Manager, "Rescan" if it isn't listed; then on an audio track's mixer strip, New Plugin > Plugin Selector, search "Jai Gain", type LV2. Double-click it for the editor; Edit with generic controls is in its context menu.
   - **Carla** (Linux, macOS, Windows): Add Plugin, refresh with LV2 ticked, pick "Jai Gain"; "Show custom GUI" opens the editor, the plugin's own window shows the generic controls.
   - **REAPER** (Linux, macOS, Windows): Options > Preferences > Plug-ins > LV2, check the folder is on the LV2 path, "Re-scan", then add "LV2: Jai Gain (jai-libs)" from the FX browser.
   - **jalv** (Linux), the quickest: `jalv.gtk3 urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain` with JACK running, or the console `jalv -c gain_db=-6.0206 <URI>`.
4. Check: Gain at -6.02 halves the level; automating it changes the level at block starts (LV2 control ports have no sample offsets); saving and reopening the session restores the value; the editor's knob and the host's own control for Gain move together, both ways; closing and reopening the editor shows the current value; for the probe (`tests/probe`, `urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.probe`), an instrument, notes from a MIDI track reach it (its output 1 shows the key); for the delay (`tests/latency`), the host shows 48 samples of latency at 48 kHz and compensates for it.

Report the host, its version, platform and what happened, and whether the editor opened embedded.

### Editors, in each format

Not done by us: we haven't opened these editors in any DAW. For each format, with the plugin installed as above:

1. **Open** the plugin's editor (CLAP and VST3 in Bitwig Studio or REAPER; AU in Logic Pro, GarageBand or REAPER on macOS). The gain example shows one knob, "Gain", under a header reading "Jai Gain" and "jai-libs"; the synth shows its own layout, titled "JAI SYNTH".
2. **Drag** the Gain knob up and down: the value under it changes, the sound follows, and the host's own control for Gain (its generic view, or the automation lane) moves with it. Double-click it: it goes back to 0.00 dB. Turn the mouse wheel over it: 1.68 dB a notch.
3. **Automate**: record a drag as automation (the host should show one gesture per drag), then play it back with the editor open: the knob should follow the automation.
4. **Resize**: drag the window's edge, if the host lets you (not on macOS, and not in LV2). The contents scale and keep their shape. Then right-click the editor's background and choose a size, and Automatic again.
5. **Close and reopen** the editor a few times, and with audio playing: it should come back showing the current values.
6. **HiDPI**: on a Retina Mac, or with display scaling at 200% on Windows or Linux, the editor should be sharp and the same size relative to the host's own controls. See [Display scale](#display-scale) for where the scale comes from, and [Editor scale, in each host](#editor-scale-in-each-host) for the steps.

### Editor scale, in each host

Not done by us in any DAW. The gain example's editor is 120 x 152 at 100%: expect 150 x 190 at 125%, 180 x 228 at 150%, 240 x 304 at 200%, as the host shows it. For each, check the size, that the knob follows a drag under the pointer, and that changing the scale with the editor open resizes it (or closing and reopening does).

**Linux** (X11 session, or Wayland with the X11 apps' scaling described above). Set the scale one of these ways, then start the host from that environment:
- the desktop's display scaling (GNOME: Settings, Displays, Scale; KDE: Display Configuration, Scale), which sets Xft.dpi or XSETTINGS; check with `xrdb -query | grep dpi`;
- or by hand: `echo 'Xft.dpi: 120' | xrdb -merge` for 125% (144 for 150%, 192 for 200%), which also works with the editor open;
- or, per host process, `GDK_SCALE=2` (200%) or `QT_SCALE_FACTOR=1.5`, with `GDK_SCALE` unset for the latter (some desktops export `GDK_SCALE=1`, which takes precedence).

Then:
1. **REAPER** (CLAP, VST3): open the gain plugin in each format. REAPER may send its own scale (Preferences, General, Advanced UI/system tweaks, "HiDPI mode"): if it does, the editor follows REAPER's, not the system's; report which.
2. **Bitwig Studio** (CLAP, VST3; Settings, Display: its own scale): check the editor matches Bitwig's controls at each system scale, and whether changing Bitwig's own scale changes the editor (that would be set_scale or setContentScaleFactor).
3. **Ardour** (VST3 via its embedded editor; Preferences, Appearance, "GUI and font scaling"): Ardour's own scaling likely isn't passed to plugins, so expect the system's.
4. **Carla** (CLAP, VST3, as a standalone and as a plugin in another host): Carla is Qt, so try `QT_SCALE_FACTOR` as well as Xft.dpi.

**Windows** (one host, such as REAPER): Settings, System, Display, Scale at 125%, 150%, 200%. In REAPER, the result depends on its DPI awareness (Preferences, General, Advanced UI/system tweaks): per-monitor aware should give a sharp editor at the monitor's scale, and moving it to a monitor with another scale should resize it; otherwise it's at the system scale or stretched by Windows.

**macOS** (one host, such as REAPER or Logic): on a Retina screen the editor should be sharp at its 120 x 152 point size; dragging the window between a Retina and a non-Retina screen should keep it sharp on each.

Report the host, its version, platform and scale, and what happened, especially anything that differs between formats.

## Standalone

`.STANDALONE` in `formats` (`export_plugin(Gain, .{formats = .[.CLAP, .VST3, .STANDALONE]})`) also makes the plugin a program of its own: `build_plugin` compiles the source a second time, as an executable, and writes `<name>` (`<name>.exe` on Windows) beside the plugin files. Its `main` is [standalone/module.jai](standalone/module.jai)'s, which runs the plugin on the computer's audio devices through [bindings/miniaudio](../../bindings/miniaudio/README.md) (WASAPI, Core Audio, PulseAudio, ALSA or JACK), with the same core every format uses: blocks split at events, the audio-thread allocator, flush-to-zero. `libs/audio-plugin` then needs `bindings/miniaudio` beside it, and the program links miniaudio's archive statically, so it needs nothing installed (on Linux, `ldd` shows only libc and libm; libX11 and the sound libraries are loaded at run time).

```sh
Gain --list                                    # backends and devices
Gain                                           # the default devices, with the editor in a window
Gain --input-file in.wav --output-file out.wav --set Gain=-6 --seconds 5 --no-gui
Gain --state gain.state                        # loads it at start if it's there, saves it on exit
Synth --midi-file song.mid --output 2          # notes from a file, to output device 2 of --list
```

- **Audio:** an effect gets a duplex device (input and output on one clock), an instrument or a plugin fed from `--input-file` a playback device, a plugin with no outputs a capture device; miniaudio converts to the plugin's channel counts and the device's rate. `--period` (default 256 frames) and `--periods` set the latency. `--backend null` plays into nothing on a timer, for machines with no sound card.
- **Editor:** the plugin's editor (generic or its own) in a top-level window titled with its name: X11 on Linux, Win32, or AppKit with a Dock icon. Edits go to the core as a host's would. Closing the window exits; `--no-gui` runs without one, for `--seconds` or until stopped.
- **State:** `--state PATH` loads the core's state bytes (state.jai's layout, the same as every format's) at start, then `--set NAME=VALUE` applies, and the state is saved there at a clean exit: the window closed or `--seconds` done. Stopping the program with Ctrl-C saves nothing.
- **MIDI:** `--midi-file` plays a Standard MIDI File (format 0 or 1, following its tempo changes) into the plugin, each event at its own sample, notes as NOTE_ON and NOTE_OFF and the rest as MIDI. **Live MIDI input from a device isn't there yet:** it needs a separate native API on each platform (ALSA sequencer, CoreMIDI, WinMM), none of which miniaudio covers, and CI runners have no MIDI devices to test it with.
- **Output file:** `--output-file` writes what the plugin produced, as 32-bit float WAV, through a ring buffer the main thread empties, so the audio thread never waits on the disk.

**Checked** by [standalone/tests/standalone.jai](standalone/tests/standalone.jai), which builds [a gain](standalone/tests/gain/gain.jai) (CLAP and standalone from one source) and [an instrument whose output is the key held](standalone/tests/keys/keys.jai), then runs them as programs on the null device: a stereo ramp from a 16-bit WAV comes out at 10^(-6.0206/20) of itself within 1e-6, from the very first frame, then silence once the file ends; the saved state is the documented bytes, loads in a second run and gives the same output; with no state and no `--set`, the output is the input exactly; a MIDI file's notes land on frames 24000, 48000, 96000 and 144000 (480 ticks at 120 bpm, then at 60 bpm) exactly; the editor opens in a window (Xvfb on Linux); bad states, options, parameter names, values and files are refused with messages. Shifting the input or the MIDI events by a frame fails them. The workflow is [audio-plugin-standalone.yml](../../.github/workflows/audio-plugin-standalone.yml). Not checked anywhere, as CI has no sound card: real devices, the latency they reach, and dragging the editor's knobs in the standalone window by hand (the editor is the same one the format tests drag).

## License

MIT, like the rest of the repository. CLAP itself is MIT (see [bindings/clap](../../bindings/clap/README.md)); Steinberg's VST3 C API, which the VST3 adapter uses, is BSD-3-Clause (see [bindings/vst3](../../bindings/vst3/README.md)). clap-validator, which CI builds from source to run beside the plugins and never links, is MIT too; pluginval, run the same way and never linked, is GPL-3.0. The Audio Unit side uses Apple's frameworks on the user's Mac, under Apple's terms; no Apple code or headers are in this repository (see [bindings/audio-unit](../../bindings/audio-unit/README.md)). Steinberg's validator, which CI builds from vst3sdk (MIT) and runs the same way, is never linked or committed. The LV2 headers in bindings/lv2 are ISC (see [bindings/lv2](../../bindings/lv2/README.md)); lilv, lv2apply, jalv and lv2_validate (ISC) and lv2lint (Artistic-2.0), which CI installs or builds to run beside the plugins, are never linked into them; the lilv C host in tests/ links lilv only into itself. VST is a trademark of Steinberg Media Technologies GmbH; this project isn't affiliated with or endorsed by Steinberg.
