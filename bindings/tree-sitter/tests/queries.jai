// Queries: captures known from the source, predicates, and every kind of error with its offset.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "tree-sitter";

C_SOURCE :: #string END
#define LIMIT 10
static int MAX_SIZE = 3;
int square(int x) { return x * x; }
int cube(int x) { int y = square(x); y = y; return y * x; }
int main(void) { return cube(LIMIT) + square(2); }
END

captures_known_values :: (t: *Test) {
    tree := parse(language(.C), C_SOURCE);
    defer close(*tree);
    query, error := compile_query(language(.C), "(function_definition declarator: (function_declarator declarator: (identifier) @name))");
    defer close(*query);
    require_equal(error.kind, Ts_Error_Kind.NONE);
    names := collect(*query, *tree);
    expect_equal(names, "name=square 2:4 | name=cube 3:4 | name=main 4:4");

    // Calls, in source order, with two captures per match.
    calls, call_error := compile_query(language(.C), "(call_expression function: (identifier) @function arguments: (argument_list . (_) @first))");
    defer close(*calls);
    require_equal(call_error.kind, Ts_Error_Kind.NONE);
    lines: [..] string;
    defer array_free(lines);
    for match: matches(*calls, root_node(*tree)) {
        function := capture(match, "function");
        expect(!is_null(function));
        expect(is_null(capture(match, "nope")));
        first := capture(match, "first");
        array_add(*lines, tprint("%(%)", text(function), text(first)));
        expect_equal(match.pattern, 0);
        expect_equal(match.captures.count, 2);
    }
    expect_equal(join(..lines, " ",, temp), "square(x) cube(LIMIT) square(2)");
    expect_equal(calls.error.kind, Ts_Error_Kind.NONE);

    // Two patterns: matches say which one.
    both, both_error := compile_query(language(.C), "(number_literal) @number (preproc_def name: (identifier) @macro)");
    defer close(*both);
    require_equal(both_error.kind, Ts_Error_Kind.NONE);
    expect_equal(both.pattern_count, 2);
    per_pattern: [2] int;
    for matches(*both, root_node(*tree)) per_pattern[it.pattern] += 1;
    expect_equal(per_pattern[0], 2); // 3 and 2: the 10 of the #define is a preproc_arg
    expect_equal(per_pattern[1], 1);
} @test

predicates_filter :: (t: *Test) {
    tree := parse(language(.C), C_SOURCE);
    defer close(*tree);
    root := root_node(*tree);

    // 19 identifiers: LIMIT; MAX_SIZE; square x x x; cube x y square x y y y x; main cube LIMIT square.
    expect_equal(count_captures(language(.C), root, "(identifier) @id"), 19);
    // #eq? with a string: every x, three on each of lines 2 and 3.
    expect_equal(count_captures(language(.C), root, "((identifier) @id (#eq? @id \"x\"))"), 6);
    expect_equal(count_captures(language(.C), root, "((identifier) @id (#not-eq? @id \"x\"))"), 13);
    // #eq? between two captures: `y = y`.
    expect_equal(count_captures(language(.C), root, "(assignment_expression left: (identifier) @a right: (identifier) @b (#eq? @a @b))"), 2);
    expect_equal(count_captures(language(.C), root, "(assignment_expression left: (identifier) @a right: (identifier) @b (#not-eq? @a @b))"), 0);
    // #match?: names in capitals. LIMIT twice and MAX_SIZE.
    expect_equal(count_captures(language(.C), root, "((identifier) @c (#match? @c \"^[A-Z][A-Z_]+$\"))"), 3);
    expect_equal(count_captures(language(.C), root, "((identifier) @c (#match? @c \"IZ\"))"), 1); // a search, not anchored
    expect_equal(count_captures(language(.C), root, "((identifier) @c (#not-match? @c \"^[a-z]\"))"), 3);
    // #any-of?: square three times and cube twice; and the rest of the 19 less six x and four y.
    expect_equal(count_captures(language(.C), root, "((identifier) @f (#any-of? @f \"square\" \"cube\"))"), 5);
    expect_equal(count_captures(language(.C), root, "((identifier) @f (#not-any-of? @f \"square\" \"cube\" \"x\" \"y\"))"), 4);
    // Directives filter nothing: the eight int and void.
    expect_equal(count_captures(language(.C), root, "((primitive_type) @t (#set! kind \"type\"))"), 8);
} @test

