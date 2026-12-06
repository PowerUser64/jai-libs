// Runs queries with predicates over a Python file: functions with docstrings, calls to a chosen set of names, and
// constants named in capitals.
//   jaic examples/queries.jai -import_dir .. -exe examples/queries.bin && ./examples/queries.bin
#import "Basic";
#import "tree-sitter";

SOURCE :: #string END
MAX_RETRIES = 3
timeout = 10

def fetch(url):
    """Download url, retrying a few times."""
    for attempt in range(MAX_RETRIES):
        print("trying", url)
    return open(url).read()

def helper():
    return len("x")
END

QUERIES :: string.[
    // A function whose body starts with a string: its docstring.
    "(function_definition name: (identifier) @name body: (block . (expression_statement (string) @doc)))",
    // Calls to built-ins from a list.
    "(call function: (identifier) @builtin (#any-of? @builtin \"print\" \"open\" \"len\" \"range\"))",
    // Assignments to names in capitals.
    "(assignment left: (identifier) @constant (#match? @constant \"^[A-Z][A-Z0-9_]*$\"))",
];

main :: () {
    python := language(.PYTHON);
    tree, error := parse(python, SOURCE);
    defer close(*tree);
    if error.kind { print("%\n", error_text(error)); exit(1); }

    for source: QUERIES {
        query:, error = compile_query(python, source);
        defer close(*query);
        if error.kind { print("%\n", error_text(error)); exit(1); }
        print("%\n", source);
        for match: matches(*query, root_node(*tree)) {
            print("   ");
            for match.captures print(" @%=% (line %)", it.name, text(it.node), start_point(it.node).row + 1);
            print("\n");
        }
    }

    // A mistake in a query says what and where.
    _, error = compile_query(python, "(function_definition nme: (identifier))");
    print("\na broken query: %\n", error_text(error));
}
