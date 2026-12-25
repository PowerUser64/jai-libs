// Against Unicode's own test data, in tests/unicode, which tools/make_unicode.jai takes from its files.
#import "Basic";
#import "File";
#import "Unicode";
#import "Extensions/Testing";
Str :: #import "String";
#import "kbtextshape";

DATA :: #run tprint("%unicode/", #filepath);

// The lines of a file in tests/unicode, without its comments.
data_lines :: (name: string) -> [] string {
    text, ok := read_entire_file(tprint("%1%2", DATA, name));
    if !expect(ok, tprint("can't read %1%2", DATA, name)) return .[];
    lines: [..] string;
    for Str.split(text, "\n") {
        line := Str.trim(it); // and a "\r", should Git have put one there
        if line.count && line[0] != #char "#" array_add(*lines, line);
    }
    return lines;
}

// "1F468 200D" to text.
from_code_points :: (hex: string) -> string {
    out: String_Builder;
    for Str.split(hex, " ") {
        value, ok := string_to_int(it, base = 16);
        expect(ok, tprint("not a code point: \"%\"", it));
        print_to_builder(*out, "%", character_utf32_to_utf8(cast(u32) value));
    }
    return builder_to_string(*out);
}

// Every emoji is one grapheme (UAX #29) and one word, and no line breaks inside it (UAX #14). Between a newline and a letter:
// a skin tone on its own would join to a letter before it, and to nothing after a newline (GB4).
emoji_stay_whole :: (t: *Test) {
    push_allocator(temp);
    emoji := data_lines("emoji.txt");
    expect_equal(emoji.count, 5225);
    INSIDE :: Kbts_Break_Flags.GRAPHEME | .WORD | .LINE_SOFT | .LINE_HARD;
    wrong := 0;
    for points: emoji {
        text := tprint("\n%1b", from_code_points(points));
        starts, ends, inside := false, false, false;
        for find_breaks(text,, temp) {
            if it.flags & .GRAPHEME {
                if it.position == 1 starts = true;
                if it.position == text.count - 1 ends = true;
            }
            if it.position > 1 && it.position < text.count - 1 {
                if it.flags & INSIDE inside = true;
            }
        }
        if starts && ends && !inside continue;
        wrong += 1;
        if wrong <= 5 fail(t, tprint("%: starts a grapheme %, ends one %, has a break inside %", points, starts, ends, inside));
    }
    expect_equal(wrong, 0);
} @test

// Unicode's tests for graphemes, words and lines. kb_text_shape's tables are older than Unicode 17, and a few cases differ. Those are
// here, so that a change shows.
Break_Case_Result :: struct {
    cases: int;
    wrong: [..] string; // The lines of the file, in temporary storage.
}

check_break_file :: (name: string, kind: Kbts_Break_Flags) -> Break_Case_Result {
    push_allocator(temp);
    result: Break_Case_Result;
    for line: data_lines(name) {
        out: String_Builder;
        breaks: [..] int; // where the file has them
        size := 0;
        at := 0;
        while at < line.count {
            if line[at] == #char "|" array_add(*breaks, size);
            at += 1;
            end := at;
            while end < line.count && line[end] != #char "|" && line[end] != #char "." end += 1;
            if end == at break;
            value, ok := string_to_int(Str.slice(line, at, end - at), base = 16);
            expect(ok, line);
            character := character_utf32_to_utf8(cast(u32) value);
            append(*out, character);
            size += character.count;
            at = end;
        }
        found: [..] int;
        // UAX #14 gives small kana to the strict style.
        for find_breaks(builder_to_string(*out), japanese = .STRICT) if it.flags & kind array_add(*found, it.position);
        same := found.count == breaks.count;
        if same for found if it != breaks[it_index] same = false;
        if !same array_add(*result.wrong, line);
        result.cases += 1;
    }
    return result;
}

graphemes_as_in_grapheme_break_test :: (t: *Test) {
    // Conjuncts of Myanmar, Balinese and Khmer stay whole since Unicode 17, and U+2701 is no pictograph any more.
    DIFFERENT :: string.[
        "|2701.200D|2701|", "|1019.1039.1018|102C.1037|", "|1004.103A.1039.1011.1039.1011|",
        "|1B12.1B01|1B32.1B44.1B2F|1B32.1B44.1B22.1B44.1B2C|1B32.1B44.1B22.1B38|", "|179F.17D2.178F.17D2.179A.17B8|", "|1B26|1B17.1B44.1B13|",
        "|1B27|1B13.1B44.1B0B|1B0B.1B04|", "|1795.17D2.17AF|1798|", "|17A0.17D2.17AB|1791.17D0|1799|",
    ];
    result := check_break_file("graphemes.txt", .GRAPHEME);
    expect_equal(result.cases, 766);
    expect_equal(result.wrong.count, DIFFERENT.count);
    for result.wrong expect(array_find(DIFFERENT, it), it);
} @test

words_as_in_word_break_test :: (t: *Test) {
    result := check_break_file("words.txt", .WORD);
    expect_equal(result.cases, 1944);
    expect_equal(result.wrong.count, 2);
    for result.wrong expect(it == "|2701.200D|2701|" || it == "|0061.200D|2701|", it);
} @test

