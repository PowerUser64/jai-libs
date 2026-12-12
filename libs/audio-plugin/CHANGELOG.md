# Changes to audio-plugin

Only what can break a program, newest first. Versions are those of the packages.

## After 0.1.0-3

- **A failed `build_plugin` is a compile error.** On Jacket it ends the `#run`, so a script that looked at the result and went on doesn't go on any more.
- **A build deletes no bundle,** and refuses what it can't write safely: links inside a bundle, a name with a path separator, and on macOS unsigned files where `codesign` takes them for programs. So a build that worked before can be refused: see [Building again](BUILDING.md#building-again).
- **`is_finite_value` is now `is_number`.**
- **A right click on an editor's background opens a menu of sizes,** on Linux and Windows. If an editor of your own uses the right button there, ask `mouse_in` about the area, or set `EDITOR_SCALE_MENU :: false;`. `Ui_Event_Kind` has a new member, `MENU`.
- **Hosts can resize every editor** on Linux and Windows in CLAP and VST3, and what's in it scales. Before, only those with `EDITOR_LIMITS` could be resized.
- **LV2 editors follow the display's scale.** On Linux and Windows they were always at 100%.
- **What a host sends is checked:** a NaN doesn't change a parameter, the typed text "nan" is refused, and velocities, sample rates and tempos have limits. Nothing has to change in a plugin.

## 0.1.0-3

- **Events have other names.** `Event`, `Event_Kind` and `Note` are now `Plugin_Event`, `Plugin_Event_Kind` and `Plugin_Note`, so a plugin's `event :: (p: *T, e: *Event)` stops compiling until it says `*Plugin_Event`. The old names clashed with the stdlib: `Input` exports an `Event`, and `Extensions/Http` an `Event` and an `Event_Kind`, so with both imported, which one a plain name meant depended on import order. `Note` was as generic, so it took the prefix too. The fields and enum members are unchanged.
- **VST 2 is gone.** The `.VST2` format and `Plugin_Info.vst2_id` no longer exist, so a plugin that names either stops compiling. Take them out of its `formats` and `INFO`. The files that build made (`<name>.so`, `<name>.dll`, `<name>.vst`) are no longer written, and a host project saved with one needs the plugin added again in another format.
