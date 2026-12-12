// uniform: regular expressions in pure Jai, in time linear in the text. The engine is rluba's uniform, a partial port of RE2
// to Jai, kept in upstream/ with the changes MAINTAINING.md lists. This file is what programs use.
//
// ```jai
// date, error := compile_regex("(?P<year>\\d{4})-(\\d\\d)-(\\d\\d)");
// defer close(*date);
// assert(error.kind == .NONE);
// assert(matches(*date, "on 2026-12-11"));
// found, ok := find(*date, "on 2026-12-11");
// assert(ok && found.start == 3 && found.text == "2026-12-11");
// text := replace_all(*date, "2026-12-11, 2027-01-02", "$3/$2/${year}");
// defer free(text);
// assert(text == "11/12/2026, 02/01/2027");
// ```
//
// Memory: a [Uniform_Regex] comes from `context.allocator` when it's compiled, and [close] frees it. A search takes what it needs from
// the stack, or for a large pattern from `context.allocator`, and gives it back before it returns. Nothing stays in temporary storage but
// the message of an error. Each procedure returning a string or slice says where it comes from.
//
// The syntax is RE2's: README.md has a summary. No look-around and no backreferences. `\d`, `\w`, `\s` and `\b` are about ASCII
// only. A pattern from someone else is safe to compile, and one that's too large is refused: see [Uniform_Options].

#import "Basic";

#scope_module
Engine :: #import,file "upstream/module.jai";
#scope_export

UNIFORM_VERSION :: "0.1.0";

// This library's version, as text. Static.
uniform_version :: () -> string {
    return UNIFORM_VERSION;
} @UseResult

// What [compile_regex] can change. The first four can also be set in a pattern: `(?i)`, `(?m)`, `(?s)`, `(?U)`.
Uniform_Options :: struct {
    case_insensitive: bool; // Letters match in either case, by Unicode's simple case folding.
    multi_line: bool; // `^` and `$` also match at line breaks, not only at the start and end of the text.
    dot_all: bool; // `.` also matches a line break.
    swap_greed: bool; // `x*` takes as little as it can, and `x*?` as much.

    // How many instructions the pattern may compile to, at most 100,000. The time of a search grows with them, for each byte of text, so
    // lower it to bound the time that a pattern from someone else can take. A letter takes one, `\pL` about 1,500, and `x{100}` a hundred
    // times what `x` does.
    max_instructions := 100_000;

    // How much work compiling may be, in steps of at most about 5 ns. With fewer instructions allowed, the most is lower too: 10 million, and 400 for
    // each. For bounding the time that many patterns take together, with [Uniform_Regex].`compile_steps`.
    max_compile_steps := 50_000_000;
}

// What's wrong with a pattern, for callers who branch on it.
Uniform_Error_Kind :: enum u8 {
    NONE;
    SYNTAX; // Not a regular expression, or one that uses what this library doesn't have.
    TOO_LARGE; // Over a limit: 256 KiB, `max_instructions`, 1000 parentheses within each other, or the memory or work of compiling. README.md has them.
}

// Why [compile_regex] failed.
Uniform_Error :: struct {
    kind: Uniform_Error_Kind;
    position: int; // Where in the pattern, in bytes.
    message: string; // In temporary storage.
}

// One line in temporary storage: "no error", or "SYNTAX at 3: missing closing )".
error_text :: (error: Uniform_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("% at %: %", error.kind, error.position, error.message);
} @UseResult

// A compiled pattern, from [compile_regex]. Searching doesn't change it, so threads can share one. Until it's compiled it matches nothing.
Uniform_Regex :: struct {
    group_count: int; // Groups in parentheses, not counting group 0, the whole match.
    names: [] string; // Each group's name, or "", by its number: `names[0]` is "".
    instructions: int; // That it took to compile the pattern: what `max_instructions` limits. The program left for searching is mostly smaller. The most we've seen is 1.7 times as many.
    compile_steps: int; // The work that was: what `max_compile_steps` limits.
    compiled: Engine.Regexp;
}

