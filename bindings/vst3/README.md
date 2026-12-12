# vst3 for Jai

Bindings for Steinberg's [VST3 C API](https://github.com/steinbergmedia/vst3_c_api), `vst3_c_api.h` from VST SDK 3.8.1: every interface, struct, enum, constant and interface ID of the VST3 plugin interface, as Jai declarations. It also has helpers for IDs, UTF-16 strings, and writing an interface's procedures in Jai with a typed `this`. The header has only types and constants, so there's no library to link and nothing to build.

This is the layer a plugin or host is written on, not a plugin framework. The interfaces are COM-style: an object is a pointer to a table of procedures, and you get its other interfaces from `queryInterface` by a 16-byte ID.

## Quick start

```jai
#import "Basic";
#import "vst3";

main :: () {
    // Interface IDs, in the byte order this platform's hosts use.
    print("IAudioProcessor is %\n", tuid_to_text(iid_of(Vst3.IAudioProcessor)));

    // Structs as the header has them, with UTF-16 names.
    bus: Vst3.BusInfo;
    bus.mediaType = cast(s32) Vst3.MediaTypes.kAudio;
    bus.channelCount = 2;
    write_utf16(bus.name, "Stereo Out");
    print("% has % channels\n", read_utf16(bus.name,, temp), bus.channelCount);
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the example and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jacket test
```

`hello` writes a plugin factory in Jai, with one class, and queries it the way a host does, only through its C vtable. It lists the classes, creates an instance, queries and releases it, and checks that it refuses what it doesn't have.

## Getting it into a project

1. Copy this folder, `bindings/vst3/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name vst3 --module bindings/vst3`, then `jacket run`.

## What you need

Jacket. There is no archive and no foreign code, so programs need nothing else from this module, at build time or at run time. It works in `-interp` and `#run` too.

## API

Everything from `#import "vst3"`. The doc comments in [module.jai](module.jai) have the details.

| | |
|---|---|
| `Vst3` | All of `vst3_c_api.h`, without the `Steinberg_` and `Steinberg_Vst_` prefixes: `Vst3.IComponent`, `Vst3.IComponentVtbl`, `Vst3.ProcessData`, `Vst3.kResultOk`, `Vst3.SpeakerArr_kStereo`, `Vst3.IComponent_iid`. Also `#import "vst3/c"` |
| `Tuid` | A 16-byte class or interface ID (`Vst3.TUID`) |
| `make_tuid(l1, l2, l3, l4)` | An ID from its four words, as the SDK's `INLINE_UID` and `DECLARE_CLASS_IID` make it. Works in `#run` |
| `iid_of(Vst3.IComponent)` | An interface type's ID |
| `tuid_equal(a, b)` | Compares IDs; `a` may also be the `*Tuid` that `queryInterface` gets, or the `*u8` that `createInstance` gets |
| `tuid_to_text(id)`, `tuid_from_text(text)` | The 32-hex-digit form the SDK's `FUID::toString` and `moduleinfo.json` use, the same on every platform |
| `tuid_words(id)` | The four words back |
| `write_utf16(dest, text)`, `read_utf16(src)` | UTF-8 to and from UTF-16 buffers such as `Vst3.String128`, or a zero-terminated `*u16`. Writing truncates at a character and says whether it fitted |
| `to_utf16(text)` | Zero-terminated UTF-16, for a `*Vst3.TChar` parameter |
| `write_c_string(dest, text)`, `read_c_string(src)` | The same for 8-bit fields such as `PClassInfo.name` |
| `Vst3_Methods(Vtbl, This)`, `vtable(methods)` | Write an interface in Jai: the vtable's procedures with `this: *This`. The compiler checks each one against the header's signature, and `vtable` asserts that none is missing |
| `owner_of(this, Object, "field")` | From one interface of an object with several back to the object |
| `VST3_AUDIO_EFFECT_CLASS`, `VST3_COMPONENT_CONTROLLER_CLASS` | The SDK's `kVstAudioEffectClass` and `kVstComponentControllerClass`, which the C header leaves out |

**Changed after 3.8.1:** in `Vst3`, the parameters `context_` and `string_` of the interfaces' procedures are `_context` and `_string`. Only calls that name them have to change.

Implementing an interface:

```jai
My_Factory :: struct {
    #as using iface: Vst3.IPluginFactory;   // first, so the object's address is the interface pointer
}

methods: Vst3_Methods(Vst3.IPluginFactoryVtbl, My_Factory);
methods.countClasses = (this: *My_Factory) -> s32 #c_call { return 1; };
// ... every other method ...
table := vtable(methods);   // keep it alive while any object points to it
```

Things worth knowing:

