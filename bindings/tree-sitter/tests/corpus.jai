// Each bundled grammar against its own test corpus: upstream's test/corpus/*.txt files, copied into tests/corpus/ by
// tools/build_libs.jai, pair source text with the syntax tree tree-sitter's authors expect. Every case is parsed here and
// its S-expression compared, as `tree-sitter test` compares them.
#import "Basic";
#import "File";
#import "String";
#import "Extensions/Testing";
#import "tree-sitter";

json_corpus :: (t: *Test) {
    check_corpus(t, language(.JSON), "json", .["main.txt"], cases = 6);
} @test
c_corpus :: (t: *Test) {
    check_corpus(t, language(.C), "c", .["expressions.txt", "statements.txt", "declarations.txt"], cases = 60);
} @test
python_corpus :: (t: *Test) {
    check_corpus(t, language(.PYTHON), "python", .["expressions.txt", "statements.txt"], cases = 69);
} @test
bash_corpus :: (t: *Test) {
    check_corpus(t, language(.BASH), "bash", .["commands.txt", "statements.txt"], cases = 61);
} @test

// The corpus reader itself, on a file written here: two cases, the second with a `---` line in its source, which the
// longest divider rule keeps there, and a skipped one.
reads_corpus_format :: (t: *Test) {
    text := #string END
==========
First
==========

[1]

---

(document (array (number)))

==========
Second
:skip
==========
x
----------
(whatever)

==========
Third
==========
"---"
---
---------------

(document
  ; a comment line, ignored
  (string (string_content)))
END
    cases := read_corpus(text);
    defer array_free(cases);
    require_equal(cases.count, 3);
    expect_equal(cases[0].name, "First");
    expect_equal(cases[0].source, "\n[1]\n");
    expect_equal(cases[0].expected, "(document (array (number)))");
    expect(cases[1].skip);
    expect_equal(cases[2].source, "\"---\"\n---");
    expect_equal(cases[2].expected, "(document (string (string_content)))");
    expect(!cases[0].has_fields);
    expect_equal(strip_fields("(pair key: (string) value: (number))"), "(pair (string) (number))");
} @test

#scope_file

Corpus_Case :: struct {
    name: string;
    source: string;
    expected: string; // normalized
    has_fields: bool;
    skip: bool;
    expect_error: bool;
}

