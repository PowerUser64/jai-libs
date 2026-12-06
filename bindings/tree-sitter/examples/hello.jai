// Parses a little C, prints its syntax tree, walks it, and finds every function call with a query.
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
#import "Basic";
#import "tree-sitter";

SOURCE :: #string END
#include <stdio.h>

int square(int x) { return x * x; }

int main(void) {
    printf("%d\n", square(7));
    return 0;
}
END

main :: () {
    parser, error := make_parser(language(.C));
    defer close(*parser);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }

    tree:, error = parse(*parser, SOURCE);
    defer close(*tree);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }

    root := root_node(*tree);
    sexp := to_sexp(root);
    defer free(sexp);
    print("%\n\n", sexp);

    // Every function definition, by walking the tree.
    for walk(root) {
        if kind(it.node) != "function_definition" continue;
        declarator := child_by_field(it.node, "declarator");
        name := child_by_field(declarator, "declarator");
        print("defines % on line %\n", text(name), start_point(it.node).row + 1);
    }

    // Every call, with a query.
    query:, error = compile_query(language(.C), "(call_expression function: (identifier) @function arguments: (argument_list) @arguments)");
    defer close(*query);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }
    for match: matches(*query, root) {
        function := capture(match, "function");
        arguments := capture(match, "arguments");
        print("calls %% at %\n", text(function), text(arguments), describe(function));
    }
}
