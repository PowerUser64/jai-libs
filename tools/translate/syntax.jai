// The text as tokens, with the byte range of each, and the bracket each bracket matches.

#scope_module

Kind :: enum u8 { WORD; DIRECTIVE; STRING; NUMBER; NOTE; PUNCTUATION; }

Token :: struct {
    kind: Kind;
    text: string;       // as written. A directive with its `#`, a note with its `@`, a string with its quotes
    start, end: int;    // byte offsets
    line: int;          // from 1
    column: int;        // in bytes, from 1, as in the compiler's nodes
}

Syntax :: struct {
    text: string;
    tokens: [..] Token;
    match: [..] int;    // for an opening bracket, its closing one, and the other way round. -1 for anything else
}

free_syntax :: (s: *Syntax) {
    array_free(s.tokens);
    array_free(s.match);
}

// Reads the text by the rules of Jacket's own lexer (crates/jaic-syntax/src/lexer). Its library has a `Jai_Lexer` too, but in 0.45.0 that one
// takes `\e` and `\%` in a string for errors, ends a note such as `@default('a b')` at the space, and has no names with letters outside ASCII. For the files it can read, the tests
// compare the two.
read_syntax :: (s: *Syntax, text: string) -> ok: bool, message: string {
    s.text = text;
    line := 1;
    line_start := 0;
    i := 0;
    n := text.count;

    add :: (kind: Kind, start: int, end: int) #expand {
        array_add(*s.tokens, .{kind, slice(text, start, end - start), start, end, line, start - line_start + 1});
    }
    // For what can hold line ends.
    count_lines :: (from: int, to: int) #expand {
        for at: from..to-1 if text[at] == #char "\n" { `line += 1; `line_start = at + 1; }
    }

    if begins_with(text, "\xEF\xBB\xBF") i = 3;   // a byte order mark
    if begins_with(slice(text, i, n - i), "#!") while i < n && text[i] != #char "\n" i += 1;

    while i < n {
        c := text[i];
        start := i;
        if c == #char "\n" { i += 1; line += 1; line_start = i; continue; }
        if c == 0xC2 && i + 1 < n && text[i + 1] == 0xA0 { i += 2; continue; }   // a no-break space
        if c <= 32 { i += 1; continue; }

        if c == #char "/" && i + 1 < n && text[i + 1] == #char "/" {
            while i < n && text[i] != #char "\n" i += 1;
            continue;
        }
        if c == #char "/" && i + 1 < n && text[i + 1] == #char "*" {
            i = skip_comment(text, i);
            if i < 0 return false, tprint("the comment from line % isn't closed", line);
            count_lines(start, i);
            continue;
        }
        if c == #char "\"" {
            i = skip_string(text, i);
            if i < 0 return false, tprint("the string from line % isn't closed", line);
            add(.STRING, start, i);
            count_lines(start, i);
            continue;
        }
        if c == #char "@" {
            // Up to a blank, except that parentheses hold anything on the line.
            i += 1;
            depth := 0;
            while i < n && text[i] != #char "\n" && (depth || text[i] > 32) {
                if text[i] == #char "(" depth += 1;
                else if text[i] == #char ")" && depth depth -= 1;
                else if text[i] == #char "\"" && depth { i = skip_string(text, i); if i < 0 break; continue; }
                i += 1;
            }
            if i < 0 || depth return false, tprint("the note on line % isn't closed", line);
            add(.NOTE, start, i);
            continue;
        }
        if c == #char "#" && i + 1 < n && is_word_start(text[i + 1]) {
            i = skip_word(text, i + 1);
            if slice(text, start, i - start) != "#string" { add(.DIRECTIVE, start, i); continue; }
            i = skip_here_string(text, i);
            if i < 0 return false, tprint("the here-string from line % isn't closed", line);
            add(.STRING, start, i);
            count_lines(start, i);
            continue;
        }
        if is_word_start(c) || c == #char "`" && i + 1 < n && is_word_start(text[i + 1]) {
            i = skip_word(text, i + 1);
            add(.WORD, start, i);
            continue;
        }
        if is_digit(c) || c == #char "." && i + 1 < n && is_digit(text[i + 1]) && !(i > 0 && text[i - 1] == #char ".") {
            i += 1;
            based := c == #char "0" && i < n && (text[i] == #char "x" || text[i] == #char "b" || text[i] == #char "h");
            while i < n {
                if is_word_start(text[i]) || is_digit(text[i]) i += 1;
                // `1.5`, but `1..5` is a range and `1.x` a member.
                else if text[i] == #char "." && i + 1 < n && is_digit(text[i + 1]) i += 1;
                // `1.0e-5`, but `0x1e-5` is a subtraction.
                else if (text[i] == #char "-" || text[i] == #char "+") && !based && (text[i - 1] == #char "e" || text[i - 1] == #char "E") && i + 1 < n && is_digit(text[i + 1]) i += 1;
                else break;
            }
            add(.NUMBER, start, i);
            continue;
        }
        length := 1;
        for PUNCTUATION if i + it.count <= n && slice(text, i, it.count) == it { length = it.count; break; }
        i += length;
        add(.PUNCTUATION, start, i);
    }

    open: [..] int;
    defer array_free(open);
    array_resize(*s.match, s.tokens.count);
    for * s.match it.* = -1;
    for s.tokens {
        if it.kind != .PUNCTUATION continue;
        if opens(it.text) { array_add(*open, it_index); continue; }
        if !closes(it.text) continue;
        if !open.count return false, tprint("line % closes a bracket that isn't open", it.line);
        from := pop(*open);
        if closer_of(s.tokens[from].text) != it.text[0] return false, tprint("the bracket from line % is closed by another kind on line %", s.tokens[from].line, it.line);
        s.match[from] = it_index;
        s.match[it_index] = from;
    }
    if open.count return false, tprint("the bracket from line % isn't closed", s.tokens[open[open.count - 1]].line);
    return true, "";
}

