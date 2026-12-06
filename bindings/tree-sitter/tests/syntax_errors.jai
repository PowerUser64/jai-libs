// Broken input: tree-sitter still gives a tree, with ERROR nodes for text it couldn't place and MISSING nodes for tokens
// it inserted.
#import "Basic";
#import "Extensions/Testing";
#import "tree-sitter";

missing_tokens :: (t: *Test) {
    // An unclosed array gets a zero-width "]" at the end.
    tree := parse(language(.JSON), "[1, 2");
    defer close(*tree);
    root := root_node(*tree);
    expect(has_error(root));
    sexp := to_sexp(root);
    defer free(sexp);
    expect_equal(sexp, "(document (array (number) (number) (MISSING \"]\")))");
    array := named_child(root, 0);
    missing := child(array, child_count(array) - 1);
    expect(is_missing(missing));
    expect_equal(kind(missing), "]");
    expect_equal(start_byte(missing), 5);
    expect_equal(end_byte(missing), 5);
    expect_equal(text(missing), "");
    expect(!is_error(missing));

    // C: a statement without its semicolon.
    c := parse(language(.C), "int main() { return 0 }");
    defer close(*c);
    found := 0;
    for walk(root_node(*c)) if is_missing(it.node) {
        found += 1;
        expect_equal(kind(it.node), ";");
        expect_equal(start_byte(it.node), 21); // right after the 0
    }
    expect_equal(found, 1);
} @test

error_nodes :: (t: *Test) {
    // An extra comma: the text tree-sitter couldn't fit becomes an ERROR node, and the numbers either side survive.
    tree := parse(language(.JSON), "[1,,2]");
    defer close(*tree);
    sexp := to_sexp(*tree);
    defer free(sexp);
    expect_equal(sexp, "(document (array (number) (ERROR) (number)))");
    errors := 0;
    for walk(root_node(*tree)) if is_error(it.node) {
        errors += 1;
        expect_equal(kind(it.node), "ERROR");
        // One of the two commas, bytes 2 and 3, is the separator and the other the error. Either reading is fair, and
        // tree-sitter takes the first as the error.
        expect_equal(text(it.node), ",");
        expect(start_byte(it.node) == 2 || start_byte(it.node) == 3);
        expect_equal(end_byte(it.node) - start_byte(it.node), 1);
    }
    expect_equal(errors, 1);

    // A pair without its colon.
    object := parse(language(.JSON), "{\"a\" 1}");
    defer close(*object);
    sexp2 := to_sexp(*object);
    defer free(sexp2);
    expect_equal(sexp2, "(document (object (ERROR (string (string_content)) (number))))");

    // Valid input has no errors anywhere.
    fine := parse(language(.PYTHON), "def f(a):\n    return a\n");
    defer close(*fine);
    expect(!has_error(root_node(*fine)));
    for walk(root_node(*fine)) expect(!is_error(it.node) && !is_missing(it.node));
} @test
