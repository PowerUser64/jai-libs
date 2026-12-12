// One test for each thing that was wrong in upstream's code at 9059cd1, in the order of the list in MAINTAINING.md. Each fails there.
#import "Basic";
#import "Extensions/Testing";
#import "String";
#import "uniform";

// The span of the first match as "start,end", "-" for none, and "E" for a pattern that's refused.
span :: (pattern: string, text: string) -> string {
    re, error := compile_regex(pattern);
    defer close(*re);
    if error.kind != .NONE return "E";
    match, found := find(*re, text);
    return ifx found then tprint("%,%", match.start, match.end) else "-";
}

// 1. Parts of a class that end alike are shared, found by a key of their bytes. The key lost the first byte and the top bit of the
// last, so the second range below, whose last bytes are 90 to 9F, got the first one's 80 to 9F.
shared_byte_ranges :: (t: *Test) {
    CLASS :: "^[\\x{800}-\\x{81f}\\x{850}-\\x{85f}]$";
    expect_equal(span(CLASS, "\xe0\xa0\x80"), "0,3"); // U+0800
    expect_equal(span(CLASS, "\xe0\xa1\x9f"), "0,3"); // U+085F
    expect_equal(span(CLASS, "\xe0\xa1\x90"), "0,3"); // U+0850
    expect_equal(span(CLASS, "\xe0\xa1\x80"), "-"); // U+0840 matched
    expect_equal(span(CLASS, "\xe0\xa1\x8f"), "-"); // U+084F
} @test

// 2. A match after a required one filled the stack to its last place, which an assertion didn't allow.
anchor_alone :: (t: *Test) {
    expect_equal(span("^", "x"), "0,0");
    expect_equal(span("\\b", "x"), "0,0");
} @test

// 3. Memory was quadratic in the number of instructions. tests/safety.jai measures it.

// 4. Repetitions within repetitions weren't counted, so this was a million copies. RE2 allows a thousand.
nested_counts :: (t: *Test) {
    expect_equal(span("(?:a{100}){10}", "a"), "-");
    expect_equal(span("(?:a{100}){11}", "a"), "E");
    expect_equal(span("((a{100}){100}){100}", "a"), "E");
} @test

// 5. \p{...} was refused when its } was there, and read past the end when it wasn't. \p{Any} was called any.
unicode_class_names :: (t: *Test) {
    expect_equal(span("\\p{Greek}+", "aαβb"), "1,5");
    expect_equal(span("\\P{Greek}", "αa"), "2,3");
    expect_equal(span("\\p{^Greek}", "αa"), "2,3");
    expect_equal(span("\\p{Any}", "a"), "0,1");
    expect_equal(span("\\p{any}", "a"), "E");
    for string.["\\p{Greek", "\\p{", "\\p", "[\\p{Greek", "\\P{}", "\\p{Grek}"] expect_equal(span(it, "a"), "E", it);
} @test

// 6. The negation of a class that ends at U+FFFF in the table's first half wrapped around.
negated_class_at_the_end_of_16_bits :: (t: *Test) {
    expect_equal(span("\\P{Any}", "aé日😀"), "-");
} @test

// 7. [[:alpha:]] was never found, and [[:a, with no :], crashed.
posix_classes :: (t: *Test) {
    expect_equal(span("[[:alpha:]]+", "1ab2"), "1,3");
    expect_equal(span("[[:^alpha:]]+", "a12b"), "1,3");
    expect_equal(span("[[:digit:][:upper:]]+", "a1B"), "1,3");
    expect_equal(span("[[:nope:]]", "n"), "E");
    expect_equal(span("[[:a]", ":"), "0,1");
    expect_equal(span("[[:a", ":"), "E");
} @test

// 8. \x41 was refused, as were \a, \f, \v and \0 at the end.
escapes :: (t: *Test) {
    expect_equal(span("\\x41", "A"), "0,1");
    expect_equal(span("\\x4z", "A"), "E");
    expect_equal(span("\\xz4", "A"), "E");
    for string.["\\x", "\\x4", "\\x{", "\\x{4", "\\x{}", "\\x{110000}"] expect_equal(span(it, "A"), "E", it);
    expect_equal(span("\\a\\f\\v", "\x07\x0c\x0b"), "0,3");
    expect_equal(span("a\\0", "a\x00"), "0,2"); // at the end
    expect_equal(span("a\\01", "a\x01"), "0,2");
    expect_equal(span("\\1012", "A2"), "0,2"); // three digits at most
    expect_equal(span("\\08", "\x008"), "0,2");
} @test