// The marks of more than one character, the longest first.
PUNCTUATION :: string.["<<<=", ">>>=", "<<<", ">>>", "<<=", ">>=", "---", "&&=", "||=", "::", ":=", "->", "=>", "==", "!=", "<=", ">=", "..", ".{", ".[", ".*", ",,",
    "&&", "||", "<<", ">>", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "$$", "--"];

// Each gives the offset just after what starts at `at`, or -1 if it doesn't end.

skip_word :: (text: string, at: int) -> int {
    i := at;
    while i < text.count && (is_word_start(text[i]) || is_digit(text[i])) i += 1;
    return i;
}

skip_string :: (text: string, at: int) -> int {
    i := at + 1;
    while i < text.count {
        if text[i] == #char "\\" { i += 2; continue; }
        if text[i] == #char "\"" return i + 1;
        i += 1;
    }
    return -1;
}

// Comments nest.
skip_comment :: (text: string, at: int) -> int {
    depth := 0;
    i := at;
    while i + 1 < text.count {
        if text[i] == #char "/" && text[i + 1] == #char "*" { depth += 1; i += 2; }
        else if text[i] == #char "*" && text[i + 1] == #char "/" { depth -= 1; i += 2; if !depth return i; }
        else i += 1;
    }
    return -1;
}

// From just after `#string`: flags, a name, the rest of its line, then lines up to one that starts with the name. The flags and the name may stand on
// later lines, with comments between.
skip_here_string :: (text: string, at: int) -> int {
    i := at;
    n := text.count;
    while i < n {
        if text[i] <= 32 i += 1;
        else if text[i] == #char "/" && i + 1 < n && text[i + 1] == #char "/" { while i < n && text[i] != #char "\n" i += 1; }
        else if text[i] == #char "/" && i + 1 < n && text[i + 1] == #char "*" { i = skip_comment(text, i); if i < 0 return -1; }
        else if text[i] == #char "," {
            i += 1;
            while i < n && text[i] == #char " " i += 1;
            if i < n && text[i] == #char "\\" i += 2; else i = skip_word(text, i);
        }
        else break;
    }
    name_at := i;
    i = skip_word(text, i);
    name := slice(text, name_at, i - name_at);
    if !name return -1;
    while i < n && text[i] != #char "\n" i += 1;
    while i < n {
        i += 1;   // the line end
        while i < n && (text[i] == #char " " || text[i] == #char "\t") i += 1;
        if i + name.count <= n && slice(text, i, name.count) == name && skip_word(text, i) == i + name.count return i + name.count;
        while i < n && text[i] != #char "\n" i += 1;
    }
    return -1;
}

