// kb_text_shape against HarfBuzz, glyph for glyph: IDs, clusters, advances and offsets, run by run. tests/golden.jai
// holds what HarfBuzz gives for each case, made by tools/oracle/make_golden.py with the fonts in tests/fonts/; see the
// README for how its runs were decided. A failing case prints every glyph that differs.
#import "Basic";
#import "Extensions/Testing";
#import "kbtextshape";

Golden_Glyph :: struct {
    id: u16;
    cluster: s32;
    x_advance: s32;
    y_advance: s32;
    x_offset: s32;
    y_offset: s32;
}

Golden_Run :: struct {
    font_index: int;
    direction: Kbts_Direction;
    script: Kbts_Script;
    start: int;
    glyphs: [] Golden_Glyph;
}

Golden_Feature :: struct {
    tag: string;
    value: s32;
    start: int;
    end: int;
}

Golden_Variation :: struct {
    font_index: int;
    axis: string;
    value: float;
}

Golden_Case :: struct {
    name: string;
    text: string;
    fonts: [] string;
    direction: Kbts_Direction;
    script: Kbts_Script;
    language: Kbts_Language;
    features: [] Golden_Feature;
    variations: [] Golden_Variation;
    runs: [] Golden_Run;
}

FONT_DIR :: #run tprint("%fonts/", #filepath);

// Shapes one golden case. Returns a description of every difference, or "".
compare_case :: (c: Golden_Case) -> string {
    shaper: Shaper;
    defer close(*shaper);
    for c.fonts {
        _, error := add_font_file(*shaper, tprint("%1%2.ttf", FONT_DIR, it));
        if error return error;
    }
    for c.variations if !set_variation(*shaper, it.font_index, it.axis, it.value) return tprint("no % axis", it.axis);

    features := NewArray(c.features.count, Feature,, temp);
    for c.features features[it_index] = .{ tag = it.tag, value = it.value, start = it.start, end = it.end };
    shaped, error := shape(*shaper, c.text, .{ direction = c.direction, script = c.script, language = c.language, features = features });
    defer free_shaped_text(*shaped);
    if error return error;

    // Runs first, then the glyphs of all runs one after another, so a difference in where runs split doesn't hide
    // whether the glyphs agree.
    out: String_Builder;
    got_runs, want_runs: String_Builder;
    for shaped.runs print_to_builder(*got_runs, " [font %, %, %, % glyphs]", it.font_index, it.direction, it.script, it.glyphs.count);
    for c.runs print_to_builder(*want_runs, " [font %, %, %, % glyphs]", it.font_index, it.direction, it.script, it.glyphs.count);
    got_text, want_text := builder_to_string(*got_runs,, temp), builder_to_string(*want_runs,, temp);
    if got_text != want_text print_to_builder(*out, "runs:%\nwant:%\n", got_text, want_text);

    want_glyphs: [..] Golden_Glyph;
    want_glyphs.allocator = temp;
    for c.runs array_add(*want_glyphs, ..it.glyphs);
    if shaped.glyphs.count != want_glyphs.count print_to_builder(*out, "% glyphs, want %\n", shaped.glyphs.count, want_glyphs.count);
    for w, i: want_glyphs {
        if i >= shaped.glyphs.count break;
        g := shaped.glyphs[i];
        if g.id != w.id || g.cluster != w.cluster || g.x_advance != w.x_advance || g.y_advance != w.y_advance || g.x_offset != w.x_offset || g.y_offset != w.y_offset {
            print_to_builder(*out, "glyph %: id % cluster % advance %,% offset %,%; want id % cluster % advance %,% offset %,%\n", i,
                g.id, g.cluster, g.x_advance, g.y_advance, g.x_offset, g.y_offset, w.id, w.cluster, w.x_advance, w.y_advance, w.x_offset, w.y_offset);
        }
    }
    return builder_to_string(*out,, temp);
}

// Where kb_text_shape 2.33 and HarfBuzz disagree, each exactly as this test prints it, so a change on either side shows
// up. The README's "Differences from HarfBuzz" explains them. Glyph IDs and positions agree in every other case.
Known_Difference :: struct {
    name: string;
    why: string;
    differences: string;
}

