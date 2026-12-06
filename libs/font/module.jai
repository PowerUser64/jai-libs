// font: TrueType and OpenType fonts in pure Jai. It reads a font's tables (cmap formats 0, 4, 6 and 12, hmtx and
// hhea, loca and glyf with composite glyphs, kern and GPOS pair kerning, head, maxp and OS/2), turns glyph outlines
// into anti-aliased coverage bitmaps with an exact-area scanline rasterizer, caches them in an atlas, and lays out
// left-to-right text with kerning and line breaking. Noto Sans is built in, so a program needs no font files. It
// needs no C library.
//
// ```jai
// face := font_noto_sans();
// layout := layout_text(*face, "Hello", .{ size = 16 });
// defer free_layout(*layout);
// assert(layout.glyphs.count == 5 && layout.lines.count == 1);
// assert(layout.width > 30 * 64 && layout.width < 45 * 64); // 26.6 fixed point: 1/64 pixel
// ```
//
// Memory: procedures that return data allocate it from `context.allocator` and say so; a [Font_Face] allocates
// nothing and borrows the font's bytes, which must outlive it. [Font_Glyph_Cache] keeps the allocator it was first
// used with.
//
// Everything is integer arithmetic once a size is chosen: outlines are scaled to 1/256 pixel, flattened and
// rasterized with integers, so the same text gives the same pixels on every platform.

#import "Basic";
#import "Hash_Table";
#import "Math";

FONT_VERSION :: "0.1.0";

// This library's version, as text. Static.
font_version :: () -> string {
    return FONT_VERSION;
} @UseResult

#load "sfnt.jai";
#load "glyf.jai";
#load "kern.jai";
#load "raster.jai";
#load "cache.jai";
#load "layout.jai";
#load "noto.jai";