// A quantified capture holds several nodes: #eq? needs all of them to pass, #any-eq? one. In Bash a command's words
// are adjacent siblings, so `(word)+` captures all of them in one match.
quantified_predicates :: (t: *Test) {
    tree := parse(language(.BASH), "f a b\ng a a\nh c\n");
    defer close(*tree);
    root := root_node(*tree);
    PATTERN :: "(command name: (command_name) @f argument: (word)+ @arg %)";
    everything := compile_query(language(.BASH), tprint(PATTERN, ""));
    defer close(*everything);
    expect_equal(functions(*everything, root), "f g h");
    all_a := compile_query(language(.BASH), tprint(PATTERN, "(#eq? @arg \"a\")"));
    defer close(*all_a);
    expect_equal(functions(*all_a, root), "g");
    any_b := compile_query(language(.BASH), tprint(PATTERN, "(#any-eq? @arg \"b\")"));
    defer close(*any_b);
    expect_equal(functions(*any_b, root), "f");
    any_not_a := compile_query(language(.BASH), tprint(PATTERN, "(#any-not-eq? @arg \"a\")"));
    defer close(*any_not_a);
    expect_equal(functions(*any_not_a, root), "f h");
    any_match := compile_query(language(.BASH), tprint(PATTERN, "(#any-match? @arg \"^[bc]$\")"));
    defer close(*any_match);
    expect_equal(functions(*any_match, root), "f h");
} @test

// Regular expressions are libs/uniform's, whose own tests are there. These are what a query depends on.
regular_expressions :: (t: *Test) {
    tree := parse(language(.PYTHON), "MAX_1 = été = Été = x٣ = aB = ''\n");
    defer close(*tree);
    root := root_node(*tree);
    count :: (root: Ts_Node, predicate: string) -> int {
        return count_captures(language(.PYTHON), root, tprint("((identifier) @i (%))", predicate));
    }
    expect_equal(count(root, "#match? @i \"\""), 5); // matches anything
    expect_equal(count(root, "#match? @i \"^[A-Z][A-Z\\\\d_]*$\""), 1); // MAX_1
    expect_equal(count(root, "#not-match? @i \"^[A-Z][A-Z\\\\d_]*$\""), 4);
    expect_equal(count(root, "#match? @i \"^(?:max_1|ab)$\""), 0);
    expect_equal(count(root, "#match? @i \"^(?i)(?:max_1|ab)$\""), 2);
    expect_equal(count(root, "#match? @i \"^\\\\w+$\""), 2); // \w and \d are ASCII: MAX_1 and aB
    expect_equal(count(root, "#match? @i \"^[\\\\pL_]+$\""), 3); // été, Été, aB
    expect_equal(count(root, "#match? @i \"^\\\\p{Lu}\""), 2); // MAX_1, Été
    expect_equal(count(root, "#match? @i \"\\\\p{Nd}$\""), 2); // MAX_1, x٣

    // A bad one and one too large say so, with the place.
    _, error := compile_query(language(.JSON), "((number) @n (#match? @n \"a(?=b)\"))");
    expect_equal(error.kind, Ts_Error_Kind.QUERY_PREDICATE);
    expect(contains(error.message, "#match? has a bad regular expression \"a(?=b)\": not supported: (?= (at 1 in it)"), error.message);
    _, error = compile_query(language(.JSON), "((number) @n (#not-match? @n \"(?:\\\\pL{999}){1}\"))");
    expect_equal(error.kind, Ts_Error_Kind.QUERY_PREDICATE);
    expect(contains(error.message, "the pattern is too large"), error.message);
} @test