KNOWN_DIFFERENCES :: Known_Difference.[
    .{ "emoji_skin_tone_and_flag", "An extra run break where text with no direction of its own (an emoji, a space) meets a regional indicator, which is left-to-right; the glyphs agree.",
#string END
runs: [font 0, LTR, DONT_KNOW, 2 glyphs] [font 0, LTR, DONT_KNOW, 3 glyphs]
want: [font 0, LTR, DONT_KNOW, 5 glyphs]
END },
    .{ "emoji_variation_selector", "U+FE0F (emoji presentation) is kept as a zero-width invisible glyph, where HarfBuzz folds it into the emoji.",
#string END
runs: [font 0, LTR, DONT_KNOW, 5 glyphs]
want: [font 0, LTR, DONT_KNOW, 3 glyphs]
5 glyphs, want 3
glyph 1: id 1 cluster 4 advance 0,0 offset 0,0; want id 1 cluster 14 advance 1275,0 offset 0,0
glyph 2: id 1 cluster 14 advance 1275,0 offset 0,0; want id 51 cluster 15 advance 1275,0 offset 0,0
END },
    .{ "explicit_hebrew_ltr", "Hebrew forced left to right gets different kerning; right to left, as Hebrew is written, agrees.",
#string END
glyph 1: id 10 cluster 2 advance 489,0 offset 0,0; want id 10 cluster 2 advance 519,0 offset 30,0
glyph 2: id 17 cluster 4 advance 254,0 offset -10,0; want id 17 cluster 4 advance 264,0 offset 0,0
END },
    .{ "words_oriya", "The first word's U+0B21 U+0B3C stays a letter and a dot, where the font's cut down to these words has one glyph for both only as a ligature. With the whole font it agrees.",
#string END
runs: [font 0, LTR, ODIA, 22 glyphs]
want: [font 0, LTR, ODIA, 21 glyphs]
22 glyphs, want 21
glyph 1: id 107 cluster 3 advance 734,0 offset 0,0; want id 109 cluster 3 advance 734,0 offset 0,0
glyph 3: id 14 cluster 6 advance 0,0 offset -680,-39; want id 105 cluster 12 advance 894,0 offset 0,0
glyph 4: id 105 cluster 12 advance 894,0 offset 0,0; want id 1 cluster 15 advance 258,0 offset 0,0
glyph 5: id 1 cluster 15 advance 258,0 offset 0,0; want id 106 cluster 16 advance 833,0 offset 0,0
glyph 6: id 106 cluster 16 advance 833,0 offset 0,0; want id 15 cluster 19 advance 201,0 offset 0,0
glyph 7: id 15 cluster 19 advance 201,0 offset 0,0; want id 111 cluster 22 advance 741,0 offset 0,0
glyph 8: id 111 cluster 22 advance 741,0 offset 0,0; want id 15 cluster 25 advance 201,0 offset 0,0
glyph 9: id 15 cluster 25 advance 201,0 offset 0,0; want id 1 cluster 28 advance 258,0 offset 0,0
glyph 10: id 1 cluster 28 advance 258,0 offset 0,0; want id 8 cluster 29 advance 718,0 offset 0,0
glyph 11: id 8 cluster 29 advance 718,0 offset 0,0; want id 16 cluster 32 advance 0,0 offset -665,0
glyph 12: id 16 cluster 32 advance 0,0 offset -665,0; want id 7 cluster 35 advance 752,0 offset 0,0
glyph 13: id 7 cluster 35 advance 752,0 offset 0,0; want id 42 cluster 38 advance 430,0 offset 0,0
glyph 14: id 42 cluster 38 advance 430,0 offset 0,0; want id 15 cluster 44 advance 201,0 offset 0,0
glyph 15: id 15 cluster 44 advance 201,0 offset 0,0; want id 11 cluster 47 advance 776,0 offset 0,0
glyph 16: id 11 cluster 47 advance 776,0 offset 0,0; want id 20 cluster 50 advance 848,0 offset 0,0
glyph 17: id 20 cluster 50 advance 848,0 offset 0,0; want id 1 cluster 53 advance 258,0 offset 0,0
glyph 18: id 1 cluster 53 advance 258,0 offset 0,0; want id 71 cluster 54 advance 749,0 offset 0,0
glyph 19: id 71 cluster 54 advance 749,0 offset 0,0; want id 84 cluster 63 advance 0,0 offset -489,-164
glyph 20: id 84 cluster 63 advance 0,0 offset -489,-164; want id 10 cluster 66 advance 833,0 offset 0,0
END },
    .{ "words_tibetan", "The mark between syllables (tsheg) isn't kerned after a vowel sign.",
#string END
glyph 10: id 37 cluster 34 advance 210,0 offset 0,0; want id 37 cluster 34 advance 140,0 offset 0,0
glyph 18: id 37 cluster 58 advance 210,0 offset 0,0; want id 37 cluster 58 advance 180,0 offset 0,0
END },
    .{ "words_korean", "Spaces have the font's other glyph and width, and syllables written as single letters (jamo) begin another run and share one cluster.",
#string END
runs: [font 0, LTR, HANGUL, 10 glyphs] [font 0, LTR, HANGUL, 4 glyphs]
want: [font 0, LTR, HANGUL, 14 glyphs]
glyph 3: id 1 cluster 9 advance 220,0 offset 0,0; want id 21 cluster 9 advance 280,0 offset 0,0
glyph 9: id 1 cluster 25 advance 220,0 offset 0,0; want id 21 cluster 25 advance 280,0 offset 0,0
glyph 12: id 34 cluster 35 advance 0,0 offset 0,0; want id 34 cluster 38 advance 0,0 offset 0,0
glyph 13: id 46 cluster 35 advance 0,0 offset 0,0; want id 46 cluster 41 advance 0,0 offset 0,0
END },
];

