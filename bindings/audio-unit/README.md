# audio-unit for Jai

Declarations for Audio Units (version 2) on macOS: the types, constants and procedures of Apple's AudioToolbox, AudioUnit, CoreAudio and CoreFoundation C APIs that an Audio Unit plugin or host needs, with helpers for four-character codes and CFStrings. The procedures come from the system's frameworks, so there's no archive. Types and constants compile on every platform; the procedures exist only on macOS.

To write a plugin, use [libs/audio-plugin](../../libs/audio-plugin/README.md), whose AU adapter is built on this.

## Quick start

```jai
#import "Basic";
#import "audio-unit";
C :: #import "audio-unit/c";

main :: () {
    print("%\n", four_char_text(C.kAudioUnitType_Effect));     // aufx
    #if OS == .MACOS {
        d := C.AudioComponentDescription.{componentType = C.kAudioUnitType_Effect};
        print("first effect: %\n", C.AudioComponentFindNext(null, *d));
    }
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

From here: `jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin`, and `jacket test`.

## Getting it into a project

1. Copy this folder, `bindings/audio-unit/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name audio-unit --module bindings/audio-unit`, then `jacket run`.

## What you need

Jacket and, on macOS, Xcode's command line tools, for the linker; programs link AudioToolbox and CoreFoundation, which every Mac has. Elsewhere only the types and constants are usable.

## API

| | |
|---|---|
| `C.AudioStreamBasicDescription`, `C.AudioBufferList`, `C.AudioUnitParameterInfo`, `C.AudioComponentPlugInInterface`, ... | 20 structs under Apple's names, plus four Jai-only names for the anonymous parts of `AudioUnitParameterEvent` and `AudioUnitEvent` |
| `C.kAudioUnitProperty_StreamFormat`, `C.kAudioUnitErr_InvalidProperty`, `C.kAudioUnitType_Effect`, ... | The properties, selectors, scopes, errors, flags, units and codes an AU v2 plugin and host use: 103 in all |
| `C.AudioComponentRegister`, `C.AudioUnitRender`, `C.AudioUnitSetProperty`, `C.MusicDeviceMIDIEvent`, ... | AudioToolbox procedures, macOS only |
| `C.CFDictionaryCreateMutable`, `C.CFDataCreate`, `C.kCFTypeDictionaryKeyCallBacks`, ... | The CoreFoundation it takes to read and write an AU's ClassInfo, macOS only. Pass the callbacks' addresses |
| `four_char_code("aufx")`, `four_char_text(code)` | Four-character codes both ways; text is temporary |
| `cf_string(text)`, `from_cf_string(s)` | A CFString you `C.CFRelease`; a CFString's text, temporary. macOS only |

It's a subset: what the adapter and test host use, and no more. AUv3 (the Objective-C `AUAudioUnit` API) isn't here.

## How it was checked

`c/module.jai` is written by hand from Apple's public documentation, because Apple's headers come only inside its SDKs, whose license doesn't let them be redistributed. So nothing of Apple's is in this repository, and a tool checks the hand-written file against the real headers instead:

- `tools/layout.jai`, on a Mac, reads `c/module.jai`, writes a C program that includes `<AudioToolbox/AudioToolbox.h>` and the rest, and has clang print `sizeof`, `_Alignof` and `offsetof` of every struct and field, and every constant's value, as `tests/layout_values.jai`: 20 structs, 85 fields, 103 constants.
- CI runs it on macos-arm64 and macos-x64 (the `audio-unit` workflow) and fails if what it writes differs from the committed file, which then runs as a test on every platform. Both runners gave identical files.
- That check caught two wrong selector values in the first version (`kAudioUnitAddRenderNotifySelect` and `kAudioUnitRemoveRenderNotifySelect`, which are 15 and 16), now fixed.

`tests/api.jai` checks the code helpers against codes from Apple's documentation, and on macOS a CFString round trip and a CFDictionary built with the type callbacks finding a value by an equal key.

## Platforms

| Platform | Status |
|---|---|
| macos-arm64, macos-x64 | Ran in CI (`audio-unit` workflow, run 48213262419): tests, the example, and the layout check against the SDK, which then had 102 constants. The 103rd, `kAudioUnitParameterFlag_DisplayLogarithmic`, was added after that run and hasn't been checked against the SDK on a Mac yet |
| linux-x64, linux-arm64, windows-x64 | Ran in CI (`audio-unit` workflow, run 48500954411): tests and the example, with types and constants only |

The tests and example also ran on all five in integration run 48505388574, on Jacket 0.45.0; that run doesn't include the layout check.

## License

This folder is under the repository's MIT License. It contains no Apple code or headers: the declarations are written from Apple's public documentation, and the numbers in `tests/layout_values.jai` are measurements of the SDK. Audio Unit, AudioToolbox and CoreFoundation are Apple's, and programs using them link the frameworks on the user's Mac under Apple's terms.
