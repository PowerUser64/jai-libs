#import "Basic";
#import "Extensions/Testing";
#import "Thread";
#import "uniform";

// A plain import of this module takes no short name from the program.
#assert !#exists(Regexp);
#assert !#exists(ParseFlags);
#assert !#exists(Anchor);
#assert !#exists(compile);
#assert !#exists(Engine);

version_is_the_constant :: (t: *Test) {
    expect_equal(uniform_version(), UNIFORM_VERSION);
} @test

// ---- What grep needs --------------------------------------------------------------------------------------------

grep_a_line :: (t: *Test) {
    expect(does_match("err.r", "an error here"));
    expect(!does_match("err.r", "an Error here"));
    expect(does_match("err.r", "an ERROR here", .{ case_insensitive = true }));
    expect(does_match("straße|ÉTÉ", "l'été", .{ case_insensitive = true }));
    // ^ and $ are the start and end of the text given, whatever is in it.
    expect(does_match("^err", "error") && !does_match("^err", "an error"));
    expect(does_match("ror$", "error") && !does_match("ror$", "errors"));
    expect(!does_match("^b$", "a\nb\nc") && !does_match("a$", "a\n"));
    expect(does_match("^b$", "a\nb\nc", .{ multi_line = true }));
    expect(does_match("^$", "") && !does_match("^$", " "));
    expect(!does_match("a.b", "a\nb") && does_match("a.b", "a\nb", .{ dot_all = true }));
    expect(does_match("\xc3\xa9", "é\xff")); // a line that isn't UTF-8
    expect(does_match("a.*b", "a\x00b"));
} @test

// A bad pattern is an error with a place, nothing is logged, and what it gives can be used and closed.
bad_patterns :: (t: *Test) {
    logged := 0;
    context.logger_data = *logged;
    context.logger = (message: string, data: *void, info: Log_Info) {
        (cast(*int) data).* += 1;
    };
    Case :: struct {
        pattern: string;
        text: string;
    }
    for Case.[
        .{ "a(b", "SYNTAX at 0: missing closing )" },
        .{ "a)b", "SYNTAX at 0: unexpected )" },
        .{ "ab[c", "SYNTAX at 2: missing closing ]" },
        .{ "ab\\", "SYNTAX at 0: a backslash at the end" },
        .{ "ab\\q", "SYNTAX at 2: unknown escape \\q" },
        .{ "a(\\w)\\1", "SYNTAX at 5: unknown escape \\1" },
        .{ "*a", "SYNTAX at 0: nothing to repeat before *" },
        .{ "ab**", "SYNTAX at 2: one repetition after another: **" },
        .{ "ab{3,2}", "SYNTAX at 2: bad count, or more than 1000 repetitions: {3,2}" },
        .{ "x[b-a]", "SYNTAX at 2: bad range or unknown name of a class: b-a" },
        .{ "x(?=a)", "SYNTAX at 1: not supported: (?=" },
        .{ "x(?P<a-b>c)", "SYNTAX at 1: bad name of a group: (?P<a-b>" },
        .{ "x\xff", "SYNTAX at 0: not UTF-8" },
        .{ "\xc0\x80", "SYNTAX at 0: not UTF-8" }, // too many bytes for the character, as are the next two
        .{ "\xe0\x80\x80", "SYNTAX at 0: not UTF-8" },
        .{ "\xf0\x80\x80\x80", "SYNTAX at 0: not UTF-8" },
        .{ "(?:\\pL{100}){10}", "TOO_LARGE at 0: the pattern is too large" },
    ] {
        re, error := compile_regex(it.pattern);
        expect_equal(error_text(error), it.text, it.pattern);
        expect(!matches(*re, "a") && !matches_whole(*re, ""));
        _, found := find(*re, "a");
        groups, found_groups := find_groups(*re, "a");
        expect(!found && !found_groups && groups.count == 0);
        for find_all(*re, "aaa") expect(false);
        same := replace_all(*re, "aaa", "$1");
        expect_equal(same, "aaa");
        free(same);
        close(*re);
        close(*re);
    }
    expect_equal(logged, 0);
    expect_equal(error_text(.{}), "no error");
} @test

