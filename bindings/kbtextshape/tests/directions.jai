// What `shape` and `find_breaks` do with text in more than one direction. The expected levels and places are worked out by hand from
// UAX #9, and the rule is named at each. `tests/unicode.jai` checks the algorithm itself against all of Unicode's cases.
#import "Basic";
#import "Unicode";
#import "Extensions/Testing";
#import "kbtextshape";

FONT_FOLDER :: #run tprint("%fonts/", #filepath);

shaper_with :: (fonts: ..string) -> Shaper {
    shaper: Shaper;
    for fonts {
        _, error := add_font_file(*shaper, tprint("%1%2.ttf", FONT_FOLDER, it));
        expect_equal(error, "");
    }
    return shaper;
}

// The runs as they stand on the line from left to right, each as its level and the byte offsets of its glyphs: "0:0,1 1:6,4".
on_the_line :: (shaper: *Shaper, text: string, options := Shape_Options.{}) -> string {
    push_allocator(temp);
    shaped, error := shape(shaper, text, options);
    expect_equal(error, "");
    out: String_Builder;
    for visual_order(shaped.runs) {
        run := shaped.runs[it];
        expect((run.level & 1 == 1) == (run.direction == .RTL), "a run's direction is its level's");
        if it_index append(*out, " ");
        print_to_builder(*out, "%:", run.level);
        for g: run.glyphs {
            if it_index append(*out, ",");
            print_to_builder(*out, "%", g.cluster);
        }
    }
    return builder_to_string(*out);
}

places_mixed_text_on_the_line :: (t: *Test) {
    shaper := shaper_with("latin", "hebrew", "arabic");
    defer close(*shaper);

    // א is at 2. Left to right by the first letter (P2). The space between takes the paragraph's direction (N2).
    expect_equal(on_the_line(*shaper, "a א"), "0:0,1 1:2");
    // Right to left by the first letter: the letter "a", at level 2, goes left of everything.
    expect_equal(on_the_line(*shaper, "א a"), "2:3 1:2 1:0");
    // The "!" at the end goes to the far left in a right-to-left paragraph (N2).
    expect_equal(on_the_line(*shaper, "א a!"), "1:4 2:3 1:2 1:0");
    // A number goes left of the word before it, also in a left-to-right paragraph: that's level 2 beside level 1 (I1).
    expect_equal(on_the_line(*shaper, "a א 12"), "0:0,1 2:5,6 1:4 1:2");
    // Brackets around Hebrew in a left-to-right paragraph: they enclose only the other direction, and Latin is before them (N0 c2).
    expect_equal(on_the_line(*shaper, "a (א)"), "0:0,1,2 1:3 0:5");
    // Brackets with a letter of the paragraph's direction inside take that direction (N0 b).
    expect_equal(on_the_line(*shaper, "א (b א)"), "1:8 1:6 1:5 2:4 1:3,2 1:0");
} @test

// A paragraph's direction is its own (P1), and a right-to-left isolate or override does what it says: kb_text_shape ignores them.
follows_paragraphs_and_controls :: (t: *Test) {
    shaper := shaper_with("latin", "hebrew");
    defer close(*shaper);
    shaped, error := shape(*shaper, "א\na\nא\n");
    defer free_shaped_text(*shaped);
    expect_equal(error, "");
    starts: [..] Glyph_Run;
    starts.allocator = temp;
    for shaped.runs {
        if it_index == 0 array_add(*starts, it);
        else if it.flags & .LINE_HARD array_add(*starts, it);
    }
    // Three lines, and the empty one after the last line break.
    if expect(starts.count == 4, tprint("% lines", starts.count)) {
        expect(starts[0].paragraph_direction == .RTL && starts[0].level == 1);
        expect(starts[1].paragraph_direction == .LTR && starts[1].level == 0);
        expect(starts[2].paragraph_direction == .RTL && starts[2].level == 1);
        expect_equal(starts[3].glyphs.count, 0);
    }

    // With one font for all of it, only the line break splits these.
    hebrew := shaper_with("hebrew");
    defer close(*hebrew);
    lines, lines_error := shape(*hebrew, "א\nב");
    defer free_shaped_text(*lines);
    expect_equal(lines_error, "");
    if expect(lines.runs.count == 2, tprint("% runs", lines.runs.count)) {
        hard := false;
        if lines.runs[1].flags & .LINE_HARD hard = true;
        expect(hard);
    }

    // U+202E, an override: "ab" right to left, so b stands before a. U+202C ends it.
    levels := find_levels("‮ab‬c");
    defer array_free(levels);
    expect_equal(levels[3], 1);
    expect_equal(levels[4], 1);
    expect_equal(levels[8], 0);
    // The isolate U+2067 up to U+2069 is right to left inside, and neutral for what's outside.
    isolated := find_levels("a⁧b!⁩c");
    defer array_free(isolated);
    expect_equal(isolated[4], 2); // b, inside level 1
    expect_equal(isolated[5], 1); // "!", at the end of the isolate
    expect_equal(isolated[9], 0);
} @test