is_digit :: (c: u8) -> bool { return c >= #char "0" && c <= #char "9"; }
is_word_start :: (c: u8) -> bool { return (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || c == #char "_" || c >= 0x80; }

opens :: (s: string) -> bool { return s == "(" || s == "[" || s == "{" || s == ".{" || s == ".["; }
closes :: (s: string) -> bool { return s == ")" || s == "]" || s == "}"; }

closer_of :: (s: string) -> u8 {
    if s == "(" return #char ")";
    if s == "[" || s == ".[" return #char "]";
    return #char "}";
}

// Is token `i` the punctuation, word or directive `text`? False past either end.
is :: (s: *Syntax, i: int, text: string) -> bool {
    if i < 0 || i >= s.tokens.count return false;
    t := *s.tokens[i];
    return t.kind != .STRING && t.kind != .NUMBER && t.text == text;
}

kind_of :: (s: *Syntax, i: int) -> Kind {
    if i < 0 || i >= s.tokens.count return .PUNCTUATION;
    return s.tokens[i].kind;
}

// The first token from `from` up to `to` that is one of `stops`, outside any brackets opened on the way; `to` if there is none.
// A closing bracket that nothing on the way opened ends the search too.
find_outside_brackets :: (s: *Syntax, from: int, to: int, stops: ..string) -> int {
    i := from;
    while i < to {
        t := *s.tokens[i];
        if t.kind == .PUNCTUATION || t.kind == .DIRECTIVE {
            for stops if it == t.text && !(it == "," && is_cast_flag(s, i)) return i;   // not the one in `cast,no_check(T) x`
            if closes(t.text) return i;
            if opens(t.text) { i = s.match[i] + 1; continue; }
        }
        i += 1;
    }
    return to;
}

count_commas :: (s: *Syntax, from: int, to: int) -> int {
    commas := 0;
    i := from;
    while i < to {
        i = find_outside_brackets(s, i, to, ",");
        if i < to && is(s, i, ",") commas += 1;
        i += 1;
    }
    return commas;
}

// The leading blanks of the line that holds byte `at`, and whether nothing else comes before `at` on it.
line_indent :: (text: string, at: int) -> indent: string, first_on_line: bool {
    start := at;
    while start > 0 && text[start - 1] != #char "\n" start -= 1;
    end := start;
    while end < text.count && (text[end] == #char " " || text[end] == #char "\t") end += 1;
    return slice(text, start, min(end, at) - start), end >= at;
}

#scope_export

// The paths in the text's `#load`s, as written.
loaded_files :: (text: string) -> [] string {
    paths: [..] string;
    s: Syntax;
    defer free_syntax(*s);
    if !read_syntax(*s, text) return paths;
    for s.tokens {
        if !is(*s, it_index, "#load") || kind_of(*s, it_index + 1) != .STRING continue;
        quoted := s.tokens[it_index + 1].text;
        array_add(*paths, copy_string(slice(quoted, 1, quoted.count - 2)));
    }
    return paths;
}

// Does the text build other programs as it compiles? `#run,stallable` is what such a #run needs.
is_metaprogram :: (text: string) -> bool {
    s: Syntax;
    defer free_syntax(*s);
    if !read_syntax(*s, text) return false;
    for s.tokens {
        if is(*s, it_index, "compile_time_command_line") return true;
        if is(*s, it_index, "#run") && is(*s, it_index + 1, ",") && is(*s, it_index + 2, "stallable") return true;
    }
    return false;
}

// Outside all brackets, and not in a string: a file that writes programs isn't one for that.
declares_main :: (text: string) -> bool {
    s: Syntax;
    defer free_syntax(*s);
    if !read_syntax(*s, text) return false;
    i := 0;
    while i < s.tokens.count {
        if is(*s, i, "main") && is(*s, i + 1, "::") return true;
        i = ifx s.match[i] > i then s.match[i] + 1 else i + 1;
    }
    return false;
}

// The modules the text imports by name, as written: not `#import,dir` or `#import,file`.
imported_modules :: (text: string) -> [] string {
    names: [..] string;
    s: Syntax;
    defer free_syntax(*s);
    if !read_syntax(*s, text) return names;
    for s.tokens {
        if !is(*s, it_index, "#import") || kind_of(*s, it_index + 1) != .STRING continue;
        quoted := s.tokens[it_index + 1].text;
        array_add(*names, copy_string(slice(quoted, 1, quoted.count - 2)));
    }
    return names;
}

Range :: struct { x, y: int; }

// The byte range of each token, for the tests.
token_ranges :: (text: string) -> [] Range, ok: bool, message: string {
    ranges: [..] Range;
    s: Syntax;
    defer free_syntax(*s);
    ok, message := read_syntax(*s, text);
    for s.tokens array_add(*ranges, .{it.start, it.end});
    return ranges, ok, message;
}
