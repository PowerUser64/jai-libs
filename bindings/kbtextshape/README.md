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
| `Shaped_Text` | `.glyphs` (all of them), `.runs` (`Glyph_Run`: `.glyphs` view, `.font_index`, `.script`, `.direction`, `.paragraph_direction`, `.flags`, `.level`) |
| `visual_order(runs)`, `visual_order(levels)` | The order in which the parts of one line stand, from left to right |
| `find_levels(text, direction)` | The embedding level of each byte, by UAX #9 |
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
- **Runs come in the order of the text.** Each has its embedding level by Unicode's Bidirectional Algorithm, its direction, and its paragraph's direction. `visual_order(runs)` gives their places on a line, from left to right. Direction alone isn't enough for that: in a left-to-right paragraph, "א 12 ב" stands as ב 12 א, but "א a ב" keeps its order, though the number and the "a" are both left to right. A hard line break (`\n`) starts a run with `.LINE_HARD` in its flags: order each line on its own.
- **If you wrap lines,** give white space at a line's end its paragraph's level before ordering (rule L1). `find_levels` has the levels byte by byte.
- **Clusters** are the byte offset of the first character each glyph came from, as HarfBuzz gives with its cluster level 2. Unlike HarfBuzz's default, marks and reordered glyphs keep their own character's offset rather than their base's: an Indic pre-base matra has a larger cluster than the glyph after it. A ligature takes its first character's offset.
- **Fonts** are tried in the order added; the first one that has a character is used, for whole graphemes. kb_text_shape itself prefers the last font pushed; this module sets the flag that reverses it.
- **Features** apply in order, so for one tag a later `Feature` wins (kb_text_shape on its own keeps the earlier one, contrary to its documentation; this module only passes the winner). Ranges are bytes and must fall between characters.
- **Explicit settings.** `options.script` other than `.DONT_KNOW` shapes the whole text as one run in that script, flowing in `options.direction`, or in the script's own direction. Runs still split between fonts.
- **Errors** are an `error: string` returned last, empty on success, in temporary storage. A failed `shape` leaves the shaper usable.
- **Memory.** kb_text_shape allocates its context and each font's parsed tables with `malloc`, freed by `close`. `shape` and `find_breaks` return memory from `context.allocator`, so `,, temp` works; `Shaped_Text` remembers its allocator.
- **Zero values.** A zero `Shaper` works once given a font, and fails clearly before; a zero `Kbts_Font` answers 0, false or "". `close` and `free_shaped_text` are safe twice.
- **Long text.** `shape` and `find_breaks` use much temporary storage: 8.4 MB of text took 1.95 GB. Give them a paragraph at a time, and reset temporary storage in between. Inside kb_text_shape, a very long paragraph without line breaks can take a time that grows with the square of its length: 80 KB of nothing but combining marks took 15 s.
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

**Changed after 2.33-1: the size of `C.break_state`.** It has room for 32 breaks instead of 8, so it's 1552 bytes instead of 1072. The archive and the module have to be of the same version, as always. Nothing to change in your program unless it stores the state's size or bytes.

**Changed after 2.33-1: one name.** The feature tag `case` is `._case` in the raw module, because `case` is a reserved word that the official Jai compiler doesn't take as a name. C's own name, `.KBTS_FEATURE_TAG_case`, works as before. Either prints `_case`. The features you give to this module's own procedures are text, such as `"case"`, and don't change.

### Upstream's limits

From kb_text_shape's own documentation: no hinting; no explicit bidi controls in the raw C API (this module follows them, U+202A to U+202E and U+2066 to U+2069); no shaping for Zawgyi, the Syriac abbreviation mark, or (probably) Egyptian hieroglyphs; no dictionary-based word breaks for CJK; Indic fonts must use the v2 shaping model (`dev2`, not `deva`); no Windows 3.1 Arabic fonts or Thai/Lao PUA fonts; no `stch`. Vertical text isn't offered by its shaping API.

## Differences from HarfBuzz

`tests/harfbuzz.jai` shapes 34 cases with Noto fonts in Latin (ligatures, kerning, small caps, fractions, a feature over part of the text, combining marks, a bold variation, Serbian `locl`), Arabic (joining, lam-alef, harakat, digits), Hebrew (points), Devanagari (i-matra reordering, conjuncts, reph), Thai (sara am, stacked marks), Japanese (three scripts, `palt`), emoji (ZWJ sequences, skin tones, flags, U+FE0F), mixed directions, fallback across three fonts, and explicit settings, and compares every glyph's ID, cluster, advance and offset, and every run's font, direction and script, with HarfBuzz 15.0.0. **31 cases agree exactly.** The other three, each pinned in the test exactly as it is so that a change on either side shows:

