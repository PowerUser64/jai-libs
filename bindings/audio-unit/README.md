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
| `C.kAudioUnitProperty_StreamFormat`, `C.kAudioUnitErr_InvalidProperty`, `C.kAudioUnitType_Effect`, ... | The properties, selectors, scopes, errors, flags, units and codes an AU v2 plugin and host use: 105 in all |
| `C.HostCallbackInfo`, `C.HostCallback_GetBeatAndTempo`, ... | Where the host's timeline is: the four procedures a host hands a unit through `kAudioUnitProperty_HostCallbacks`, for tempo, beat, bar, time signature, loop and transport state |
| `C.AudioComponentRegister`, `C.AudioUnitRender`, `C.AudioUnitSetProperty`, `C.MusicDeviceMIDIEvent`, ... | AudioToolbox procedures, macOS only |
| `C.CFDictionaryCreateMutable`, `C.CFDataCreate`, `C.kCFTypeDictionaryKeyCallBacks`, ... | The CoreFoundation it takes to read and write an AU's ClassInfo, macOS only. Pass the callbacks' addresses |
| `four_char_code("aufx")`, `four_char_text(code)` | Four-character codes both ways; text is temporary |
| `cf_string(text)`, `from_cf_string(s)` | A CFString you `C.CFRelease`; a CFString's text, temporary. macOS only |

### What it covers, and what it doesn't

It's a subset, on purpose: what an Audio Unit v2 effect, instrument or MIDI effect needs, with its parameters, presets, state, sidechain, transport and Cocoa editor, and what a program needs to load one and render with it. [libs/audio-plugin](../../libs/audio-plugin/README.md)'s adapter and test host need no more of Apple's Audio Unit and CoreFoundation calls than these. Apple's frameworks have much more. A host or plugin that needs any of these has to declare it itself, under Apple's names:
- MIDI out of a unit (`kAudioUnitProperty_MIDIOutputCallback`), MIDI 2 event lists, and procedures to start and stop notes or send system exclusive data (`MusicDeviceStartNote`, `MusicDeviceSysEx`);
- speaker layouts (`AudioChannelLayout` and its properties), parameter groups' names (`kAudioUnitProperty_ParameterClumpName`), parameter history, offline rendering, and most of the less common properties, units and errors;
- listening to a unit: `AudioUnitAddPropertyListener`, `AudioUnitAddRenderNotify` and `AUEventListenerCreate`. The selectors that a plugin answers them by are here;
- a component's name and version (`AudioComponentCopyName`), AUGraph, and the output units that play to a device (use [miniaudio](../miniaudio/README.md));
- AUv3, the Objective-C `AUAudioUnit` API.

## How it was checked

`c/module.jai` is written by hand from Apple's public documentation, because Apple's headers come only inside its SDKs, whose license doesn't let them be redistributed. So nothing of Apple's is in this repository, and a tool checks the hand-written file against the real headers instead:

- `tools/layout.jai`, on a Mac, reads `c/module.jai` and writes a program that includes `<AudioToolbox/AudioToolbox.h>` and the rest, in which clang says, for **every** declaration in the file:
  - 24 structs and unions, with the four that are anonymous in C: the size, the alignment, and each of the 95 fields' offset and type;
  - 40 other types, callbacks among them, and 38 procedures: the whole type, down to each argument's and what it returns;
  - 105 constants: the value; three global variables: the size.

  It stops at a line that it can't ask about, so a declaration can't be left out without anybody noticing.
- What clang says is `tests/layout_values.jai`, which the test `layout_matches_the_sdk` compares the binding with on every platform (the procedures and globals only on macOS, where they are). CI runs the tool on macos-arm64 and macos-x64 (the `audio-unit` workflow) and fails if what it writes differs from the committed file.
- What it can't see: a pointer to a type that the headers only name, such as a `CFStringRef`, is `*void` here, so one kind of reference passes for another, and `*void` passes for any pointer. `const` and nullability aren't compared, and neither is what a procedure does.
- An earlier form of that check caught two wrong selector values in the first version (`kAudioUnitAddRenderNotifySelect` and `kAudioUnitRemoveRenderNotifySelect`, which are 15 and 16), now fixed.

`tests/api.jai` checks the code helpers against codes from Apple's documentation, and on macOS a CFString round trip and a CFDictionary built with the type callbacks finding a value by an equal key.

## Platforms

| Platform | Status |
|---|---|
| macos-arm64, macos-x64 | Ran in CI (`audio-unit` workflow, run 48213262419): tests, the example, and the check against the SDK as it was then: 20 structs, their 85 fields' offsets, and 102 constants. **Not yet against the SDK:** the types of fields, the other types, the procedures, the four anonymous parts, the globals' sizes, and three constants (`kAudioUnitParameterFlag_DisplayLogarithmic`, `kAudioUnitProperty_ElementName`, `kAudioTimeStampSampleTimeValid`). For those, `tests/layout_values.jai` holds what Apple's documentation says, until the next run on a Mac |
| linux-x64, linux-arm64, windows-x64 | Ran in CI (`audio-unit` workflow, run 48500954411): tests and the example, with types and constants only |

The tests and example also ran on all five in integration run 48505388574, on Jacket 0.45.0; that run doesn't include the layout check.

## License

This folder is under the repository's MIT License. It contains no Apple code or headers: the declarations are written from Apple's public documentation, and the numbers in `tests/layout_values.jai` are measurements of the SDK. Audio Unit, AudioToolbox and CoreFoundation are Apple's, and programs using them link the frameworks on the user's Mac under Apple's terms.
