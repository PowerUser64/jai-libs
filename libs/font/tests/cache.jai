// The glyph cache: the same coverage as rendering alone, subpixel positions, the atlas growing and emptying.

the_cache_gives_what_render_glyph_does :: (t: *Test) {
    face := open_test_font("NOTO");
    cache := make_glyph_cache(face, atlas_width = 128, max_atlas_height = 128);
    defer free_glyph_cache(*cache);
    for c: "Rag@" {
        g := glyph_index(*face, c);
        for sub: 0..FONT_SUBPIXEL_STEPS - 1 {
            alone := render_glyph(*face, g, 18, sub / cast(float64) FONT_SUBPIXEL_STEPS);
            defer free_bitmap(*alone);
            entry, image := cached_glyph(*cache, g, 18 * 64, sub);
            expect(image.width == alone.width && image.height == alone.height && image.left == alone.left && image.top == alone.top);
            same := true;
            for y: 0..alone.height - 1 for x : 0..alone.width - 1 {
                if image.pixels[y * image.stride + x] != alone.pixels[y * alone.width + x] same = false;
            }
            expect(same, tprint("% at subpixel %", c, sub));
        }
    }
    expect_equal(cache.glyph_count, 16);
    // Again: from the cache, nothing added.
    cache.atlas_changed = false;
    _, again := cached_glyph(*cache, glyph_index(*face, #char "R"), 18 * 64, 2);
    expect(!cache.atlas_changed && cache.glyph_count == 16);
    // Subpixel positions differ.
    _, s0 := cached_glyph(*cache, glyph_index(*face, #char "R"), 18 * 64, 0);
    _, s2 := cached_glyph(*cache, glyph_index(*face, #char "R"), 18 * 64, 2);
    expect(s0.pixels != s2.pixels);
} @test

the_atlas_grows_then_empties :: (t: *Test) {
    face := open_test_font("NOTO");
    cache := make_glyph_cache(face, atlas_width = 64, max_atlas_height = 128);
    defer free_glyph_cache(*cache);
    for size: 10..40 cached_glyph(*cache, glyph_index(*face, #char "W"), size * 64);
    expect(cache.flushes > 0, "128 x 64 holds 31 sizes of W");
    expect(cache.atlas_height == 128);
    // Bigger than the atlas: drawn, not kept.
    entry, image := cached_glyph(*cache, glyph_index(*face, #char "W"), 200 * 64);
    expect(image.width > 64 && image.pixels != null && entry.width == image.width);
    // A glyph with no outline.
    space, space_image := cached_glyph(*cache, glyph_index(*face, #char " "), 20 * 64);
    expect(space.width == 0 && space.height == 0);
} @test
