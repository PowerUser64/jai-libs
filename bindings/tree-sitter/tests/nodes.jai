// Nodes: positions against offsets counted by hand, navigation, iteration, and nodes outliving their tree.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "tree-sitter";

// Bytes and points in multi-line source with multi-byte UTF-8. Counted by hand:
//   line 0  "{\n"                       bytes 0-1
//   line 1  "  \"naïve\": \"日本\",\n"   bytes 2-23: "naïve" is 4-11 (ï is two bytes), "日本" 14-21 (three each)
//   line 2  "  \"n\": [1, 2.5]\n"         bytes 24-39: "n" 26-28, [ 31, 1 32, 2.5 35-37, ] 38
//   line 3  "}"                          byte 40
SOURCE :: "{\n  \"naïve\": \"日本\",\n  \"n\": [1, 2.5]\n}";

positions_in_utf8_source :: (t: *Test) {
    expect_equal(SOURCE.count, 41);
    tree, error := parse(language(.JSON), SOURCE);
    defer close(*tree);
    require_equal(error.kind, Ts_Error_Kind.NONE);
    object := named_child(root_node(*tree), 0);
    expect_equal(kind(object), "object");
    expect(range(object) == Ts_Range.{ 0, 41, .{ 0, 0 }, .{ 3, 1 } });

    first := named_child(object, 0);
    key := child_by_field(first, "key");
    value := child_by_field(first, "value");
    expect(range(key) == Ts_Range.{ 4, 12, .{ 1, 2 }, .{ 1, 10 } });
    expect(range(value) == Ts_Range.{ 14, 22, .{ 1, 12 }, .{ 1, 20 } });
    expect_equal(text(key), "\"naïve\"");
    expect_equal(text(value), "\"日本\"");
    expect_equal(text(named_child(value, 0)), "日本");

    numbers := child_by_field(named_child(object, 1), "value");
    expect(range(numbers) == Ts_Range.{ 31, 39, .{ 2, 7 }, .{ 2, 15 } });
    second := named_child(numbers, 1);
    expect_equal(start_byte(second), 35);
    expect_equal(end_byte(second), 38);
    expect(start_point(second) == Ts_Point.{ 2, 11 });
    expect(end_point(second) == Ts_Point.{ 2, 14 });
    expect_equal(text(second), "2.5");

    // Finding nodes by position: the byte inside "日" and the point of "2.5".
    expect_equal(kind(named_descendant_for_bytes(root_node(*tree), 16, 16)), "string_content");
    found := descendant_for_points(root_node(*tree), .{ 2, 12 }, .{ 2, 12 });
    expect(same_node(found, second));
    expect_equal(describe(second), "number 2:11-2:14");

    // point_at agrees with the parser.
    expect(point_at(SOURCE, 35) == Ts_Point.{ 2, 11 });
    expect(point_at(SOURCE, 14) == Ts_Point.{ 1, 12 });
} @test

navigation :: (t: *Test) {
    tree := parse(language(.JSON), "{\"a\": 1, \"b\": [true, null]}");
    defer close(*tree);
    root := root_node(*tree);
    expect_equal(kind(root), "document");
    expect(is_null(parent(root)));
    object := named_child(root, 0);
    expect(same_node(parent(object), root));
    expect_equal(child_count(object), 5); // { pair , pair }
    expect_equal(named_child_count(object), 2);
    expect_equal(kind(child(object, 0)), "{");
    expect(!is_named(child(object, 0)));
    expect(is_named(child(object, 1)));
    expect(is_null(child(object, 5)));
    expect(is_null(child(object, -1)));

    a := named_child(object, 0);
    b := next_named_sibling(a);
    expect_equal(kind(next_sibling(a)), ",");
    expect(same_node(prev_named_sibling(b), a));
    expect_equal(kind(prev_sibling(b)), ",");
    expect(is_null(next_named_sibling(b)));
    expect_equal(field_name_for_child(a, 0), "key");
    expect_equal(field_name_for_child(a, 1), ""); // the ":"
    expect_equal(field_name_for_child(a, 2), "value");
    expect_equal(field_name_for_named_child(a, 1), "value");
    expect(is_null(child_by_field(a, "nope")));

    // Kind ids round-trip through the language.
    json := language(.JSON);
    expect_equal(kind_name(json, kind_id(a)), "pair");
    expect_equal(kind_id(json, "pair"), kind_id(a));
    expect(kind_count(json) > kind_id(a));
    expect_equal(abi_version(json), 14); // tree-sitter-json 0.24.8 was generated for ABI 14, which records no name
    expect_equal(language_name(json), "");
    expect_equal(language_name(language(.C)), "c");
    expect_equal(abi_version(language(.C)), 15);
    expect_equal(kind_name(json, 100000), "");
} @test

