// Writes what this binding takes from Unicode's data files, all of version 17.0.0. Maintainers only:
//   jaic tools/make_unicode.jai -interp
// Downloads them into .build/unicode, each with a pinned SHA-256. Tests read what it wrote and never download anything.
//
//   bidi_table.jai            the Bidi_Class of every character, and the brackets that come in pairs, for bidi.jai
//   tests/unicode/emoji.txt   the code points of every emoji in emoji-test.txt, without the names
//   tests/unicode/graphemes.txt, words.txt and lines.txt
//                             every case of GraphemeBreakTest.txt, WordBreakTest.txt and LineBreakTest.txt, with | for a break and . for none
//   tests/unicode/bidi_characters.txt, tests/unicode/bidi_classes.txt
//                             every case of BidiCharacterTest.txt and BidiTest.txt: 15 MB of them, written shorter. The top of
//                             each file says how to read it
#load "../../../tools/build_common.jai";
#import "Hash_Table";
#import "Sort";

VERSION :: "17.0.0";
CACHE :: ".build/unicode";

Source :: struct { path: string; sha256: string; }
EMOJI_TEST :: Source.{ "emoji/emoji-test.txt", "1d8a944f88d7952f7ef7c5167fef3c67995bcae24543949710231b03a201acda" };

BIDI_CLASS :: Source.{ "ucd/extracted/DerivedBidiClass.txt", "4867b4b7f0731ed1bfcd34cc6251211ff1542541fce0734b6fbda139ee80b3a4" };
BIDI_BRACKETS :: Source.{ "ucd/BidiBrackets.txt", "dadbaf38a0d0246e5b805bf8725cb81b7c621f93d030595635f5ba2c2f179428" };
BIDI_CHARACTER_TEST :: Source.{ "ucd/BidiCharacterTest.txt", "a3e6e905ab5afbe318a96df5401d0372a04cd73ef139ab5e3cf0ae241c255488" };
BIDI_TEST :: Source.{ "ucd/BidiTest.txt", "888bdfc8090652272d1f859cdb00ae659e2dc6c26740be61ef1d03998a687620" };
GRAPHEME_TEST :: Source.{ "ucd/auxiliary/GraphemeBreakTest.txt", "e2d134d2c52919bace503ebb6a551c1855fe1a1faec18478c78fff254a1793ec" };
WORD_TEST :: Source.{ "ucd/auxiliary/WordBreakTest.txt", "1de23a75f37904abc7d206239ee8d34f8fdf0fb4ab32a7174dfbabbde25419b2" };
LINE_TEST :: Source.{ "ucd/auxiliary/LineBreakTest.txt", "e69884e0dde6a8724873f885d68c52dc14518abf9ae4ca9e2283b8773db3b752" };