matches_harfbuzz :: (t: *Test) {
    expect(GOLDEN_CASES.count >= 30, "the golden data is missing cases");
    for c: GOLDEN_CASES {
        run(t, c.name, (t: *Test, c: *Golden_Case) {
            differences := compare_case(c.*);
            known := "";
            for KNOWN_DIFFERENCES if it.name == c.name known = it.differences;
            if differences != known {
                if known fail(t, tprint("no longer differs from HarfBuzz % as KNOWN_DIFFERENCES says; now:\n%", GOLDEN_HARFBUZZ_VERSION, differences));
                else fail(t, tprint("differs from HarfBuzz %:\n%", GOLDEN_HARFBUZZ_VERSION, differences));
            }
        }, *c);
    }
} @test

// Every known difference names a case that exists, so none can go stale.
known_differences_name_real_cases :: (t: *Test) {
    for k: KNOWN_DIFFERENCES {
        found := false;
        for GOLDEN_CASES if it.name == k.name found = true;
        expect(found, tprint("KNOWN_DIFFERENCES names %, which isn't a golden case", k.name));
    }
} @test

// How wide each text is, against HarfBuzz's own total: the sum of x_advance over hb_shape's glyph positions for the golden
// case's exact text (and features), shaped whole in its one font with the segment properties HarfBuzz guesses
// (uharfbuzz 0.57.0, HarfBuzz 15.0.0, tests/fonts). Several have marks with x offsets, which aren't part of the width.
total_advance_matches_harfbuzz :: (t: *Test) {
    Width :: struct { name: string; harfbuzz: int; }
    WIDTHS :: Width.[
        .{ "latin_kerning", 10484 }, .{ "latin_kerning_off", 10874 }, .{ "latin_ligatures", 8998 }, .{ "latin_marks", 3901 },
        .{ "arabic_marks", 6236 }, .{ "hebrew_points", 4328 }, .{ "devanagari_reorder", 3176 }, .{ "thai_marks", 4738 },
    ];
    for w: WIDTHS {
        found := false;
        for c: GOLDEN_CASES {
            if c.name != w.name continue;
            found = true;
            shaper: Shaper;
            defer close(*shaper);
            expect_equal(c.fonts.count, 1);
            _, error := add_font_file(*shaper, tprint("%1%2.ttf", FONT_DIR, c.fonts[0]));
            if !expect(!error, error) break;
            features := NewArray(c.features.count, Feature,, temp);
            for c.features features[it_index] = .{ tag = it.tag, value = it.value, start = it.start, end = it.end };
            shaped, shape_error := shape(*shaper, c.text, .{ features = features });
            defer free_shaped_text(*shaped);
            if !expect(!shape_error, shape_error) break;
            expect_equal(total_advance(shaped.glyphs), w.harfbuzz, w.name);
        }
        expect(found, tprint("no golden case %", w.name));
    }
} @test