// ---- What sed needs ---------------------------------------------------------------------------------------------

positions_of_matches_and_groups :: (t: *Test) {
    re, _ := compile_regex("(?P<key>\\w+)=(\\d+)?");
    defer close(*re);
    text := "a=1, bc=, d=22";
    out: [..] string;
    out.allocator = temp;
    match: Uniform_Match;
    while true {
        match = next_match(*re, text, match);
        if match.start < 0 break;
        groups, found := find_groups(*re, text, match.start);
        expect(found && groups.count == 3 && groups[0].start == match.start && groups[0].end == match.end);
        array_add(*out, tprint("%-% % % %", match.start, match.end, groups[1].text, groups[2].start, groups[2].text));
        array_free(groups);
    }
    expect_equal(tprint("%", out), "[\"0-3 a 2 1\", \"5-8 bc -1 \", \"10-14 d 12 22\"]");
} @test

replacements :: (t: *Test) {
    Case :: struct {
        pattern: string;
        text: string;
        replacement: string;
        first: string;
        all: string;
    }
    for Case.[
        .{ "o", "foo", "0", "f0o", "f00" },
        .{ "x", "foo", "0", "foo", "foo" },
        .{ "(\\w+) (\\w+)", "ab cd ef gh", "$2 $1", "cd ab ef gh", "cd ab gh ef" },
        .{ "(\\w+) (\\w+)", "ab cd", "${2}_$1!", "cd_ab!", "cd_ab!" },
        .{ "(?P<first>\\w+) (?<last>\\w+)", "ab cd", "$last, ${first}", "cd, ab", "cd, ab" },
        .{ "\\d+", "cost 5 or 7", "$$$0", "cost $5 or 7", "cost $5 or $7" },
        .{ "(a)|(b)", "ab", "<$1$2>", "<a>b", "<a><b>" }, // a group that didn't match is ""
        .{ "(a)", "a", "[$2$nobody${nobody}$99999999999999999999]", "[]", "[]" },
        .{ "(a)", "a", "$1x ${1}x", " ax", " ax" }, // $1x is a group called 1x
        .{ "a", "a", "$ $- a$", "$ $- a$", "$ $- a$" }, // a $ with no name after it
        .{ "a", "a", "${a", "${a", "${a" },
        .{ "a", "aba", "", "ba", "b" },
        // Empty matches: one at every place but right after a match, and never inside a character.
        .{ "", "abc", "-", "-abc", "-a-b-c-" },
        .{ "", "é日", "-", "-é日", "-é-日-" },
        .{ "\\B", "é日", "-", "-é日", "-é-日-" },
        .{ "\\B", "aé", "-", "aé-", "aé-" },
        .{ "x*", "abxc", "-", "-abxc", "-a-b-c-" },
        .{ "a*", "baac", "<$0>", "<>baac", "<>b<aa>c<>" },
        .{ "$", "ab", "!", "ab!", "ab!" },
        .{ "^", "ab", "> ", "> ab", "> ab" },
        .{ "^a", "aaa", "b", "baa", "baa" }, // ^ is the start of the text, not of what's left of it
        .{ "\\b", "ab cd", "|", "|ab cd", "|ab| |cd|" },
        .{ "", "", "-", "-", "-" },
        .{ "", "\xff\xc3", "-", "-\xff\xc3", "-\xff-\xc3-" },
        .{ "", "\x80\x80", "-", "-\x80\x80", "-\x80\x80-" }, // the start isn't inside a character
        .{ "(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(a)(b)", "aaaaaaaaaaab", "$12 $123", "b ", "b " }, // a number of two digits, and one too many
    ] {
        re, error := compile_regex(it.pattern);
        expect_equal(error.kind, Uniform_Error_Kind.NONE, it.pattern);
        first := replace(*re, it.text, it.replacement);
        all := replace_all(*re, it.text, it.replacement);
        expect_equal(first, it.first, it.pattern);
        expect_equal(all, it.all, it.pattern);
        free(first);
        free(all);
        close(*re);
    }
} @test

