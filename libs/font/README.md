# font

TrueType fonts in Jai: read them, draw glyphs with smooth edges, cache those in an atlas, and lay out text from left to right with kerning and line breaks. Noto Sans is built in, so a program needs no font files. Use it for a game's or an audio plugin's text. For Arabic, Indic and other complex scripts, it needs [a shaper](#with-a-shaper) beside it.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT, and the SIL Open Font License for the built-in font: [details](#license) |
| **At run time** | Nothing but the C library. There's no C code to link |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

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
    draw_layout(*cache, *layout, *image, 10, 28);   // The first baseline is at (10, 28).
    print("% lines, % pixels wide\n", layout.lines.count, layout.width / 64);
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/libs -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | Compile with `-import_dir path/to/jai-libs/libs` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=font&expanded=true) | Unpack it. Compile with `-import_dir` and the folder that holds `font/`, or put `font/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name font --module libs/font --min-release-age 0`. Then `jacket run`, or compile with `-import_dir modules/font/libs` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) and the files beside it document each of these.

| Call | What it does |
|---|---|
| `font_noto_sans()` | The built-in font |
| `open_font(data, index = 0)` | Reads a `.ttf`, or one font of a `.ttc`. It borrows `data` |
| `face.units_per_em`, `ascender`, `descender`, `line_gap`, `cap_height`, `x_height`, `glyph_count` | What the font says of itself. `face.head`, `face.hhea` and `face.os2` have its tables |
| `layout_text(face, text, options)`, `measure_text`, `free_layout` | Lines of placed glyphs, and the width of one line |
| `make_glyph_cache(face)`, `cached_glyph(cache, glyph, ppem64, subpixel)`, `free_glyph_cache` | Glyphs by size and quarter of a pixel, in one image, `cache.atlas`. `atlas_changed` says when to upload it again |
| `draw_layout(cache, layout, target, x, y)`, `split_position` | Draws into a `Font_Bitmap`, or helps you to draw by yourself |
| `render_glyph(face, glyph, size, x_offset = 0)` | One glyph as a `Font_Bitmap` |
| `glyph_index`, `glyph_advance`, `glyph_box`, `kerning` | One glyph's number, width and box, and the space between two |
| `glyph_outline`, `load_glyph_outline`, `free_outline` | A glyph's points |
| `Font_Path`: `move_to`, `line_to`, `quad_to`, `cubic_to`, `close_path`, `rasterize_path` | Draws any shape |
| `shape_simple(face, text)`, `layout_shaped(face, text, shaped, options)` | The two steps of `layout_text` |

| Where | Unit |
|---|---|
| The font's metrics, `glyph_advance`, `kerning` | The font's own units |
| Sizes given as `ppem64`, and positions in a layout | 1/64 pixel |

In a layout, y points down, and the first baseline is at 0.

## Good to know

- **Memory:** a `Font_Face` allocates nothing, but needs its `data` for as long as it's used. Outlines, bitmaps, paths, layouts and shaped glyphs come from `context.allocator`, and each has a `free_...`. The image that `cached_glyph` returns is good until the next call.
- **Errors** are a `Font_Error`, with a `kind` and a message in temporary storage. `error_text` prints one.
- **Damaged fonts** fail or give wrong glyphs. They never make it read outside their bytes.
- **The same pixels everywhere:** text looks the same on every platform, bit for bit.
- **Sharpness:** there's no hinting, so letters keep their shapes at every size. On a screen with a high resolution, draw at that resolution.

## With a shaper

`shape_simple` is right for Latin, Greek and Cyrillic without ligatures or marks. For other scripts, take a shaper, such as [kbtextshape](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/kbtextshape) or HarfBuzz. Put its glyphs, advances, offsets and clusters into `Font_Shaped_Glyph`s, in the font's units, with the byte offset of each glyph's text as its `cluster`. Then call `layout_shaped`. It breaks lines after a space, tab or hyphen and at line feeds, and never inside a cluster.

## Limits

| Not supported | What happens |
|---|---|
| `.otf` fonts with CFF or CFF2 outlines | `open_font` fails with `UNSUPPORTED` |
| Ligatures, marks and other GSUB and GPOS features | Use a shaper |
| Text from right to left | Use a shaper, and order the runs yourself |
| Variable fonts, hinting, vertical text, bitmap and color glyphs, Apple's `kern` version 1 | Not there |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -interp`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | A glyph, drawn as text in the terminal |
| [render_text](examples/render_text.jai) | A wrapped paragraph, as an image in `examples/output/text.pgm` |

## Testing

The tests compare with fontTools, HarfBuzz and FreeType: metrics, outlines, kerning and pixels. They and the examples pass in CI on all five platforms, with the same pixels. [MAINTAINING.md](MAINTAINING.md) has the details, and says how the library works.

## License

The code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE). It follows published algorithms, which [NOTICE](NOTICE) names, and no code was copied.

**The built-in font is under the SIL Open Font License 1.1,** [data/OFL.txt](data/OFL.txt). A program that uses it should come with that text. The font may be used, changed and passed on, but not sold by itself. The font is Noto Sans Regular 2.015 by the Noto Project Authors, cut down to Latin, Greek, basic Cyrillic and common symbols: 531 glyphs, 50 KB.
