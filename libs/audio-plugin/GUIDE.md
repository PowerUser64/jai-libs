# Writing a plugin

The struct, its parameters, and what happens on the audio thread. For an overview, see [README.md](README.md).

| More | On |
|---|---|
| [STATE_AND_PRESETS.md](STATE_AND_PRESETS.md) | What a project saves, later versions of a plugin, factory presets |
| [EDITORS.md](EDITORS.md) | The generic editor, an editor of your own, sizes and display scale |
| [FORMATS.md](FORMATS.md) | What each format does with all this |
| [BUILDING.md](BUILDING.md) | What a build writes and refuses, and the official Jai compiler |
| [STANDALONE.md](STANDALONE.md) | A plugin as a program of its own |

## The struct

Inside the struct:

| | |
|---|---|
| `INFO :: Plugin_Info.{...}` | Required. `id` (unique, reverse-domain), `name`, `vendor`; optionally `version`, `description`, `url`, `manual_url`, `support_url`, `kind` (`.EFFECT`, `.INSTRUMENT`, `.NOTE_EFFECT`, `.ANALYZER`), `features` (more of CLAP's feature words), `audio_inputs`/`audio_outputs` (channels of the main ports, default 2 and 2), `sidechain_inputs` (see [Sidechain](#sidechain)), `note_input`, `note_output`, `midi_controllers` (see [VST3](FORMATS.md#vst3)), `state_version` |
| `process :: (p: *T, block: *Process_Block)` | Required. On the audio thread. `block.inputs` and `block.outputs` are `[] [] float`, one slice per channel, `block.frames` long; they may be the same memory |
| `event :: (p: *T, e: *Plugin_Event)` or `(p: *T, e: *Plugin_Event, block: *Process_Block)` | Optional. On the audio thread, at the event's sample: notes, note expressions, MIDI, and parameter changes after the field has its new value, whoever made them: the host, the editor or a loaded state (those two at the start of the next block). So a plugin can work out its coefficients here. With the third parameter, the hook can `send_event(block, ...)` straight away, at the event's own sample, which is what a MIDI effect wants |
| `activate :: (p: *T, sample_rate: float64, max_frames: int)`, `deactivate :: (p: *T)` | Optional. On the main thread. Allocate here |
| `setup :: (p: *T)`, `teardown :: (p: *T)` | Optional. On the main thread, when the instance is made and destroyed: for what lasts across activations, such as a worker thread or a loaded sample. A host may load a state before it ever activates |
| `reset :: (p: *T)` | Optional. On the audio thread: clear voices and delay lines |
| `save_state :: (p: *T, out: *[..] u8)`, `load_state :: (p: *T, bytes: [] u8, version: u32) -> error: string`, `migrate_state :: (version: u32, saved: *Plugin_Saved_State)` | Optional. On the main thread: what a state holds besides parameters, and bringing an older one up to date. See [State](STATE_AND_PRESETS.md#more-than-parameters) |
| `latency :: (p: *T, sample_rate: float64) -> int` | Optional. On the main thread: how many samples the output lags the input, for hosts to compensate. See [Latency](#latency) |
| `PRESETS :: Plugin_Preset(T).[.{"Warm", .{cutoff = 800}}, ...]` | Optional. Factory presets, listed for the host and in the generic editor. See [Presets](STATE_AND_PRESETS.md#presets) |
| `HANDLES_BYPASS :: true;` | Optional. The plugin bypasses itself when its `@Param(bypass)` is on, in `process`, rather than the core passing its input through. See [Bypass](#bypass) |
| `runtime_params :: () -> [] Param_Info` | Optional. Parameters known only at run time, such as a program's controls loaded from a file, after the `@Param` ones. Called once per loaded library on the main thread, before any instance; each names a place in the struct by `offset`, which the core treats as a field. Bad entries are left out with a message. See `join_runtime_params` in [params.jai](params.jai) and [examples/faust_jit](examples/faust_jit/README.md) |

## Parameters

Fields with a `@Param` note are parameters. A float is continuous; an integer, bool or enum is stepped, and an enum shows its values by name. The field's initializer is the default. The note takes comma-separated items with no spaces: `name=Output_Gain` (an underscore is a space; the default is the field name in title case), `min=`, `max=` (required for integers; 0 and 1 for floats), `unit=dB`, `digits=2`, `id=7`, `group=Filter`, and the words `hidden`, `readonly`, `bypass` (a bool, which hosts use as their bypass switch: see [Bypass](#bypass)), `no_automation`, `no_modulation` and `per_voice` (see [Modulation](#modulation) for the last two). A `float` field's `min` and `max` are taken as the floats it can hold (`min=0.7` is 0.6999999881), and that is the range every format advertises, so a default or preset at either end is in range and a host reads it back within the range, at exactly 0 or 1 normalized. An end or default no float can hold (`max=1e39`, infinite as a float) stops the build, and leaves a run-time parameter out. A bad note stops the build with a message naming the field.

## Groups and arrays

A field that's a struct with `@Param` fields, or a fixed array of one, takes `@Param_Group`, or `@Param_Group(name=Band)`: `bands: [8] Band; @Param_Group(name=Band)` is an 8-band equalizer's parameters, written once. In the array, `gain` of `bands[2]` has the name "Band 3 Gain", the group "Band 3", and the field name `bands_2_gain`, which is what `knob` takes, what its id hashes and its LV2 symbol, so a band's parameters stay put as long as the array and field names do. A struct field with `@Param` fields inside and no `@Param_Group` stops the build, rather than leaving them out. `group=` on a single parameter does the same for one. Where it shows: CLAP's `module` path, which hosts draw as folders, and headings in the generic editor. VST3's units, LV2's port groups and AU's clumps aren't written yet, which is why the name carries the group.

## Meters

A `readonly` parameter is one the plugin writes in `process`: `reduction_db: float; @Param(readonly,min=0,max=60,unit=dB)`. It's published after each block, clamped to its range (a NaN shows its default), and the editor redraws when it changes, so a widget or `ui.host.value` shows it. VST3 hosts see it through `getParamNormalized` and LV2 hosts as a control output. **CLAP hosts don't see it at all: it's left out of CLAP's parameter list.** CLAP's `get_value` must give the current value at any time, and clap-validator's param-set tests (0.4.1) fail any listed value that moves with nobody asking, so a meter can't be listed honestly. Not automatable, and not in a state. For anything larger than a number (a waveform, a spectrum) use `Spsc_Ring` or `Seqlock` from [libs/realtime](https://github.com/PowerUser64/jai-libs/blob/trunk/libs/realtime/README.md) and `request_redraw`; see [Controls of a plugin's own](EDITORS.md#controls-of-a-plugins-own).

## Parameter scales

`scale=` says how the 0 to 1 of a host's automation lane, a generic editor and the plugin's own knobs maps onto a float parameter's range, so a frequency can feel even across its octaves:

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
- **Audio Units**: values are plain too; a log parameter gets `kAudioUnitParameterFlag_DisplayLogarithmic` (1 << 22; checked against Apple's SDK), which generic views use. Apple's square-root, squared, cubed, cube-root and exponential display flags aren't set: Apple's headers don't give their formulas, so none can be said to match a skew or Faust's exp.
- **LV2**: ports hold plain values too; a log parameter's port gets `lv2:portProperty pprops:logarithmic`, which hosts' generic sliders can use. LV2 has no property for a skew or Faust's exp, so those stay linear in a host's own controls, and the plugin's editor keeps the curve.
- **The GUI**: knobs and sliders point at, drag through and wheel through normalized values (a notch is 0.02 of the travel), so half a knob's travel on a 20 to 20000 Hz log parameter is 632.46 Hz.
- **State** keeps plain values, so adding or changing a scale changes no saved state: a project saved before loads to the same values.
- **Faust**: `[scale:log]` and `[scale:exp]` on a slider become the parameter's scale, both in examples/faust_jit (from libfaust's UI metadata; such a slider is continuous even with step 1, and one the core can't take, such as log with min 0, stays linear, with a message) and in tools/faust_aot (`Faust_Control.scale` in the generated `dsp.jai`, which the lowpass's and reverb's `#run` checks compare with their `@Param` notes). The metadata changes only the JSON string Faust embeds: the regenerated archives' code is identical, instruction for instruction, on all five platforms.

## Sample-accurate events

`process` is called once for each stretch between events, so a parameter change or note lands on its own sample: `block.offset` says where the stretch starts in the host's block. `send_event(block, event, time)` sends a note or MIDI event back to the host. It costs little: on linux-x64, a stereo biquad and gain through CLAP took 8.1 us for a 512-sample block with no automation, 8.2 with a point every 64 samples, 9.3 with one every 16, and 58 with one on every sample, against the block's 10,667 us at 48 kHz. Smoothing fits this: `set_target` on a [dsp](https://github.com/PowerUser64/jai-libs/blob/trunk/libs/dsp/README.md) `Smoother` at the top of each `process`, then `tick` per sample, follows every change.

**A procedure in the struct hides one of the same name elsewhere.** Inside the struct, `process(*filter, input, output)` finds the plugin's own `process`, not dsp's, and the compiler says "too many arguments". Likewise `reset`. Import with a name (`Dsp :: #import "dsp"; Dsp.process(...)`), or call them from a procedure outside the struct, as examples/synth does. The lifetime hooks are `setup` and `teardown`, not `init` and `deinit`, so dsp's and realtime's `init` stay reachable. And `cast` binds looser than `<<`: write `(cast(int) e.midi[2]) << 7` for a pitch bend, or the byte is shifted first and lost.

## Transport

`block.transport` says where the host's timeline is at the stretch's first sample: a `Plugin_Transport`: `known`, `playing`, `recording`, `looping`, `tempo`, `beats` (quarter notes from the song's start), `seconds`, `bar_start`, `loop_start`, `loop_end`, `numerator` and `denominator`, each with what `has_tempo`, `has_beats`, `has_seconds` and `has_time_signature` say the host gave. `beats` and `seconds` move with the stretches while playing, in the `event` hook's block as well, and `beat_at(block, i)` gives a sample's beat: a synced LFO or arpeggiator needs no more. `has_bar` and `has_loop` say whether `bar_start` and the loop's ends are known. CLAP gives it through `clap_process.transport`, with transport events within a block honoured from their own sample; VST3 through `ProcessContext`, whose parts the plugin asks for in `getProcessContextRequirements`. Audio Units give it through the host's callbacks (`kAudioUnitProperty_HostCallbacks`), asked once in each render: an error, or an answer that isn't a number, counts as not given, the loop's ends are known while it loops, and whether it's recording only from hosts that have `transportStateProc2`. LV2 doesn't yet: `known` stays false there (it needs an atom port on every plugin that wants it).

## Modulation

A CLAP host can add an offset to a parameter while it plays, such as an LFO's, and leave the parameter's value alone. Every float can be modulated, unless it says `@Param(no_modulation)`, `no_automation` or `readonly`. Integers, bools and enums can't.

**For the whole plugin there's nothing to do.** In `process` and `event`, a parameter's field holds what should be heard: the value plus the offset, within the parameter's range, from the sample where it changed. An `event` hook gets a `PARAM` with it. The value itself stays: it's what a state saves, what the host reads back and what an editor sets, and `param_value(block.instance, index)` gives it. So:

- **A field read outside of `process` and `event`** can have the offset in it. In an editor, ask the widgets or `ui.host.value`. `modulated_value(ui, "gain_db")` is the value with the offset.
- **The offset is in the parameter's own unit**, whatever its `scale`. For a cutoff in Hz, an offset of 1000 is a lot at 200 Hz and little at 10,000. A cutoff in semitones, as in [the synth](EXAMPLES.md#the-synth), moves by as much everywhere.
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

**What a real host sends hasn't been looked at yet.** This follows CLAP 1.2.11's headers, and was tested with the test host: the gain and the synth through CLAP, and the core by itself ([tests/modulation.jai](https://github.com/PowerUser64/jai-libs/blob/trunk/libs/audio-plugin/tests/modulation.jai)). No DAW has been tried.

## Sidechain

`sidechain_inputs = 2` in `INFO` gives the plugin a second audio input, for a compressor's key (up to 32 channels, and it needs a main input: a build without one, or with too many, stops with a message): `block.sidechain` is one slice per channel, `block.frames` long, silence while nothing's connected, and `block.sidechain_connected` says which:

```jai,ignore
key := ifx block.sidechain_connected then block.sidechain else block.inputs;
```

CLAP: a second input port, not marked main, named "Sidechain". VST3: a second audio bus of kind `kAux`, off by default, as hosts expect of a sidechain, turned on with `activateBus`, and `setBusArrangements` takes it with its own channel count. LV2: ports `sidechain_1`..., `lv2:isSideChain` and `lv2:connectionOptional`, after the audio outputs. Audio Units: a second input element named "Sidechain", with its own channel count, connected when the host gives it a render callback or a connection; if that fails for a block, the block has no sidechain and the main signal goes on. More buses than this (a drum machine's outputs, multi-out) aren't there.

## Bypass

A plugin with a bool marked `@Param(bypass)` gives hosts their bypass switch: CLAP's `CLAP_PARAM_IS_BYPASS`, VST3's `kIsBypass`, and in LV2 a port with `lv2:designation lv2:enabled` besides the parameter's own (see [LV2](FORMATS.md#lv2)). **The core does the bypassing:**

- While it's on, `process` isn't called. Each output is the input of the same channel, or the one input of a mono plugin, as late as the plugin's [latency](#latency), so the sound stays in step with other tracks that the host delays to match. An output with no input to take, as an instrument's, is silent.
- **Switching fades** between the plugin's sound and the input, linearly over 10 ms (`BYPASS_FADE_SECONDS`), from the sample where it changed, so there's no click. A plugin that's bypassed when it's activated is so from its first sample.
- **When it comes back after it wasn't called, the plugin is reset** (its `reset`), before it hears of anything else at that sample, so that it starts from silence rather than with a reverb's tail from before. Its own sound is then late by its latency, so the input alone goes on for that many samples before the fade back begins: a plugin that only delays is bypassed and brought back without a trace.
- **Notes and MIDI.** Once it's bypassed (a plugin with no audio output, such as a note effect, is so at once), the core ends what the plugin started, as it can't while it isn't called: a note off for each note on it sent and didn't end, and the offs of the notes it had heard are dropped, as they'd end nothing now. Notes that start while it's bypassed aren't given to it; one that sends notes passes them on as they came, as a note effect that's bypassed should, and their offs follow them. When it comes back it's reset, so **a plugin that sends notes of its own, such as an arpeggiator, should forget them in `reset`**: they've been ended. One without a `reset` still thinks them on, as the offs that would have ended them were dropped, and after its return it can send note offs with no note on before them.
- **Voices:** once it's bypassed, the core sends CLAP's `NOTE_END` for each note the plugin heard whose voice it hasn't ended with a `NOTE_END` of its own, released or not, with its note id, so two voices of one key end apart. Up to 256 voices are kept (`MAX_TRACKED_VOICES`): when all are taken, a new one takes the place of the oldest released one, and if none is released, it isn't kept and gets no `NOTE_END` from the core. A plugin that never sends `NOTE_END` gets one for each of the last 256 notes it heard, all in one block at the bypass: many may be for notes that ended long before, and carry note ids that the host has since given to other notes, which such a `NOTE_END` could then seem to end. What a host does with them hasn't been tried; a plugin that sends `NOTE_END` for its voices avoids it.
- Parameter changes still reach its fields and its `event` hook.
- `block.bypassed` says whether it's asked for. The delay line costs a copy of the input for each sample, only in plugins with a bypass parameter.

**To bypass it yourself**, say `HANDLES_BYPASS :: true;` in the struct. Then `process` is called as always, and reads `block.bypassed`, which an LV2 host's `enabled` port turns on too. (JUCE's default `processBlockBypassed` passes the input through as it is, with no delay and no fade, and asks a plugin with latency to write its own.)

In an Audio Unit, the parameter is bypassed in the same way (untested: it has run on no Mac), and the host's own `BypassEffect` passes the input straight through, with no delay or fade, as before. The latency that the input is delayed by, and the wait on the return, is the plugin's latency as it stands: the one from activation, or a later `report_latency` from its next stretch on, even before the host has caught up with it, but never more than the one at activation, which the delay line was made for. So a plugin whose latency grows while active is bypassed with less delay than it reports until the host restarts it; LV2's hosts don't, so there it stays so until the plugin is activated again.

## Offline rendering

`block.offline` is true while the host renders without anyone listening, as when it exports a mix: CLAP's `render` extension set to `CLAP_RENDER_OFFLINE`, VST3's `processMode` of `kOffline` in each `process` call, and LV2's port with `lv2:designation lv2:freeWheeling`, which the core adds to every plugin. A plugin may take more time then, for a better sound, such as more oversampling. VST3's `kPrefetch` counts as real time, as JUCE has it: what's fetched ahead is still played. Audio Units don't say.

**Allocating on the audio thread doesn't stop the plugin while it's offline:** nobody waits for the block, so [the allocator](#threads) allows it, whatever `audio_allocation_policy` says. It still counts. A plugin that allocates only offline is fine; one that allocates always is still found as soon as it plays in real time.

## The host

`block.host` names the host, as far as the format says: `format` ("CLAP", "VST3" or "LV2"), `name`, `version`, `vendor` and `url`. CLAP gives all four, from `clap_host`; VST3 the name, from the host's `IHostApplication::getName`; LV2 none. Empty text is unknown. It's for reading, such as to work around one host's habits, and it's there from the first block: in `setup`, VST3 hasn't said yet.

```jai,ignore
if block.host.name == "REAPER" ...
```

## Threads

The adapter gives each host call a context of its own, with its own temporary storage. On the audio thread, `context.allocator` is an allocator that stops the plugin, printing what allocated, if `process` or `event` allocates, resizes or frees. Set `audio_allocation_policy` to `.REPORT` (print once, carry on), `.COUNT` or `.ALLOW` to change that; `.STOP` is the default so it's found while developing. While the host [renders offline](#offline-rendering), it carries on. Parameter values cross between threads as atomic 64-bit stores, so neither thread sees a torn value, and a value the main thread sets (a loaded state) reaches the struct at the start of the audio thread's next block.

## Denormals

Each audio-thread block runs with the CPU flushing denormals to zero (MXCSR FTZ and DAZ on x64, FPCR FZ on arm64, set through LLVM intrinsics on Jacket, and with inline assembly on the official compiler for x64, in [dsp's float_mode.jai](https://github.com/PowerUser64/jai-libs/blob/trunk/libs/dsp/float_mode.jai)), and the host's own mode is put back afterwards.

## Numbers from a host that can't be used

They stop before the plugin, in the same way in every format. A NaN for a parameter is no change: it keeps its value, and the `event` hook isn't called; an infinity is the range's end. Typed text follows: "nan" isn't a value, and "inf" is the range's end. A note's velocity is kept within 0 to 1, and is 0 if it's a NaN or infinite, so its note off isn't lost. A note expression is kept within the range [events.jai](events.jai) gives, and it or a mapped VST3 controller is dropped if it's a NaN or infinite. A beat, bar or loop that's a NaN or infinite, or a tempo outside 0 to 100,000 beats a minute, counts as not given (`has_tempo` and the others are false). A sample rate outside 1 Hz to 10 MHz is refused, and so is an editor scale that's a NaN or infinite. Audio isn't checked: what's in `inputs` is what the host sent.

## Latency

A plugin whose output lags its input, such as a lookahead limiter or an FFT effect, says by how much with `latency :: (p: *T, sample_rate: float64) -> int`, in samples. The core asks it once per activation, after the author's `activate`, and reports that value until the next; a host that asks before activating gets the answer at the sample rate it has given. Without the procedure, a plugin reports 0. Each format reports it: CLAP through the `latency` extension (offered only by plugins with the procedure); VST3 through `getLatencySamples`; an Audio Unit as `kAudioUnitProperty_Latency` in seconds, with the property's listeners told when the sample rate changes. 

**When it changes while active** (a lookahead, an FFT size, an oversampling factor), call `report_latency(block, samples)` from `process` or the `event` hook, and have `latency` return the same: if they disagree, the host is asked to restart for every report. Without a `latency` procedure, `report_latency` does nothing. CLAP asks the host to restart the plugin (`request_restart`, which is safe from any thread), and when it's activated again calls `host_latency.changed` and reports the new value. VST3 calls `restartComponent(kLatencyChanged)` on the main thread, which it needs, so from the next time the host or the editor calls in there: a pass of the editor, `setParamNormalized`, `setState` or the view's timer; a plugin automated with its editor closed in a host that does none of those waits until then. LV2's `latency` port shows it from the same `run`. An Audio Unit reports the new value at its next `Initialize`; it doesn't tell its listeners yet. [tests/latency](https://github.com/PowerUser64/jai-libs/blob/trunk/libs/audio-plugin/tests/latency/delay.jai) is a delay of floor(rate / 1000) samples that reports it, which [tests/latency.jai](https://github.com/PowerUser64/jai-libs/blob/trunk/libs/audio-plugin/tests/latency.jai) checks in the core and in every format: 48 at 48 kHz and 44 at 44.1 kHz, with an impulse coming out exactly that late; the gain example, with no procedure, still reports 0 and offers no CLAP extension. The pitch shifter in [ports/staffpad-timestretch/examples/plugin](https://github.com/PowerUser64/jai-libs/blob/trunk/ports/staffpad-timestretch/examples/plugin/README.md) uses it.

## Limits

There is one plugin per library; one main audio port in and out and an optional sidechain in, 32-bit floats, up to 32 channels, one channel layout per plugin; no note names yet. `export_plugin` must be in the program's main file or a file it `#load`s, not in an imported module (see [Jacket's limits](MAINTAINING.md#jackets-limits-and-how-theyre-handled)).
