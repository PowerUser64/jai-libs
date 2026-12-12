# kbtextshape for Jai

Bindings for [kb_text_shape](https://github.com/JimmyLefevre/kb) 2.33 by Jimmy Lefevre, a single-header C library for Unicode text segmentation and OpenType shaping: it turns a UTF-8 string and your fonts into glyph IDs and positions, the job HarfBuzz does, including ligatures, kerning, Arabic joining, Indic reordering, mark positioning, emoji sequences, bidirectional runs and font fallback. It reads the fonts' OpenType tables itself. It doesn't rasterize, and it doesn't lay out paragraphs. Linked statically, with nothing but libc.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs kbtextshape` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

```jai
#import "Basic";
#import "kbtextshape";

main :: () {
    shaper: Shaper;
    defer close(*shaper);
    // In order of preference: each character uses the first font that has it.
    _, error := add_font_file(*shaper, "NotoSans-Regular.ttf");
    if error { print("%\n", error); exit(1); }
    add_font_file(*shaper, "NotoSansArabic-Regular.ttf");

    shaped, shape_error := shape(*shaper, "office مرحبا");
    defer free_shaped_text(*shaped);
    if shape_error { print("%\n", shape_error); exit(1); }

    pen := 0;
    for run: shaped.runs {
        for run.glyphs {
            // Font units, y up: draw glyph `it.id` of shaper.fonts[run.font_index] here.
            print("glyph % at %,%\n", it.id, pen + it.x_offset, it.y_offset);
            pen += it.x_advance;
        }
    }
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

From this folder, the examples and tests run with the fonts in `tests/fonts/`:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin   # three scripts, three fonts
jaic examples/wrap.jai -import_dir .. -exe examples/wrap.bin && ./examples/wrap.bin     # line wrapping with find_breaks
jacket test
```

## Getting it into a project

1. Copy this folder, `bindings/kbtextshape/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name kbtextshape --module bindings/kbtextshape`, then `jacket run`.

## What you need

Jacket and the platform's linker, which Jacket uses for every program: Xcode Command Line Tools on macOS, MSVC Build Tools on Windows, `cc`/`ld` on Linux. The archive needs only the C library (`malloc`, `memcpy`, `fopen`), with the `/MD` CRT on Windows.

## API

Everything from `#import "kbtextshape"`. The doc comments in [module.jai](module.jai) have the details, and `jacket doc` renders them.

| | |
|---|---|
| `Shaper`, `add_font(*s, bytes, index = 0)`, `add_font_file(*s, path, index = 0)`, `close(*s)` | A list of fonts in order of preference. A zero value is ready; `add_font` returns the font's index. The shaper keeps its own parsed copy, so the bytes may go |
| `shape(*s, text, options)` | A `Shaped_Text`, error. Release with `free_shaped_text(*shaped)` |
| `Shape_Options` | `.direction` (paragraph), `.language`, `.script` (set it to turn off detection), `.features` |
| `Feature` | `.{tag = "liga", value = 0}`, with an optional byte range `start`, `end` |
| `Shaped_Text` | `.glyphs` (all of them), `.runs` (`Glyph_Run`: `.glyphs` view, `.font_index`, `.script`, `.direction`, `.paragraph_direction`, `.flags`) |
| `Shaped_Glyph` | `.id`, `.cluster` (byte offset in the text), `.x_advance`, `.y_advance`, `.x_offset`, `.y_offset`, in font units |
| `set_variation(*s, font_index, "wght", 700)` | Variable fonts |
| `total_advance(glyphs)` | Width in font units |
| `Kbts_Font`, `open_font(bytes, index)`, `open_font_file(path)`, `close(*f)` | One font on its own: `.units_per_em`, `.ascent`, `.descent`, `.line_gap`, `.cap_height`, the bounding box |
| `font_count(bytes)`, `glyph_id(*f, codepoint)`, `covers(*f, text)`, `font_family(*f)` | Collections, the character map, coverage with Unicode normalization, the family name |
| `find_breaks(text, direction, japanese)` | Unicode boundaries: graphemes, words, line-break opportunities, direction and script changes, as `Text_Break`s sorted by byte position |
| `guess_text_properties(text)`, `script_direction(script)` | The first direction and script in a text; a script's direction |
| `script_from_tag("arab")`, `language_from_tag("JAN")` | OpenType tags to `Kbts_Script` and `Kbts_Language` |
| `kbtextshape_version()` | "2.33" |

Things worth knowing:

- **Units.** Everything is in font units, y up, unscaled: multiply by `pixel_size / font.units_per_em`. Draw each glyph at the pen plus its offset, then advance the pen. Within a run, glyphs are in visual order, left to right, also for right-to-left runs.
- **Runs come in the order of the text.** Each has its direction, and the paragraph's direction. Placing the runs of a mixed-direction line left to right is yours to do; kb_text_shape exposes directions but not bidi embedding levels, so for a right-to-left paragraph, reverse the runs and then restore the order inside each stretch of left-to-right runs. A hard line break (`\n`) starts a run with `.LINE_HARD` in its flags.
- **Clusters** are the byte offset of the first character each glyph came from, as HarfBuzz gives with its cluster level 2. Unlike HarfBuzz's default, marks and reordered glyphs keep their own character's offset rather than their base's: an Indic pre-base matra has a larger cluster than the glyph after it. A ligature takes its first character's offset.
- **Fonts** are tried in the order added; the first one that has a character is used, for whole graphemes. kb_text_shape itself prefers the last font pushed; this module sets the flag that reverses it.
- **Features** apply in order, so for one tag a later `Feature` wins (kb_text_shape on its own keeps the earlier one, contrary to its documentation; this module only passes the winner). Ranges are bytes and must fall between characters.
- **Explicit settings.** `options.script` other than `.DONT_KNOW` shapes the whole text as one run in that script, flowing in `options.direction`, or in the script's own direction. Use it with one font: see below.
- **Errors** are an `error: string` returned last, empty on success, in temporary storage. A failed `shape` leaves the shaper usable.
- **Memory.** kb_text_shape allocates its context and each font's parsed tables with `malloc`, freed by `close`. `shape` and `find_breaks` return memory from `context.allocator`, so `,, temp` works; `Shaped_Text` remembers its allocator.
- **Zero values.** A zero `Shaper` works once given a font, and fails clearly before; a zero `Kbts_Font` answers 0, false or "". `close` and `free_shaped_text` are safe twice.
- **Threads.** One `Shaper` per thread.
- **Untrusted fonts.** Upstream says plainly that it gives no security guarantee: don't shape with font files you don't trust. This module rejects data that isn't a font and fonts with no `head` table, nothing more.
- **Logging.** Neither kb_text_shape nor this module logs anything.
- `for` over results needs nothing special: `runs` and `glyphs` are plain arrays.

### The raw C API

`C :: #import "kbtextshape/c";` has all of kb_text_shape.h, without the `kbts_` prefix. `shaper.handle` and `*font.raw` pass straight to it.

**Changed after 2.33-1: allocators.** The raw module declared every `Allocator` parameter and field as `*C.allocator_function`, a pointer to a procedure variable, where C has a function pointer. They're now `C.allocator_function`. If you pass an allocator to `C`:

- Variables, fields and parameters of yours declared as `*C.allocator_function` become `C.allocator_function`, or they no longer compile.
- Code that passed `*my_allocator_variable` has to pass `my_allocator_variable`.
- Code that passed `xx my_allocator` still compiles. Drop the `xx`, so that the compiler checks the procedure's type.

The allocator procedure itself doesn't change: none of its parameters is a callback. Nor does code that passes `null`, or uses only this module's own procedures.

**Changed after 2.33-1: one name.** The feature tag `case` is `._case` in the raw module, because `case` is a reserved word that the official Jai compiler doesn't take as a name. C's own name, `.KBTS_FEATURE_TAG_case`, works as before. Either prints `_case`. The features you give to this module's own procedures are text, such as `"case"`, and don't change.

### Upstream's limits

From kb_text_shape's own documentation: no hinting; no explicit bidi controls (U+202A to U+202E, U+2066 to U+2069 are ignored); no shaping for Zawgyi, the Syriac abbreviation mark, or (probably) Egyptian hieroglyphs; no dictionary-based word breaks for CJK; Indic fonts must use the v2 shaping model (`dev2`, not `deva`); no Windows 3.1 Arabic fonts or Thai/Lao PUA fonts; no `stch`. Vertical text isn't offered by its shaping API.

## Differences from HarfBuzz

`tests/harfbuzz.jai` shapes 34 cases with Noto fonts in Latin (ligatures, kerning, small caps, fractions, a feature over part of the text, combining marks, a bold variation, Serbian `locl`), Arabic (joining, lam-alef, harakat, digits), Hebrew (points), Devanagari (i-matra reordering, conjuncts, reph), Thai (sara am, stacked marks), Japanese (three scripts, `palt`), emoji (ZWJ sequences, skin tones, flags, U+FE0F), mixed directions, fallback across three fonts, and explicit settings, and compares every glyph's ID, cluster, advance and offset, and every run's font, direction and script, with HarfBuzz 15.0.0. **30 cases agree exactly.** The other four, each pinned in the test exactly as it is so that a change on either side shows:

| Case | kb_text_shape 2.33 | HarfBuzz / Unicode |
|---|---|---|
| `bidi_rtl_paragraph`: "שלום, world!" | The final "!" stays in the left-to-right run with "world" | Unicode's bidi rules (N1, N2) make it right-to-left, so it shows at the far left. Glyphs agree |
| `emoji_variation_selector`: 🏳️‍🌈 ❤️ | Keeps each U+FE0F as an extra zero-width invisible glyph | Folds it into the emoji. The visible glyphs and the total width agree |
| `emoji_skin_tone_and_flag`: 👍🏽 🇯🇵 🇫🇷 | An extra run break before the flags | One run. Glyphs agree |
| `explicit_hebrew_ltr`: Hebrew forced left to right | Kerns differently | Right to left, as Hebrew is written, both agree |

Not shaping differences, but found here too:

- **Directions in mixed text are often wrong.** The first row above is one case of many. In Unicode 17's `BidiCharacterTest.txt`, 35,673 of the 91,605 cases without explicit controls get a wrong direction for at least one character. Those cases are made to be hard, but ordinary text is affected too: a closing bracket, punctuation at the end of a text, spaces between the two directions. kb_text_shape decides in one pass, and Unicode's rules need to look ahead. Text in one direction isn't affected.
- **An explicit `options.script` doesn't choose between fonts.** With two fonts and `script = .HEBREW`, "שלום" was shaped with the first font, which has no Hebrew, and gave four missing glyphs. With one font, or without `script`, this doesn't happen.

None of these are listed in upstream's documented limitations.

## What's changed from upstream

The archive is built from a copy of the header with two changes to how it finds breaks. `vendor/include/` has upstream's own header.

| | kb_text_shape 2.33, and this library's 2.33-1 | Now |
|---|---|---|
| **Graphemes in emoji** | A boundary after the second joiner, as in 👨‍👩‍👧 | None, as UAX #29's GB11 says. This is upstream's open pull request [#114](https://github.com/JimmyLefevre/kb/pull/114), by Kelimion |
| **Lines in emoji** | A line could break inside, with two joiners or with one and U+FE0F | None, as UAX #14's LB8a says. This change is ours |

Of the 5,225 emoji in Unicode 17's `emoji-test.txt`, 1,555 got a break inside before. None do now, and `tests/unicode.jai` checks them all.

## How it was checked

- **Against HarfBuzz**, as above. HarfBuzz doesn't split text into runs, so each case lists its runs in `tools/oracle/make_golden.py` by hand: their direction worked out by the Unicode Bidirectional Algorithm, their script by UAX #24 with common characters taking the script before them, and their font as the first in the list whose `cmap` has the character. HarfBuzz then shapes each run with the whole text as context, at cluster level 2. The fonts are subsets made by fontTools (every OpenType feature and variation table kept), and both shapers read the same files.
- **Against the font files**: metrics, glyph IDs and names as fontTools reads them.
- **Against Unicode's rules**: word, grapheme and line boundaries, script and direction detection.
- Errors, zero values, double `close`, truncated and non-font data, invalid UTF-8, bad feature tags and ranges, feature order, variations, `#run`. Changing one number in the golden data fails the test, naming the glyph.
- Linked with every other binding in this repository in one program on linux-x64, which ran and passed. The archive exports only `kbts_*` symbols.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran: all tests and examples, locally on Jacket 0.44.0 and a source checkout of that time, and in CI, on Jacket 0.45.0 too (integration run 48505388574) |
| linux-arm64, macos-arm64, macos-x64, windows-x64 | Ran in CI: all tests and examples, against the published archives, which CI built (publish-prebuilts run 47655126377) |

The archives are 560 KB to 800 KB each. The Linux ones were built on Ubuntu 22.04 and need nothing newer than its glibc. Linux packages after 2.33-1 also link without libgcc, as the official Jai compiler links: the archive has its own `__popcountdi2`.

### Using it at compile time

With `lib/linux-x64/libkbtextshape.so` in place, which comes with the published archive, compile-time code can call everything here: `#run` can shape a string, and the final program still links the static archive. Without it, `#run` gives a clear error and can't load some other library by mistake. `tools/make_shared.jai` makes the file. Only linux-x64 has one. Nothing here calls back from C.

## Maintainers

`tools/build_libs.jai` downloads `kb_text_shape.h` at commit `0432c21` (the 2.33 release) with a pinned SHA-256, copies it to `vendor/include/`, changes two places in another copy, and compiles that once with `KB_TEXT_SHAPE_IMPLEMENTATION` into the archive. It stops if upstream's text at those places isn't as expected. It does nothing if the archive exists, unless given `-- force`. It needs `cc` and `ar` (Linux, macOS) or a Visual Studio prompt (Windows).

```sh
jaic tools/build_libs.jai -interp -- force     # the archive, and vendor/include/kb_text_shape.h
jaic tools/generate.jai -interp                # c/module.jai, and enums.jai with the script and language enums
jaic tools/make_shared.jai -interp             # the .so for compile-time use, on Linux
jaic tools/make_unicode.jai -interp            # tests/unicode/, from Unicode's files
```

The golden data and test fonts come from `tools/oracle/make_golden.py`, run once by a maintainer in a uv virtual environment, never by tests:

```sh
uv venv <scratch>/venv && VIRTUAL_ENV=<scratch>/venv uv pip install -r tools/oracle/requirements.txt
<scratch>/venv/bin/python -I tools/oracle/make_golden.py <scratch>/font-cache
```

## License

kb_text_shape is under the **zlib license**, © 2024-2025 Jimmy Lefevre, as its `LICENSE` file and the end of the header both say. It allows use in any software, including closed source, with no attribution required in binaries (an acknowledgment is appreciated), as long as altered sources are marked as such and the notice stays in source distributions. The header in `vendor/include/` is unmodified. The archive comes from a changed copy, which says so in its first line: see [above](#whats-changed-from-upstream).

The data in `tests/unicode/` comes from Unicode's files, © 1991-2026 Unicode, Inc., under the **Unicode License V3**: [vendor/licenses/Unicode-LICENSE.txt](vendor/licenses/Unicode-LICENSE.txt). `tools/make_unicode.jai` writes it.

The test fonts in `tests/fonts/` are subsets of Noto Sans, Noto Sans Arabic, Hebrew, Devanagari, Thai and JP, and Noto Color Emoji, from [google/fonts](https://github.com/google/fonts), under the **SIL Open Font License 1.1**; [tests/fonts/OFL.txt](tests/fonts/OFL.txt) has each family's copyright line and the license. The subsets keep their names and notices, and are only used by the tests and examples. Noto Sans JP's license reserves the name "Source", which the subset doesn't use.
