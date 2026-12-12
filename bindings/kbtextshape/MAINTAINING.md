# Maintaining kbtextshape

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [bindings/kbtextshape in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/kbtextshape). Packages leave out `tools/` and `tests/`, but for `tests/fonts/`, which the examples use.

## Commands

Run them from this folder.

| Command | What it does |
|---|---|
| `jacket test` | Runs the tests, with the fonts in `tests/fonts/` |
| `jaic tools/build_libs.jai -interp -- force` | Builds the archive, and writes `vendor/include/kb_text_shape.h` |
| `jaic tools/generate.jai -interp` | Writes `c/module.jai`, and `enums.jai` with the scripts and languages. It needs libclang, `llvm-nm`, a C compiler, and the archive in `lib/` |
| `jaic tools/make_shared.jai -interp` | Makes the shared library for `#run`, on Linux. It needs Zig, or `cc` with `-- local`, for this machine only |
| `jaic tools/make_unicode.jai -interp` | Writes `bidi_table.jai` and `tests/unicode/` from Unicode's files. It needs the network |

## How it's built

`tools/build_libs.jai` downloads `kb_text_shape.h` at commit `0432c21` (the 2.33 release) with a pinned SHA-256, copies it to `vendor/include/`, makes a changed copy, and compiles that once with `KB_TEXT_SHAPE_IMPLEMENTATION` into the archive. The changes are in `tools/header_changes.jai`, which `tools/generate.jai` uses too, as `C.break_state` is larger. It stops if upstream's text at those places isn't as expected. It does nothing if the archive exists, unless given `-- force`. It needs `cc` and `ar` (Linux, macOS) or a Visual Studio prompt (Windows).

Each archive has less than 1 MB. The Linux ones are built on Ubuntu 22.04, and need nothing newer than its glibc. On linux-x64, the archive has its own `__popcountdi2`, so it links without libgcc.

## How it's tested

- **Against HarfBuzz**, 34 texts with Noto fonts: Latin (ligatures, kerning, small caps, fractions, a feature over part of the text, combining marks, a bold variation, Serbian `locl`), Arabic (joining, lam-alef, harakat, digits), Hebrew (points), Devanagari (i-matra reordering, conjuncts, reph), Thai (sara am, stacked marks), Japanese (three scripts, `palt`), emoji (ZWJ sequences, skin tones, flags, U+FE0F), mixed directions, fallback across three fonts, and explicit settings. The three that differ are pinned as they are, so that a change on either side shows. HarfBuzz doesn't split text into runs, so each case lists its runs in `tools/oracle/make_golden.py` by hand: their direction worked out by the Unicode Bidirectional Algorithm, their script by UAX #24 with common characters taking the script before them, and their font as the first in the list whose `cmap` has the character. HarfBuzz then shapes each run with the whole text as context, at cluster level 2. The fonts are subsets made by fontTools (every OpenType feature and variation table kept), and both shapers read the same files.
- **Against the font files**: metrics, glyph IDs and names as fontTools reads them.
- **Against Unicode's own tests for directions:** every case of `BidiCharacterTest.txt` (91,707) and `BidiTest.txt` (490,846 sequences, 770,241 cases) of Unicode 17.0.0 gives the level of each character and their order on the line, explicit controls and isolates included. None is left out. `tests/unicode/` has them all, written shorter.
- **Against Unicode's own tests for boundaries**, also of 17.0.0: every emoji of `emoji-test.txt` (5,225) stays whole. `GraphemeBreakTest.txt`: 757 of 766 cases are right. `WordBreakTest.txt`: 1,942 of 1,944. `LineBreakTest.txt`: 19,184 of 19,338, in the strict style. `tests/unicode.jai` pins each of the others. Conjuncts in Myanmar, Balinese and Khmer count as two graphemes. Of the 154 wrong lines, 128 have a Thai or Myanmar vowel sign after another script, where rule LB1 takes the sign for a combining mark and kb_text_shape takes it for a letter, and 23 have a hyphen that starts a Hebrew word. U+2701, which Unicode 17 no longer counts as a pictograph, still joins to what's before it after a zero-width joiner.
- **The memory of `C.break_state`:** `tests/breaks.jai` has texts that need nine breaks at once, through the module, and through `C` with guarded memory behind the state. The changed header was also fuzzed with AddressSanitizer and UndefinedBehaviorSanitizer, in 1.66 million runs without a finding.
- **Against Unicode's rules**, by hand: script detection, and how mixed text stands on a line.
- Errors, zero values, double `close`, truncated and non-font data, invalid UTF-8, bad feature tags and ranges, feature order, variations, `#run`. Changing one number in the golden data fails the test, naming the glyph.
- Linked with every other binding in this repository in one program on linux-x64, which ran and passed. The archive exports only `kbts_*` symbols.

## The test data

The golden data and test fonts come from `tools/oracle/make_golden.py`, run once by a maintainer in a uv virtual environment, never by tests:

```sh
uv venv <scratch>/venv && VIRTUAL_ENV=<scratch>/venv uv pip install -r tools/oracle/requirements.txt
<scratch>/venv/bin/python -I tools/oracle/make_golden.py <scratch>/font-cache
```

The test fonts in `tests/fonts/` are subsets of Noto Sans, Noto Sans Arabic, Hebrew, Devanagari, Thai and JP, and Noto Color Emoji, from [google/fonts](https://github.com/google/fonts), under the **SIL Open Font License 1.1**; [tests/fonts/OFL.txt](tests/fonts/OFL.txt) has each family's copyright line and the license. The subsets keep their names and notices, and are only used by the tests and examples. Noto Sans JP's license reserves the name "Source", which the subset doesn't use.
