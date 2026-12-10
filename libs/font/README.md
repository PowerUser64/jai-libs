# font

TrueType and OpenType fonts in pure Jai: reading the tables, rasterizing glyphs with anti-aliasing, caching them in
an atlas, and laying out left-to-right text with kerning and line breaking. Noto Sans is built in, embedded at
compile time, so a program needs no font files. It needs no C library, so it builds anywhere Jacket does, with only a
linker; [audio-plugin](../audio-plugin/README.md)'s editors draw their text with it.

## Quick start

```jai
#import "Basic";
#import "font";

main :: () {
    face := font_noto_sans();
    cache := make_glyph_cache(face);
    defer free_glyph_cache(*cache);

    layout := layout_text(*face, "Hello, AVA To Wa", .{size = 18, max_width = 300});
    defer free_layout(*layout);

    image: Font_Bitmap;
    image.width, image.height = 320, 40;
    image.pixels = NewArray(image.width * image.height, u8);
    defer free_bitmap(*image);
    draw_layout(*cache, *layout, *image, 10, 28);     // the first baseline at (10, 28)
    print("% lines, % pixels wide\n", layout.lines.count, layout.width / 64);
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/libs
```

From this folder: `jaic examples/hello.jai -import_dir .. -interp` draws a glyph as text, and
`examples/render_text.jai` writes a wrapped paragraph to `examples/output/text.pgm`. `jacket test` runs the tests.

## Getting it into a project

1. Copy `libs/font/` into `modules/` beside your program. It needs nothing else.
2. Or `jaic main.jai -import_dir path/to/jai-libs/libs`.
3. Or `jacket dep add https://github.com/PowerUser64/jai-libs --name font --module libs/font`, then `jacket run`.

## API

| | |
|---|---|
| `open_font(data, index = 0) -> Font_Face, Font_Error` | Reads a .ttf, or a font of a .ttc collection. Borrows `data`; allocates nothing |
| `font_noto_sans()` | The built-in font |
| `face.units_per_em`, `ascender`, `descender`, `line_gap`, `cap_height`, `x_height`, `glyph_count`; `face.head`, `face.hhea`, `face.os2` | Metrics in font units, and the raw tables' values |
| `glyph_index(face, codepoint)` | The character map: formats 0, 4, 6 and 12 |
| `glyph_advance(face, glyph) -> advance, left_side_bearing`, `glyph_box(face, glyph)` | 'hmtx' and the 'glyf' header |
| `glyph_outline(face, glyph) -> Font_Outline, Font_Error`, `load_glyph_outline`, `free_outline` | Points and contours in 26.6 font units, composites flattened |
| `kerning(face, left, right)` | Pair kerning in font units: GPOS 'kern' pairs, else the 'kern' table |
| `render_glyph(face, glyph, size, x_offset = 0) -> Font_Bitmap, Font_Error` | One glyph's coverage |
| `Font_Path`: `move_to`, `line_to`, `quad_to`, `cubic_to`, `close_path`, `rasterize_path` | The rasterizer for any shape |
| `make_glyph_cache(face)`, `cached_glyph(cache, glyph, ppem64, subpixel)`, `free_glyph_cache` | Glyphs by size and quarter-pixel position, in one atlas (`cache.atlas`, `atlas_changed` for uploading) |
| `shape_simple(face, text) -> [..] Font_Shaped_Glyph` | Text to glyphs: cmap, advances, kerning |
| `layout_text(face, text, options)`, `layout_shaped(face, text, shaped, options)`, `free_layout` | Lines of placed glyphs; `measure_text` for one line's width |
| `draw_layout(cache, layout, target, x, y)`, `split_position` | Drawing into a coverage bitmap, or your own blend |

Units: font units in the tables; 1/64 pixel (26.6 fixed point, as FreeType and HarfBuzz use) for sizes (`ppem64`) and
layout positions; 1/256 pixel inside the rasterizer. Layout's y points down; the first baseline is y = 0.