// BD16 has room for 63 open brackets. With more, it finds no pairs at all in the text, not even those before: Unicode's files have the
// overflow, but no pair before it. In a right-to-left paragraph, "a(b)א" has its ")" left to right as part of a pair (N0 c1), and
// right to left on its own (N2).
too_many_brackets_make_no_pairs :: (t: *Test) {
    level_of_closing :: (open: int) -> u8 {
        out: String_Builder;
        out.allocator = temp;
        append(*out, "a(b)א");
        for 1..open append(*out, "(");
        levels := find_levels(builder_to_string(*out,, temp), .RTL,, temp);
        return levels[3];
    }
    expect_equal(level_of_closing(0), 2);
    expect_equal(level_of_closing(63), 2);
    expect_equal(level_of_closing(64), 1);
} @test

// With an explicit script, each grapheme still takes the first font that has it, and everything flows in one direction.
explicit_script_chooses_fonts :: (t: *Test) {
    shaper := shaper_with("latin", "hebrew");
    defer close(*shaper);
    hebrew := shaper_with("hebrew");
    defer close(*hebrew);
    both, both_error := shape(*shaper, "שלום", .{ script = .HEBREW });
    defer free_shaped_text(*both);
    alone, alone_error := shape(*hebrew, "שלום", .{ script = .HEBREW });
    defer free_shaped_text(*alone);
    expect_equal(both_error, "");
    expect_equal(alone_error, "");
    expect_equal(both.runs.count, 1);
    if both.runs.count expect_equal(both.runs[0].font_index, 1);
    expect_equal(both.glyphs.count, 4);
    if expect(both.glyphs.count == alone.glyphs.count) {
        for both.glyphs expect(it.id != 0 && it.id == alone.glyphs[it_index].id && it.x_advance == alone.glyphs[it_index].x_advance);
    }

    mixed, mixed_error := shape(*shaper, "ab שלום", .{ script = .HEBREW });
    defer free_shaped_text(*mixed);
    expect_equal(mixed_error, "");
    if expect(mixed.runs.count == 2, tprint("% runs", mixed.runs.count)) {
        expect(mixed.runs[0].font_index == 0 && mixed.runs[0].glyphs.count == 3);
        expect(mixed.runs[1].font_index == 1 && mixed.runs[1].glyphs.count == 4);
    }
    for mixed.glyphs expect(it.id != 0);
    for mixed.runs expect(it.direction == .RTL && it.level == 1 && it.script == .HEBREW);
} @test

// Features and variations reach right-to-left text and what's beside it, which is shaped in other contexts of kb_text_shape than
// left-to-right text. The same word alone gives the widths to expect.
features_and_variations_reach_mixed_text :: (t: *Test) {
    shaper := shaper_with("latin", "hebrew");
    defer close(*shaper);
    width_of_word :: (shaper: *Shaper, text: string, options := Shape_Options.{}) -> int {
        shaped, error := shape(shaper, text, options);
        defer free_shaped_text(*shaped);
        expect_equal(error, "");
        width := 0;
        for shaped.glyphs if it.cluster < 6 width += it.x_advance;
        return width;
    }
    LATIN :: "AVATAR"; // which kerning makes narrower
    MIXED :: "AVATAR א";
    regular := width_of_word(*shaper, LATIN);
    expect_equal(width_of_word(*shaper, MIXED), regular);
    no_kerning := Shape_Options.{ features = .[.{ tag = "kern", value = 0 }] };
    plain := width_of_word(*shaper, LATIN, no_kerning);
    expect(plain > regular);
    expect_equal(width_of_word(*shaper, MIXED, no_kerning), plain);

    // Set after the context for mixed text was made, set again, and, in a new shaper, set before.
    expect(set_variation(*shaper, 0, "wght", 900));
    bold := width_of_word(*shaper, LATIN);
    expect(bold > regular);
    expect_equal(width_of_word(*shaper, MIXED), bold);
    expect(set_variation(*shaper, 0, "wght", 400));
    expect_equal(width_of_word(*shaper, MIXED), regular);
    other := shaper_with("latin", "hebrew");
    defer close(*other);
    expect(set_variation(*other, 0, "wght", 900));
    expect_equal(width_of_word(*other, MIXED), bold);
} @test