// One match, or one group's part of it.
Uniform_Match :: struct {
    start := -1; // In bytes from the start of the text, or -1 for a group that took no part in the match.
    end := -1;
    text: string; // Borrowed from the searched text.
}

// Compiles `pattern`, which can come from anywhere: nothing is printed or logged, and the error says what's wrong. Free it with [close].
//
// ```jai
// re, error := compile_regex("a(b");
// defer close(*re);
// assert(error.kind == .SYNTAX && !matches(*re, "ab"));
// ```
compile_regex :: (pattern: string, options := Uniform_Options.{}) -> Uniform_Regex, Uniform_Error {
    flags := Engine.ParseFlags.LikePerl;
    if options.case_insensitive flags |= .FoldCase;
    if options.multi_line flags &= ~ .OneLine;
    if options.dot_all flags |= .DotNL;
    if options.swap_greed flags |= .NonGreedy;

    re: Uniform_Regex;
    compiled, ok, status := Engine.compile(pattern, flags, options.max_instructions, options.max_compile_steps);
    if !ok return re, make_error(pattern, status);

    re.compiled = compiled;
    re.group_count = compiled.num_capture_groups;
    re.names = compiled.names;
    re.instructions = compiled.instructions;
    re.compile_steps = compiled.steps;
    return re, .{};
} @Opens

// Frees a compiled pattern. Safe to call twice, and on one that failed to compile.
close :: (re: *Uniform_Regex) {
    if !re.compiled.prog return;
    Engine.uninit(*re.compiled);
    re.* = .{};
}

// Whether the pattern matches anywhere in `text`. The fastest question to ask.
//
// ```jai
// re, _ := compile_regex("^ERROR", .{ case_insensitive = true });
// defer close(*re);
// assert(matches(*re, "error: no such file") && !matches(*re, "no error"));
// ```
matches :: (re: *Uniform_Regex, text: string) -> bool {
    return re.compiled.prog != null && Engine.search(*re.compiled, text, 0, false, .[]);
} @UseResult

// Whether the pattern matches the whole of `text`.
matches_whole :: (re: *Uniform_Regex, text: string) -> bool {
    return re.compiled.prog != null && Engine.search(*re.compiled, text, 0, true, .[]);
} @UseResult

// The first match at or after `start`, in bytes. What's before `start` still counts for `^` and `\b`.
find :: (re: *Uniform_Regex, text: string, start := 0) -> Uniform_Match, found: bool {
    positions: [2] int;
    if !re.compiled.prog || !Engine.search(*re.compiled, text, start, false, positions) return .{}, false;
    return make_match(text, positions[0], positions[1]), true;
}

// The first match at or after `start`, with its groups: `groups[0]` is the whole match, and there are `group_count + 1`. The array
// is from `context.allocator`, and empty if there's no match.
//
// ```jai
// re, _ := compile_regex("(\\w+)=(\\w+)?");
// defer close(*re);
// groups, found := find_groups(*re, "a key= here");
// defer array_free(groups);
// assert(found && groups[0].text == "key=" && groups[1].start == 2 && groups[2].start == -1);
// ```
find_groups :: (re: *Uniform_Regex, text: string, start := 0) -> [] Uniform_Match, found: bool {
    if !re.compiled.prog return .[], false;
    groups := NewArray(re.group_count + 1, Uniform_Match);
    if fill_groups(re, text, start, groups) return groups, true;
    array_free(groups);
    return .[], false;
}

// The number of the group called `name`, or -1.
group_index :: (re: *Uniform_Regex, name: string) -> int {
    if name for re.names if it == name return it_index;
    return -1;
} @UseResult

// Iterates over the matches in `text`, each a [Uniform_Match], from left to right and not overlapping. An empty match right after
// another match is skipped, and so is one inside a character. Needs a plain import of this module, or `using`.
//
// ```jai
// re, _ := compile_regex("[0-9]+");
// defer close(*re);
// total := 0;
// for find_all(*re, "3 apples, 14 pears") total += it.end - it.start;
// assert(total == 3);
// ```
find_all :: (re: *Uniform_Regex, text: string) -> Uniform_Matches {
    return .{ re, text };
}