// ---- The rest ---------------------------------------------------------------------------------------------------

iterating :: (t: *Test) {
    re, _ := compile_regex("[a-c]+|");
    defer close(*re);
    count := 0;
    for find_all(*re, "ab.c..") {
        expect_equal(it_index, count);
        count += 1;
        if it.start == 3 {
            expect_equal(it.text, "c");
            continue;
        }
        if it.start == 5 break;
    }
    expect_equal(count, 3); // ab, c, and the empty one at 5: those at 2 and 4 are right after a match
} @test

searching_from_a_place :: (t: *Test) {
    re, _ := compile_regex("\\bab");
    defer close(*re);
    match, found := find(*re, "ab cab ab", 1);
    expect(found && match.start == 7 && match.end == 9); // the ab at 4 has a c before it
    _, found = find(*re, "ab", 3);
    expect(!found);
    _, found = find(*re, "ab", -1);
    expect(!found);
    anchored, _ := compile_regex("^ab");
    defer close(*anchored);
    _, found = find(*anchored, "abab", 2);
    expect(!found);
    match, found = find(*anchored, "abab");
    expect(found && match.end == 2);
} @test

whole_text :: (t: *Test) {
    re, _ := compile_regex("a|ab|^abc(d|de)");
    defer close(*re);
    expect(matches_whole(*re, "a") && matches_whole(*re, "ab") && matches_whole(*re, "abcde"));
    expect(!matches_whole(*re, "abc") && !matches_whole(*re, "xab") && !matches_whole(*re, "a\n"));
    prefixed, _ := compile_regex("(?i)^ab(c|cd)");
    defer close(*prefixed);
    expect(matches_whole(*prefixed, "ABcd") && !matches_whole(*prefixed, "ABcde") && !matches_whole(*prefixed, "ab"));
    expect(matches(*prefixed, "aBcde") && !matches(*prefixed, "xabcd") && !matches(*prefixed, "a"));
} @test

options :: (t: *Test) {
    re, _ := compile_regex("a+", .{ swap_greed = true });
    defer close(*re);
    match, _ := find(*re, "aaa");
    expect_equal(match.end, 1);
    _, error := compile_regex("a{50}", .{ max_instructions = 40 });
    expect_equal(error.kind, Uniform_Error_Kind.TOO_LARGE);
    small, error2 := compile_regex("a{30}", .{ max_instructions = 40 });
    expect_equal(error2.kind, Uniform_Error_Kind.NONE);
    close(*small);
} @test

escaping :: (t: *Test) {
    text: [256] u8;
    for *text it.* = cast(u8) it_index;
    // Every ASCII character at once, and then each in turn after a letter.
    ascii: string;
    ascii.data = text.data;
    ascii.count = 128;
    pattern := escape_regex(ascii);
    expect(does_match(pattern, ascii) && !does_match(pattern, ""));
    free(pattern);
    for c: 0..127 {
        one := ascii;
        one.data += c;
        one.count = 1;
        pattern = escape_regex(one);
        for other: 0..127 {
            two := ascii;
            two.data += other;
            two.count = 1;
            expect_equal(does_match(pattern, two), c == other);
        }
        free(pattern);
    }
} @test

