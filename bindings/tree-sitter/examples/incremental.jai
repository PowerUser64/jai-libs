// Edits a JSON document a few times as an editor would, re-parsing incrementally after each change, and prints which
// ranges of the syntax tree changed.
//   jaic examples/incremental.jai -import_dir .. -exe examples/incremental.bin && ./examples/incremental.bin
#import "Basic";
#import "tree-sitter";

// Replaces the first `find` with `replace`.
Change :: struct {
    what: string;
    find: string;
    replace: string;
}

main :: () {
    parser, error := make_parser(language(.JSON));
    defer close(*parser);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    tree:, error = parse(*parser, "{\n  \"name\": \"tree-sitter\",\n  \"stars\": 1\n}\n");
    if error.kind { print("%\n", error_text(error)); exit(1); }
    print("%\n", tree.source);

    changes := Change.[
        .{"the number grows: only a token changes, so the structure is the same", "1", "20000"},
        .{"the number becomes a list", "20000", "[1, 2]"},
        .{"a pair is added", "]", "],\n  \"ok\": true"},
        .{"a string changes", "tree-sitter", "jai"},
    ];
    for c: changes {
        // Describe the change, tell the old tree, then re-parse with it: unchanged parts are reused.
        start := find_index_from_left(tree.source, c.find);
        assert(start >= 0);
        source, change := edit_text(tree.source, start, start + c.find.count, c.replace);
        edit(*tree, change);
        new_tree:, error = parse(*parser, source, *tree);
        free(source); // the tree keeps its own copy
        if error.kind { print("%\n", error_text(error)); exit(1); }

        ranges := changed_ranges(*tree, *new_tree);
        print("%: % changed range%\n", c.what, ranges.count, ifx ranges.count == 1 then "" else "s");
        for ranges print("    bytes % to %, from line % column % to line % column %: %\n", it.start_byte, it.end_byte,
            it.start_point.row + 1, it.start_point.column + 1, it.end_point.row + 1, it.end_point.column + 1,
            slice(new_tree.source, it.start_byte, it.end_byte - it.start_byte));
        array_free(ranges);

        close(*tree);
        tree = new_tree; // nodes taken from here on belong to `tree`
    }
    defer close(*tree);
    print("\n%\n", tree.source);
    sexp := to_sexp(*tree);
    defer free(sexp);
    print("%\n", sexp);
}

#import "String";
