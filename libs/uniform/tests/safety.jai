// Patterns made to crash, hang or fill memory. A pattern can come from a file, so each must give a result or an error.
#import "Basic";
#import "Extensions/Testing";
#import "Random";
#import "String";
#import "uniform";

// The most memory a compile and its searches may hold at once, whatever the pattern.
LIMIT :: 100_000_000;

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
        .{ "", "a{0,3}", 16_666, "", true }, // merged into a{0,49998}
        .{ "", "a{0,3}", 5_000, "", false },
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
        .{ "", "(", 250_000, "", true }, // too deep before it's seen that they aren't closed
        .{ "", "(?:", 40_000, "a", true },
        .{ "", "|", 250_000, "", true },
        .{ "", "a*", 130_000, "", false },
        .{ "", "(?i)", 65_000, "", false },
        .{ "", "(?i)", 66_000, "", true }, // longer than a pattern may be, and nothing else
        .{ "", "[ab]", 65_000, "", false },
        .{ "", "x", 300_000, "", true }, // longer than a pattern may be
    ] {
        check_limits(join(it.before, repeated(it.piece, it.times), it.after,, temp), it.large);
        reset_temporary_storage();
    }
} @test

// Each level of parentheses is copied into the one around it, so memory was quadratic in the depth: (?:b 8,000 deep took 340 MB, and 50,000 deep
// over 4 GB, whatever max_instructions was.
nesting :: (t: *Test) {
    Shape :: struct {
        open: string;
        close: string;
    }
    for Shape.[
        .{ "(?:b", ")" },
        .{ "(?:", "b)" },
        .{ "(", ")" },
        .{ "(?:", ")*" },
        .{ "(?:a|", ")" },
        .{ "(?:", "|a)" },
        .{ "(?:a?", "b?)" },
        .{ "(?i:ab", ")" },
        .{ "(?:^", ")?" },
        .{ "(?P<n>", ")" },
        .{ "(?:[ab]", "[cd])+" },
    ] {
        nested :: (shape: Shape, depth: int) -> string {
            return join(repeated(shape.open, depth), "a", repeated(shape.close, depth),, temp);
        }
        check_limits(nested(it, 1000), false);
        check_limits(nested(it, 1001), true);
        check_limits(nested(it, 8000), true);
        check_limits(nested(it, 250_000 / (it.open.count + it.close.count)), true, 1000);
        reset_temporary_storage();
    }
    re, error := compile_regex(join(repeated("(a)", 1500), repeated("(?:", 1001), repeated(")", 1001),, temp));
    expect_equal(error_text(error), "TOO_LARGE at 7503: more than 1000 parentheses within each other"); // after those that are closed
    close(*re);
} @test

// Within the limit on nesting, a pattern as wide as can be at each level: the budget of memory is what stops it.
wide_nesting :: (t: *Test) {
    level := join("(?:", repeated("[ab]", 50),, temp);
    check_limits(join(repeated(level, 999), "a", repeated(")", 999),, temp), true);
    check_limits(join(repeated(level, 30), "a", repeated(")", 30),, temp), false);
} @test

// What took a time quadratic in the pattern: a{0,3} 16,666 times took 12 s, optimized.
quick_to_compile :: (t: *Test) {
    for string.["a{0,3}", "a?", "(?:a?b?)", "ab?|", "\\pL|", "(?:a{0,1000})", "[a-z]{0,9}"] {
        start := seconds_since_init();
        re, error := compile_regex(repeated(it, 100_000 / it.count));
        close(*re);
        seconds := seconds_since_init() - start;
        if !assert_that(seconds, less_than(10)) print("% repeated took % s\n", it, seconds); // under 1 s, not optimized
    }
} @test

// What max_instructions limits is what `instructions` says: with that many the pattern compiles, and with one less it doesn't. Also when hardly any are
// left in the end, as behind a class that nothing is in.
instructions_are_what_is_limited :: (t: *Test) {
    for string.["a", "(?P<n>a+)b|c?", "\\pL", "^[\\pL_][\\pL\\pN_]*$", "(?i)error", "[^a-z]{20}", "(?:a?b?){50}", "\\PL{3}[^\\x{0}-\\x{10ffff}]", "(?:\\b)*", "é|日本",
        "^[\\x{10000}-\\x{10001}\\x{10003}\\x{10005}]"] {
        re, error := compile_regex(it);
        expect_equal(error.kind, Uniform_Error_Kind.NONE, it);
        needed := re.instructions;
        close(*re);
        re, error = compile_regex(it, .{ max_instructions = needed });
        expect_equal(error_text(error), "no error", it);
        expect_equal(re.instructions, needed, it);
        close(*re);
        re, error = compile_regex(it, .{ max_instructions = needed - 1 });
        expect_equal(error.message, "the pattern is too large", it);
        close(*re);
    }
} @test