// A query from someone else: each expression and all together are limited, and both limits can be raised. At first a 124 KB query of these filled 4 GB.
regular_expression_limits :: (t: *Test) {
    regexes :: (expression: string, times: int) -> string {
        pattern := tprint("((number) @n (#match? @n \"%\"))\n", expression);
        pieces := NewArray(times, string,, temp);
        for *pieces it.* = pattern;
        return join(..pieces,, temp);
    }
    ok :: (source: string, kind: Ts_Error_Kind, text: string, options := Ts_Query_Options.{}) {
        query, error := compile_query(language(.JSON), source, options);
        expect_equal(error.kind, kind);
        expect(!text || contains(error.message, text), error.message);
        close(*query);
    }
    over := regexes("(?:a?){1000}(?:b?){1000}(?:a?){1000}(?:b?){1000}(?:a?){1000}", 1); // 10,000 and a few
    ok(over, .QUERY_PREDICATE, "too large: the pattern is too large (Ts_Query_Options.max_regex_instructions is 10000, and those before it took 0 of max_total_compile_steps, 50000000) at line 1, column 15 (offset 14)");
    ok(over, .NONE, "", .{ max_regex_instructions = 50_000 });
    // Each of about 8,000 is within its limit. The thirteenth is past that of all.
    ok(regexes("[a-d]{999}[e-h]{999}[a-d]{999}[e-h]{999}[a-d]{999}[e-h]{999}[a-d]{999}[e-h]{999}", 12), .NONE, "");
    many := regexes("[a-d]{999}[e-h]{999}[a-d]{999}[e-h]{999}[a-d]{999}[e-h]{999}[a-d]{999}[e-h]{999}", 20);
    ok(many, .QUERY_PREDICATE, "too large together (Ts_Query_Options.max_total_regex_instructions is 100000) at line 13, ");
    ok(many, .NONE, "", .{ max_total_regex_instructions = 2_000_000 });
    // What a highlighting query may have.
    ok(regexes("^[\\\\pL_][\\\\pL\\\\pN_]*$", 30), .NONE, "");
} @test

