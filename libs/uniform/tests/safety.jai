// Patterns made to crash, hang or fill memory. A pattern can come from a file, so each must give a result or an error.
#import "Basic";
#import "Extensions/Testing";
#import "Random";
#import "uniform";

// The most memory a compile and its searches may hold at once, whatever the pattern.
LIMIT :: 200_000_000;

// Patterns near a limit, and over it. `large` says whether it must be refused.
worst_patterns :: (t: *Test) {
    Case :: struct {
        before: string;
        piece: string;
        times: int;
        after: string;
        large: bool;
    }
    for Case.[
        .{ "", "abcdefghij", 9_000, "", false }, // 90,000 instructions: took over 30 GB
        .{ "(?:", "a", 99, "){1000}", false },
        .{ "", "abcdefghij", 11_000, "", true },
        .{ "", "a?", 8_000, "", false },
        .{ "", "a{1000}", 37_000, "", true }, // merged into one count of 37 million
        .{ "", "a{0,1000}", 29_000, "", true },
        .{ "", "a{1000}b{1000}", 18_000, "", true },
        .{ "", "[^\\s\\S]{1000}", 18_000, "", true }, // copies of what can't match take no instructions
        .{ "", "\\pL", 87_000, "", true }, // three bytes of pattern, hundreds of ranges
        .{ "[", "\\pL", 87_000, "]", true },
        .{ "(?i)[", "\\PL", 87_000, "]", true },
        .{ "", "()", 20_000, "", true }, // a group's positions, for every thread
        .{ "", "(a)", 2_000, "", true },
        .{ "", "(a)", 1_000, "", false },
        .{ "", "(", 250_000, "", true }, // not balanced: that's only seen at the end
        .{ "", "(?:", 40_000, "a", true },
        .{ "", "|", 250_000, "", true },
        .{ "", "[", 250_000, "", true },
        .{ "", "a*", 130_000, "", false },
        .{ "", "(?i)", 65_000, "", false },
        .{ "", "(?i)", 66_000, "", true }, // longer than a pattern may be, and nothing else
        .{ "", "[ab]", 65_000, "", false },
        .{ "", "x", 300_000, "", true }, // longer than a pattern may be
    ] {
        pattern: [..] u8;
        add :: (out: *[..] u8, text: string) {
            for text array_add(out, it);
        }
        add(*pattern, it.before);
        for i: 1..it.times add(*pattern, it.piece);
        add(*pattern, it.after);

        memory: Limited;
        memory.under = context.allocator;
        name := tprint("%(% times %)%", it.before, it.times, it.piece, it.after);
        {
            push_allocator(Allocator.{ limited, *memory });
            re, error := compile_regex(cast(string) pattern);
            expect_equal(error.kind != .NONE, it.large, name);
            matches(*re, "aa");
            groups := find_groups(*re, "aa");
            array_free(groups);
            close(*re);
        }
        expect(memory.peak < LIMIT, tprint("% held % bytes", name, memory.peak));
        expect_equal(memory.live, 0, name);
        array_free(pattern);
        reset_temporary_storage();
    }
} @test

