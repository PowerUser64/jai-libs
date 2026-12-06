// Layout with the synthetic font, whose advances are round numbers: at 10 pixels per em and 1000 units per em a
// unit is 1/100 pixel, so 'A' (700 units) is 7 pixels, a space 2.5, '-' and '.' 3, 'V' 6 and 'W' 12.5. Positions
// are 26.6: 64 a pixel.

lines_break_at_spaces_to_fit :: (t: *Test) {
    face := open_test_font("SYNTHETIC");
    l := layout_text(*face, "AAA AAA", .{ size = 10, max_width = 30 });
    defer free_layout(*l);
    expect_equal(l.lines.count, 2);
    if l.lines.count != 2 return;
    // The space stays at the end of the first line and isn't counted in its width.
    expect(l.lines[0].first == 0 && l.lines[0].count == 4 && l.lines[0].width == 21 * 64, tprint("%", l.lines[0]));
    expect(l.lines[0].text_start == 0 && l.lines[0].text_end == 4);
    expect(l.lines[1].first == 4 && l.lines[1].count == 3 && l.lines[1].width == 21 * 64 && l.lines[1].text_start == 4 && l.lines[1].text_end == 7);
    // Line height: (800 + 200 + 100) units, 11 pixels.
    expect_equal(l.line_height, 11 * 64);
    expect_equal(l.lines[1].baseline, 11 * 64);
    expect(l.glyphs[4].x == 0 && l.glyphs[4].y == 11 * 64 && l.glyphs[6].x == 14 * 64);
    expect_equal(l.width, 21 * 64);
    expect_equal(l.height, 11 * 64 + 8 * 64 + 2 * 64);
    // Wide enough, one line.
    one := layout_text(*face, "AAA AAA", .{ size = 10, max_width = 44.5 });
    defer free_layout(*one);
    expect(one.lines.count == 1 && one.width == cast(s64) (44.5 * 64));
} @test

long_words_hyphens_and_line_feeds_break :: (t: *Test) {
    face := open_test_font("SYNTHETIC");
    long := layout_text(*face, "AAAAAA", .{ size = 10, max_width = 30 });
    defer free_layout(*long);
    expect(long.lines.count == 2 && long.lines[0].count == 4 && long.lines[1].count == 2);
    hyphen := layout_text(*face, "AA-AA", .{ size = 10, max_width = 30 });
    defer free_layout(*hyphen);
    expect(hyphen.lines.count == 2 && hyphen.lines[0].count == 3 && hyphen.lines[0].width == 17 * 64);
    feed := layout_text(*face, "A\nAA\n\nA", .{ size = 10 });
    defer free_layout(*feed);
    expect_equal(feed.lines.count, 4);
    expect_equal(feed.glyphs.count, 4); // line feeds aren't placed
    if feed.lines.count == 4 {
        expect(feed.lines[1].count == 2 && feed.lines[1].text_start == 2 && feed.lines[1].text_end == 4);
        expect(feed.lines[2].count == 0 && feed.lines[3].baseline == 3 * 11 * 64);
    }
    empty := layout_text(*face, "", .{ size = 10 });
    defer free_layout(*empty);
    expect(empty.lines.count == 1 && empty.glyphs.count == 0 && empty.width == 0);
} @test

kerning_moves_glyphs :: (t: *Test) {
    face := open_test_font("SYNTHETIC");
    kerned := layout_text(*face, "AVA", .{ size = 10 });
    defer free_layout(*kerned);
    // A to V is -80, V to A -60: V at 6.2 pixels, the second A at 6.2 + 5.4.
    expect(kerned.glyphs[1].x == 397 && kerned.glyphs[2].x == 742, tprint("% %", kerned.glyphs[1].x, kerned.glyphs[2].x));
    plain := layout_text(*face, "AVA", .{ size = 10, kerning = false });
    defer free_layout(*plain);
    expect(plain.glyphs[1].x == 7 * 64 && plain.glyphs[2].x == 13 * 64);
    expect_equal(measure_text(*face, "AVA", 10), kerned.width);
    expect_equal(measure_text(*face, "AVA  ", 10), kerned.width);
    // Noto Sans, kerned and not.
    noto := open_test_font("NOTO");
    expect(measure_text(*noto, "AVAVAV", 16) < measure_text(*noto, "AAAVVV", 16));
} @test

