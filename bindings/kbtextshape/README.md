# kbtextshape

Jai bindings for [kb_text_shape](https://github.com/JimmyLefevre/kb) 2.33 by Jimmy Lefevre, which turns text and your fonts into glyphs and their places: the job that HarfBuzz does. It handles ligatures, kerning, Arabic, Indic and other scripts, marks, emoji, text in both directions, and several fonts for one text. It also finds where words and lines can break. It doesn't draw, and it doesn't lay out paragraphs.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | zlib, with a table under the Unicode License: [details](#license) |
| **At run time** | The C library, and on Windows the Visual C++ runtime |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

**Use 2.33-3 or later.** 2.33-2 and 2.33-1 crash with ordinary Khmer words and fonts: [details](CHANGELOG.md#233-3). 2.33-1 can also write outside its memory with some texts, breaks up many emoji, and gets mixed directions wrong: [details](CHANGELOG.md#233-2).

This shapes a text in two scripts, with two fonts. Any TrueType or OpenType fonts will do:

```jai,no_run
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

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs kbtextshape` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=kbtextshape&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `kbtextshape/`, or put `kbtextshape/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name kbtextshape --module bindings/kbtextshape --min-release-age 0`, then `jaic modules/kbtextshape/build.jai -interp -- libs kbtextshape`. Then `jacket run`, or compile with `-import_dir modules/kbtextshape/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these.

| Call | What it does |
|---|---|
| `Shaper`, `add_font(*s, bytes, index = 0)`, `add_font_file(*s, path, index = 0)`, `close(*s)` | A list of fonts in order of preference. A zero value is ready. The bytes may go after the call. `add_font` returns the font's index, for `set_variation` and `run.font_index` |
| `shape(*s, text, options)`, `free_shaped_text(*shaped)` | Shapes a text |
| `set_variation(*s, font_index, "wght", 700)` | Sets an axis of a variable font |
| `total_advance(glyphs)` | The width, in font units |
| `find_breaks(text, direction, japanese)` | Where characters, words and lines can break, and where direction and script change, by byte position |
| `visual_order(runs)`, `visual_order(levels)` | The order in which the parts of one line stand, from left to right |
| `find_levels(text, direction)` | Each byte's embedding level, by Unicode's Bidirectional Algorithm (UAX #9) |
| `guess_text_properties(text)`, `script_direction(script)` | The first direction and script in a text, and a script's direction |
| `script_from_tag("arab")`, `language_from_tag("JAN")` | OpenType tags as `Kbts_Script` and `Kbts_Language` |
| `kbtextshape_version()` | `"2.33"` |

| `Shape_Options` | Meaning |
|---|---|
| `direction` | The paragraph's |
| `language` | For letters that differ by language |
| `script` | The whole text is one run in this script, in `direction` or the script's own. Only fonts still split it |
| `features` | `Feature`s such as `.{tag = "liga", value = 0}`, for all of the text or from byte `start` to `end`, which must fall between characters. The last one for a tag wins |

| `Shaped_Text` | What's in it |
|---|---|
| `runs` | `Glyph_Run`s: `glyphs`, `font_index`, `script`, `direction`, `paragraph_direction`, `flags`, `level` |
| `glyphs` | All of them: `id`, `cluster` (the byte in the text), `x_advance`, `y_advance`, `x_offset`, `y_offset` |

| One font by itself | What it does |
|---|---|
| `open_font(bytes, index)`, `open_font_file(path)`, `close(*f)` | A `Kbts_Font`, with `units_per_em`, `ascent`, `descent`, `line_gap`, `cap_height` and its bounding box |
| `font_count(bytes)`, `font_family(*f)` | The fonts in a collection, and the family's name |
| `glyph_id(*f, codepoint)`, `covers(*f, text)` | What the font has |

## Placing the glyphs

- **Units** are the font's, with y up. Multiply by `pixel_size / font.units_per_em`. Draw each glyph at the pen plus its offset, and then move the pen by the advance. Within a run, glyphs stand from left to right, also in right-to-left text.
- **Runs come in the order of the text.** `visual_order(runs)` gives their places on a line. Their direction alone isn't enough: in a left-to-right paragraph, "א 12 ב" stands as ב 12 א, but "א a ב" keeps its order.
- **Order each line by itself.** A hard line break (`\n`) starts a run with `.LINE_HARD` in its flags. If you wrap lines, give white space at a line's end the level of its paragraph first (rule L1). `find_levels` has the levels.
- **Clusters** are the byte of the first character that a glyph came from, as with HarfBuzz's cluster level 2, not its default: marks and reordered glyphs keep their own character's place.
- **Fonts** are tried in the order in which you added them, for a character with its marks as a whole.

## Good to know

- **Only use fonts that you trust.** Upstream gives no security guarantee for others. This module refuses data that isn't a font, and fonts without a `head` table, and nothing more.
- **Long texts take much memory and time.** `shape` and `find_breaks` use temporary storage: 8.4 MB of text took 1.95 GB. Give them a paragraph at a time, and reset temporary storage in between. A very long paragraph without line breaks can take a time that grows with the square of its length: 80 KB of nothing but combining marks took 15 s.
- **Errors** are the last result, a text that's empty if all went well, in temporary storage. A `Shaper` can be used after a failed `shape`.
- **Memory:** results come from `context.allocator`, so `,, temp` works. kb_text_shape's own state comes from `malloc`, and `close` frees it. `close` and `free_shaped_text` are safe twice. An empty `Kbts_Font` answers 0, false or "".
- **Threads:** use a `Shaper` on one thread at a time.
- **Messages:** nothing is printed or logged.

## Limits

### Upstream's limits

kb_text_shape's own documentation lists these:

| What | State |
|---|---|
| Hinting, vertical text | No |
| Zawgyi, the Syriac abbreviation mark, probably Egyptian hieroglyphs | Not shaped |
| Words in Chinese, Japanese and Korean, and words and lines in Thai, Lao, Khmer and Burmese | No breaks that need a dictionary. Thai, Lao, Khmer and Burmese have no spaces between words, so `find_breaks` lets their lines break only at spaces. If you find the places in another way, shape each line by itself |
| Indic fonts | Only with the v2 shaping model (`dev2`, not `deva`) |
| Arabic fonts for Windows 3.1, Thai and Lao fonts with private characters, the feature `stch` | No |
| Explicit direction controls | Not in the raw C API. This module follows them |

### Unicode's own tests

Of Unicode 17's own tests, 9 of 766 for characters, 2 of 1,944 for words and 154 of 19,338 for lines come out wrong:

- Conjuncts in Myanmar, Balinese and Khmer count as two characters.
- A line may break before a Thai or Myanmar vowel sign that follows another script, and after a hyphen that starts a Hebrew word.
- After a zero-width joiner, U+2701 still counts as an emoji, and joins to what's before it.

## Differences from HarfBuzz

63 texts are compared with HarfBuzz 15.0.0 in the tests: every glyph, cluster, advance and offset, and every run. They're in Latin, Cyrillic, Greek, Arabic, Hebrew, Devanagari, Thai, Japanese, emoji and mixed scripts, and a few words each in 26 other scripts. **57 agree exactly.** The others:

| Text | kb_text_shape | HarfBuzz, or Unicode |
|---|---|---|
| Emoji with U+FE0F: 🏳️‍🌈 ❤️ | Keeps each U+FE0F as a glyph that can't be seen and has no width | Folds it into the emoji. What's seen, and the width, agree |
| Emoji with a skin tone, and flags: 👍🏽 🇯🇵 🇫🇷 | Begins another run before the flags | One run. The glyphs agree |
| Hebrew forced to go left to right | Kerns differently | From right to left, as Hebrew is written, both agree |
| Odia, with a font cut down to a few words | Keeps a letter and its dot apart in one word | One glyph. With the whole font both agree |
| Tibetan | Doesn't kern some of the marks between syllables | Kerns them |
| Korean | Spaces have another width. Syllables written as single letters (jamo) begin another run | One run. The letters' glyphs agree |

### With ordinary words

On 2026-12-12, up to 800 words in each of 30 languages were compared, with up to 10 fonts installed on one computer, mostly Noto. The words are from programs' translations, without digits and punctuation. This isn't part of the tests. Counts are of words with each font. Bengali, Assamese and Hebrew with points were compared again on 2026-12-24, with HarfBuzz 15.0.0 and other words: 2,153 in Bengali and 1,971 in Assamese from Unicode's locale data (CLDR), plus সম্প্রতি, and 50 words with points, most from Genesis 1. Their rows give those counts.

| Languages | Words that differ from HarfBuzz |
|---|---|
| Hebrew without points, Hindi, Marathi, Nepali, Gujarati, Tamil, Malayalam, Sinhala, Khmer, Amharic, Armenian, Georgian, Greek, Russian, Vietnamese | None. Of words with a zero-width joiner or non-joiner, 8 of 1,600 in Malayalam and 18 of 3,300 in Sinhala |
| Bengali, Assamese | None with 7 of the 10 fonts for the v2 shaping model. Lohit Bengali, for the old model only, isn't counted. With Noto Sans Bengali 46 and 44, where one glyph has another width, as in সম্প্রতি. With Noto Serif Bengali 18 and 30, only in their clusters. With Hind Siliguri 3 and 4, where a mark stands lower: 1 unit in Bengali, up to 36 in Assamese. Of words with a zero-width joiner or non-joiner, 30 of 80 and 21 of 240 |
| Hebrew with points | 31 of 50 with Noto Sans Hebrew and Noto Serif Hebrew, 8 with Noto Rashi Hebrew, none with IBM Plex Sans Hebrew: a letter and its point, as in הָאָרֶץ, stay one glyph, where HarfBuzz has two. 25 with Playpen Sans Hebrew, 23 of them only in their clusters |
| Arabic, Persian, Urdu, Uyghur | None or 2 in 800 with Naskh and sans fonts. 9 to 24% with Noto Nastaliq Urdu. Of words with a zero-width joiner or non-joiner, 4 of 1,600 in Persian |
| Burmese | 8 to 10%, with other glyphs |
| Telugu | 5 to 11%, half of them or more with other glyphs. 22% of those with a joiner |
| Kannada | 2%, with other glyphs. 12% of those with a joiner |
| Thai, Lao, Punjabi | None with some fonts, and up to 31% with others, such as Noto Sans Thai Looped. The glyphs agree, and marks stand a little to the side |
| Odia | 3 of 2,397 |
| Tibetan, Dzongkha | None, but there were only a few words, 42 with each font counted |

[UPSTREAM.md](UPSTREAM.md) says what this library changes in kb_text_shape, and what it does itself.

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`. They bring their fonts, in `tests/fonts/`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | Three scripts with three fonts, and where the glyphs go |
| [wrap](examples/wrap.jai) | Wraps a paragraph to a width, with `find_breaks` |

## The raw C API

`C :: #import "kbtextshape/c"` has all of kb_text_shape.h, without `kbts_` in front. `shaper.handle` and `*font.raw` pass straight to it. It has [the changes in the C code](UPSTREAM.md#changes-in-the-c-code), and not what [this module does itself](UPSTREAM.md#what-this-module-does-itself), such as directions.

## Using it at compile time

On Linux x64, `#run` can call everything here, for example to shape a text while compiling. The program still links kb_text_shape statically. It needs `lib/linux-x64/libkbtextshape.so`, which comes with the compiled library. Without it, such a call gives an error: another library is never loaded instead.

## Testing

Each package is built and tested on all five platforms, and isn't published if a test fails on one. Beside the texts compared with HarfBuzz, the tests have all of Unicode 17's test cases for directions, which all come out right, and those for characters, words, lines and emoji. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

On linux-x64, packages after 2.33-1 also link without libgcc, as the official Jai compiler links.

## License

| Part | License | What it asks of a program that you distribute |
|---|---|---|
| kb_text_shape | [zlib](vendor/licenses/kb_text_shape-LICENSE) | Nothing. An acknowledgment is welcome |
| `bidi_table.jai`, from Unicode's data, which is in every program that uses this module | [Unicode License V3](vendor/licenses/Unicode-LICENSE.txt) | Its notice goes along, for example in the program's documentation |
| The fonts in `tests/fonts/`, only for the tests and examples | SIL Open Font License 1.1 ([text](tests/fonts/OFL.txt)) | Nothing, if you don't use them |
| This binding's own code | [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE) | Its notice goes along |

The compiled library comes from a changed copy of kb_text_shape, which says so in its first line. [vendor/include](vendor/include/kb_text_shape.h) has upstream's own.