find_breaks_reports_directions :: (t: *Test) {
    // "a", a space, "(", א at 3, ")" at 5, a newline, and א at 7.
    Expected :: struct { position: int; direction, paragraph: Kbts_Direction; }
    WANT :: Expected.[ .{ 0, .LTR, .LTR }, .{ 3, .RTL, .DONT_KNOW }, .{ 5, .LTR, .DONT_KNOW }, .{ 7, .RTL, .RTL } ];
    found := 0;
    previous := -1;
    for find_breaks("a (א)\nא",, temp) {
        expect(it.position > previous, "sorted, with one entry for each position");
        previous = it.position;
        if !(it.flags & .DIRECTION) continue;
        if found < WANT.count {
            want := WANT[found];
            expect_equal(it.position, want.position);
            expect(it.direction == want.direction && it.paragraph_direction == want.paragraph, tprint("at %", it.position));
        }
        found += 1;
    }
    expect_equal(found, WANT.count);

    // CR LF is one separator (P1), so no paragraph starts between them.
    for find_levels("א\r\nב",, temp) expect_equal(it, 1);
    paragraphs := 0;
    for find_breaks("א\r\nב",, temp) if it.flags & .PARAGRAPH_DIRECTION paragraphs += 1;
    expect_equal(paragraphs, 2);
} @test

// kb_text_shape keeps how far back a script started in 16 bits, and loses it in longer stretches. Here Devanagari goes on for 84,000
// bytes, and its vowel sign has to go before its consonant at the end as at the start.
long_stretches_keep_their_script :: (t: *Test) {
    LETTERS :: "कि "; // ka, the vowel sign i, which stands before it, and a space: 7 bytes
    COUNT :: 12000;
    out: String_Builder;
    out.allocator = temp;
    for 1..COUNT append(*out, LETTERS);
    append(*out, "ab");
    text := builder_to_string(*out,, temp);
    scripts := 0;
    for find_breaks(text,, temp) {
        if !(it.flags & .SCRIPT) continue;
        scripts += 1;
        if scripts == 1 expect(it.position == 0 && it.script == .DEVANAGARI, tprint("% at %", it.script, it.position));
        if scripts == 2 expect(it.position == COUNT * 7 && it.script == .LATIN, tprint("% at %", it.script, it.position));
    }
    expect_equal(scripts, 2);

    shaper := shaper_with("devanagari", "latin");
    defer close(*shaper);
    one, one_error := shape(*shaper, LETTERS);
    defer free_shaped_text(*one);
    all, all_error := shape(*shaper, text);
    defer free_shaped_text(*all);
    expect_equal(one_error, "");
    expect_equal(all_error, "");
    expect_equal(one.glyphs.count, 3);
    expect_equal(one.glyphs[0].cluster, 3); // the vowel sign first
    if !expect(all.glyphs.count == COUNT * 3 + 2, tprint("% glyphs", all.glyphs.count)) return;
    wrong := 0;
    for 0..COUNT * 3 - 1 if all.glyphs[it].id != one.glyphs[it % 3].id wrong += 1;
    expect_equal(wrong, 0);
    expect(all.runs[0].script == .DEVANAGARI);
} @test

// Text that is all left to right takes a shorter way, chosen by the bytes of its characters. For each character there is, that must
// give the same as the algorithm: here a second paragraph in Hebrew rules the shorter way out. 64 characters go together, as only the
// last byte differs between them, which the choice looks at from U+2000 to U+20FF alone.
the_short_way_is_right_for_every_character :: (t: *Test) {
    mark := get_temporary_storage_mark();
    checked, wrong := 0, 0;
    point := 1;
    while point < 0x110000 {
        size := 64 - point % 64;
        if point >= 0x2000 && point < 0x2100 size = 1;
        first := point;
        point += size;
        if first >= 0xD800 && first < 0xE000 continue;
        set_temporary_storage_mark(mark);
        push_allocator(temp);
        out: String_Builder;
        for first..first + size - 1 {
            append(*out, "a");
            append(*out, character_utf32_to_utf8(cast(u32) it));
            append(*out, "1");
        }
        text := builder_to_string(*out);
        short := find_levels(text, .LTR);
        long := find_levels(tprint("%1\u2029א", text), .LTR);
        checked += size;
        same := short.count == text.count && long.count == text.count + 5;
        if same for 0..text.count - 1 if short[it] != long[it] same = false;
        if same continue;
        wrong += 1;
        if wrong <= 5 fail(t, tprint("from U+%", formatInt(first, base = 16)));
    }
    expect_equal(checked, 0x10FFFF - 0x800);
    expect_equal(wrong, 0);
} @test