lines_as_in_line_break_test :: (t: *Test) {
    result := check_break_file("lines.txt", .LINE_SOFT | .LINE_HARD);
    expect_equal(result.cases, 19338);
    // In 154 cases kb_text_shape allows a break that Unicode 17 doesn't:
    // - 128 with a Thai or Myanmar vowel sign after something of another script. LB1 takes it for a combining mark.
    // - 23 with a hyphen or a maqaf, U+05BE, at the start of a word, before a Hebrew letter or after a Hebrew or Latin word (LB20a).
    // - 3 with characters whose classes changed.
    SIGNS :: string.[".0E31", "|0E31", ".102C", "|102C"];
    OTHERS :: string.[
        ".002D.05D0|", ".002D.0308.05D0|", ".1F8FF.1F3FB|", ".1F8FF.0308.1F3FB|",
        ".0074.0068.0065.0020|0048.0065.0062.0072.0065.0077.0020|0073.0075.0066.0066.0069.0078.0020|200F.0020|002D.05D9|",
        ".0074.0068.0065.0020|0048.0065.0062.0072.0065.0077.0020|0073.0075.0066.0066.0069.0078.0020|05BE.05D9|",
        ".0074.0068.0065.0020|0048.0065.0062.0072.0065.0077.0020|0073.0075.0066.0066.0069.0078.0020|05BE.05B4.05D9|",
        ".004C.0065.0074.0020|05E9.205F|2254.205F.007C|1D446.007C|",
    ];
    signs, maqafs, others := 0, 0, 0;
    for line: result.wrong {
        sign := false;
        for SIGNS if Str.contains(line, it) sign = true;
        if sign signs += 1;
        else if Str.begins_with(line, ".05BE.") maqafs += 1;
        else if array_find(OTHERS, line) others += 1;
        else fail(t, line);
    }
    expect_equal(signs, 128);
    expect_equal(maqafs, 18);
    expect_equal(others, OTHERS.count);
} @test

// ---- Directions -----------------------------------------------------------------------------------------------------

NO_LEVEL :: 255; // "x" in Unicode's files: rule X9 removes the character, so it has no level, and no place on the line.

// Unicode's levels or places: "1 0 x" to numbers.
read_numbers :: (text: string) -> [] int {
    out: [..] int;
    for Str.split(text, " ") {
        if !it continue;
        if it == "x" { array_add(*out, NO_LEVEL); continue; }
        value, ok := string_to_int(it);
        expect(ok, tprint("not a number: \"%\"", it));
        array_add(*out, value);
    }
    return out;
}

// Checks one sequence of characters with one paragraph direction. Returns what's wrong, or "".
check_bidi_case :: (points: [] u32, direction: Kbts_Direction, levels: [] int, order: [] int) -> string {
    out: String_Builder;
    starts := NewArray(points.count, int);
    size := 0;
    for points {
        character := character_utf32_to_utf8(it);
        starts[it_index] = size;
        size += character.count;
        append(*out, character);
    }
    text := builder_to_string(*out);

    got := find_levels(text, direction);
    if got.count != text.count return tprint("% levels for % bytes", got.count, text.count);
    shown: [..] u8; // what has a place on the line
    places: [..] int;
    for want, i: levels {
        if want == NO_LEVEL continue;
        if got[starts[i]] != want return tprint("character % has level %, want %", i, got[starts[i]], want);
        array_add(*shown, got[starts[i]]);
        array_add(*places, i);
    }
    visual := visual_order(shown);
    if visual.count != order.count return tprint("% characters on the line, want %", visual.count, order.count);
    for visual if places[it] != order[it_index] return tprint("character % at place %, want %", places[it], it_index, order[it_index]);
    return "";
}

// Runs every case of a file in tests/unicode, whose top says how to read it. Returns the number of cases and of sequences.
check_bidi_file :: (t: *Test, name: string) -> cases: int, sequences: int {
    lines: [] string;
    {
        push_allocator(temp);
        lines = data_lines(name);
    }
    mark := get_temporary_storage_mark();
    symbols: [128] u32;
    group: string;
    cases, sequences, wrong := 0, 0, 0;
    for line: lines {
        if line[0] == #char "=" {
            value, ok := string_to_int(Str.slice(line, 2, line.count - 2), base = 16);
            expect(ok, line);
            symbols[line[1]] = cast(u32) value;
            continue;
        }
        if line[0] == #char "@" { group = line; continue; }

        set_temporary_storage_mark(mark);
        push_allocator(temp);
        fields := Str.split(Str.slice(group, 1, group.count - 1), "|");
        parts := Str.split(line, "|");
        if !expect(fields.count == 3 && parts.count == 2, line) return cases, sequences;
        directions := read_numbers(fields[0])[0];
        levels, order := read_numbers(fields[1]), read_numbers(fields[2]);
        points := NewArray(parts[0].count + 1, u32);
        if !expect(levels.count == points.count, line) return cases, sequences;
        for i: 0..parts[0].count - 1 points[i] = symbols[parts[0][i]];
        for i: 0..parts[1].count - 1 {
            points[points.count - 1] = symbols[parts[1][i]];
            sequences += 1;
            for direction: Kbts_Direction.[.DONT_KNOW, .LTR, .RTL] {
                if !(directions & (1 << it_index)) continue;
                cases += 1;
                problem := check_bidi_case(points, direction, levels, order);
                if !problem continue;
                wrong += 1;
                if wrong > 5 continue;
                hex: String_Builder;
                for points print_to_builder(*hex, "% ", formatInt(it, base = 16, minimum_digits = 4));
                fail(t, tprint("%, paragraph %: %", builder_to_string(*hex), direction, problem));
            }
        }
    }
    expect_equal(wrong, 0);
    return cases, sequences;
}

// Unicode's two conformance tests for UAX #9, all of both, explicit controls and isolates included.
levels_and_order_as_in_bidi_character_test :: (t: *Test) {
    cases, sequences := check_bidi_file(t, "bidi_characters.txt");
    expect_equal(sequences, 91707);
    expect_equal(cases, 91707);
} @test

levels_and_order_as_in_bidi_test :: (t: *Test) {
    cases, sequences := check_bidi_file(t, "bidi_classes.txt");
    expect_equal(sequences, 490846);
    expect_equal(cases, 770241);
} @test
