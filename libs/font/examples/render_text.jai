// Lays out a paragraph with the built-in font, wrapped to a width, and writes it as a greyscale PGM image to
// examples/output/text.pgm. From libs/font:
//     jaic examples/render_text.jai -import_dir .. -exe .build/render_text && .build/render_text
#import "Basic";
#import "File";
#import "font";

main :: () {
    face := font_noto_sans();
    cache := make_glyph_cache(face);
    defer free_glyph_cache(*cache);

    text := "Text in pure Jai: TrueType outlines, kerning (AVA, To, Wa), line breaking and an exact-area rasterizer.\nÄußerst schön, ελληνικά, кириллица.";
    layout := layout_text(*face, text, .{ size = 18, max_width = 380 });
    defer free_layout(*layout);

    margin := 10;
    image: Font_Bitmap;
    image.width = 400;
    image.height = cast(int) (layout.height / 64) + 2 * margin;
    image.pixels = NewArray(image.width * image.height, u8);
    defer free_bitmap(*image);
    draw_layout(*cache, *layout, *image, margin, margin + cast(int) (layout.ascender / 64));
    // Dark text on white.
    for *image.pixels it.* = 255 - it.*;

    builder: String_Builder;
    print_to_builder(*builder, "P5\n% %\n255\n", image.width, image.height);
    append(*builder, cast(string) image.pixels);
    dir := tprint("%output", #filepath);
    make_directory_if_it_does_not_exist(dir);
    path := tprint("%/text.pgm", dir);
    if !write_entire_file(path, builder_to_string(*builder)) {
        print("can't write %\n", path);
        exit(1);
    }
    print("% lines, % glyphs, % x % pixels: %\n", layout.lines.count, layout.glyphs.count, image.width, image.height, path);
}
