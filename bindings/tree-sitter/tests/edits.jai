// Editing and re-parsing: the edit's points, positions shifting in the old tree, and changed ranges worked out by hand.
#import "Basic";
#import "Extensions/Testing";
#import "tree-sitter";

// {"a": [1, 2], "b": true}
// 0         1         2
// 012345678901234567890123
ORIGINAL :: "{\"a\": [1, 2], \"b\": true}";

Edit_Case :: struct {
    start: int;
    old_end: int;
    text: string;
    expected: [] Ts_Range;
}

changed_ranges_by_hand :: (t: *Test) {
    cases := Edit_Case.[
        // 2 becomes 3: a token's text, but the same structure, so nothing changed.
        .{ 10, 11, "3", .[] },
        // true becomes [null]: the array where it was, bytes 19 to 25.
        .{ 19, 23, "[null]", .[.{ 19, 25, .{ 0, 19 }, .{ 0, 25 } }] },
        // ", 3" added after the 2: the new comma and number, bytes 11 to 14.
        .{ 11, 11, ", 3", .[.{ 11, 14, .{ 0, 11 }, .{ 0, 14 } }] },
        // The "b" pair removed with its comma: the object's children around it changed, but no node is new, so the
        // change is the empty range where it was.
        .{ 12, 23, "", .[] },
    ];
    parser := make_parser(language(.JSON));
    defer close(*parser);
    for c: cases {
        old := parse(*parser, ORIGINAL);
        defer close(*old);
        source, change := edit_text(old.source, c.start, c.old_end, c.text);
        defer free(source);
        expect_equal(edit(*old, change).kind, Ts_Error_Kind.NONE);
        new, error := parse(*parser, source, *old);
        defer close(*new);
        require_equal(error.kind, Ts_Error_Kind.NONE);
        expect(!has_error(root_node(*new)), source);
        ranges := changed_ranges(*old, *new);
        defer array_free(ranges);
        if !expect_equal(ranges.count, c.expected.count, source) continue;
        for ranges expect(it == c.expected[it_index], tprint("%: got %", source, it));

        // The incremental parse gives the same tree as parsing from scratch.
        fresh := parse(*parser, source);
        defer close(*fresh);
        a := to_sexp(*new);
        b := to_sexp(*fresh);
        defer {
            free(a);
            free(b);
        }
        expect_equal(a, b);
    }
} @test

multi_line_edit :: (t: *Test) {
    // Two lines become three: "x = 1\ny = 2\n" with "1" replaced by "[\n  1\n]".
    source := "x = 1\ny = 2\n";
    new_source, change := edit_text(source, 4, 5, "[\n  1\n]");
    defer free(new_source);
    expect_equal(new_source, "x = [\n  1\n]\ny = 2\n");
    expect_equal(change.start_byte, 4);
    expect_equal(change.old_end_byte, 5);
    expect_equal(change.new_end_byte, 11);
    expect(change.start_point == Ts_Point.{ 0, 4 });
    expect(change.old_end_point == Ts_Point.{ 0, 5 });
    expect(change.new_end_point == Ts_Point.{ 2, 1 });

    parser := make_parser(language(.PYTHON));
    defer close(*parser);
    old := parse(*parser, source);
    defer close(*old);
    second := named_child(root_node(*old), 1);
    expect(start_point(second) == Ts_Point.{ 1, 0 });
    expect_equal(start_byte(second), 6);

    // Editing the old tree moves its later nodes: "y = 2" now starts 6 bytes and 2 rows later.
    edit(*old, change);
    second = named_child(root_node(*old), 1);
    expect_equal(start_byte(second), 12);
    expect(start_point(second) == Ts_Point.{ 3, 0 });
    expect_equal(text(second, new_source), "y = 2");

    new := parse(*parser, new_source, *old);
    defer close(*new);
    expect_equal(text(named_child(root_node(*new), 1)), "y = 2");
    ranges := changed_ranges(*old, *new);
    defer array_free(ranges);
    // The integer became a list, from byte 4 to 11 and from 0:4 to 2:1.
    require_equal(ranges.count, 1);
    expect(ranges[0] == Ts_Range.{ 4, 11, .{ 0, 4 }, .{ 2, 1 } });
} @test

edit_text_clamps :: (t: *Test) {
    s, e := edit_text("abc", 2, 99, "Z");
    defer free(s);
    expect_equal(s, "abZ");
    expect_equal(e.old_end_byte, 3);
    s2, e2 := edit_text("abc", -5, 1, "");
    defer free(s2);
    expect_equal(s2, "bc");
    expect_equal(e2.start_byte, 0);
} @test

changed_ranges_errors :: (t: *Test) {
    a, b: Ts_Tree;
    ranges, error := changed_ranges(*a, *b);
    expect_equal(error.kind, Ts_Error_Kind.NOT_OPEN);
    expect_equal(ranges.count, 0);

    // A zero old tree counts as none: a full parse.
    parser := make_parser(language(.JSON));
    defer close(*parser);
    tree, parse_error := parse(*parser, "[1]", *a);
    defer close(*tree);
    expect_equal(parse_error.kind, Ts_Error_Kind.NONE);
    expect_equal(kind(named_child(root_node(*tree), 0)), "array");
} @test