// What [find_all] returns. Use it with `for`.
Uniform_Matches :: struct {
    re: *Uniform_Regex;
    text: string;
}

for_expansion :: (all: Uniform_Matches, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "find_all: goes forward, by value";
    it: Uniform_Match;
    it_index := -1;
    while true {
        it = next_match(all.re, all.text, it);
        if it.start < 0 break;
        it_index += 1;
        // A copy, so that the body can change its own.
        #scope_bind(iterators)(it, it_index);
        #insert,scope(body_scope) body;
    }
}

// The match after `previous`, by the rules of [find_all], or one with a `start` of -1 when there are no more. Begin with
// `previous = .{}`. For groups too, call [find_groups] with the `start` of what this returns.
next_match :: (re: *Uniform_Regex, text: string, previous: Uniform_Match) -> Uniform_Match {
    pos := max(previous.end, 0);
    while pos <= text.count {
        match, found := find(re, text, pos);
        if !found break;
        inside_character := match.start > 0 && match.start < text.count && (text[match.start] & 0xC0) == 0x80;
        if match.start != match.end || (match.start != previous.end && !inside_character) return match;
        pos = match.start + 1;
    }
    return .{};
}

// `text` with the first match replaced, from `context.allocator`. In `replacement`, `$1` or `${1}` is what a group matched, `$name` or
// `${name}` what a named group did, and `$$` a dollar sign. `$0` is the whole match. A group that took no part, or isn't in the
// pattern, is "". A name goes on for as long as there are letters, digits and `_`, so write `${1}st`, not `$1st`.
//
// ```jai
// re, _ := compile_regex("(\\w+)@(\\w+)");
// defer close(*re);
// text := replace(*re, "ada@home, bob@work", "$2:$1");
// defer free(text);
// assert(text == "home:ada, bob@work");
// ```
replace :: (re: *Uniform_Regex, text: string, replacement: string) -> string {
    return replace_up_to(re, text, replacement, 1);
}

// `text` with every match replaced, as [replace] does. Matches are those of [find_all].
replace_all :: (re: *Uniform_Regex, text: string, replacement: string) -> string {
    return replace_up_to(re, text, replacement, -1);
}

// `text` with a backslash before everything that means something in a pattern, so that it matches itself. From `context.allocator`.
//
// ```jai
// escaped := escape_regex("1+1=2?");
// defer free(escaped);
// assert(escaped == "1\\+1=2\\?");
// ```
escape_regex :: (text: string) -> string {
    special :: "\\.+*?()|[]{}^$";
    extra := 0;
    for text if is_in(it, special) extra += 1;
    result := alloc_string(text.count + extra);
    at := 0;
    for text {
        if is_in(it, special) {
            result[at] = #char "\\";
            at += 1;
        }
        result[at] = it;
        at += 1;
    }
    return result;
}

#scope_file

is_in :: (c: u8, set: string) -> bool {
    for set if it == c return true;
    return false;
}

make_match :: (text: string, start: int, end: int) -> Uniform_Match {
    if start < 0 return .{};
    match: Uniform_Match;
    match.start = start;
    match.end = end;
    match.text.data = text.data + start;
    match.text.count = end - start;
    return match;
}

fill_groups :: (re: *Uniform_Regex, text: string, start: int, groups: [] Uniform_Match) -> bool {
    positions := NewArray(groups.count * 2, int, false);
    defer array_free(positions);
    if !Engine.search(*re.compiled, text, start, false, positions) return false;
    for *groups it.* = make_match(text, positions[it_index * 2], positions[it_index * 2 + 1]);
    return true;
}

