// Kerning and shaped advances against HarfBuzz: GPOS pairs (formats 1 and 2, through an extension lookup too) in
// Noto Sans and the synthetic font, and the 'kern' table in synthetic_kern.ttf, which has no GPOS.

check_kerning :: (name: string, pairs: [] Expected_Kern) {
    face := open_test_font(name);
    wrong, nonzero := 0, 0;
    for pairs {
        got := kerning(*face, it.left, it.right);
        if it.value nonzero += 1;
        if got != it.value {
            if wrong < 5 expect(false, tprint("% glyphs % and %: kerning %, HarfBuzz says %", name, it.left, it.right, got, it.value));
            wrong += 1;
        }
    }
    expect_equal(wrong, 0, name);
    expect(nonzero >= 7, tprint("% has only % kerned pairs to check", name, nonzero));
}

kerning_matches_harfbuzz :: (t: *Test) {
    check_kerning("NOTO", NOTO_KERNING);
    check_kerning("SYNTHETIC", SYNTHETIC_KERNING);
    check_kerning("SYNTHETIC_KERN", SYNTHETIC_KERN_KERNING);
    face := open_test_font("NOTO");
    a, v := glyph_index(*face, #char "A"), glyph_index(*face, #char "V");
    expect(kerning(*face, a, v) < 0 && kerning(*face, a, a) == 0);
    s := open_test_font("SYNTHETIC");
    expect(s.kern_lookup_count == 3, tprint("% lookups", s.kern_lookup_count));
    // The pair in the extension lookup, and a class pair.
    expect_equal(kerning(*s, glyph_index(*s, #char "W"), glyph_index(*s, #char "A")), -30);
    expect_equal(kerning(*s, glyph_index(*s, #char "Q"), glyph_index(*s, #char "W")), -40);
} @test

shaped_runs_match_harfbuzz :: (t: *Test) {
    for name: string.["NOTO", "SYNTHETIC", "SYNTHETIC_KERN"] {
        runs: [] Expected_Run;
        if name == {
            case "NOTO"; runs = NOTO_RUNS;
            case "SYNTHETIC"; runs = SYNTHETIC_RUNS;
            case "SYNTHETIC_KERN"; runs = SYNTHETIC_KERN_RUNS;
        }
        face := open_test_font(name);
        for run: runs {
            shaped := shape_simple(*face, run.text);
            defer array_free(shaped);
            total := 0;
            for shaped total += it.x_advance;
            expect_equal(total, run.advance, run.text);
            expect_equal(shaped.count, run.glyphs.count, run.text);
            if shaped.count == run.glyphs.count for shaped expect_equal(it.glyph, run.glyphs[it_index], run.text);
            // Without kerning, the sum of advances alone.
            plain := shape_simple(*face, run.text, kern = false);
            defer array_free(plain);
            sum := 0;
            for plain sum += glyph_advance(*face, it.glyph);
            plain_total := 0;
            for plain plain_total += it.x_advance;
            expect_equal(plain_total, sum, run.text);
        }
    }
} @test