// The allocator of the compile frees it, and searching and replacing leave temporary storage alone.
memory :: (t: *Test) {
    Counts :: struct {
        live: int;
        made: int;
        under: Allocator;
    }
    counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
        counts := cast(*Counts) data;
        if mode == .ALLOCATE {
            counts.live += 1;
            counts.made += 1;
        }
        if mode == .RESIZE && !old_memory {
            counts.live += 1;
            counts.made += 1;
        }
        if mode == .FREE && old_memory counts.live -= 1;
        return counts.under.proc(mode, size, old_size, old_memory, counts.under.data);
    }
    counts: Counts;
    counts.under = context.allocator;
    mine: Allocator;
    mine.proc = counting;
    mine.data = *counts;

    mark := get_temporary_storage_mark();
    re: Uniform_Regex;
    large: Uniform_Regex;
    {
        push_allocator(mine);
        re, _ = compile_regex("(?P<a>\\w+)-(\\d)?");
        large, _ = compile_regex("(?:\\pL|\\pN){8}(x)?"); // too large for a search's buffer on the stack
    }
    expect(counts.live > 0);
    made := counts.made;
    {
        // Everything from here on is freed under this test's own allocator, which fails the test for what it doesn't know.
        expect(matches(*re, "ab-1"));
        for find_all(*re, "ab-1 cd-2") expect_equal(it.text.count, 4);
        free(replace_all(*re, "ab-1 cd-2", "$a"));
        groups := find_groups(*re, "ab-1");
        array_free(groups);
    }
    expect_equal(counts.made, made);
    {
        push_allocator(mine);
        for 1..20 expect(matches(*re, "ab-1"));
        expect_equal(counts.made, made); // nothing, for a small pattern
        expect(matches(*large, "ἀβγδεζηθικ"));
        expect(counts.made > made);
    }
    close(*re);
    close(*large);
    expect_equal(counts.live, 0);
    {
        push_allocator(mine);
        for string.["a(b", "[", "\\pL{1000}", "(?P<a"] compile_regex(it);
        expect_equal(counts.live, 0); // an error's message is all that's in temporary storage
    }
    set_temporary_storage_mark(mark);

    // Two allocations in a row in temporary storage are as far apart with all this between them as without.
    first := cast(*u8) talloc(8);
    second := cast(*u8) talloc(8);
    other, _ := compile_regex("(a|b)*?c{3,}[[:alpha:]]\\pL");
    for find_all(*other, "abcccde") expect(it.end > 0);
    free(replace_all(*other, "abcccde", "$1"));
    close(*other);
    expect_equal(cast(*u8) talloc(8) - second, second - first);
} @test

// Several patterns at once, one or more per thread, and one that all of them share.
threads :: (t: *Test) {
    Work :: struct {
        shared: *Uniform_Regex;
        number: int;
        wrong: int;
    }
    run_one :: (thread: *Thread) -> s64 {
        work := cast(*Work) thread.data;
        own, error := compile_regex(tprint("(?:x|y)(%)+", work.number));
        if error.kind != .NONE work.wrong += 1;
        for i: 0..2000 {
            text := tprint("% y%q %", i, work.number, i);
            replaced := replace_all(*own, text, "<$1>");
            if replaced != tprint("% <%>q %", i, work.number, i) work.wrong += 1;
            free(replaced);
            match, found := find(work.shared, text);
            if !found || match.text != tprint("y%q", work.number) work.wrong += 1;
            reset_temporary_storage();
        }
        close(*own);
        return 0;
    }
    shared, _ := compile_regex("y\\d+q");
    defer close(*shared);
    work: [4] Work;
    all: [4] Thread;
    for *all {
        work[it_index].shared = *shared;
        work[it_index].number = it_index + 1;
        thread_init(it, run_one);
        it.data = *work[it_index];
        thread_start(it);
    }
    for *all {
        thread_is_done(it, -1);
        thread_deinit(it);
    }
    for work expect_equal(it.wrong, 0);
} @test

#scope_file

does_match :: (pattern: string, text: string, options := Uniform_Options.{}) -> bool {
    re, error := compile_regex(pattern, options);
    defer close(*re);
    if error.kind != .NONE print("%\n", error_text(error));
    return matches(*re, text);
}