// Expressions that take long to compile and leave next to nothing: only what it took counts. 100 KB of these took 1.7 s, and 1 MB of others 7.8 s.
regular_expression_compile_time :: (t: *Test) {
    many :: (expression: string, bytes: int) -> string {
        out: [..] u8;
        out.allocator = temp;
        for "((number) @n" array_add(*out, it);
        while out.count < bytes for tprint(" (#match? @n \"%\")", expression) array_add(*out, it);
        array_add(*out, #char ")");
        return cast(string) out;
    }
    Case :: struct {
        expression: string;
        text: string; // of the error
    }
    for Case.[
        .{ "\\\\PL{6}[^\\\\x{0}-\\\\x{10ffff}]", "too large together (Ts_Query_Options.max_total_regex_instructions is 100000)" },
        .{ "(?i)(?:\\\\PL|b){4}[^\\\\x{0}-\\\\x{10ffff}]", "too large together" },
        // One instruction each, after a lot of work on the class. The steps stop these.
        .{ "[^\\\\PL\\\\pL]", "takes too much work to compile (Ts_Query_Options.max_regex_instructions is 10000, and those before it took " },
        .{ "(?i)[^\\\\PL\\\\pL\\\\PN\\\\pN]", "takes too much work to compile" },
    ] {
        start := seconds_since_init();
        query, error := compile_query(language(.JSON), many(it.expression, 200_000));
        close(*query);
        seconds := seconds_since_init() - start;
        expect_equal(error.kind, Ts_Error_Kind.QUERY_PREDICATE, it.expression);
        expect(contains(error.message, it.text), error.message);
        if !assert_that(seconds, less_than(5)) print("% took % s\n", it.expression, seconds); // about 0.1 s, optimized
    }
    // The option raises it, and it's the total of all.
    source := many("[^\\\\PL\\\\pL]", 600);
    query, error := compile_query(language(.JSON), source, .{ max_total_compile_steps = 1_000_000 });
    expect_equal(error.kind, Ts_Error_Kind.QUERY_PREDICATE);
    expect(error.offset > 60, error.message); // not the first
    close(*query);
    query, error = compile_query(language(.JSON), source);
    expect_equal(error.kind, Ts_Error_Kind.NONE);
    close(*query);
} @test

// An error is about the predicate it's in, not the first of that name, nor one in a comment or a string.
predicate_positions :: (t: *Test) {
    BAD :: "(#match? @b \"a(?=b)\")";
    for string.[
        "((identifier) @a (#match? @a \"^ok$\"))\n((identifier) @b %)",
        "((identifier) @b (#match? @b \"^ok$\") %)",
        "; (#match? @b \"in a comment\")\n((identifier) @b %)",
        "((identifier) @b ; (#match? @b \"x\")\n %)",
        "((identifier) @b (#eq? @b \"(#match? \\\"\") (#set! x \"#match?\") %)",
        "((identifier) @b . (identifier) @a (#match? @a \"x\") ( #match? @a \"y\") %)",
        "[(identifier) (integer)] @b\n((call function: (identifier) @b) %)",
        "(module (_) @b %) ; (#match? @b \"after\")",
    ] {
        source := tprint(it, BAD);
        query, error := compile_query(language(.PYTHON), source);
        close(*query);
        expect_equal(error.kind, Ts_Error_Kind.QUERY_PREDICATE, source);
        expect_equal(error.offset, find_index_from_left(source, BAD) + 1, source);
    }
    // Of another name, after one that's right.
    _, error := compile_query(language(.PYTHON), "((identifier) @a (#eq? @a \"x\"))\n((identifier) @a (#eq? @a))");
    expect_equal(error.offset, 50);
} @test

query_errors :: (t: *Test) {
    Case :: struct {
        source: string;
        kind: Ts_Error_Kind;
        offset: int;
    }
    cases := Case.[
        .{ "(array (number) @n", .QUERY_SYNTAX, 18 }, // unclosed: the end
        .{ "(number) @n )", .QUERY_SYNTAX, 12 }, // the stray )
        .{ "(pair key: (strin))", .QUERY_NODE_TYPE, 12 }, // strin
        .{ "\"nope\"", .QUERY_NODE_TYPE, 1 }, // an anonymous node JSON doesn't have
        .{ "(pair kee: (string))", .QUERY_FIELD, 6 }, // kee
        .{ "((number) @n (#eq? @m \"1\"))", .QUERY_CAPTURE, 20 }, // m, after its @
        .{ "(array (pair))", .QUERY_STRUCTURE, 7 }, // a pair can't be in an array
        .{ "((number) @n (#is? @n local))", .QUERY_PREDICATE, 14 }, // not evaluated here
        .{ "((number) @n (#match? @n \"[\"))", .QUERY_PREDICATE, 14 }, // a bad regex
        .{ "((number) @n (#eq? @n))", .QUERY_PREDICATE, 14 }, // missing argument
        .{ "(array)\n((number) @n\n  (#frob? @n))", .QUERY_PREDICATE, 24 }, // on line 3
    ];
    for c: cases {
        query, error := compile_query(language(.JSON), c.source);
        defer close(*query);
        expect_equal(error.kind, c.kind, c.source);
        expect_equal(error.offset, c.offset, c.source);
        expect(query.handle == null, c.source);
    }
    _, error := compile_query(language(.JSON), "(array)\n((number) @n\n  (#frob? @n))");
    expect(contains(error_text(error), "#frob? isn't one this module evaluates"), error_text(error));
    expect(contains(error_text(error), "at line 3, column 4 (offset 24)"), error_text(error));
    _, error = compile_query(language(.JSON), "(pair\n  key: (strin))");
    expect_equal(error_text(error), "QUERY_NODE_TYPE: tree-sitter.compile_query: unknown node type `strin` at line 2, column 9 (offset 14)");
    _, error = compile_query(Ts_Language.{}, "(array)");
    expect_equal(error.kind, Ts_Error_Kind.NOT_OPEN);
} @test

query_zero_value_and_second_close :: (t: *Test) {
    tree := parse(language(.JSON), "[1]");
    defer close(*tree);
    query: Ts_Query;
    for matches(*query, root_node(*tree)) expect(false, "a zero query matches nothing");
    expect_equal(query.error.kind, Ts_Error_Kind.NOT_OPEN);
    close(*query);
    close(*query);

    real := compile_query(language(.JSON), "(number) @n");
    for captures(*real, Ts_Node.{}) expect(false, "a null node has nothing to capture");
    expect_equal(real.error.kind, Ts_Error_Kind.INVALID_ARGUMENT);
    count := 0;
    for captures(*real, root_node(*tree)) count += 1;
    expect_equal(count, 1);
    expect_equal(real.error.kind, Ts_Error_Kind.NONE); // cleared when a loop starts
    close(*real);
    close(*real);
} @test

#scope_file

collect :: (query: *Ts_Query, tree: *Ts_Tree) -> string {
    parts: [..] string;
    parts.allocator = temp;
    for captures(query, root_node(tree)) {
        p := start_point(it.node);
        array_add(*parts, tprint("%=% %:%", it.name, text(it.node), p.row, p.column));
    }
    return join(..parts, " | ",, temp);
}

count_captures :: (language: Ts_Language, node: Ts_Node, source: string) -> int {
    query, error := compile_query(language, source);
    defer close(*query);
    if error.kind {
        print("%\n", error_text(error));
        return -1;
    }
    count := 0;
    for captures(*query, node) count += 1;
    return count;
}

// The @f capture of each match, space-separated.
functions :: (query: *Ts_Query, node: Ts_Node) -> string {
    names: [..] string;
    names.allocator = temp;
    for matches(query, node) array_add(*names, text(capture(it, "f")));
    return join(..names, " ",, temp);
}