// `cases` is how many the files hold: counted by hand, so a reader that missed some would fail.
check_corpus :: (t: *Test, language: Ts_Language, grammar: string, files: [] string, cases: int) {
    parser, error := make_parser(language);
    defer close(*parser);
    require_equal(error.kind, Ts_Error_Kind.NONE);
    ran := 0;
    skipped := 0;
    for file: files {
        path := tprint("%corpus/%/%", #filepath, grammar, file);
        text, ok := read_entire_file(path);
        require(ok, tprint("cannot read %", path));
        defer free(text);
        file_cases := read_corpus(text);
        defer array_free(file_cases);
        expect(file_cases.count > 0, tprint("no cases in %", path));
        for c: file_cases {
            if c.skip {
                skipped += 1;
                continue;
            }
            tree, parse_error := parse(*parser, c.source);
            defer close(*tree);
            if !expect_equal(parse_error.kind, Ts_Error_Kind.NONE, tprint("%: %", file, c.name)) continue;
            ran += 1;
            if c.expect_error {
                expect(has_error(root_node(*tree)), tprint("%: % should have a syntax error", file, c.name));
                continue;
            }
            actual := to_sexp(*tree);
            defer free(actual);
            got := ifx c.has_fields then normalize(actual) else strip_fields(normalize(actual));
            expect_equal(got, c.expected, tprint("%/%: %", grammar, file, c.name));
        }
    }
    log(t, "% cases checked, % skipped as upstream marks them", ran, skipped);
    expect_equal(ran + skipped, cases, "cases read");
}

// The cases in a corpus file, as tree-sitter's CLI reads them (crates/cli/src/test.rs): a header of `===` lines around
// a name and `:attribute` lines, then the source, a divider of three or more `-` (the longest, and the last of equal
// ones), then the expected tree. Strings point into `text` or temporary storage.
read_corpus :: (text: string) -> [..] Corpus_Case {
    cases: [..] Corpus_Case;
    lines := split_inclusive(text);
    first_suffix := "";
    for lines {
        length, suffix := delimiter(it, #char "=");
        if length && suffix {
            first_suffix = suffix;
            break;
        }
    }

    current: Corpus_Case;
    have_current := false;
    body_start := 0;
    i := 0;
    while i < lines.count {
        header, next := read_header(lines, i, first_suffix);
        if !next {
            i += 1;
            continue;
        }
        if have_current array_add(*cases, finish_case(current, array_view(lines, body_start, i - body_start), first_suffix));
        current = header;
        have_current = true;
        body_start = next;
        i = next;
    }
    if have_current array_add(*cases, finish_case(current, array_view(lines, body_start, lines.count - body_start), first_suffix));
    return cases;
}

// A header starting at line `at`, and the line after it; 0 if there's none there.
read_header :: (lines: [] string, at: int, first_suffix: string) -> Corpus_Case, next: int {
    length, suffix := delimiter(lines[at], #char "=");
    if !length || suffix != first_suffix return .{}, 0;
    c: Corpus_Case;
    seen_marker := false;
    name: String_Builder;
    i := at + 1;
    while i < lines.count {
        closing, closing_suffix := delimiter(lines[i], #char "=");
        if closing && closing_suffix == first_suffix break;
        line := trim(lines[i]);
        if !line && !seen_marker return .{}, 0;
        marker := line;
        paren := find_index_from_left(line, "(");
        if paren >= 0 marker = slice(line, 0, paren);
        if marker == {
            case ":skip";
                seen_marker = true;
                c.skip = true;
            case ":error";
                seen_marker = true;
                c.expect_error = true;
            case ":cst";
                seen_marker = true;
                c.skip = true; // a concrete tree, which this test doesn't render
            case ":fail-fast"; seen_marker = true;
            case ":platform";
                seen_marker = true;
                c.skip = true; // none in the vendored files
            case ":language";
                seen_marker = true;
                c.skip = true; // none in the vendored files
            case;
                if !seen_marker append(*name, lines[i]);
        }
        i += 1;
    }
    if i >= lines.count return .{}, 0;
    if c.skip && c.expect_error c.expect_error = false;
    c.name = trim_right(builder_to_string(*name,, temp));
    return c, i + 1;
}

finish_case :: (header: Corpus_Case, body: [] string, first_suffix: string) -> Corpus_Case {
    c := header;
    divider := -1;
    best := 0;
    for body {
        length, suffix := delimiter(it, #char "-");
        if !length || suffix != first_suffix continue;
        if length + suffix.count >= best {
            best = length + suffix.count;
            divider = it_index;
        }
    }
    if divider < 0 {
        c.skip = true;
        return c;
    }
    source: String_Builder;
    for 0..divider - 1 append(*source, body[it]);
    c.source = builder_to_string(*source,, temp);
    if ends_with(c.source, "\n") c.source.count -= 1;
    if ends_with(c.source, "\r") c.source.count -= 1;
    expected: String_Builder;
    for divider + 1..body.count - 1 append(*expected, body[it]);
    c.expected = normalize(builder_to_string(*expected,, temp));
    c.has_fields = contains(c.expected, ": (");
    return c;
}

// The lines of `text`, each with its "\n".
split_inclusive :: (text: string) -> [] string {
    lines: [..] string;
    lines.allocator = temp;
    rest := text;
    while rest {
        end := find_index_from_left(rest, #char "\n");
        n := ifx end < 0 then rest.count else end + 1;
        array_add(*lines, slice(rest, 0, n));
        rest = slice(rest, n, rest.count - n);
    }
    return lines;
}

// How many `c` start the line, if three or more, and what follows them, less the line ending.
delimiter :: (line: string, c: u8) -> length: int, suffix: string {
    n := 0;
    while n < line.count && line[n] == c n += 1;
    if n < 3 return 0, "";
    suffix := slice(line, n, line.count - n);
    while suffix && (suffix[suffix.count - 1] == #char "\n" || suffix[suffix.count - 1] == #char "\r") suffix.count -= 1;
    return n, suffix;
}

// One line, single spaces, no space before `)`, and `;` comment lines dropped, as the CLI's normalize_sexp_output.
normalize :: (raw: string) -> string {
    out: [..] u8;
    out.allocator = temp;
    previous_space := false;
    for line: split(raw, "\n",, temp) {
        if begins_with(trim_left(line), ";") continue;
        for ch: cast([] u8) line {
            if ch == #char " " || ch == #char "\t" || ch == #char "\r" {
                if !previous_space && out.count {
                    array_add(*out, #char " ");
                    previous_space = true;
                }
            } else {
                if ch == #char ")" && previous_space out.count -= 1;
                array_add(*out, ch);
                previous_space = false;
            }
        }
        if out.count && !previous_space {
            array_add(*out, #char " ");
            previous_space = true;
        }
    }
    return trim_right(cast(string) out);
}

// Removes `name: ` before `(`, as the CLI's strip_sexp_fields, for corpora written without fields.
strip_fields :: (sexp: string) -> string {
    out: String_Builder;
    rest := sexp;
    while true {
        at := find_index_from_left(rest, ": (");
        if at < 0 break;
        space := find_index_from_right(slice(rest, 0, at), #char " ");
        word := ifx space >= 0 then slice(rest, space + 1, at - space - 1) else "";
        field := word.count > 0;
        for cast([] u8) word if !(is_alnum(it) || it == #char "_") field = false;
        if field {
            append(*out, slice(rest, 0, space + 1));
            append(*out, "(");
        } else {
            append(*out, slice(rest, 0, at + 3));
        }
        rest = slice(rest, at + 3, rest.count - at - 3);
    }
    append(*out, rest);
    return builder_to_string(*out,, temp);
}
