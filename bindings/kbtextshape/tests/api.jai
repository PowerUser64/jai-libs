// The wrapper's own behavior: fonts, errors, zero values, options, segmentation. Expected values come from the font
// files as fontTools reads them (tests/fonts/latin.ttf is Noto Sans) and from Unicode's rules, not from this library.
#import "Basic";
#import "File";
#import "Extensions/Testing";
S :: #import "String";
#import "kbtextshape";

FONTS :: #run tprint("%fonts/", #filepath);

font_path :: (name: string) -> string {
    return tprint("%1%2.ttf", FONTS, name);
}

latin_shaper :: () -> Shaper {
    shaper: Shaper;
    index, error := add_font_file(*shaper, font_path("latin"));
    expect_equal(error, "");
    expect_equal(index, 0);
    return shaper;
}

font_metrics_match_the_file :: (t: *Test) {
    font, error := open_font_file(font_path("latin"));
    defer close(*font);
    expect_equal(error, "");
    // head, hhea and OS/2 as fontTools reads them.
    expect_equal(font.units_per_em, 1000);
    expect_equal(font.ascent, 1069);
    expect_equal(font.descent, -293);
    expect_equal(font.line_gap, 0);
    expect_equal(font.cap_height, 714);
    expect_equal(font.x_min, -417);
    expect_equal(font.y_max, 907);
    expect_equal(glyph_id(*font, #char "A"), 34);
    expect_equal(glyph_id(*font, 0x4E00), 0); // not in the subset
    expect_equal(font_family(*font), "Noto Sans");
    expect(covers(*font, "office"));
    expect(covers(*font, "é")); // e and a combining acute
    expect(!covers(*font, "日本"));
} @test

opening_bad_fonts_fails_clearly :: (t: *Test) {
    font, error := open_font(cast([] u8) "definitely not a font");
    expect(error != "");
    expect(font.units_per_em == 0);
    close(*font);

    _, error = open_font(.[]);
    expect(error != "");

    _, error = open_font_file(tprint("%missing.ttf", FONTS));
    expect(S.contains(error, "missing.ttf"), error);

    bytes, ok := read_entire_file(font_path("latin"));
    expect(ok);
    defer free(bytes);
    count, count_error := font_count(cast([] u8) bytes);
    expect_equal(count_error, "");
    expect_equal(count, 1);
    _, error = open_font(cast([] u8) bytes, 1);
    expect(S.contains(error, "no font 1"), error);

    // Truncated data must fail, not crash.
    _, error = open_font(array_view(cast([] u8) bytes, 0, 200));
    expect(error != "");
} @test

zero_values_and_double_close :: (t: *Test) {
    font: Kbts_Font;
    expect_equal(glyph_id(*font, #char "A"), 0);
    expect(!covers(*font, "A"));
    expect_equal(font_family(*font), "");
    close(*font);
    close(*font);

    shaper: Shaper;
    shaped, error := shape(*shaper, "abc");
    expect(S.contains(error, "no font"), error);
    expect_equal(shaped.glyphs.count, 0);
    free_shaped_text(*shaped);
    free_shaped_text(*shaped);
    expect(!set_variation(*shaper, 0, "wght", 700));
    close(*shaper);
    close(*shaper);

    shaper = latin_shaper();
    close(*shaper);
    close(*shaper);
} @test

shapes_with_byte_clusters_and_hmtx_advances :: (t: *Test) {
    shaper := latin_shaper();
    defer close(*shaper);
    shaped, error := shape(*shaper, "AVé A"); // é is two bytes
    defer free_shaped_text(*shaped);
    expect_equal(error, "");
    expect_equal(shaped.runs.count, 1);
    expect_equal(shaped.glyphs.count, 5);
    clusters := s32.[0, 1, 2, 4, 5];
    for shaped.glyphs expect_equal(it.cluster, clusters[it_index]);
    // hmtx gives A 639 and space 260; A before V kerns, A at the end doesn't.
    expect(shaped.glyphs[0].x_advance < 639);
    expect_equal(shaped.glyphs[3].x_advance, 260);
    expect_equal(shaped.glyphs[4].x_advance, 639);
    expect_equal(total_advance(shaped.glyphs), total_advance(shaped.runs[0].glyphs));
    run := shaped.runs[0];
    expect(run.script == .LATIN && run.direction == .LTR && run.font_index == 0);

    empty:, error = shape(*shaper, "");
    expect_equal(error, "");
    expect_equal(empty.glyphs.count, 0);
    free_shaped_text(*empty);
} @test

rejects_bad_input :: (t: *Test) {
    shaper := latin_shaper();
    defer close(*shaper);
    _, error := shape(*shaper, "ab\xFFcd");
    expect(S.contains(error, "UTF-8"), error);
    _, error = shape(*shaper, "abc", .{ features = .[.{ tag = "toolong" }] });
    expect(S.contains(error, "feature tag"), error);
    _, error = shape(*shaper, "é", .{ features = .[.{ tag = "liga", start = 1 }] });
    expect(S.contains(error, "cuts a character"), error);
    _, error = shape(*shaper, "abc", .{ features = .[.{ tag = "liga", start = 2, end = 1 }] });
    expect(S.contains(error, "outside"), error);
    // The shaper still works after a rejected call.
    shaped:, error = shape(*shaper, "fine");
    defer free_shaped_text(*shaped);
    expect_equal(error, "");
    expect_equal(shaped.glyphs.count, 3); // the fi ligature
} @test

features_toggle_and_override :: (t: *Test) {
    shaper := latin_shaper();
    defer close(*shaper);
    count :: (shaper: *Shaper, text: string, features: [] Feature) -> int {
        shaped, error := shape(shaper, text, .{ features = features });
        defer free_shaped_text(*shaped);
        expect_equal(error, "");
        return shaped.glyphs.count;
    }
    expect_equal(count(*shaper, "office", .[]), 4); // o ffi c e
    expect_equal(count(*shaper, "office", .[.{ "liga", 0, 0, -1 }]), 6);
    // A later feature with the same tag wins.
    expect_equal(count(*shaper, "office", .[.{ "liga", 0, 0, -1 }, .{ "liga", 1, 0, -1 }]), 4);
    expect_equal(count(*shaper, "office office", .[.{ "liga", 0, 7, -1 }]), 4 + 1 + 6);
} @test

variations_change_advances :: (t: *Test) {
    shaper := latin_shaper();
    defer close(*shaper);
    regular, _ := shape(*shaper, "Hamburg");
    defer free_shaped_text(*regular);
    expect(set_variation(*shaper, 0, "wght", 900));
    expect(!set_variation(*shaper, 0, "XXXX", 1));
    expect(!set_variation(*shaper, 3, "wght", 1));
    bold, _ := shape(*shaper, "Hamburg");
    defer free_shaped_text(*bold);
    expect(total_advance(bold.glyphs) > total_advance(regular.glyphs));
} @test

hard_line_breaks_start_runs :: (t: *Test) {
    shaper := latin_shaper();
    defer close(*shaper);
    shaped, error := shape(*shaper, "ab\ncd");
    defer free_shaped_text(*shaped);
    expect_equal(error, "");
    starts := 0;
    for shaped.runs if it.flags & .LINE_HARD starts += 1;
    expect_equal(starts, 1);
    last := shaped.runs[shaped.runs.count - 1];
    ends_hard := false;
    if last.flags & .LINE_HARD ends_hard = true;
    expect(ends_hard);
    expect_equal(last.glyphs[0].cluster, 3);
} @test

explicit_script_makes_one_run :: (t: *Test) {
    shaper := latin_shaper();
    defer close(*shaper);
    _, error := add_font_file(*shaper, font_path("hebrew"));
    expect_equal(error, "");
    auto, auto_error := shape(*shaper, "ab שלום");
    defer free_shaped_text(*auto);
    expect_equal(auto_error, "");
    expect(auto.runs.count >= 2);

    // As one Hebrew run flowing right to left: still split by font, but every run is RTL and Hebrew.
    forced, forced_error := shape(*shaper, "ab שלום", .{ script = .HEBREW });
    defer free_shaped_text(*forced);
    expect_equal(forced_error, "");
    for forced.runs expect(it.direction == .RTL && it.script == .HEBREW, tprint("% %", it.direction, it.script));
} @test

languages_pick_local_forms :: (t: *Test) {
    // Noto Sans has a Serbian form of б (U+0431) under `locl`.
    shaper := latin_shaper();
    defer close(*shaper);
    plain, _ := shape(*shaper, "б");
    defer free_shaped_text(*plain);
    serbian, _ := shape(*shaper, "б", .{ language = .SERBIAN });
    defer free_shaped_text(*serbian);
    expect(plain.glyphs[0].id != serbian.glyphs[0].id);
    expect(language_from_tag("SRB") == .SERBIAN);
    expect(language_from_tag("") == .DONT_KNOW);
} @test

finds_unicode_breaks :: (t: *Test) {
    // UAX #29: "Hello, world" has words at 0, 5 (","), 6 (" "), 7 ("world") and the end, 12; UAX #14 allows a line break
    // before "world".
    breaks := find_breaks("Hello, world");
    defer array_free(breaks);
    words, lines: [..] int;
    words.allocator, lines.allocator = temp, temp;
    for breaks {
        if it.flags & .WORD array_add(*words, it.position);
        if it.flags & .LINE_SOFT array_add(*lines, it.position);
    }
    expect_equal(words.count, 5);
    if words.count == 5 {
        expect_equal(words[1], 5);
        expect_equal(words[2], 6);
        expect_equal(words[3], 7);
        expect_equal(words[4], 12);
    }
    expect(array_find(lines, 7));
    expect(!array_find(lines, 3));

    // An emoji ZWJ sequence is one grapheme (UAX #29 GB11), with no line break inside (UAX #14 LB8a): breaks only at
    // 0, after its 11 bytes, and at the end.
    expect_equal(break_positions("👩\u200d💻!", .GRAPHEME), "0 11 12");
    expect_equal(break_positions("👩\u200d💻!", .LINE_SOFT), "12");
    // And with two joiners, or one and U+FE0F. kb_text_shape 2.33 itself breaks inside these: see tools/build_libs.jai.
    expect_equal(break_positions("👨\u200d👩\u200d👧!", .GRAPHEME), "0 18 19");
    expect_equal(break_positions("👨\u200d👩\u200d👧!", .LINE_SOFT), "19");
    expect_equal(break_positions("🙂\u200d↔\ufe0f!", .GRAPHEME), "0 13 14");
    expect_equal(break_positions("🙂\u200d↔\ufe0f!", .LINE_SOFT), "14");

    // A line may not break before a closing quotation mark at the end (LB15b), and the end is a hard break only after a newline.
    expect_equal(break_positions("a »", .LINE_SOFT), "4");
    expect_equal(break_positions("a", .LINE_HARD), "");
    expect_equal(break_positions("a\n", .LINE_HARD), "2");
    expect_equal(break_positions("a\u2029", .LINE_HARD), "4");
    expect_equal(break_positions("a\u0085", .LINE_HARD), "3");

    // Direction changes, with the script.
    mixed := find_breaks("ab שלום",, temp);
    found := false;
    for mixed if it.flags & .DIRECTION {
        if it.position == 3 && it.direction == .RTL found = true;
    }
    expect(found);

    expect_equal(find_breaks("").count, 0);
    expect_equal(find_breaks("a\xFF").count, 0);
} @test

// The positions of breaks of one kind, as "0 5 9", in temporary storage.
break_positions :: (text: string, kind: Kbts_Break_Flags) -> string {
    out: String_Builder;
    separator := "";
    for find_breaks(text,, temp) if it.flags & kind {
        print_to_builder(*out, "%1%2", separator, it.position);
        separator = " ";
    }
    return builder_to_string(*out,, temp);
}

guesses_and_tags :: (t: *Test) {
    direction, script := guess_text_properties("مرحبا");
    expect(direction == .RTL && script == .ARABIC);
    direction, script = guess_text_properties("नमस्ते");
    expect(direction == .LTR && script == .DEVANAGARI);
    expect(script_direction(.HEBREW) == .RTL);
    expect(script_direction(.THAI) == .LTR);
    expect(script_from_tag("thai") == .THAI);
    expect(script_from_tag("dev2") == .DEVANAGARI);
    expect(script_from_tag("deva") == .DONT_KNOW); // Indic v1 tags aren't supported
    expect(script_from_tag("zzzz") == .DONT_KNOW);
    expect(script_from_tag("") == .DONT_KNOW);
    expect_equal(kbtextshape_version(), "2.33");
} @test

prints_readably :: (t: *Test) {
    run: Glyph_Run;
    run.script = .ARABIC;
    run.direction = .RTL;
    run.flags = .LINE_HARD | .WORD;
    text := tprint("%", run);
    expect(S.contains(text, "ARABIC") && S.contains(text, "RTL") && S.contains(text, "LINE_HARD"), text);
} @test
