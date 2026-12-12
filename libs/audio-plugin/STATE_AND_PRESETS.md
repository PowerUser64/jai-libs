# State and presets

What a project saves of a plugin, and its factory presets. For the rest, see [GUIDE.md](GUIDE.md).

## What a state holds

A state is the parameters' values, by id, in the layout described at the top of [state.jai](state.jai): `"JAPS"`, a format number, the plugin's `state_version`, a count, then an id and a float64 per parameter, all little-endian. A later version of a plugin can add, remove or reorder parameters and still load an earlier state; a state from a higher `state_version` is refused. Fields without `@Param` aren't saved. Hosts save and restore these same bytes for their own presets.

**Parameter ids** default to the FNV-1a hash of the field's name, so renaming a field changes its id, which breaks saved automation and states. Give `id=` to rename safely, except [in LV2](FORMATS.md#lv2).

## More than parameters

A state holds the parameters; a plugin's own data, such as a sample's path or a drawn curve, goes in through two hooks:

```jai,ignore
save_state :: (using s: *Sampler, out: *[..] u8) { array_add(out, ..path); }
load_state :: (using s: *Sampler, bytes: [] u8, version: u32) -> error: string {
    if bytes.count > path.count return "the path is too long";
    ...
    return "";
}
```

Both run on the main thread, possibly while the audio thread runs, so what `load_state` changes must reach the audio thread through something safe: [libs/realtime](https://github.com/PowerUser64/jai-libs/blob/trunk/libs/realtime/README.md)'s queues, or an atomic pointer swap. `load_state` also runs for a state with no extra bytes, with `bytes` empty, so it can clear what it held. If it returns an error, the state is refused and the parameters don't change. The bytes are the plugin's own: put a version in them if their layout may change, or use the `version` passed, which is the state's `state_version`. The state layout is at the top of [state.jai](state.jai): format 2 adds the extra bytes after the values, and with `EDITOR_LIMITS` the editor's size after those; a plugin with neither still writes format 1. `readonly` parameters aren't in a state. A NaN or an infinity in a state costs only that parameter, which keeps its default, and the rest load. CLAP and VST3 load states up to 16 MB, so hold a path to a large sample rather than the sample.

## A later version of a plugin

Values are saved by id, so added, removed and reordered parameters look after themselves. For a parameter whose meaning changed, raise `state_version` and add:

```jai,ignore
// Version 1 had `drive`, from 0 to 100; this one has `gain`, from 0 to 4.
migrate_state :: (version: u32, saved: *Plugin_Saved_State) {
    drive, found := saved_value(saved, "drive");
    if found set_saved_value(saved, "gain", drive / 25);
}
```

It's called only for a state from an earlier `state_version`, before the values go anywhere; `saved_value` reads what the state holds, including parameters this version no longer has (by field name, if its id was the default, or by id), and `set_saved_value` says what a parameter should be, clamped to its range afterwards. A state from a later version is refused.



## Presets

`PRESETS`, inside the struct, lists factory presets, each a name and the struct's own fields as that preset has them:

```jai,ignore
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

clap-validator 0.4.1, its last release, hangs on any plugin with two or more presets in a container: its `begin_preset` takes a lock that its `flush_preset` takes again (`src/plugin/preset_discovery/metadata_receiver.rs`), fixed upstream in 91ee840 ("Fix deadlock in the preset discovery metadata receiver"). Locally, its `preset-discovery-crawl` and `-load` time out after 45 seconds on all three preset plugins in tests/features/presets. CI builds a later commit, 1ca4c22f, for every workflow (see [tools/fetch_validator.jai](https://github.com/PowerUser64/jai-libs/blob/trunk/libs/audio-plugin/tools/fetch_validator.jai)), so validate a plugin of your own with presets with that, not the release.
