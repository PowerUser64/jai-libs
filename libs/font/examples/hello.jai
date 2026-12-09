// The smallest program using font: draws a word with the built-in font, as text. From libs/font:
//     jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello
#import "Basic";
#import "font";

main :: () {
    face := font_noto_sans();
    print("font %, Noto Sans: % glyphs, % units per em\n", font_version(), face.glyph_count, face.units_per_em);
    bitmap, error := render_glyph(*face, glyph_index(*face, #char "g"), 24);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }
    defer free_bitmap(*bitmap);
    SHADES :: " .:-=+*#%@";
    for row: 0..bitmap.height - 1 {
        line: [..] u8;
        line.allocator = temp;
        for col: 0..bitmap.width - 1 array_add(*line, SHADES[cast(int) bitmap.pixels[row * bitmap.width + col] * 9 / 255]);
        print("%\n", cast(string) line);
    }
}