replace_up_to :: (re: *Uniform_Regex, text: string, replacement: string, limit: int) -> string {
    has_groups := is_in(#char "$", replacement);
    groups: [] Uniform_Match;
    if has_groups groups = NewArray(re.group_count + 1, Uniform_Match);
    defer array_free(groups);

    result: [..] u8;
    copied := 0;
    count := 0;
    match: Uniform_Match;
    while limit < 0 || count < limit {
        match = next_match(re, text, match);
        if match.start < 0 break;
        count += 1;
        add_text(*result, part(text, copied, match.start));
        if has_groups {
            fill_groups(re, text, match.start, groups);
            expand(*result, re, replacement, groups);
        } else {
            add_text(*result, replacement);
        }
        copied = match.end;
    }
    add_text(*result, part(text, copied, text.count));

    out: string;
    out.data = result.data;
    out.count = result.count;
    return out;
}

part :: (text: string, start: int, end: int) -> string {
    result: string;
    result.data = text.data + start;
    result.count = end - start;
    return result;
}

add_text :: (out: *[..] u8, text: string) {
    if !text.count return;
    start := out.count;
    wanted := start + text.count;
    if wanted > out.allocated array_reserve(out, max(wanted, out.allocated * 2));
    out.count = wanted;
    memcpy(out.data + start, text.data, text.count);
}

expand :: (out: *[..] u8, re: *Uniform_Regex, replacement: string, groups: [] Uniform_Match) {
    i := 0;
    while i < replacement.count {
        rest := part(replacement, i + 1, replacement.count);
        name, used := "", 0;
        if replacement[i] == #char "$" {
            if rest && rest[0] == #char "$" {
                add_text(out, "$");
                i += 2;
                continue;
            }
            name, used = group_reference(rest);
        }
        if !used {
            add_text(out, part(replacement, i, i + 1));
            i += 1;
            continue;
        }
        index := group_of(re, name);
        if index >= 0 && index < groups.count add_text(out, groups[index].text);
        i += 1 + used;
    }
}

// The name or number after a `$`, with or without braces, and how many bytes it took: 0 if there isn't one.
group_reference :: (rest: string) -> name: string, used: int {
    if rest && rest[0] == #char "{" {
        for rest if it == #char "}" return part(rest, 1, it_index), it_index + 1;
        return "", 0;
    }
    count := 0;
    while count < rest.count {
        c := rest[count];
        is_word := (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "_";
        if !is_word break;
        count += 1;
    }
    return part(rest, 0, count), count;
}

// A group's number from its number or name in a replacement, or -1.
group_of :: (re: *Uniform_Regex, name: string) -> int {
    number := 0;
    for name {
        if it < #char "0" || it > #char "9" return group_index(re, name);
        if number < 1_000_000 number = number * 10 + (it - #char "0");
    }
    return ifx name.count then number else -1;
}

make_error :: (pattern: string, status: Engine.Status) -> Uniform_Error {
    error: Uniform_Error;
    error.kind = ifx status.code == .TooLarge || status.code == .TooMuchWork || status.code == .TooNested then Uniform_Error_Kind.TOO_LARGE else .SYNTAX;
    where := status.error_arg;
    if where.data error.position = where.data - pattern.data;

    if #complete status.code == {
        case .Success; #through;
        case .InternalError; error.message = "internal error";
        case .BadEscape; error.message = tprint("unknown escape %", where);
        case .BadCharClass; error.message = tprint("bad character class %", where);
        case .BadCharRange; error.message = tprint("bad range or unknown name of a class: %", where);
        case .MissingBracket; error.message = "missing closing ]";
        case .MissingParen; error.message = "missing closing )";
        case .UnexpectedParen; error.message = "unexpected )";
        case .TrailingBackslash; error.message = "a backslash at the end";
        case .RepeatArgument; error.message = tprint("nothing to repeat before %", where);
        case .RepeatSize; error.message = tprint("bad count, or more than 1000 repetitions: %", where);
        case .RepeatOp; error.message = tprint("one repetition after another: %", where);
        case .BadPerlOp; error.message = tprint("not supported: %", where);
        case .BadUTF8; error.message = "not UTF-8";
        case .BadNamedCapture; error.message = tprint("bad name of a group: %", where);
        case .TooLarge; error.message = "the pattern is too large";
        case .TooMuchWork; error.message = "the pattern takes too much work to compile";
        case .TooNested; error.message = "more than 1000 parentheses within each other";
    }
    return error;
}
