# The libraries on the official Jai compiler

Written by `tools/official_status/status.jai`: don't edit it. Change `facts.txt` or `rounds.txt` there, and run `jaic tools/official_status/status.jai - -write`.
CI fails when this page isn't what that program would write.

Where the answers come from:

- **What ran there** is from the reports of people who have the official compiler. Every one was on linux-x64. Nothing has run on Windows, macOS or ARM64.
- **What stands in the way** is what `tools/translate` finds in the code that users import, and what people have found besides. Tests, tools and examples aren't counted.
- Of the published archives, only sherpa-onnx's has been linked there, with one byte changed.
- Not looked at: code that a library builds as text, unless a line says so, and comparisons with a NaN such as `if !(x > 0)`, which nobody has tried there.

| Standing | Libraries | Means |
| --- | --- | --- |
| Works | 1 | The official compiler ran its examples and tests, on the platform named, with this code. See the counts: a test may have failed or been skipped |
| Worked, changed since | 3 | The same, but the code that users import has changed since |
| Nothing found | 25 | No rule found a reason why it wouldn't work. **Nobody has tried it there** |
| Unknown | 2 | Something in it may not work there, and nothing has shown either way |
| Known not to work | 5 | Something in it, or in a library it uses, is known not to compile there. The rest of it may work |

## The libraries

| Library | Standing | What ran there | What stands in the way | Who or what removes it |
| --- | --- | --- | --- | --- |
| audio-unit | Nothing found | Nothing has run there | handles don't pass to `#import "audio-unit/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| blake3 | Worked, changed since | Round 8, linux-x64: 30 passed, 0 failed, 0 skipped. **The code has changed since**. Archive: built there from C source without SIMD, not the published one | — | — |
| box2d | Nothing found | Nothing has run there | handles don't pass to `#import "box2d/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| chromaprint | Nothing found | Nothing has run there | handles don't pass to `#import "chromaprint/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| clap | Nothing found | Nothing has run there | handles don't pass to `#import "clap/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| ebur128 | Worked, changed since | Round 8, linux-x64: 42 passed, 1 failed, 1 skipped. **The code has changed since**. Archive: built there from C source, not the published one | one test failed in round 8, because a NaN there isn't unequal to itself. The test is written differently now, and hasn't run there since | the next round |
| faust | Nothing found | Nothing has run there | handles don't pass to `#import "faust/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| ffmpeg | Nothing found | Nothing has run there | handles don't pass to `#import "ffmpeg/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| ggml | Nothing found | Nothing has run there | handles don't pass to `#import "ggml/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| git2 | Unknown | Nothing has run there | an `ifx` between whole numbers, whose type may be another there<br>handles don't pass to `#import "git2/c"` | a look at the place: by reading, module.jai wants an s64 there, so it's harmless<br>the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| kbtextshape | Nothing found | Nothing has run there | handles don't pass to `#import "kbtextshape/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| llama | Nothing found | Nothing has run there | handles don't pass to `#import "llama/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| llvm-faust | Nothing found | Nothing has run there | handles don't pass to `#import "llvm-faust/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| lv2 | Nothing found | Nothing has run there | — | a round that tries it |
| miniaudio | Nothing found | Nothing has run there | handles don't pass to `#import "miniaudio/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| onnxruntime | Nothing found | Nothing has run there | handles don't pass to `#import "onnxruntime/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| opus | Nothing found | Nothing has run there | handles don't pass to `#import "opus/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| rnnoise | Nothing found | Nothing has run there | handles don't pass to `#import "rnnoise/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| sherpa-onnx | Worked, changed since | Round 8, linux-x64: 50 passed, 0 failed, 10 skipped. **The code has changed since**. Archive: the published one, with one byte changed | — | — |
| sodium | Nothing found | Nothing has run there | handles don't pass to `#import "sodium/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| soloud | Nothing found | Nothing has run there | handles don't pass to `#import "soloud/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| soxr | Nothing found | Nothing has run there | handles don't pass to `#import "soxr/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| sqlite | Known not to work | Nothing has run there | ORM only: an `ifx` between whole numbers, whose type may be another there<br>ORM only: the module "Extensions/Json" is Jacket's (3 places)<br>ORM only: code it builds as text has `#insert,scope(call) "name"` with no semicolon in the text, which is an error there (round 6). With one it works (round 7)<br>handles don't pass to `#import "sqlite/c"` | a look at the place: by reading, orm/dynamic.jai wants an s64 there, so it's harmless<br>ci/orm-json<br>nobody yet: three lines, orm/extras.jai and orm/filter.jai<br>the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| taglib | Nothing found | Nothing has run there | handles don't pass to `#import "taglib/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| tree-sitter | Known not to work | Nothing has run there | the module "Extensions/Regex" is Jacket's<br>handles don't pass to `#import "tree-sitter/c"` | ci/uniform<br>the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| vst3 | Nothing found | Nothing has run there | — | a round that tries it |
| whisper | Nothing found | Nothing has run there | handles don't pass to `#import "whisper/c"` | the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| zstd | Unknown | Nothing has run there | an `ifx` between whole numbers, whose type may be another there<br>handles don't pass to `#import "zstd/c"` | a round that type-checks zstd/c<br>the decision in [RAW_MODULES.md](RAW_MODULES.md) |
| audio-plugin | Known not to work | Nothing has run there | the note @Module_Asm means something to Jacket's compiler only (2 places)<br>delete_directory_tree is Jacket's (3 places) | nobody yet: an exported variable works there, a constant doesn't (round 7, probes exported_struct_*), so `clap_entry` could be one for that compiler<br>nobody yet |
| dsp | Nothing found | Nothing has run there | — | a round that tries it |
| font | Nothing found | Nothing has run there | — | a round that tries it |
| midi | Works | Round 8, linux-x64: 42 passed, 0 failed, 0 skipped. Archive: none | — | — |
| realtime | Nothing found | Nothing has run there | — | a round that tries it |
| shell | Known not to work | Nothing has run there | delete_directory_tree is Jacket's (2 places)<br>the module "Extensions/Regex" is Jacket's<br>the module "Extensions/Io" is Jacket's | ci/shell-cmd<br>ci/uniform<br>ci/shell-cmd |
| testkit | Known not to work | Nothing has run there | the module "Extensions/Testing" is Jacket's | nobody yet |
| staffpad-timestretch | Nothing found | Nothing has run there | — | a round that tries it |
