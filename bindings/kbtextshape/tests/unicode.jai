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