- **Names.** `Steinberg_Vst_IAudioProcessor` is `Vst3.IAudioProcessor`. Enum members drop their enum's name: `Vst3.MediaTypes.kAudio`, `Vst3.BusDirections.kOutput`. Members of anonymous unions drop their struct's name: `event.noteOn`, `buffers.channelBuffers32`. Struct fields holding an enum are `s32` or `u32`, as in C, so they take `cast(s32) Vst3.MediaTypes.kAudio`. Parameters that are Jai keywords or types are renamed: `context_`, `string_`.
- **IDs and result codes depend on the platform.** On Windows the header is "COM compatible": IDs are stored in GUID byte order, with the first word and the next two halves little-endian, and the result codes are COM's (`kNoInterface` is `0x80004002`). Elsewhere IDs are big-endian and the codes are small integers (`kNoInterface` is `-1`). `Vst3.*_iid`, `make_tuid` and the codes follow `OS`. Text from `tuid_to_text` is the same everywhere.
- **Strings.** `char16` is `u16`, holding UTF-16. 8-bit strings (`char8`) are UTF-8. String constants such as `Vst3.PlugType_kFx` are Jai strings. `Vst3.kPlatformString` is this platform's (`"WIN"`, `"MAC"`, `"Linux"`). The C header gives `"MAC"` on every platform.
- **Layout.** The C header has no `#pragma pack`, and no `long` or `wchar_t`, so every struct has its natural layout and is the same on all five platforms. Only the IDs and result codes differ. The tests check every struct's size, alignment and field offsets against C compilers.
- **Calling convention.** Every vtable entry is `#c_call`. The header's `__stdcall` on Windows does nothing on x64.
- **Arrays passed as parameters** (`const TUID iid`, `String128 name`) decay to pointers in C, so they are `*Tuid` and `*Vst3.String128` here.
- **Threads.** Hosts call into plugins from several threads, and `#c_call` procedures have no context. Use `push_context` before calling anything that needs one, and give a callback on a host thread its own temporary storage. Reference counts that hosts may change from several threads need atomic updates.

## Tests

`jacket test` runs:

- **The ABI check** (`tests/abi.jai`). [tests/abi/abi_dump.c](tests/abi/abi_dump.c) prints a C compiler's view of the header, in 2,100 lines: the size, alignment and field offsets of all 177 structs and vtables, the size of all 63 typedefs, the bytes of all 255 numeric constants, 254 enum values and 67 interface IDs, and all 609 string constants. The binding must print the same table. The references are its output from `gcc` on Linux x64 ([reference-unix.txt](tests/abi/reference-unix.txt)), and the same from `clang` there and from `zig cc -target aarch64-linux-gnu` run under QEMU, and from a Windows build, `zig cc -target x86_64-windows-gnu` run under Wine ([reference-windows.txt](tests/abi/reference-windows.txt)). In CI, [tools/check_abi.jai](tools/check_abi.jai) builds it again with each platform's own compiler (MSVC on Windows) and must get the same table. A few rows are also checked against values known without the header: IUnknown's ID `{00000000-0000-0000-C000-000000000046}`, `E_NOINTERFACE`, the SDK's published IDs.
- **Vtables.** `Vst3_Methods` is built for each of the 67 vtables and must match it field by field, with only `this` differing.
- **IDs**: known IDs against their text form and their bytes on each platform, `make_tuid` at compile time, text round trips, malformed text, null pointers.
- **COM rules** (`tests/com.jai`): an object with two interfaces, written with `Vst3_Methods` and called only through its vtables. `queryInterface` must find each interface from either one, return the same FUnknown pointer from both, count each successful query, and clear the result and count nothing for an interface it lacks. The object must be destroyed exactly at the last `release`. `vtable` must refuse a missing method.
- **Strings**: UTF-16 by hand-encoded units, including surrogate pairs, truncation that won't split a pair, invalid UTF-8 and unpaired surrogates.

What the ABI check can't see: the parameter types of vtable entries, which have no size or offset in C. They come from Bindings_Generator's reading of the header, patched as [tools/generate.jai](tools/generate.jai) describes, and were reviewed by hand.

## Where it has run

In GitHub CI ([run 47628742395](https://github.com/PowerUser64/jai-libs/actions/runs/47628742395)), on linux-x64 and linux-arm64 (Ubuntu 22.04), macos-arm64 (macOS 15), macos-x64 (macOS 15 Intel) and windows-x64 (Windows Server 2025), with Jacket 0.44.0: the example built and ran natively and under `-interp`, all 23 tests passed with none skipped, and each platform's own C compiler (gcc, Apple clang, MSVC) built `abi_dump.c` and printed exactly the reference, all 2,100 lines.

Locally, on Linux x64, the tests and the example also pass with Jacket built from a source checkout.

## Regenerating

[vendor/include/vst3_c_api.h](vendor/include/vst3_c_api.h) is the header from steinbergmedia/vst3_c_api at commit `93a116f7c6c52a317ec3aaee9b13789068b5234e` (tag `v3.8.1_build_84`, "VST3 SDK 3.8.1"; the header's `SDKVersionString` is `"VST 3.8.1"`), SHA-256 `9f2069dea71abdd49b4b3233e90c7c485f682d1130f8bfa4c51d9fbe26797b6b`. To move to another version, replace it, then:

```sh
jaic tools/generate.jai -interp          # c/module.jai, with a C compiler on PATH
jaic tools/make_abi_check.jai -interp    # tests/abi/abi_dump.c and tests/abi/dump.jai
jaic tools/check_abi.jai -interp -- write    # tests/abi/reference-unix.txt, from cc
```

Then regenerate `reference-windows.txt` on Windows the same way, or with `zig cc -target x86_64-windows-gnu -std=c11` and Wine, and run `jacket test`.

## License

This folder is MIT, like the rest of the repository. The vendored header is Steinberg's, under the BSD 3-Clause license in [vendor/licenses/vst3_c_api-LICENSE.txt](vendor/licenses/vst3_c_api-LICENSE.txt) ("(c) 2025, Steinberg Media Technologies GmbH"), which is its repository's `LICENSE.txt` at the commit above. It asks that redistributions keep that notice, and that Steinberg's name not be used to endorse derived products. The header's own comment also points to www.steinberg.net/sdklicenses.

VST is a trademark of Steinberg Media Technologies GmbH. This project isn't affiliated with or endorsed by Steinberg, and the license grants no right to use the VST name or logos.
