# audio-unit

Jai declarations for Audio Units, version 2, on macOS: the parts of Apple's AudioToolbox, AudioUnit, CoreAudio and CoreFoundation that a plugin or a host needs, with helpers for four-character codes and text. Use it to write a host or your own adapter for plugins. To write a plugin, [audio-plugin](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/audio-plugin) is easier, and is built on this.

| Platforms | macOS ARM64 and x64. On Linux and Windows, only the types and constants |
|---|---|
| **License** | MIT: [details](#license) |
| **At run time** | macOS's own AudioToolbox and CoreFoundation |
| **Is it ready?** | See [the table of libraries](https://github.com/PowerUser64/jai-libs#libraries): how far it is, and whether it works with the official Jai compiler |

## Quick start

```jai
#import "Basic";
#import "audio-unit";
C :: #import "audio-unit/c";

main :: () {
    print("%\n", four_char_text(C.kAudioUnitType_Effect));   // aufx
    #if OS == .MACOS {
        d := C.AudioComponentDescription.{componentType = C.kAudioUnitType_Effect};
        print("first effect: %\n", C.AudioComponentFindNext(null, *d));
    }
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=audio-unit&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `audio-unit/`, or put `audio-unit/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name audio-unit --module bindings/audio-unit --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/audio-unit/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

`C :: #import "audio-unit/c"` has Apple's names:

| Name | What it is | Where |
|---|---|---|
| `C.AudioStreamBasicDescription`, `C.AudioBufferList`, `C.AudioUnitParameterInfo`, ... | 24 structs and unions | Everywhere |
| `C.AURenderCallback`, `C.HostCallbackInfo`, `C.HostCallback_GetBeatAndTempo`, ... | Callbacks, with those that tell a plugin the host's tempo, position and loop | Everywhere |
| `C.kAudioUnitProperty_StreamFormat`, `C.kAudioUnitType_Effect`, ... | 105 properties, selectors, scopes, errors, flags and codes | Everywhere |
| `C.AudioComponentRegister`, `C.AudioUnitRender`, `C.AudioUnitSetProperty`, `C.MusicDeviceMIDIEvent`, ... | Procedures of AudioToolbox | macOS |
| `C.CFDictionaryCreateMutable`, `C.CFDataCreate`, `C.kCFTypeDictionaryKeyCallBacks`, ... | What it takes of CoreFoundation to read and write an Audio Unit's state. Pass the callbacks' addresses | macOS |

`#import "audio-unit"` has helpers, which [module.jai](module.jai) documents:

| Call | What it does | Where |
|---|---|---|
| `four_char_code("aufx")`, `four_char_text(code)` | Four-character codes, both ways | Everywhere |
| `cf_string(text)` | Makes a CFString. Free it with `C.CFRelease` | macOS |
| `from_cf_string(s)` | A CFString's text | macOS |

The text that these return is in temporary storage.

## Limits

It's a subset: what an effect, an instrument or a MIDI effect needs, with its parameters, presets, state, sidechain, transport and editor, and what a program needs to load one and render with it. For these, declare Apple's names yourself:

- **MIDI out of a plugin** (`kAudioUnitProperty_MIDIOutputCallback`), MIDI 2, and calls that start notes or send system exclusive data.
- **Speaker layouts** (`AudioChannelLayout`), parameter groups' names, parameter history, offline rendering, and most of the less common properties and errors.
- **Listening to a plugin:** `AudioUnitAddPropertyListener`, `AudioUnitAddRenderNotify`, `AUEventListenerCreate`. The selectors that a plugin answers them by are here.
- **A component's name and version,** AUGraph, and playing to a device.
- **Version 3** (`AUAudioUnit`, in Objective-C) isn't here.

## Examples

[hello](examples/hello.jai) converts codes, and on macOS finds an effect: `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

## Testing

The declarations are written by hand, as Apple's license doesn't allow passing on its headers. On Macs in CI, a program compares every declaration with the real headers: sizes, fields, constants, and the types of callbacks and procedures. The tests and the example pass in CI on all five platforms, on Linux and Windows with types and constants only. [MAINTAINING.md](MAINTAINING.md) has the details.

## License

The binding is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE). It has no Apple code or headers in it. Programs that use it link Apple's frameworks on the user's Mac, under Apple's terms.