// 9. \E didn't end \Q, and \Q...\E at the end of a pattern read past it.
quoted_text :: (t: *Test) {
    expect_equal(span("\\Qa.b\\E+c", "a.bbbc"), "0,6");
    expect_equal(span("\\Q.\\E", "a."), "1,2");
    expect_equal(span("\\Qa.", "xa."), "1,3");
    expect_equal(span("\\Q\\E", "a"), "0,0");
} @test

// 10. A count could have a sign or spaces: a{-1} crashed. What isn't a count is literal text, as in RE2.
counts :: (t: *Test) {
    expect_equal(span("a{-1}", "a{-1}"), "0,5");
    expect_equal(span("a{ 2}", "aa a{ 2}"), "3,8");
    expect_equal(span("a{+2}", "aa"), "-");
    expect_equal(span("a{02}", "aa"), "-");
    expect_equal(span("a{,2}", "aa"), "-");
    expect_equal(span("a{2,1}", "aa"), "E");
    expect_equal(span("a{1001}", "aa"), "E");
} @test

// 11. a** was accepted, and \pN followed by a repetition was taken for a double one.
double_repetitions :: (t: *Test) {
    for string.["a**", "a+*", "a?{2}", "a{2}{3}", "\\pN+*"] expect_equal(span(it, "a"), "E", it);
    expect_equal(span("\\pN+", "a12"), "1,3");
    expect_equal(span("(?:a*)*", "aa"), "0,2");
} @test

// 12. In either case, a range that began with a character without another case lost all the others' other case.
either_case_of_a_range :: (t: *Test) {
    expect_equal(span("(?i)[@-A]+", "@AaB"), "0,3");
    expect_equal(span("(?i)[\\^-b]+", "ABC"), "0,2"); // from ^ to b
} @test

// 13. A repetition of something that can be empty took its alternatives in the wrong order.
empty_alternative_first :: (t: *Test) {
    expect_equal(span("(?:|a)*", "aaa"), "0,0");
    expect_equal(span("(?:|a)+", "aaa"), "0,0");
    expect_equal(span("(?:a|)*", "aaa"), "0,3");
} @test

// 14. A string literal made from a reused node had a capacity without memory, and the next character was written to nowhere. The node of
// "cd" is reused for the 1, which (?i) keeps out of "abcd", and then for "1234".
adjacent_literal_groups :: (t: *Test) {
    expect_equal(span("(?:ab)(?:cd)(?i)1234", "xabcd1234"), "1,9");
    expect_equal(span("(?:ab)(?:cd)efgh", "xabcdefgh"), "1,9");
    expect_equal(span("(?:abc)(?:defghijkl)mnop(?:qr)st", "abcdefghijklmnopqrst"), "0,20");
} @test

