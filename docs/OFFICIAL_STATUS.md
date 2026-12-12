# The libraries on the official Jai compiler

Written by `tools/official_status/status.jai`: don't edit it. Change `facts.txt` or `rounds.txt` there, and run `jaic tools/official_status/status.jai - -write`.
CI fails when this page isn't what that program would write.

Where the answers come from:

- **What ran there** is from the generated parts of the reports of people who have the official compiler. Every one was on linux-x64. Nothing has run on Windows, macOS or ARM64.
- **What stands in the way** is what those reports show, what `tools/translate` finds in the code that users import, and what people have found besides.
- It's about the code in this repository, not about released packages, which can be older. The exception is sherpa-onnx's package from 2.0.3-6 on.
- **A NaN isn't always refused there.** `if x > 0` is right, but `if !(x > 0)` isn't taken for a NaN, and comparisons beside `&&` and `||` are true for one (round 9, probes
  `nan_condition_*`). Many procedures here refuse a NaN with `if !(x > 0)`, so on that compiler they take it. Only soxr's line shows it, because only its tests ask.
- **Those tests couldn't rule out a NaN** where they compare numbers within a tolerance, for the same reason: such a check in the test kit, or one like `expect(a < b)`, is true for a NaN
  there. That's 29 of ebur128's passed tests, 20 of box2d's, 8 of midi's, 6 of opus's, and 1 each of soxr's and rnnoise's, and a few that compare by themselves in most
  others. Nothing suggests that any value was one. Round 10 repeats them with a check that can tell.
- Not looked at: code that a library builds as text, unless a line says so.

| Standing | Libraries | Means |
| --- | --- | --- |
| Works | 1 | The official compiler type-checked all of it, and ran its tests and examples without a failure. Tests that were skipped are counted on its line |
| Worked with other code | 10 | The same, but with code that isn't quite what's here. Its line says what differs |
| Works in part | 8 | Some of it ran there, and something is missing or failed, or its main use was never tried. Its line says what |
| Nothing found | 5 | No rule found a reason why it wouldn't work. **Nobody has tried it there** |
| Unknown | 1 | Something in it may not work there, and nothing has shown either way |
| Doesn't work | 12 | It can't be imported there, or most of it doesn't compile. For a library that nobody has tried, something in it is known not to compile |

## The libraries

