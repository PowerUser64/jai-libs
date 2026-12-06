// Text rendered with the built-in font against golden images, exactly: rendering is integer arithmetic, so every
// platform gives the same coverage. Goldens are binary PGM files in tests/golden/. On a mismatch, or with no
// golden, the test fails and writes <name>.actual.pgm beside it; if the change was meant, look at it and copy it
// over the golden.

PARAGRAPH :: "Noto Sans, drawn by font: AVA To Wave, 0.5 dB -6.0 dB 440 Hz. Größe, Ωμέγα, Привет. \"Quotes\" & (brackets) {}[] @#$%^*!?\nA new line, and a long one that wraps at the width given.";

expect_golden_pgm :: (b: Font_Bitmap, name: string, loc := #caller_location) {
    dir := tprint("%golden", #filepath);
    path := tprint("%/%.pgm", dir, name);
    header := tprint("P5\n% %\n255\n", b.width, b.height);
    bytes, ok := read_entire_file(path, log_errors = false,, temp);
    if ok {
        if bytes.count == header.count + b.pixels.count && begins_with(bytes, header) {
            differ, first := 0, -1;
            for b.pixels if it != bytes[header.count + it_index] {
                differ += 1;
                if first < 0 first = it_index;
            }
            if !differ return;
            expect(false, tprint("% differs from its golden in % pixels, the first at (%, %)", name, differ, first % b.width, first / b.width), loc = loc);
        } else {
            expect(false, tprint("% isn't a %x% PGM", path, b.width, b.height), loc = loc);
        }
    } else {
        expect(false, tprint("% has no golden image at %", name, path), loc = loc);
    }
    builder: String_Builder;
    builder.allocator = temp;
    append(*builder, header);
    append(*builder, cast(string) b.pixels);
    write_entire_file(tprint("%/%.actual.pgm", dir, name), builder_to_string(*builder,, temp));
}

render_paragraph :: (size: float64, width: int, height: int, max_width: float64) -> Font_Bitmap {
    face := font_noto_sans();
    cache := make_glyph_cache(face);
    defer free_glyph_cache(*cache);
    layout := layout_text(*face, PARAGRAPH, .{ size = size, max_width = max_width });
    defer free_layout(*layout);
    b: Font_Bitmap;
    b.width, b.height = width, height;
    b.pixels = NewArray(width * height, u8);
    draw_layout(*cache, *layout, *b, 4, cast(int) (layout.ascender / 64) + 4);
    return b;
}

text_renders_the_golden_images :: (t: *Test) {
    small := render_paragraph(13, 400, 110, 392);
    defer free_bitmap(*small);
    expect_golden_pgm(small, "paragraph_13px");
    large := render_paragraph(21.5, 560, 180, 540);
    defer free_bitmap(*large);
    expect_golden_pgm(large, "paragraph_21_5px");
} @test