Errors are a `Font_Error` with a `kind` (`NOT_A_FONT`, `UNSUPPORTED`, `MISSING_TABLE`, `MALFORMED`, `NO_SUCH_FONT`,
`NO_SUCH_GLYPH`) and a temporary `message`; `error_text` prints one. Every table read is bounds-checked, so a
malformed or truncated font fails or gives wrong glyphs but never reads outside its bytes (the tests open every
truncation of a font and render every glyph of each).

Memory: a `Font_Face` allocates nothing. Outlines, bitmaps, paths, layouts and shaped glyphs come from
`context.allocator` and have a `free_*`. A `Font_Glyph_Cache` keeps the allocator it was first used with (or the
one you set in `cache.allocator`); the image `cached_glyph` returns is borrowed until the next call.

### Feeding in a shaper

Layout is two steps so a real shaper can replace the first. `shape_simple` is right for Latin, Greek and Cyrillic
without ligatures or marks. For complex scripts, a shaper (such as kb_text_shape or HarfBuzz) gives glyph IDs,
advances, offsets and clusters; put them in `Font_Shaped_Glyph`s, in font units, with `cluster` the byte offset of
the glyph's text, and call `layout_shaped`. It breaks lines at clusters following a space, tab or hyphen, never
inside a cluster, and at line feeds. Clusters needn't increase: where a shaper puts a later cluster first (an Indic pre-base matra), the glyphs between are kept together as one cluster; the placed glyphs keep their clusters, and each line its range of the text.
Rasterizing and caching take glyph IDs, so they work unchanged.

## How it works

- **Tables** (OpenType 1.9.1): the table directory or a collection's, head, hhea, maxp, hmtx, OS/2, cmap,
  loca/glyf, kern, GPOS. Composite glyphs: offsets or point matching, a scale, an x and y scale or a 2x2 matrix,
  the Apple or Microsoft way of scaling offsets (`SCALED_COMPONENT_OFFSET`), nested up to 8 deep. Their points are
  kept in 1/64 font unit, so transforms don't round to whole units.
- **Line metrics**: OS/2's typographic ones when its `USE_TYPO_METRICS` bit is set, else hhea's, as most renderers do.
- **Kerning**: the lookups of every GPOS 'kern' feature, in lookup order, each applying its first matching
  subtable: PairPos formats 1 and 2, directly or in extension lookups; only the first glyph's x advance is used,
  which is what Latin kerning puts there. Fonts without GPOS kerning use the 'kern' table's format 0 subtables, as
  HarfBuzz does. Marks aren't skipped (a shaper's job).
- **Rasterizing** is signed-area accumulation, as in Raph Levien's font-rs and stb_truetype 2's rasterizer: each
  line adds, to the cells it crosses, the exact area of the trapezoid between it and each pixel's right edge, and a
  running sum along each row gives each pixel's coverage. Here it is integer arithmetic throughout: points are
  scaled to 1/256 pixel with integer rounding, quadratic and cubic curves are flattened in uniform steps chosen so
  every line stays within 1/64 pixel of the curve, and areas are summed in units of 1/131072 pixel. The coverage is
  the absolute winding area clamped to one (the nonzero rule, exact where contours don't overlap).
- **The same pixels everywhere**: the only floating-point operations are turning a size or a path coordinate into
  fixed point, one multiply and a rounding, which IEEE 754 gives the same on every platform. The golden images of
  text in `tests/golden/` are compared exactly on all five platforms, and an arm64 build under qemu wrote the same
  bytes as the x64 one.
- **No hinting**: outlines are drawn as designed, so text keeps its shapes at every size and scale; sharpness on
  HiDPI screens comes from drawing at the screen's resolution. Glyphs are positioned to a quarter pixel.

### Not yet

CFF and CFF2 outlines (`.otf` fonts whose tag is 'OTTO' fail with `UNSUPPORTED`), variable fonts, hinting, GSUB
(ligatures, alternates), GPOS beyond pair adjustment (marks, cursive, contextual), Apple's 'kern' version 1, vertical
text, bitmap and color glyphs, and bidirectional text. Complex scripts need a shaper, fed in as above.

## Why not the stdlib's FreeType

The stdlib's `freetype` module binds FreeType, a C library, as `#library,system "freetype"`: a shared library from
the system. Plugins built with audio-plugin contain no C and depend on nothing but the platform, so that is out:
a plugin can't assume FreeType is installed (it isn't, on Windows and macOS), and linking it statically would mean
compiling C into every plugin and shipping FreeType's license terms (the FreeType License, which asks for credit in
the documentation, or GPL-2.0) with each one. This library is MIT, like the rest of the repository.