// 15. Merged counts were added up in 16 bits.
merged_counts :: (t: *Test) {
    pattern: [..] u8;
    pattern.allocator = temp;
    for 1..33 for c: "a{1000}" array_add(*pattern, c); // 33,000: over 16 bits
    expect_equal(span(cast(string) pattern, "aaa"), "-");
    pattern.count = 0;
    for 1..32 for c: "a{1000}" array_add(*pattern, c);
    for 1..800 array_add(*pattern, #char "a"); // 32,800, with literal text
    expect_equal(span(cast(string) pattern, "aaa"), "-");
} @test

// 16. An empty match had no position, and a group that took no part looked like an empty match at the start.
positions_of_nothing :: (t: *Test) {
    expect_equal(span("$", "abc"), "3,3");
    expect_equal(span("^abc", "abc"), "0,3");
    re, _ := compile_regex("(a)|(b)|()c");
    defer close(*re);
    groups, found := find_groups(*re, "xc");
    defer array_free(groups);
    require(found);
    expect_equal(groups[1].start, -1);
    expect_equal(groups[2].start, -1);
    expect_equal(groups[3].start, 1);
    expect_equal(groups[3].end, 1);
} @test

// 17. (?<name>...) is RE2's too by now, and look-around is named in the error.
group_syntax :: (t: *Test) {
    re, error := compile_regex("(?<first>a)(?P<second>b)(c)");
    defer close(*re);
    require_equal(error.kind, Uniform_Error_Kind.NONE);
    expect_equal(re.group_count, 3);
    expect_equal(group_index(*re, "first"), 1);
    expect_equal(group_index(*re, "second"), 2);
    expect_equal(re.names[3], "");
    for string.["(?=a)", "(?!a)", "(?<=a)", "(?<!a)"] {
        _, error = compile_regex(it);
        expect_equal(error.message, tprint("not supported: %", array_to_text(it)), it);
    }
    for string.["(?P<a b>x)", "(?<>x)", "(?<a", "(?P<", "(?", "(?P"] expect_equal(span(it, "x"), "E", it);
} @test

// ---- What mutations of the code got past ----

// Text that must be at the start is compared by itself, and the rest has to follow at once.
rest_after_a_prefix :: (t: *Test) {
    expect_equal(span("^ab+", "axb"), "-");
    expect_equal(span("^ab+", "abbx"), "0,3");
    expect_equal(span("^a(?:b|c)", "aac"), "-");
    expect_equal(span("(?i)^a[bc]", "Axc"), "-");
} @test

// A range that touches another becomes one with it, also at the very start and end of Unicode. If it doesn't, the two overlap, and a character in both
// is found in the wrong one. Two mutations of add_range got past everything else.
ranges_that_touch_at_the_ends :: (t: *Test) {
    FIRST :: "\x00";
    LAST :: "\xf4\x8f\xbf\xbf"; // U+10FFFF
    Case :: struct {
        class: string;
        first: bool; // whether U+0000 is in it
        last: bool; // and U+10FFFF
    }
    for Case.[
        .{ "[\\x{0}-\\x{5}\\x{1}-\\x{9}]", true, false },
        .{ "[\\x{1}-\\x{9}\\x{0}-\\x{5}]", true, false },
        .{ "[\\x{0}\\x{1}-\\x{9}]", true, false },
        .{ "[\\x{1}-\\x{9}\\x{0}]", true, false },
        .{ "[\\x{10fff0}-\\x{10ffff}\\x{10ff00}-\\x{10fffe}]", false, true },
        .{ "[\\x{10ff00}-\\x{10fffe}\\x{10fff0}-\\x{10ffff}]", false, true },
        .{ "[\\x{10ffff}\\x{10ff00}-\\x{10fffe}]", false, true },
        .{ "[\\x{10ff00}-\\x{10fffe}\\x{10ffff}]", false, true },
        .{ "[\\x{1}-\\x{10fffe}]", false, false },
        .{ "[\\x{1}-\\x{10fffe}\\x{0}\\x{10ffff}]", true, true },
    ] {
        expect_equal(span(it.class, FIRST), ifx it.first then "0,1" else "-", it.class);
        expect_equal(span(it.class, LAST), ifx it.last then "0,4" else "-", it.class);
        negated := tprint("[^%", slice(it.class, 1, it.class.count - 1));
        expect_equal(span(negated, FIRST), ifx it.first then "-" else "0,1", negated);
        expect_equal(span(negated, LAST), ifx it.last then "-" else "0,4", negated);
    }
} @test

// The order in which ways through a repetition are tried shows in groups that can be empty. The answers are RE2's.
groups_that_can_be_empty :: (t: *Test) {
    expect_equal(groups("\\A(?:((?:^)?)*)+?$", ""), "0,0 0,0");
    expect_equal(groups("(?:(?:((|(b|)))+?)?)+?$", "ba"), "2,2 2,2 2,2 x");
    expect_equal(groups("(?:((?:a|b(|a))*?|(?:((a))*)+))+$", "ab"), "0,2 0,2 2,2 x x");
    expect_equal(groups("^(((().)*?|(.)*(b|.)))*?\\z", "aab"), "0,3 1,3 1,3 0,1 0,0 1,2 2,3");
} @test

// Unclosed names say that it's the name.
unclosed_names :: (t: *Test) {
    for string.["(?<a", "(?P<a"] {
        _, error := compile_regex(it);
        expect_equal(error.message, tprint("bad name of a group: %", it));
    }
} @test

#scope_file

// The span of the match and of each group, as in data/cases.txt.
groups :: (pattern: string, text: string) -> string {
    re, error := compile_regex(pattern);
    defer close(*re);
    found, ok := find_groups(*re, text);
    defer array_free(found);
    if !ok return "-";
    pieces: [..] string;
    pieces.allocator = temp;
    for found array_add(*pieces, ifx it.start < 0 then "x" else tprint("%,%", it.start, it.end));
    return join(..pieces, " ",, temp);
}

// The part of a look-around that the error shows: "(?=", "(?!", "(?<=" or "(?<!".
array_to_text :: (pattern: string) -> string {
    result := pattern;
    result.count = ifx pattern[2] == #char "<" then 4 else 3;
    return result;
}