| Case | kb_text_shape 2.33 | HarfBuzz / Unicode |
|---|---|---|
| `emoji_variation_selector`: 🏳️‍🌈 ❤️ | Keeps each U+FE0F as an extra zero-width invisible glyph | Folds it into the emoji. The visible glyphs and the total width agree |
| `emoji_skin_tone_and_flag`: 👍🏽 🇯🇵 🇫🇷 | An extra run break before the flags | One run. Glyphs agree |
| `explicit_hebrew_ltr`: Hebrew forced left to right | Kerns differently | Right to left, as Hebrew is written, both agree |

None of these are listed in upstream's documented limitations.

## What's changed from upstream

The archive is built from a changed copy of the header, and `vendor/include/` has upstream's own. [tools/header_changes.jai](https://github.com/PowerUser64/jai-libs/blob/trunk/bindings/kbtextshape/tools/header_changes.jai) has the changes.

| | kb_text_shape 2.33, and this library's 2.33-1 | Now |
|---|---|---|
| **Graphemes in emoji** | A boundary after the second joiner, as in 👨‍👩‍👧 | None, as UAX #29's GB11 says. This is upstream's open pull request [#114](https://github.com/JimmyLefevre/kb/pull/114), by Kelimion |
| **Lines in emoji** | A line could break inside, with two joiners or with one and U+FE0F | None, as UAX #14's LB8a says. This change is ours |
| **Memory while finding breaks** | Some valid text made it write past a buffer, over other parts of its own state. A boundary was then missing, and the direction could be nonsense. It's `find_breaks`, `shape` and `guess_text_properties` that go through this | There's room for every text, and it looks before it writes. This change is ours |
| **Characters of classes over 31 in Indic text** | A shift that C leaves undefined | None. No glyph changed in 165,480 short texts. This change is ours |

Of the 5,225 emoji in Unicode 17's `emoji-test.txt`, 1,555 got a break inside before. None do now, and `tests/unicode.jai` checks them all.

### What this module does itself

These are in Jai, so they need no other archive. Kb_text_shape's own answers, through `C`, are as before.

