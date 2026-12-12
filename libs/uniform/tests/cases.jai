// What RE2 answers, recorded in data/. tools/make_cases.py and tools/classes_oracle.cc wrote the files; the tests need neither.
#import "Basic";
#import "Extensions/Testing";
#import "File";
#import "String";
#import "uniform";

// RE2's own search tests, random patterns, small ones with groups in repetitions, and junk that RE2 mostly refuses: whether it compiles, whether it matches, where, and
// where each group did.
agrees_with_re2 :: (t: *Test) {
    data := read_entire_file(tprint("%data/cases.txt", #filepath));
    defer free(data);
    cases, refused, matched := 0, 0, 0;
    for line: split(data, "\n",, temp) {
        if !line continue;
        parts := split(line, "\t",, temp);
        require(parts.count == 3, line);
        got := answer(unescape(parts[0]), unescape(parts[1]));
        expect_equal(got, parts[2], line);
        cases += 1;
        if got == "E" refused += 1;
        else if got != "-" matched += 1;
    }
    // So that a reader that skipped lines would fail.
    expect_equal(cases, 8185);
    expect_equal(refused, 1501);
    expect_equal(matched, 3599);
} @test

// Every Unicode class, some in either case or negated, and random ranges, over a text with 20,000 characters once each: how many runs
// match, and where each is. tools/classes_oracle.cc says which characters.
classes_agree_with_re2 :: (t: *Test) {
    everything: [..] u8;
    defer array_free(everything);
    array_reserve(*everything, 100_000);
    for c: 0..0x10FFFF {
        if c >= 0xD800 && c < 0xE000 continue;
        if c >= 0x3000 && (c + 1) % 64 >= 3 && !(c >= 0xE0000 && c < 0xE0200) continue;
        if c >= 0x20000 && (c + 1) % 0x1000 >= 3 && !(c >= 0xE0000 && c < 0xE0200) continue;
        add_character(*everything, c);
    }
    text: string;
    text.data = everything.data;
    text.count = everything.count;
    require_equal(text.count, 59_096);

    data := read_entire_file(tprint("%data/classes.txt", #filepath));
    defer free(data);
    classes := 0;
    for line: split(data, "\n",, temp) {
        if !line continue;
        parts := split(line, "\t",, temp);
        re, error := compile_regex(parts[0]);
        expect_equal(error.kind, Uniform_Error_Kind.NONE, parts[0]);
        count := 0;
        hash: u64 = 14695981039346656037;
        for find_all(*re, text) {
            count += 1;
            hash = (hash ^ cast(u64) it.start) * 1099511628211;
            hash = (hash ^ cast(u64) it.end) * 1099511628211;
        }
        expect_equal(tprint("%\t%", count, hash), tprint("%\t%", parts[1], parts[2]), parts[0]);
        close(*re);
        classes += 1;
    }
    expect_equal(classes, 383);
} @test

#scope_file

// As in cases.txt. Also checks that [matches] and [find] say the same as [find_groups].
answer :: (pattern: string, text: string) -> string {
    re, error := compile_regex(pattern);
    defer close(*re);
    if error.kind != .NONE return "E";
    groups, found := find_groups(*re, text);
    defer array_free(groups);
    first, found_first := find(*re, text);
    if matches(*re, text) != found || found_first != found return "matches, find and find_groups disagree";
    if !found return "-";
    if first.start != groups[0].start || first.end != groups[0].end return "find and find_groups disagree";
    pieces: [..] string;
    pieces.allocator = temp;
    for groups array_add(*pieces, ifx it.start < 0 then "x" else tprint("%,%", it.start, it.end));
    return join(..pieces, " ",, temp);
}

// ~ and two hexadecimal digits are a byte.
unescape :: (text: string) -> string {
    digit :: (c: u8) -> u8 {
        return ifx c >= #char "A" then c - #char "A" + 10 else c - #char "0";
    }
    result := talloc_string(text.count);
    count := 0;
    i := 0;
    while i < text.count {
        c := text[i];
        if c == #char "~" {
            c = digit(text[i + 1]) * 16 + digit(text[i + 2]);
            i += 2;
        }
        result[count] = c;
        count += 1;
        i += 1;
    }
    result.count = count;
    return result;
}

add_character :: (out: *[..] u8, c: int) {
    if c < 0x80 array_add(out, cast(u8) c);
    else if c < 0x800 array_add(out, cast(u8) (0xC0 | (c >> 6)), cast(u8) (0x80 | (c & 63)));
    else if c < 0x10000 array_add(out, cast(u8) (0xE0 | (c >> 12)), cast(u8) (0x80 | ((c >> 6) & 63)), cast(u8) (0x80 | (c & 63)));
    else array_add(out, cast(u8) (0xF0 | (c >> 18)), cast(u8) (0x80 | ((c >> 12) & 63)), cast(u8) (0x80 | ((c >> 6) & 63)), cast(u8) (0x80 | (c & 63)));
}