## Tests

`jacket test` runs 21 tests and 2 doc examples, checked against values from independent sources:

- `tables.jai`: every metric of head, hhea, maxp and OS/2, the character map at 2,080 code points (Noto Sans, format
  4) and 178 of each synthetic font (format 12), and the advance, bearing, box, points and contours of 28 glyphs of Noto
  Sans and 18 of each synthetic font, against fontTools 4.69.1. Composites with each kind of transform and point
  matching, against fontTools and by hand. Collections, and bad input: empty, not a font, CFF, every truncation.
- `kerning.jai`: 818 kerning pairs (137 of them nonzero) and the glyphs and total advance of 8 runs of text, against
  HarfBuzz 15.0.0 through uharfbuzz 0.57.0, for GPOS (Noto Sans, and the synthetic font's format 1, format 2 and
  extension lookups) and for the 'kern' table.
- `raster.jai`: rectangles with edges anywhere against their exact areas, to the level; a circle of 16 quadratic
  curves against the true disc's area in each pixel; the synthetic glyphs' known areas; and 37 glyphs of Noto Sans
  and the synthetic font at 12, 17.5, 20, 33.25 and 40 pixels per em against FreeType 2.14.1's unhinted rendering.
  FreeType flattens curves more coarsely (to about 1/16 pixel, against 1/64 here) and rounds points to 1/64 pixel, so
  the test allows 24 levels at a pixel and a mean of 6 over the pixels edges cross; the worst seen is 18 and 5.4.
- `layout.jai`, `cache.jai`: line breaking at spaces, hyphens and line feeds (not no-break spaces) and inside long words, clusters out of order (as for Indic pre-base matras) kept together, kerning in
  layout, a shaper's offsets and clusters, UTF-8 decoding and its errors, line metrics; the cache's bitmaps against
  `render_glyph`'s at each subpixel position, and its atlas growing, emptying and refusing a glyph too big for it.
- `golden.jai`: two paragraphs at 13 and 21.5 pixels per em against PGM images, exactly.

The expected values in `tests/data/` are generated at maintainer time by `tools/oracle/expected.py` (fontTools,
uharfbuzz, and FreeType built from source with `tools/oracle/freetype_render.c`), and the fonts by
`tools/oracle/make_fonts.py`; each script's header says how to run it. Consumers and CI never need Python or
FreeType.

Verified: the tests and examples on Linux x64 with Jacket 0.44.0 and with a source checkout of that time; on Jacket
0.45.0, the tests and examples ran in CI on all five platforms (integration run 48505388574).

## Fonts and licenses

- The code is MIT, as the rest of this repository. Algorithms followed, not code: see [NOTICE](NOTICE).
- `data/NotoSans-Regular.ttf` is Noto Sans Regular 2.015 by the Noto Project Authors, from the
  [notofonts/latin-greek-cyrillic](https://github.com/notofonts/latin-greek-cyrillic) release `NotoSans-v2.015`
  (unhinted TTF), subset with fontTools to Latin, Latin-1, Latin Extended-A, Greek, basic Cyrillic and common
  symbols (531 glyphs, 50 KB), keeping its kerning. It is under the **SIL Open Font License 1.1**
  ([data/OFL.txt](data/OFL.txt)), which allows embedding it in programs and redistributing it, modified or not, as
  long as the font isn't sold by itself and the license goes with it; Noto Sans has no Reserved Font Name, so the
  subset may keep its name. A program that embeds it should include data/OFL.txt with its other notices.
- `tests/data/synthetic*` are fonts made for the tests by `tools/oracle/make_fonts.py`, MIT.