for_over_children_and_walk :: (t: *Test) {
    tree := parse(language(.PYTHON), "def f(a, b):\n    return a + b\n");
    defer close(*tree);
    function := named_child(root_node(*tree), 0);
    kinds: [..] string;
    defer array_free(kinds);
    for children(function) array_add(*kinds, tprint("%=%", it_index, kind(it)));
    expect_equal(join(..kinds, " ",, temp), "0=def 1=identifier 2=parameters 3=: 4=block");

    // Named children only, with it_index counting named ones: field_name_for_named_child agrees.
    kinds.count = 0;
    for named_children(function) array_add(*kinds, tprint("%:%", field_name_for_named_child(function, it_index), kind(it)));
    expect_equal(join(..kinds, " ",, temp), "name:identifier parameters:parameters body:block");

    // break and continue behave as in any loop.
    seen := 0;
    for children(function) {
        if it_index == 0 continue;
        seen += 1;
        if kind(it) == "parameters" break;
    }
    expect_equal(seen, 2);

    // A walk visits every node once, parents first. 18 nodes, counted from the S-expression plus anonymous tokens:
    // module, function_definition, def, identifier, parameters, (, identifier, ",", identifier, ), :, block,
    // return_statement, return, binary_operator, identifier, +, identifier.
    steps: [..] string;
    defer array_free(steps);
    for walk(root_node(*tree)) array_add(*steps, tprint("%%", repeat_string(" ", it.depth), kind(it.node)));
    expect_equal(steps.count, 18);
    expect_equal(steps[0], "module");
    expect_equal(steps[12], "   return_statement");
    expect_equal(steps[17], "     identifier");

    // A walk from an inner node stays under it.
    count := 0;
    for walk(named_child(function, 1)) count += 1;
    expect_equal(count, 6); // parameters ( identifier , identifier )

    // Fields as the walk sees them. The grammar names the operator of a binary_operator too: field('operator', ...).
    fields: [..] string;
    defer array_free(fields);
    for walk(function) if it.field array_add(*fields, it.field);
    expect_equal(join(..fields, " ",, temp), "name parameters body left operator right");
} @test

tree_cursor_by_hand :: (t: *Test) {
    tree := parse(language(.C), "int a; int b;");
    defer close(*tree);
    cursor := make_tree_cursor(root_node(*tree));
    defer close(*cursor);
    require(goto_first_child(*cursor));
    expect_equal(kind(current_node(cursor)), "declaration");
    require(goto_first_child(*cursor));
    expect_equal(current_field_name(cursor), "type");
    require(goto_next_sibling(*cursor));
    expect_equal(current_field_name(cursor), "declarator");
    expect_equal(text(current_node(cursor)), "a");
    expect_equal(current_depth(cursor), 2);
    require(goto_parent(*cursor));
    require(goto_next_sibling(*cursor));
    expect_equal(text(current_node(cursor)), "int b;");
    expect(!goto_next_sibling(*cursor));
    require(goto_parent(*cursor));
    expect(!goto_parent(*cursor)); // can't leave the node it started at
    close(*cursor);
    close(*cursor);
    expect(!goto_first_child(*cursor));
} @test

zero_values_and_second_close :: (t: *Test) {
    node: Ts_Node;
    expect(is_null(node));
    expect_equal(kind(node), "");
    expect_equal(child_count(node), 0);
    expect(is_null(child(node, 0)));
    expect_equal(text(node), "");
    expect_equal(to_sexp(node), "");
    expect(range(node) == Ts_Range.{});
    for children(node) expect(false, "a null node has no children");
    for walk(node) expect(false, "a null node has nothing to walk");

    tree: Ts_Tree;
    expect(is_null(root_node(*tree)));
    expect_equal(edit(*tree, .{}).kind, Ts_Error_Kind.NOT_OPEN);
    close(*tree);
    close(*tree);

    parser: Ts_Parser;
    _, error := parse(*parser, "[]");
    expect_equal(error.kind, Ts_Error_Kind.NOT_OPEN);
    expect_equal(set_language(*parser, language(.JSON)).kind, Ts_Error_Kind.NOT_OPEN);
    close(*parser);
    close(*parser);

    no_language: Ts_Language;
    parser, error = make_parser(no_language);
    expect_equal(error.kind, Ts_Error_Kind.NOT_OPEN);
    expect(parser.handle == null);
    close(*parser);
    expect_equal(language_name(no_language), "");
    expect_equal(kind_count(no_language), 0);
    _, error = language_from_pointer(null);
    expect_equal(error.kind, Ts_Error_Kind.NOT_OPEN);

    cursor: Ts_Tree_Cursor;
    expect(!goto_first_child(*cursor));
    expect(is_null(current_node(cursor)));
    close(*cursor);
    close(*cursor);

    // A real tree, closed twice.
    real := parse(language(.JSON), "[1]");
    expect(!is_null(root_node(*real)));
    close(*real);
    close(*real);
    expect(is_null(root_node(*real)));
} @test

// A node whose tree is gone fails an assertion naming the problem, then answers as a null node would.
node_of_closed_tree_fails_clearly :: (t: *Test) {
    tree := parse(language(.JSON), "[1, 2]");
    array := named_child(root_node(*tree), 0);
    expect_equal(kind(array), "array");
    close(*tree);

    failures = 0;
    last_failure = "";
    saved := context.assertion_failed;
    context.assertion_failed = record_assertion;
    answer := kind(array);
    count := child_count(array);
    context.assertion_failed = saved;

    expect_equal(failures, 2);
    expect(contains(last_failure, "tree-sitter.child_count: this node's Ts_Tree was closed"), last_failure);
    expect_equal(answer, "");
    expect_equal(count, 0);

    // Replacing the tree in the same variable counts too: the node belongs to the old one.
    tree = parse(language(.JSON), "[1, 2]");
    defer close(*tree);
    failures = 0;
    context.assertion_failed = record_assertion;
    answer = kind(array);
    context.assertion_failed = saved;
    expect_equal(failures, 1);
    expect_equal(answer, "");
} @test

#scope_file

failures := 0;

last_failure := "";

record_assertion :: (loc: Source_Code_Location, message: string) -> bool {
    failures += 1;
    last_failure = copy_string(message,, temp);
    return false;
}

repeat_string :: (s: string, n: int) -> string {
    builder: String_Builder;
    for 1..n append(*builder, s);
    return builder_to_string(*builder,, temp);
}
