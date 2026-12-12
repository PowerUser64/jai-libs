# Changes to audio-plugin

Only what can break a program, newest first. Versions are those of the packages.

## 0.1.0-3

- **Events have other names.** `Event`, `Event_Kind` and `Note` are now `Plugin_Event`, `Plugin_Event_Kind` and `Plugin_Note`, so a plugin's `event :: (p: *T, e: *Event)` stops compiling until it says `*Plugin_Event`. The old names clashed with the stdlib: `Input` exports an `Event`, and `Extensions/Http` an `Event` and an `Event_Kind`, so with both imported, which one a plain name meant depended on import order. `Note` was as generic, so it took the prefix too. The fields and enum members are unchanged.
- **VST 2 is gone.** The `.VST2` format and `Plugin_Info.vst2_id` no longer exist, so a plugin that names either stops compiling. Take them out of its `formats` and `INFO`. The files that build made (`<name>.so`, `<name>.dll`, `<name>.vst`) are no longer written, and a host project saved with one needs the plugin added again in another format.