// The same for max_compile_steps and `compile_steps`, and how many steps each kind of work is. They were measured against the clock, at no more than about 5 ns for a step,
// so a change here needs that done again.
steps_are_counted_and_limited :: (t: *Test) {
    Case :: struct {
        pattern: string;
        steps: int;
    }
    NOTHING :: "[^\\x{0}-\\x{10ffff}]"; // so that no instructions are left
    for Case.[
        .{ "a", 724 },
        .{ repeated("(?i)", 5000), 125_633 }, // reading the pattern
        .{ repeated("a{0}", 5000), 1_455_708 }, // its tree
        .{ join("\\pL", NOTHING,, temp), 246_740 }, // a class, and making instructions
        .{ "\\pL", 326_136 }, // and what's left of them
        .{ "(?i)\\PL", 416_054 }, // a class made from another
        .{ join("(?:()?){999}", NOTHING,, temp), 286_060 }, // copies
        .{ "a{0,900}", 382_186 },
        .{ join(repeated("(?:bcdefgh", 900), repeated(")", 900),, temp), 6_876_513 }, // text that's copied at each level
        .{ join(repeated("(?:[ab][ab][ab][ab]", 900), "a", repeated(")", 900),, temp), 3_364_039 }, // and nodes that are
        .{ join("[", repeated("\\pL", 200), "]",, temp), 2_801_696 }, // ranges that are in the class already
    ] {
        name := slice(it.pattern, 0, min(it.pattern.count, 40));
        re, error := compile_regex(it.pattern);
        expect_equal(error.kind, Uniform_Error_Kind.NONE, name);
        steps := re.compile_steps;
        close(*re);
        expect_equal(steps, it.steps, name);
        re, error = compile_regex(it.pattern, .{ max_compile_steps = steps });
        expect_equal(error_text(error), "no error", name);
        close(*re);
        re, error = compile_regex(it.pattern, .{ max_compile_steps = steps - 1 });
        expect_equal(error.message, "the pattern takes too much work to compile", name);
        close(*re);
    }
} @test

// Adding a character to a class can move all that's in it, so a class of many characters apart from each other takes a time quadratic in them. That's counted too.
classes_of_many_ranges :: (t: *Test) {
    scattered :: (count: int) -> string {
        out: [..] u8;
        out.allocator = temp;
        array_add(*out, #char "[");
        for < i: 1..count {
            c := 0x100 + 3 * i;
            if c >= 0xD800 && c < 0xE000 continue;
            for tprint("\\x{%}", formatInt(c, base = 16)) array_add(*out, it);
        }
        array_add(*out, #char "]");
        return cast(string) out;
    }
    re, error := compile_regex(scattered(2000)); // as many as a list of common Chinese characters
    expect_equal(error_text(error), "no error");
    expect(matches(*re, "\xc4\x83") && !matches(*re, "\xc4\x84")); // U+0103 and U+0104
    expect(re.compile_steps > 600_000 && re.compile_steps < 1_500_000, tprint("% steps", re.compile_steps));
    few := re.compile_steps;
    close(*re);
    start := seconds_since_init();
    re, error = compile_regex(scattered(20_000));
    expect_equal(error_text(error), "no error");
    expect(re.compile_steps > 15 * few, tprint("% steps, and % for a tenth", re.compile_steps, few)); // more than linear
    close(*re);
    assert_that(seconds_since_init() - start, less_than(10));
    re, error = compile_regex(scattered(20_000), .{ max_compile_steps = 10_000_000 });
    expect_equal(error.message, "the pattern takes too much work to compile");
    close(*re);
} @test

// A compiled pattern keeps its program and little else: it kept 30 MB for a large one, and 64 KB for the smallest.
kept_memory :: (t: *Test) {
    // Made before the allocator below is in place, so that only what the library takes is counted.
    long := repeated("abcdefghij", 9000);
    memory: Limited;
    memory.under = context.allocator;
    push_allocator(Allocator.{ limited, *memory });
    small, _ := compile_regex("(?P<name>a+)b");
    expect(memory.live < 2000, tprint("% bytes", memory.live));
    expect(small.instructions > 4 && small.instructions < 20, tprint("% instructions", small.instructions));
    close(*small);
    expect_equal(memory.live, 0);
    large, error := compile_regex(long);
    expect_equal(error.kind, Uniform_Error_Kind.NONE);
    expect(large.instructions > 90_000 && large.instructions < 90_010, tprint("% instructions", large.instructions));
    program := large.compiled.prog.inst;
    expect_equal(size_of(type_of(program[0])), 8, "the size of an instruction");
    expect(memory.live < 1_000_000, tprint("% bytes, for % instructions and room for %", memory.live, program.count, program.allocated));
    close(*large);
    expect_equal(memory.live, 0);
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
        if !assert_that(seconds, less_than(20)) print("% took % s\n", it, seconds); // about 0.1 to 1 s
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

// In temporary storage.
repeated :: (piece: string, times: int) -> string {
    result := talloc_string(piece.count * times);
    for 0..times - 1 memcpy(result.data + it * piece.count, piece.data, piece.count);
    return result;
}

// Compiles and searches, and checks that it's refused or not, what it held, and that it gave everything back.
check_limits :: (pattern: string, large: bool, max_instructions := 100_000) {
    memory: Limited;
    memory.under = context.allocator;
    name := tprint("% bytes: %...", pattern.count, slice(pattern, 0, min(pattern.count, 24)));
    {
        push_allocator(Allocator.{ limited, *memory });
        re, error := compile_regex(pattern, .{ max_instructions = max_instructions });
        expect_equal(error.kind, ifx large then Uniform_Error_Kind.TOO_LARGE else .NONE, name);
        matches(*re, "aa");
        groups := find_groups(*re, "aa");
        array_free(groups);
        close(*re);
    }
    expect(memory.peak < LIMIT, tprint("% held % bytes", name, memory.peak));
    expect_equal(memory.live, 0, name);
}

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