- **Directions.** `shape` and `find_breaks` follow Unicode's Bidirectional Algorithm ([bidi.jai](bidi.jai)). kb_text_shape decides in one pass, and the rules need to look ahead: in Unicode 17's `BidiCharacterTest.txt`, it gives a wrong direction in 35,673 of the 91,605 cases without explicit controls, and it ignores the controls.
- **Fonts with an explicit `script`.** kb_text_shape chooses no font then. With two fonts and `script = .HEBREW`, "שלום" came out as four missing glyphs if the first font had no Hebrew.
- **Scripts that go on for more than 32767 bytes** without a line break. kb_text_shape loses where they started, and shaped them as no script.
- **A closing quotation mark at the end of a text.** A line could break before the » of "a »" (UAX #14, LB15b).
- **Breaks in order.** `find_breaks` takes a time that grows with the text, and not with its square: 8 µs a byte came down to 0.2 for 40 KB of English. A change of script could also come after later breaks in the list.

**What comes out differently since 2.33-1:**

- Text that mixes directions, or has right-to-left letters and punctuation, splits into other runs. Brackets, punctuation and spaces between the directions, or at the end, can have another direction, and brackets that turn around have the other glyph.
- If you placed the runs by `direction`, use `visual_order`.
- `find_breaks` gives a `.DIRECTION` break at the start of every paragraph, and its `direction` is never `.DONT_KNOW`: text without letters is left to right, as Unicode says.
- A run of a text with right-to-left characters that has no direction of its own is never `.DONT_KNOW` either.
- `Glyph_Run` has a new last member, `level`, and `Shaper` has two. Programs that name members compile as before.

Text that's all left to right goes the old way, and splits as it did. Shaping it takes at most 0.6% more instructions than before (counted for English and Hindi). Hebrew takes 43% more, and a text that changes direction at every word 71% more.

## How it was checked

- **Against HarfBuzz**, as above. HarfBuzz doesn't split text into runs, so each case lists its runs in `tools/oracle/make_golden.py` by hand: their direction worked out by the Unicode Bidirectional Algorithm, their script by UAX #24 with common characters taking the script before them, and their font as the first in the list whose `cmap` has the character. HarfBuzz then shapes each run with the whole text as context, at cluster level 2. The fonts are subsets made by fontTools (every OpenType feature and variation table kept), and both shapers read the same files.
- **Against the font files**: metrics, glyph IDs and names as fontTools reads them.
- **Against Unicode's own tests for directions:** every case of `BidiCharacterTest.txt` (91,707) and `BidiTest.txt` (490,846 sequences, 770,241 cases) of Unicode 17.0.0 gives the level of each character and their order on the line, explicit controls and isolates included. None is left out. `tests/unicode/` has them all, written shorter.
- **Against Unicode's own tests for boundaries**, also of 17.0.0: every emoji of `emoji-test.txt` (5,225) stays whole. `GraphemeBreakTest.txt`: 757 of 766 cases are right. `WordBreakTest.txt`: 1,942 of 1,944. `LineBreakTest.txt`: 19,184 of 19,338, in the strict style. kb_text_shape's tables are older than Unicode 17, which explains most of the others, and `tests/unicode.jai` pins each: conjuncts in Myanmar, Balinese and Khmer count as two graphemes; a line may break before a Thai or Myanmar vowel sign that follows another script, and after a hyphen that starts a Hebrew word; U+2701, which Unicode 17 no longer counts as a pictograph, still joins to the next.
- **Against Unicode's rules**, by hand: script detection, and how mixed text stands on a line.
- Errors, zero values, double `close`, truncated and non-font data, invalid UTF-8, bad feature tags and ranges, feature order, variations, `#run`. Changing one number in the golden data fails the test, naming the glyph.
- Linked with every other binding in this repository in one program on linux-x64, which ran and passed. The archive exports only `kbts_*` symbols.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran: all tests and examples, locally on Jacket 0.44.0 and a source checkout of that time, and in CI, on Jacket 0.45.0 too (integration run 48505388574) |
| linux-arm64, macos-arm64, macos-x64, windows-x64 | Ran in CI: all tests and examples, against the published archives, which CI built (publish-prebuilts run 47655126377) |

The archives are 560 KB to 800 KB each. The Linux ones were built on Ubuntu 22.04 and need nothing newer than its glibc. On linux-x64, packages after 2.33-1 also link without libgcc, as the official Jai compiler links: that archive has its own `__popcountdi2`.

### Using it at compile time

With `lib/linux-x64/libkbtextshape.so` in place, which comes with the published archive, compile-time code can call everything here: `#run` can shape a string, and the final program still links the static archive. Without it, `#run` gives a clear error and can't load some other library by mistake. `tools/make_shared.jai` makes the file. Only linux-x64 has one. Nothing here calls back from C.

## Maintainers

`tools/build_libs.jai` downloads `kb_text_shape.h` at commit `0432c21` (the 2.33 release) with a pinned SHA-256, copies it to `vendor/include/`, makes a changed copy, and compiles that once with `KB_TEXT_SHAPE_IMPLEMENTATION` into the archive. It stops if upstream's text at those places isn't as expected. It does nothing if the archive exists, unless given `-- force`. It needs `cc` and `ar` (Linux, macOS) or a Visual Studio prompt (Windows).

```sh
jaic tools/build_libs.jai -interp -- force     # the archive, and vendor/include/kb_text_shape.h
jaic tools/generate.jai -interp                # c/module.jai, and enums.jai with the script and language enums
jaic tools/make_shared.jai -interp             # the .so for compile-time use, on Linux
jaic tools/make_unicode.jai -interp            # bidi_table.jai and tests/unicode/, from Unicode's files
```

The golden data and test fonts come from `tools/oracle/make_golden.py`, run once by a maintainer in a uv virtual environment, never by tests:

```sh
uv venv <scratch>/venv && VIRTUAL_ENV=<scratch>/venv uv pip install -r tools/oracle/requirements.txt
<scratch>/venv/bin/python -I tools/oracle/make_golden.py <scratch>/font-cache
```

## License

kb_text_shape is under the **zlib license**, © 2024-2025 Jimmy Lefevre, as its `LICENSE` file and the end of the header both say. It allows use in any software, including closed source, with no attribution required in binaries (an acknowledgment is appreciated), as long as altered sources are marked as such and the notice stays in source distributions. The header in `vendor/include/` is unmodified. The archive comes from a changed copy, which says so in its first line: see [above](#whats-changed-from-upstream).

`bidi_table.jai` and the data in `tests/unicode/` come from Unicode's files, © 1991-2026 Unicode, Inc., under the **Unicode License V3**: [vendor/licenses/Unicode-LICENSE.txt](vendor/licenses/Unicode-LICENSE.txt). `tools/make_unicode.jai` writes them. A program that uses this module holds that table, so the license's notice goes with it, in the program's documentation for example.

The test fonts in `tests/fonts/` are subsets of Noto Sans, Noto Sans Arabic, Hebrew, Devanagari, Thai and JP, and Noto Color Emoji, from [google/fonts](https://github.com/google/fonts), under the **SIL Open Font License 1.1**; [tests/fonts/OFL.txt](tests/fonts/OFL.txt) has each family's copyright line and the license. The subsets keep their names and notices, and are only used by the tests and examples. Noto Sans JP's license reserves the name "Source", which the subset doesn't use.
