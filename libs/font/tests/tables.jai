// The tables against fontTools: metrics, the character map, advances, boxes and outlines, composites included.

check_metrics :: (name: string, face: Font_Face, m: Expected_Metrics) {
    expect_equal(face.units_per_em, m.units_per_em, name);
    expect_equal(face.glyph_count, m.glyph_count, name);
    expect_equal(face.head.x_min, m.x_min, name);
    expect_equal(face.head.y_min, m.y_min, name);
    expect_equal(face.head.x_max, m.x_max, name);
    expect_equal(face.head.y_max, m.y_max, name);
    expect_equal(face.head.mac_style, m.mac_style, name);
    expect_equal(face.head.index_to_loc_format, m.index_to_loc_format, name);
    expect_equal(face.hhea.ascender, m.hhea_ascender, name);
    expect_equal(face.hhea.descender, m.hhea_descender, name);
    expect_equal(face.hhea.line_gap, m.hhea_line_gap, name);
    expect_equal(face.hhea.advance_width_max, m.advance_width_max, name);
    expect_equal(face.hhea.number_of_h_metrics, m.number_of_h_metrics, name);
    expect(face.os2.present, name);
    expect_equal(face.os2.version, m.os2_version, name);
    expect_equal(face.os2.weight_class, m.weight_class, name);
    expect_equal(face.os2.fs_selection, m.fs_selection, name);
    expect_equal(face.os2.typo_ascender, m.typo_ascender, name);
    expect_equal(face.os2.typo_descender, m.typo_descender, name);
    expect_equal(face.os2.typo_line_gap, m.typo_line_gap, name);
    expect_equal(face.os2.win_ascent, m.win_ascent, name);
    expect_equal(face.os2.win_descent, m.win_descent, name);
    expect_equal(face.os2.x_height, m.x_height, name);
    expect_equal(face.os2.cap_height, m.cap_height, name);
    // The line metrics chosen: typographic ones when USE_TYPO_METRICS (bit 7) is set.
    if m.fs_selection & 0x80 expect(face.ascender == m.typo_ascender && face.descender == m.typo_descender && face.line_gap == m.typo_line_gap, name);
    else expect(face.ascender == m.hhea_ascender && face.descender == m.hhea_descender && face.line_gap == m.hhea_line_gap, name);
}

metrics_match_fonttools :: (t: *Test) {
    check_metrics("NOTO", open_test_font("NOTO"), NOTO_METRICS);
    check_metrics("SYNTHETIC", open_test_font("SYNTHETIC"), SYNTHETIC_METRICS);
    check_metrics("SYNTHETIC_KERN", open_test_font("SYNTHETIC_KERN"), SYNTHETIC_KERN_METRICS);
    // Synthetic has USE_TYPO_METRICS; Noto Sans doesn't.
    s := open_test_font("SYNTHETIC");
    expect(s.ascender == 800 && s.descender == -200 && s.line_gap == 100);
    n := open_test_font("NOTO");
    expect(n.ascender == 1069 && n.descender == -293 && n.line_gap == 0, tprint("% % %", n.ascender, n.descender, n.line_gap));
} @test

check_cmap :: (name: string, pairs: [] u32) {
    face := open_test_font(name);
    wrong := 0;
    for i: 0..pairs.count / 2 - 1 {
        got := glyph_index(*face, pairs[2 * i]);
        if got != pairs[2 * i + 1] {
            if wrong < 5 expect(false, tprint("% U+%: glyph %, fontTools says %", name, formatInt(pairs[2 * i], base = 16), got, pairs[2 * i + 1]));
            wrong += 1;
        }
    }
    expect_equal(wrong, 0, name);
}

character_maps_match_fonttools :: (t: *Test) {
    check_cmap("NOTO", NOTO_CMAP); // format 4
    check_cmap("SYNTHETIC", SYNTHETIC_CMAP); // format 12, with code points past the BMP
    check_cmap("SYNTHETIC_KERN", SYNTHETIC_KERN_CMAP);
    s := open_test_font("SYNTHETIC");
    expect_equal(s.cmap_format, 12);
    expect(glyph_index(*s, 0x1F600) == 3 && glyph_index(*s, 0x10FFFD) == 5 && glyph_index(*s, 0x1F602) == 0);
    n := open_test_font("NOTO");
    expect_equal(n.cmap_format, 4);
} @test

