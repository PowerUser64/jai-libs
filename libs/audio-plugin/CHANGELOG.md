# Changes to audio-plugin

Only what can break a program, newest first. Versions are those of the packages.

## After 0.1.0-3

- **The core bypasses a plugin with a `@Param(bypass)`**: `process` isn't called while it's on, and the input goes out as late as the latency, with a fade. A plugin that did this in `process` goes on working, but isn't called then; to keep doing it itself, say `HANDLES_BYPASS :: true;`. See [Bypass](GUIDE.md#bypass).
- **LV2 plugins have a `freewheel` port**, and those with a bypass parameter an `enabled` port, after all the others. Hosts key ports by symbol, so saved sessions load as before.
- **Floats can be modulated.** CLAP hosts offer modulation for every float parameter of a plugin that's built anew, with no change to its source. A field that's read outside of `process` and `event` can then have a host's offset in it: see [Modulation](GUIDE.md#modulation), or turn it off with `@Param(no_modulation)`.
- **On Linux, a plugin that calls what none of its libraries has fails its build.** Before, only the host found out. `check_symbols = false` in `Plugin_Build` turns that off: see [What a build makes](BUILDING.md#what-a-build-makes).
- **With the official compiler, a build takes this library's own modules first,** such as `font` and `dsp`, before yours of the same name.
- **A failed `build_plugin` is a compile error.** On Jacket it ends the `#run`, so a script that looked at the result and went on doesn't go on any more.
- **A build deletes no bundle,** and refuses what it can't write safely: links inside a bundle, a name with a path separator, and on macOS unsigned files where `codesign` takes them for programs. So a build that worked before can be refused: see [Building again](BUILDING.md#building-again).
- **`is_finite_value` is now `is_number`.**
- **A right click on an editor's background opens a menu of sizes,** on Linux and Windows. If an editor of your own uses the right button there, ask `mouse_in` about the area, or set `EDITOR_SCALE_MENU :: false;`. `Ui_Event_Kind` has a new member, `MENU`.
- **Hosts can resize every editor** on Linux and Windows in CLAP and VST3, and what's in it scales. Before, only those with `EDITOR_LIMITS` could be resized.
- **LV2 editors follow the display's scale.** On Linux and Windows they were always at 100%.
- **What a host sends is checked:** a NaN doesn't change a parameter, the typed text "nan" is refused, and velocities, sample rates and tempos have limits. Nothing has to change in a plugin.
- **Audio Units need an audio-unit newer than 0.1.0.** With an older one, the build stops and says so. They have the host's tempo and position, a sidechain, and editors with `EDITOR_LIMITS` that the host can resize. A plugin with a sidechain has a second input now.

## 0.1.0-3

- **Events have other names.** `Event`, `Event_Kind` and `Note` are now `Plugin_Event`, `Plugin_Event_Kind` and `Plugin_Note`, so a plugin's `event :: (p: *T, e: *Event)` stops compiling until it says `*Plugin_Event`. The old names clashed with the stdlib: `Input` exports an `Event`, and `Extensions/Http` an `Event` and an `Event_Kind`, so with both imported, which one a plain name meant depended on import order. `Note` was as generic, so it took the prefix too. The fields and enum members are unchanged.
