# Maintaining font

For people who change this library or want to know how it was made and checked. To use it, see [README.md](README.md). The paths here are those of [libs/font in jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/font). Packages leave out `tools/` and `tests/`.

`jacket test`, from this folder, runs the tests. The fonts and expected values in `tests/data/` are made by scripts, whose tops say how to run them. Users and CI never need Python or FreeType.

| Script | What it makes | Needs |
|---|---|---|
| `tools/oracle/expected.py` | The expected values | fontTools, uharfbuzz, and FreeType, built from source with `tools/oracle/freetype_render.c` |
| `tools/oracle/make_fonts.py` | The fonts `synthetic*`, which are under the MIT License | fontTools |

## How it works

- **Tables,** by OpenType 1.9.1: the directory or a collection's, head, hhea, maxp, hmtx, OS/2, cmap (formats 0, 4, 6 and 12), loca, glyf, kern and GPOS.
- **Composite glyphs:** offsets or matching points, one scale, two, or a 2x2 matrix, with offsets scaled in Apple's way or Microsoft's, up to 8 deep. Their points are kept in 1/64 of a font unit, so that transforms don't round to whole ones.
- **Line metrics:** OS/2's typographic ones if its `USE_TYPO_METRICS` bit is set, and otherwise hhea's, as most renderers do.
- **Kerning:** each GPOS `kern` lookup applies its first matching subtable (PairPos formats 1 and 2, also in extension lookups). Only the first glyph's x advance is used. Fonts without those use the `kern` table's format 0, as HarfBuzz does. Marks aren't skipped.
- **Clusters** needn't increase. Where a shaper puts a later one first, as for some Indic vowels, the glyphs between are kept together.
- **Drawing** adds up signed areas, as font-rs and stb_truetype 2 do: each line adds the exact area between it and the pixel's right edge, and a running sum gives each pixel's coverage. All of it is in whole numbers: points in 1/256 pixel, curves as lines within 1/64 pixel, areas in 1/131072 pixel. The coverage is right for contours that don't overlap.
- **The same pixels everywhere:** the only floating-point operations turn a size or a coordinate into a whole number, by one multiplication and a rounding.

**Why not FreeType,** which Jacket's standard library has a module for? That module needs a shared library of the system's, which isn't there on Windows and macOS. Linking it statically would put C code, and FreeType's license terms, into every audio plugin.

## How it was checked

| Tests | Compared with |
|---|---|
| `tables.jai`: metrics, 2,080 characters of Noto Sans and 178 of each made-up font, outlines of 28 and 18 glyphs, composites of every kind, collections, and bad input | fontTools 4.69.1 |
| `kerning.jai`: 818 pairs, 137 of them not zero, and 8 runs of text | HarfBuzz 15.0.0 |
| `raster.jai`: rectangles, a circle and known areas | Exact areas |
| `raster.jai`: 37 glyphs at five sizes | FreeType 2.14.1 without hinting |
| `layout.jai`, `cache.jai`: breaks, clusters, offsets, UTF-8, metrics, and the atlas growing, emptying and refusing a glyph that's too big | Worked out by hand, and `render_glyph` |
| `golden.jai`: two paragraphs | Images, exactly |

- **FreeType's pixels** differ a little, as it makes curves of fewer lines and rounds points to 1/64 pixel. The test allows 24 levels at a pixel and 6 on average along edges. The worst seen are 18 and 5.4.
- **Bad input:** the tests open every truncation of a font and draw every glyph of each.

## The built-in font

`data/NotoSans-Regular.ttf` is from the release `NotoSans-v2.015` of [notofonts/latin-greek-cyrillic](https://github.com/notofonts/latin-greek-cyrillic), the TTF without hinting. fontTools cut it down to Latin, Latin-1, Latin Extended-A, Greek, basic Cyrillic and common symbols, with its kerning. Noto Sans has no Reserved Font Name, so the smaller font may keep its name.