main :: () {
    set_working_directory(tprint("%..", #filepath));
    make_directory_if_it_does_not_exist("tests/unicode", recursive = true);
    classes := write_bidi_table();
    write_emoji();
    write_breaks(GRAPHEME_TEST, "tests/unicode/graphemes.txt", 766);
    write_breaks(WORD_TEST, "tests/unicode/words.txt", 1944);
    write_breaks(LINE_TEST, "tests/unicode/lines.txt", 19338);
    write_bidi_characters();
    write_bidi_classes(classes);
}

// The file's text, downloaded once. A pinned hash, so that the same data comes out whenever this runs.
fetch :: (source: Source) -> string {
    path := tprint("%/%", CACHE, path_filename(source.path));
    make_directory_if_it_does_not_exist(CACHE, recursive = true);
    url := tprint("https://www.unicode.org/Public/%/%", VERSION, source.path);
    if !file_exists(path) download(url, path);
    text, ok := read_entire_file(path);
    if !ok die("cannot read %", path);
    actual := sha256_hex(cast([] u8) text);
    if actual != source.sha256 die("sha256 mismatch for %: expected %, got %. If it's an unfinished download, delete %.", url, source.sha256, actual, path);
    return text;
}

write_text :: (path: string, builder: *String_Builder) {
    text := builder_to_string(builder);
    if !write_entire_file(path, text) die("cannot write %", path);
    print("wrote %, % bytes\n", path, text.count);
}

// Every file made here says where it's from. Unicode's license asks for its notice beside the data or in the documentation.
append_notice :: (builder: *String_Builder, comment: string, source: string) {
    print_to_builder(builder, "% From Unicode %'s %. © 1991-2026 Unicode, Inc., under the Unicode License V3: see vendor/licenses/Unicode-LICENSE.txt.\n", comment, VERSION, source);
    print_to_builder(builder, "% Made by tools/make_unicode.jai. Don't edit it.\n", comment);
}

// The lines of a Unicode data file that hold data, without comments.
data_lines :: (text: string) -> [] string {
    lines: [..] string;
    for split(text, "\n") {
        _, line := split_from_left(it, "#");
        line = trim(line);
        if line array_add(*lines, line);
    }
    return lines;
}

write_emoji :: () {
    out: String_Builder;
    append_notice(*out, "#", "emoji-test.txt");
    count := 0;
    for data_lines(fetch(EMOJI_TEST)) {
        found, points := split_from_left(it, ";");
        if !found die("emoji-test.txt: no status in \"%\"", it);
        print_to_builder(*out, "%\n", trim(points));
        count += 1;
    }
    // What the file says of itself: the sum of its "# ... subtotal" lines.
    if count != 5225 die("emoji-test.txt: % emoji, expected 5225", count);
    write_text("tests/unicode/emoji.txt", *out);
}

// A code point in hex, such as "05D0".
code_point :: (text: string) -> int {
    value, ok := string_to_int(trim(text), base = 16);
    if !ok die("not a code point: \"%\"", text);
    return value;
}

// Short and long names of Bidi_Class, as PropertyValueAliases.txt pairs them. The data lines have the short ones, and the "@missing"
// lines, which say what characters without a data line have, the long ones.
CLASS_NAMES :: string.["L", "R", "AL", "EN", "ES", "ET", "AN", "CS", "NSM", "BN", "B", "S", "WS", "ON", "LRE", "LRO", "RLE", "RLO", "PDF", "LRI", "RLI", "FSI", "PDI"];
LONG_NAMES :: string.["Left_To_Right", "Right_To_Left", "Arabic_Letter", "European_Number", "European_Separator", "European_Terminator",
    "Arabic_Number", "Common_Separator", "Nonspacing_Mark", "Boundary_Neutral", "Paragraph_Separator", "Segment_Separator", "White_Space",
    "Other_Neutral", "Left_To_Right_Embedding", "Left_To_Right_Override", "Right_To_Left_Embedding", "Right_To_Left_Override",
    "Pop_Directional_Format", "Left_To_Right_Isolate", "Right_To_Left_Isolate", "First_Strong_Isolate", "Pop_Directional_Isolate"];

// Returns the class of every character, as a place in CLASS_NAMES.
write_bidi_table :: () -> [] u8 {
    classes := NewArray(0x110000, u8);
    set_range :: (classes: [] u8, line: string, names: [] string) {
        found, range, name := split_from_left(line, ";");
        if !found die("DerivedBidiClass.txt: \"%\"", line);
        is_range, first, last := split_from_left(range, "..");
        if !is_range last = first;
        class := -1;
        for names if it == trim(name) class = it_index;
        if class < 0 die("DerivedBidiClass.txt: no class \"%\"", trim(name));
        for code_point(first)..code_point(last) classes[it] = cast(u8) class;
    }
    text := fetch(BIDI_CLASS);
    MISSING :: "# @missing: ";
    for split(text, "\n") if begins_with(it, MISSING) set_range(classes, slice(it, MISSING.count, it.count - MISSING.count), LONG_NAMES);
    for data_lines(text) set_range(classes, it, CLASS_NAMES);

    starts: [..] int;
    for classes if it_index == 0 || classes[it_index - 1] != it array_add(*starts, it_index);

    out: String_Builder;
    append_notice(*out, "//", "DerivedBidiClass.txt and BidiBrackets.txt");
    append(*out, "\n#scope_module\n\n// Unicode's Bidi_Class, by its short names.\nBidi_Class :: enum u8 {\n");
    for CLASS_NAMES print_to_builder(*out, "    % :: %;\n", it, it_index);
    append(*out, "}\n\n// Characters from each of these up to the next have the class at the same place in BIDI_CLASSES.\nBIDI_STARTS :: u32.[");
    for starts {
        if it_index % 16 == 0 append(*out, "\n    "); else append(*out, " ");
        print_to_builder(*out, "0x%,", formatInt(it, base = 16));
    }
    append(*out, "\n];\n\nBIDI_CLASSES :: Bidi_Class.[");
    for starts {
        if it_index % 20 == 0 append(*out, "\n    "); else append(*out, " ");
        print_to_builder(*out, ".%,", CLASS_NAMES[classes[it]]);
    }
    append(*out, "\n];\n\n// The brackets of BidiBrackets.txt, in order. Two of them are a pair if one opens, the other doesn't, and the keys are the same.\n");
    append(*out, "Bidi_Bracket :: struct {\n    codepoint: u32;\n    key: u32;\n    opens: bool;\n}\n\nBIDI_BRACKETS :: Bidi_Bracket.[\n");
    previous := -1;
    for data_lines(fetch(BIDI_BRACKETS)) {
        fields := split(it, ";");
        if fields.count != 3 die("BidiBrackets.txt: \"%\"", it);
        point, pair, kind := code_point(fields[0]), code_point(fields[1]), trim(fields[2]);
        if kind != "o" && kind != "c" die("BidiBrackets.txt: \"%\"", it);
        if point <= previous die("BidiBrackets.txt isn't in order at \"%\"", it);
        previous = point;
        key := ifx kind == "o" then point else pair;
        if key == 0x2329 key = 0x3008; // BD16: canonically equivalent, with U+232A and U+3009, and Unicode promises no others
        print_to_builder(*out, "    .{ 0x%, 0x%, % },\n", formatInt(point, base = 16), formatInt(key, base = 16), kind == "o");
    }
    append(*out, "];\n");
    write_text("bidi_table.jai", *out);
    return classes;
}

// "÷ 0020 × 0308 ÷" becomes "|0020.0308|".
write_breaks :: (source: Source, path: string, count: int) {
    out: String_Builder;
    append_notice(*out, "#", path_filename(source.path));
    lines := data_lines(fetch(source));
    if lines.count != count die("%: % cases, expected %", source.path, lines.count, count);
    for line: lines {
        for split(line, " ") {
            if it == "÷" append(*out, "|");
            else if it == "×" append(*out, ".");
            else if it { code_point(it); append(*out, it); }
        }
        append(*out, "\n");
    }
    write_text(path, *out);
}

// ---- Cases for bidi.jai ------------------------------------------------------------------------------------

// What has the same directions, levels and order is one group, and its sequences are sorted.
Bidi_Cases :: struct {
    symbols: [..] int; // The code point that each symbol stands for.
    groups: Table(string, *[..] string);
    names: [..] string; // The groups, in the order found.
    count: int;
}

// Symbols are printable ASCII without those that mean something in the files.
symbol_at :: (index: int) -> u8 {
    left := index;
    for c: 0x21..0x7E {
        if c == #char "#" || c == #char "@" || c == #char "=" || c == #char "|" continue;
        if !left return cast(u8) c;
        left -= 1;
    }
    die("too many different characters for one symbol each");
    return 0;
}

symbol_of :: (cases: *Bidi_Cases, point: int) -> u8 {
    for cases.symbols if it == point return symbol_at(it_index);
    array_add(*cases.symbols, point);
    return symbol_at(cases.symbols.count - 1);
}

// `directions` has 1 for detecting the paragraph's, 2 for left to right and 4 for right to left, as in BidiTest.txt.
add_case :: (cases: *Bidi_Cases, directions: int, levels: string, order: string, sequence: string) {
    name := sprint("@%|%|%", directions, trim(levels), trim(order));
    group: *[..] string;
    known := table_find_pointer(*cases.groups, name);
    if known group = known.*;
    else {
        group = New([..] string);
        table_add(*cases.groups, name, group);
        array_add(*cases.names, name);
    }
    array_add(group, sequence);
    cases.count += 1;
}

write_cases :: (cases: *Bidi_Cases, path: string, source: string) {
    out: String_Builder;
    append_notice(*out, "#", source);
    append(*out, "# \"=\" gives a symbol's code point. \"@\" starts a group: the paragraph's directions to try, as a sum of 1 (detect it), 2 (left to\n");
    append(*out, "# right) and 4 (right to left), then the level of each character, with x for those that the algorithm removes, then the characters\n");
    append(*out, "# from left to right. Under it, abc|de is the two sequences abcd and abce.\n");
    for cases.symbols {
        symbol: string;
        c := symbol_at(it_index);
        symbol.data = *c;
        symbol.count = 1;
        print_to_builder(*out, "=% %\n", symbol, formatInt(it, base = 16, minimum_digits = 4));
    }
    for name: cases.names {
        print_to_builder(*out, "%\n", name);
        previous: string;
        for quick_sort(table_find_pointer(*cases.groups, name).*.*, compare_strings) {
            start := slice(it, 0, it.count - 1);
            if it_index == 0 || start != previous print_to_builder(*out, "%1%2|", ifx it_index == 0 then "" else "\n", start);
            append(*out, slice(it, it.count - 1, 1));
            previous = start;
        }
        append(*out, "\n");
    }
    write_text(path, *out);
}

write_bidi_characters :: () {
    cases: Bidi_Cases;
    for line: data_lines(fetch(BIDI_CHARACTER_TEST)) {
        fields := split(line, ";");
        if fields.count != 5 die("BidiCharacterTest.txt: \"%\"", line);
        sequence: [..] u8;
        for split(fields[0], " ") array_add(*sequence, symbol_of(*cases, code_point(it)));
        direction := code_point(fields[1]); // 0 left to right, 1 right to left, 2 detect
        if direction < 0 || direction > 2 die("BidiCharacterTest.txt: \"%\"", line);
        directions := ifx direction == 0 then 2 else ifx direction == 1 then 4 else 1;
        add_case(*cases, directions, fields[3], fields[4], cast(string) sequence);
    }
    if cases.count != 91707 die("BidiCharacterTest.txt: % cases, expected 91707", cases.count);
    write_cases(*cases, "tests/unicode/bidi_characters.txt", "BidiCharacterTest.txt");
}

// BidiTest.txt has classes. Each is given a character here.
CLASS_CHARACTERS :: int.[0x61, 0x5D0, 0x627, 0x30, 0x2B, 0x23, 0x660, 0x2C, 0x300, 0xAD, 0x2029, 0x9, 0x20, 0x21, 0x202A, 0x202D, 0x202B, 0x202E, 0x202C, 0x2066, 0x2067, 0x2068, 0x2069];

write_bidi_classes :: (classes: [] u8) {
    cases: Bidi_Cases;
    for CLASS_CHARACTERS {
        if classes[it] != it_index die("U+% isn't of class %", formatInt(it, base = 16), CLASS_NAMES[it_index]);
        symbol_of(*cases, it);
    }
    levels, order: string;
    for line: data_lines(fetch(BIDI_TEST)) {
        if line[0] == #char "@" {
            found, name, value := split_from_left(line, ":");
            if name == "@Levels" levels = value;
            else if name == "@Reorder" order = value;
            else die("BidiTest.txt: \"%\"", line);
            continue;
        }
        found, names, directions := split_from_left(line, ";");
        if !found die("BidiTest.txt: \"%\"", line);
        sequence: [..] u8;
        for name: split(trim(names), " ") {
            class := -1;
            for CLASS_NAMES if it == name class = it_index;
            if class < 0 die("BidiTest.txt: no class \"%\"", name);
            array_add(*sequence, symbol_at(class));
        }
        add_case(*cases, code_point(directions), levels, order, cast(string) sequence);
    }
    if cases.count != 490846 die("BidiTest.txt: % lines, expected 490846", cases.count);
    write_cases(*cases, "tests/unicode/bidi_classes.txt", "BidiTest.txt");
}