check_glyphs :: (name: string, glyphs: [] Expected_Glyph, points: [] s32, ends: [] int) {
    face := open_test_font(name);
    outline: Font_Outline;
    defer free_outline(*outline);
    for e: glyphs {
        g := glyph_index(*face, e.codepoint);
        where := tprint("% U+% (glyph %)", name, formatInt(e.codepoint, base = 16), e.glyph);
        expect_equal(g, e.glyph, where);
        advance, lsb := glyph_advance(*face, g);
        expect_equal(advance, e.advance, where);
        expect_equal(lsb, e.lsb, where);
        box, found := glyph_box(*face, g);
        expect_equal(found, e.has_box, where);
        if found expect(box.x_min == e.box[0] && box.y_min == e.box[1] && box.x_max == e.box[2] && box.y_max == e.box[3], tprint("% box %", where, box));
        error := load_glyph_outline(*face, g, *outline);
        expect_equal(error.kind, Font_Error_Kind.NONE, where);
        expect_equal(outline.points.count, e.point_count, where);
        expect_equal(outline.contour_ends.count, e.end_count, where);
        if outline.points.count != e.point_count || outline.contour_ends.count != e.end_count continue;
        for c: 0..e.end_count - 1 expect_equal(outline.contour_ends[c], ends[e.end_start + c], where);
        // A composite's transformed points are exact in fontTools' floats; here they are rounded to 1/64 unit.
        tolerance := ifx e.composite then 1 else 0;
        bad := 0;
        for p, k: outline.points {
            x, y, on := points[3 * (e.point_start + k)], points[3 * (e.point_start + k) + 1], points[3 * (e.point_start + k) + 2];
            if abs(p.x - x) > tolerance || abs(p.y - y) > tolerance || p.on_curve != (on != 0) {
                if !bad expect(false, tprint("% point %: (%, %, %), fontTools says (%, %, %)", where, k, p.x, p.y, p.on_curve, x, y, on));
                bad += 1;
            }
        }
    }
}

glyphs_match_fonttools :: (t: *Test) {
    check_glyphs("NOTO", NOTO_GLYPHS, NOTO_POINTS, NOTO_ENDS);
    check_glyphs("SYNTHETIC", SYNTHETIC_GLYPHS, SYNTHETIC_POINTS, SYNTHETIC_ENDS);
    check_glyphs("SYNTHETIC_KERN", SYNTHETIC_KERN_GLYPHS, SYNTHETIC_KERN_POINTS, SYNTHETIC_KERN_ENDS);
} @test

composites_place_their_parts :: (t: *Test) {
    // Values worked out by hand from tools/oracle/make_fonts.py, as well as fontTools': the square is
    // (100, 0) to (600, 500).
    face := open_test_font("SYNTHETIC");
    corners :: (face: *Font_Face, c: u32) -> [8] int {
        o := glyph_outline(face, glyph_index(face, c));
        defer free_outline(*o);
        r: [8] int;
        for 0..3 {
            r[2 * it] = o.points[it].x / 64;
            r[2 * it + 1] = o.points[it].y / 64;
        }
        return r;
    }
    expect_equal(corners(*face, #char "B"), int.[150, 100, 150, 600, 650, 600, 650, 100]); // offset
    expect_equal(corners(*face, #char "C"), int.[62, 20, 62, 270, 312, 270, 312, 20]); // scale 0.5
    expect_equal(corners(*face, #char "D"), int.[0, 0, 0, 625, 375, 625, 375, 0]); // x and y scale, offset scaled
    expect_equal(corners(*face, #char "E"), int.[600, 100, 100, 100, 100, 600, 600, 600]); // 2x2
    o := glyph_outline(*face, glyph_index(*face, #char "F")); // point matching
    defer free_outline(*o);
    expect(o.points.count == 7 && o.points[5].x == 600 * 64 && o.points[5].y == 500 * 64);
} @test

collections_and_bad_input_fail_clearly :: (t: *Test) {
    a, e0 := open_font(SYNTHETIC_TTC_DATA, 0);
    b, e1 := open_font(SYNTHETIC_TTC_DATA, 1);
    _, e2 := open_font(SYNTHETIC_TTC_DATA, 2);
    expect(e0.kind == .NONE && e1.kind == .NONE && e2.kind == .NO_SUCH_FONT);
    expect(a.units_per_em == 2048 && b.units_per_em == 1000);
    expect_equal(glyph_index(*b, 0x1F601), 4);

    _, e := open_font("");
    expect_equal(e.kind, Font_Error_Kind.NOT_A_FONT);
    _, e = open_font("this is not a font file, nor anything like one");
    expect_equal(e.kind, Font_Error_Kind.NOT_A_FONT);
    otto := copy_temporary_string(SYNTHETIC_DATA);
    otto[0], otto[1], otto[2], otto[3] = #char "O", #char "T", #char "T", #char "O";
    _, e = open_font(otto);
    expect_equal(e.kind, Font_Error_Kind.UNSUPPORTED);
    _, e = open_font(SYNTHETIC_DATA, 1);
    expect_equal(e.kind, Font_Error_Kind.NO_SUCH_FONT);
    // Cut short anywhere, a font fails or opens, but never reads past its bytes.
    for n: 0..SYNTHETIC_DATA.count - 1 {
        cut := SYNTHETIC_DATA;
        cut.count = n;
        face, error := open_font(cut);
        if error.kind continue;
        for g: 0..cast(u32) face.glyph_count {
            o := glyph_outline(*face, g,, temp);
            bitmap := render_glyph(*face, g, 12,, temp);
        }
    }
    expect(error_text(.{ .MISSING_TABLE, "no 'cmap' table" }) == "MISSING_TABLE: no 'cmap' table");
    expect(error_text(.{}) == "no error");
    face := open_test_font("SYNTHETIC");
    _, e = glyph_outline(*face, 9999);
    expect_equal(e.kind, Font_Error_Kind.NO_SUCH_GLYPH);
} @test
