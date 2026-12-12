# Maintaining audio-unit

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/audio-unit in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/audio-unit). Packages leave out `tools/` and `tests/`.

| Command | What it does | Needs |
|---|---|---|
| `jacket test` | Runs the tests | Jacket and a linker |
| `jaic tools/layout.jai -interp` | Writes `tests/layout_values.jai` from Apple's headers | A Mac with Xcode Command Line Tools |

## How it was checked

`c/module.jai` is written by hand from Apple's public documentation. The headers come only inside Apple's SDKs, whose license doesn't let them be passed on.

- **Every declaration:** `tools/layout.jai` reads `c/module.jai` and writes a C++ program that includes `<AudioToolbox/AudioToolbox.h>` and the rest. Clang then says:
  - the size and alignment of 24 structs and unions, with the four that have no name in C;
  - the offset and type of their 95 fields;
  - 39 other types, callbacks among them, and 38 procedures, down to each argument;
  - 105 constants, and the sizes of three global variables.
- **In CI:** the `audio-unit` workflow does this on macos-arm64 and macos-x64, and fails if the result differs from `tests/layout_values.jai`. That file is also a test on every platform. The procedures and globals are compared on macOS only, where they are.
- **The last run on Macs:** 48947157922, macOS 15.8.3 with SDK 15.5. Both Macs gave the same answers. One name in the binding, `AudioUnitParameterOptionFlags`, wasn't Apple's, so that run's check failed. The name is gone, and the committed file is what the two Macs wrote. Everything else agreed.
- **It finds mistakes:** besides that name, the first version had two wrong selectors, `kAudioUnitAddRenderNotifySelect` and `kAudioUnitRemoveRenderNotifySelect`, which are 15 and 16.
- **What it can't see:** a pointer to a type that the headers only name, such as a `CFStringRef`, is `*void` here, so one kind of reference passes for another, and `*void` passes for any pointer. `const` and nullability aren't compared.
- **In use:** the same run built two plugins of audio-plugin as Audio Units, which its test host, auval and pluginval tried.
- **Helpers:** codes from Apple's documentation. On macOS also a CFString there and back, and a CFDictionary that finds a value by an equal key.

Keep `c/module.jai` in its plain form, with one declaration or field per line, as the tool reads it. It stops at a line that it can't ask about. A type marked `// in C: ...` is an anonymous part of another one, and the note says where.

To try the tool without a Mac, give it a header of your own that declares the same things, and a file to write: `jaic tools/layout.jai -interp -- own.h out.jai`. That says nothing about Apple's.