| Library | Standing | What ran there | What stands in the way | Who or what removes it |
| --- | --- | --- | --- | --- |
| audio-unit | Nothing found | Nothing has run there | — | a round that tries it |
| blake3 | Works in part | Round 9, linux-x64. Tests: 26 passed, 0 failed, 0 skipped. `hello` ran. Archive: the published one **doesn't link there**. The rest ran with a C runtime procedure added to it. **The code has changed since** | the archive needs `__popcountdi2` from the C compiler's runtime library, which that compiler doesn't link | a new package: building the archive adds the procedure now |
| box2d | Works in part | Round 9, linux-x64. Tests: 25 passed, 0 failed, 0 skipped. `hello` and `queries` ran. `tests/api.jai` didn't compile. Archive: the published one **doesn't link there**. The rest ran with a C runtime procedure added to it. **The code has changed since** | the archive needs `__popcountdi2` from the C compiler's runtime library, which that compiler doesn't link | a new package: building the archive adds the procedure now |
| chromaprint | Doesn't work | Round 9, linux-x64. Tests: 0 passed, 0 failed, 0 skipped. The raw module type-checks. The library can't be imported. Archive: the published one. **The code has changed since** | — | — |
| clap | Worked with other code | Round 9, linux-x64. Tests: 7 passed, 0 failed, 0 skipped. `hello` ran. Archive: none. **The code has changed since** | — | — |
| ebur128 | Worked with other code | Round 9, linux-x64. Tests: 38 passed, 0 failed, 1 skipped. `hello` and `normalize` ran. Skipped: measuring at compile time, which needs a shared library. Archive: the published one. **The code has changed since** | — | — |
| faust | Nothing found | Nothing has run there | — | a round that tries it |
| ffmpeg | Nothing found | Nothing has run there | — | a round that tries it |
| ggml | Worked with other code | Round 9, linux-x64. Tests: 11 passed, 0 failed, 0 skipped. `hello` ran. Archive: the published one. **The code has changed since** | — | — |
| git2 | Unknown | Nothing has run there | an `ifx` between whole numbers, whose type may be another there | a look at the place: by reading, module.jai wants an s64 there, so it's harmless |
| kbtextshape | Doesn't work | Round 9, linux-x64. Tests: 0 passed, 0 failed, 0 skipped. The raw module can't be imported. Archive: the published one. **The code has changed since** | the name that stopped it in round 9 is another now, and nobody has seen what comes after it | the next round |
| llama | Works in part | Round 9, linux-x64. Tests: 11 passed, 0 failed, 13 skipped. `hello` ran. **No model was loaded:** the 13 tests that need one were skipped, and `generate`, `chat` and `embed` were only linked. Archive: the published one. **The code has changed since** | — | — |
| llvm-faust | Nothing found | Nothing has run there | — | a round that tries it |
| lv2 | Worked with other code | Round 9, linux-x64. Tests: 8 passed, 0 failed, 0 skipped. `hello` ran. Archive: none. **The code has changed since** | — | — |
| miniaudio | Doesn't work | Round 9, linux-x64. Tests: 0 passed, 0 failed, 0 skipped. The raw module can't be imported. Archive: the published one. **The code has changed since** | the parameters that stopped it in round 9 have other names now, and nobody has seen what comes after them | the next round |
| onnxruntime | Doesn't work | Round 9, linux-x64. Tests: 0 passed, 0 failed, 0 skipped. The raw module type-checks. The library can't be imported. Archive: the published one. **The code has changed since** | `float16` doesn't exist there. The code now uses it only where it does, and hasn't run there since | the next round |
| opus | Worked with other code | Round 9, linux-x64. Tests: 26 passed, 0 failed, 1 skipped. `hello`, `encode_wav` and `decode_file` ran. Skipped: the RFC 8251 test vectors, which weren't there. Archive: the published one. **The code has changed since** | — | — |
| rnnoise | Worked with other code | Round 9, linux-x64. Tests: 13 passed, 0 failed, 1 skipped. `hello` ran. Skipped: real speech, for want of a recording. Archive: the published one. **The code has changed since** | — | — |
| sherpa-onnx | Worked with other code | Round 8, linux-x64. Tests: 38 passed, 0 failed, 10 skipped. `hello`, `transcribe_file` and `vad` ran, and the clip's text was right. The other four examples were only linked. Skipped: what needs models that weren't there. Archive: the published one of 2.0.3-5, with one byte changed. **The code has changed since** | — | — |
| sodium | Works in part | Round 9, linux-x64. Tests: 34 passed, 0 failed, 1 skipped. `hello`, `encrypt_file` and `public_key` ran. `tests/dispatch.jai` didn't compile. Skipped: hashing at compile time, which needs a shared library. Archive: the published one. **The code has changed since** | — | — |
| soloud | Works in part | Round 9, linux-x64. Tests: 23 passed, 0 failed, 0 skipped. `hello` and `render_to_wav` ran, and `play_tone` was only linked. `tests/render.jai` didn't compile. Archive: the published one. **The code has changed since** | — | — |
| soxr | Works in part | Round 9, linux-x64. Tests: 31 passed, 1 failed, 0 skipped. `hello` and `realtime` ran. Archive: the published one. **The code has changed since** | — | — |
| sqlite | Doesn't work | Nothing has run there | ORM only: an `ifx` between whole numbers, whose type may be another there<br>ORM only: the module "Extensions/Json" is Jacket's (3 places)<br>ORM only: code it builds as text has `#insert,scope(call) "name"` with no semicolon in the text, which is an error there (round 6). With one it works (round 7) | a look at the place: by reading, orm/dynamic.jai wants an s64 there, so it's harmless<br>ci/orm-json<br>ci/orm-official |
| taglib | Worked with other code | Round 9, linux-x64. Tests: 26 passed, 0 failed, 0 skipped. `hello` ran, and `show_tags` was only linked. Archive: the published one. **The code has changed since** | — | — |
| tree-sitter | Works in part | Round 9, linux-x64. Tests: 17 passed, 0 failed, 1 skipped. `incremental` ran. `hello`, `queries` and `tests/queries.jai` didn't compile. Skipped: parsing at compile time, which needs a shared library. Archive: the published one. **The code has changed since** | — | — |
| vst3 | Works in part | Round 9, linux-x64. Tests: 12 passed, 0 failed, 0 skipped. `hello` ran. `tests/ids.jai` didn't compile. Archive: none. **The code has changed since** | — | — |
| whisper | Worked with other code | Round 9, linux-x64. Tests: 16 passed, 0 failed, 0 skipped. `hello` and `transcribe_file` ran, and the clip's text was right. Archive: the published one. **The code has changed since** | — | — |
| zstd | Doesn't work | Round 9, linux-x64. Tests: 0 passed, 0 failed, 0 skipped. The raw module can't be imported. Archive: the published one. **The code has changed since** | the name that stopped it in round 9 is another now, and nobody has seen what comes after it | the next round |
| audio-plugin | Doesn't work | Nothing has run there | the note @Module_Asm means something to Jacket's compiler only (2 places)<br>a member named interface, which is a keyword: the official compiler rejects `continue` and `case` here, and no probe has tried this one<br>delete_directory_tree is Jacket's (3 places)<br>the compiler couldn't be asked about this program (for LINUX X64) (7 places)<br>through dsp: #modify on a struct that can return false: where an overload with this struct doesn't fit, the official compiler stops there instead of trying the next (6 places)<br>through dsp: Complex is also in a standard module of the official compiler (Math): a program that imports both doesn't compile there<br>through dsp: `Complex` is also in that compiler's Math module, and its `#modify` refused a type it got. The type has another name and the operators are written differently now, and that hasn't run there<br>through miniaudio: the parameters that stopped it in round 9 have other names now, and nobody has seen what comes after them | ci/plugin-official<br>nobody yet<br>ci/plugin-official<br>nobody yet<br>nobody yet<br>nobody yet<br>the next round<br>the next round |
| dsp | Doesn't work | Round 9, linux-x64. Tests: 0 passed, 0 failed, 0 skipped. `hello` ran. No test file and no other example compiled. Archive: none. **The code has changed since** | #modify on a struct that can return false: where an overload with this struct doesn't fit, the official compiler stops there instead of trying the next (6 places)<br>Complex is also in a standard module of the official compiler (Math): a program that imports both doesn't compile there<br>`Complex` is also in that compiler's Math module, and its `#modify` refused a type it got. The type has another name and the operators are written differently now, and that hasn't run there | nobody yet<br>nobody yet<br>the next round |
| font | Worked with other code | Round 9, linux-x64. Tests: 21 passed, 0 failed, 0 skipped. `hello` and `render_text` ran. Archive: none. **The code has changed since** | — | — |
| midi | Works | Round 8, linux-x64. Tests: 38 passed, 0 failed, 0 skipped. `hello`, `dump_smf` and `write_melody` ran. Archive: none | — | — |
| realtime | Doesn't work | Round 9, linux-x64. Tests: 0 passed, 0 failed, 0 skipped. The library can't be imported. Archive: none. **The code has changed since** | `Allocator`, `Allocator_Mode` and `Type` weren't found there, we think because of an `#import` inside an `#if`. It has moved, and that hasn't run there | the next round |
| shell | Doesn't work | Nothing has run there | delete_directory_tree is Jacket's (2 places)<br>the module "Extensions/Regex" is Jacket's<br>the module "Extensions/Io" is Jacket's<br>an `ifx` between whole numbers where another type is wanted (2 places) | ci/shell-cmd<br>ci/uniform<br>ci/shell-cmd<br>`tools/translate -write` |
| testkit | Doesn't work | Nothing has run there | the module "Extensions/Testing" is Jacket's | ci/build-port-2 |
| uniform | Nothing found | Nothing has run there | — | a round that tries it |
| staffpad-timestretch | Doesn't work | Round 9, linux-x64. Tests: 0 passed, 0 failed, 0 skipped. No example or test file compiled. Archive: none. **The code has changed since** | — | — |