// Balanced nesting, as deep as a pattern can hold: nothing here may recurse.
deep_nesting :: (t: *Test) {
    for string.["(?:", "("] {
        pattern: [..] u8;
        pattern.allocator = temp;
        depth := ifx it.count == 1 then 500 else 50_000;
        open := it;
        for 1..depth for c: open array_add(*pattern, c);
        array_add(*pattern, #char "a");
        for 1..depth {
            array_add(*pattern, #char ")");
            if it % 2 array_add(*pattern, #char "*");
        }
        re, error := compile_regex(cast(string) pattern);
        expect_equal(error_text(error), "no error");
        expect(matches(*re, "a"));
        close(*re);
    }
} @test

// Patterns that take a backtracking engine time exponential in the text. The text is long enough that even quadratic time would show.
linear_time :: (t: *Test) {
    text := alloc_string(200_000);
    defer free(text);
    for *text it.* = #char "a";
    for string.["(a*)*b", "(a+)+$b", "(a|a)*b", "(a|aa)+c", "(?:a?){20}a{20}b", "(.*)(.*)(.*)(.*)(.*)x", "a*a*a*a*a*a*b", "(?:(?:a*)*)*b"] {
        start := seconds_since_init();
        re, error := compile_regex(it);
        expect_equal(error_text(error), "no error");
        expect(!matches(*re, text), it);
        close(*re);
        seconds := seconds_since_init() - start;
        expect(seconds < 20, tprint("% took % s", it, seconds)); // about 0.1 to 1 s
    }
} @test

// Random patterns from pieces of syntax, with random bytes among them: nothing may crash, leak, or hold too much.
random_patterns :: (t: *Test) {
    PIECES :: string.["a", "b", "\\", "(", "(?:", "(?i)", "(?", "(?P<", "(?<n>", ")", "[", "[^", "[[:", ":]", "[:alpha:]", "]", "{", "}", "{2,", "{1000}", "{3}", "*", "+", "?", "|", "^", "$", ".",
        "-", ",", "\\p", "\\p{", "Greek}", "\\PN", "\\x", "\\x{", "1f", "10ffff", "\\Q", "\\E", "\\b", "\\B", "\\A", "\\z", "\\C", "\\d", "\\W", "\\1", "\\01", "0", "9", "é", "日", "😀", "\n", "\x00",
        "\xff", "\xc3", "\xe2\x82", "\xf0\x9f", "\xed\xa0\x80", "<", ">", "=", "!", ":", "P", "U", "s", "m", "i"];
    TEXT :: "ab\nAé日😀\xff\xc3 a1-aab[]{}2";
    random_seed(20261211);
    memory: Limited;
    memory.under = context.allocator;
    push_allocator(Allocator.{ limited, *memory });
    good := 0;
    for round: 1..6000 {
        pattern: [..] u8;
        for 1..1 + cast(int) (random_get() % 24) {
            for c: PIECES[cast(int) (random_get() % PIECES.count)] array_add(*pattern, c);
        }
        re, error := compile_regex(cast(string) pattern);
        if error.kind == .NONE {
            good += 1;
            groups, found := find_groups(*re, TEXT);
            expect_equal(matches(*re, TEXT), found, cast(string) pattern);
            for groups expect(it.start == -1 || (it.start >= groups[0].start && it.start <= it.end && it.end <= groups[0].end), cast(string) pattern);
            array_free(groups);
            count := 0;
            for find_all(*re, TEXT) count += 1;
            expect(count <= TEXT.count + 1);
            free(replace_all(*re, TEXT, "<$1$n>"));
        } else {
            expect(error.position >= 0 && error.position <= pattern.count && error.message.count > 0, cast(string) pattern);
        }
        close(*re);
        array_free(pattern);
        if memory.live || memory.peak > LIMIT {
            expect(false, tprint("% bytes left, % at once", memory.live, memory.peak));
            return;
        }
        reset_temporary_storage();
    }
    expect(good > 500, tprint("% of 6000 compiled", good));
} @test

#scope_file

// Counts the bytes held, and has none left over a limit, so that a pattern that gets past the limits fails the test rather than
// filling the machine's memory.
Limited :: struct {
    live: int;
    peak: int;
    under: Allocator;
}

limited :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    HEADER :: 16;
    memory := cast(*Limited) data;
    if mode == {
        case .ALLOCATE; #through;
        case .RESIZE;
            old := ifx old_memory then (cast(*s64) (old_memory - HEADER)).* else 0;
            memory.live += size - old;
            memory.peak = max(memory.peak, memory.live);
            assert(memory.live < 2 * LIMIT, "a pattern took over % bytes", 2 * LIMIT);
            block := cast(*u8) memory.under.proc(.ALLOCATE, size + HEADER, 0, null, memory.under.data);
            (cast(*s64) block).* = size;
            if old_memory {
                memcpy(block + HEADER, old_memory, min(old, size));
                memory.under.proc(.FREE, 0, old + HEADER, old_memory - HEADER, memory.under.data);
            }
            return block + HEADER;
        case .FREE;
            if !old_memory return null;
            old := (cast(*s64) (old_memory - HEADER)).*;
            memory.live -= old;
            memory.under.proc(.FREE, 0, old + HEADER, old_memory - HEADER, memory.under.data);
            return null;
    }
    return memory.under.proc(mode, size, old_size, old_memory, memory.under.data);
}
