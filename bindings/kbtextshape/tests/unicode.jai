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