a_shapers_glyphs_are_placed_as_given :: (t: *Test) {
    // What a shaper would give for "A" with a mark above it and then "V": the mark has no advance and an offset.
    face := open_test_font("SYNTHETIC");
    text := "A\xCC\x81V"; // A, U+0301 COMBINING ACUTE ACCENT, V
    shaped := Font_Shaped_Glyph.[
        .{ glyph = 2, cluster = 0, x_advance = 700 },
        .{ glyph = 13, cluster = 0, x_advance = 0, x_offset = -400, y_offset = 600 },
        .{ glyph = 5, cluster = 3, x_advance = 600 },
    ];
    l := layout_shaped(*face, text, shaped, .{ size = 10 });
    defer free_layout(*l);
    expect_equal(l.glyphs.count, 3);
    expect(l.glyphs[1].x == 3 * 64 && l.glyphs[1].y == -6 * 64 && l.glyphs[1].cluster == 0);
    expect(l.glyphs[2].x == 7 * 64 && l.glyphs[2].cluster == 3);
    expect_equal(l.width, 13 * 64);
    // A cluster isn't split by a line break: here A and a dot are one cluster, which passes the width, so the line
    // breaks before V instead.
    together := Font_Shaped_Glyph.[
        .{ glyph = 2, cluster = 0, x_advance = 700 },
        .{ glyph = 13, cluster = 0, x_advance = 300 },
        .{ glyph = 5, cluster = 3, x_advance = 600 },
    ];
    narrow := layout_shaped(*face, text, together, .{ size = 10, max_width = 8 });
    defer free_layout(*narrow);
    expect(narrow.lines.count == 2 && narrow.lines[0].count == 2 && narrow.lines[1].count == 1, tprint("%", narrow.lines));
} @test

utf8_decodes_and_rejects :: (t: *Test) {
    Case :: struct {
        text: string;
        codepoint: u32;
        length: int;
    }
    CASES :: Case.[
        .{ "A", 0x41, 1 }, .{ "\xC3\xA9", 0xE9, 2 }, .{ "\xE2\x82\xAC", 0x20AC, 3 }, .{ "\xF0\x9F\x98\x80", 0x1F600, 4 },
        .{ "\xC0\x80", 0xFFFD, 1 }, .{ "\xED\xA0\x80", 0xFFFD, 1 }, .{ "\xE2\x82", 0xFFFD, 1 }, .{ "\x80", 0xFFFD, 1 },
        .{ "\xF4\x90\x80\x80", 0xFFFD, 1 },
    ];
    for CASES {
        c, n := font_decode_utf8(it.text, 0);
        expect(c == it.codepoint && n == it.length, tprint("%: U+% length %", it_index, formatInt(c, base = 16), n));
    }
    face := open_test_font("SYNTHETIC");
    shaped := shape_simple(*face, "\xF0\x9F\x98\x80A");
    defer array_free(shaped);
    expect(shaped.count == 2 && shaped[0].glyph == 3 && shaped[1].cluster == 4);
} @test

line_metrics_scale :: (t: *Test) {
    face := open_test_font("SYNTHETIC");
    a, d, h := line_metrics(*face, 10);
    expect(a == 8 * 64 && d == -2 * 64 && h == 11 * 64, tprint("% % %", a, d, h));
    noto := open_test_font("NOTO");
    a, d, h = line_metrics(*noto, 20);
    // 1069 and -293 units at 20/1000: 21.38 and -5.86 pixels.
    expect(a == 1368 && d == -375 && h == 1368 + 375, tprint("% % %", a, d, h));
} @test

out_of_order_clusters_stay_together :: (t: *Test) {
    // As kb_text_shape gives an Indic pre-base matra: a glyph of a later cluster before its base's. Here "AAV" with
    // V drawn before the second A; the two are one group (cluster 1), which no line breaks into.
    face := open_test_font("SYNTHETIC");
    reordered := Font_Shaped_Glyph.[
        .{ glyph = 2, cluster = 0, x_advance = 700 },
        .{ glyph = 5, cluster = 2, x_advance = 600 },
        .{ glyph = 2, cluster = 1, x_advance = 700 },
    ];
    l := layout_shaped(*face, "AAV", reordered, .{ size = 10, max_width = 10 });
    defer free_layout(*l);
    expect(l.lines.count == 2 && l.lines[1].count == 2 && l.lines[1].text_start == 1 && l.lines[1].text_end == 3, tprint("%", l.lines));
    expect(l.glyphs[1].cluster == 2 && l.glyphs[2].cluster == 1, "placed glyphs keep the shaper's clusters");
    // After a space: "AA VA" with the last two reordered. The second line's text starts at the group's least
    // cluster, the V.
    spaced := Font_Shaped_Glyph.[
        .{ glyph = 2, cluster = 0, x_advance = 700 },
        .{ glyph = 2, cluster = 1, x_advance = 700 },
        .{ glyph = 1, cluster = 2, x_advance = 250 },
        .{ glyph = 2, cluster = 4, x_advance = 700 },
        .{ glyph = 5, cluster = 3, x_advance = 600 },
    ];
    s := layout_shaped(*face, "AA VA", spaced, .{ size = 10, max_width = 16 });
    defer free_layout(*s);
    expect(s.lines.count == 2 && s.lines[0].count == 3 && s.lines[1].text_start == 3 && s.lines[1].text_end == 5, tprint("%", s.lines));
    // A no-break space isn't a place to break: the second line runs on past it and breaks inside the word, where a
    // space would have let it break before "AA".
    nbsp := layout_text(*face, "AA AA\xC2\xA0AA", .{ size = 10, max_width = 30 });
    defer free_layout(*nbsp);
    expect(nbsp.lines.count == 3 && nbsp.lines[1].count == 4, tprint("%", nbsp.lines));
} @test
