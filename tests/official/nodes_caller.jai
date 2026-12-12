// Question: does #caller_code of a macro give a procedure call with its arguments, as the ORM's `query` reads it?
#import "Basic";
#import "Compiler";

ID :: "nodes_caller";

describe :: (call: Code) -> string {
    root := compiler_get_nodes(call);
    if !root return "no nodes";
    if root.kind != .PROCEDURE_CALL return "not a call";
    location := make_location(root);
    b: String_Builder;
    print_to_builder(*b, "line %:", location.line_number);
    for (cast(*Code_Procedure_Call) root).arguments_unsorted {
        if it.name print_to_builder(*b, " %=", it.name.name); else append(*b, " ");
        if it.expression.kind == .LITERAL && (cast(*Code_Literal) it.expression).value_type == .STRING append(*b, "text");
        else if it.expression.node_flags & .EXPRESSION_IS_SPREAD append(*b, "spread");
        else if it.expression.kind == .IDENT append(*b, (cast(*Code_Ident) it.expression).name);
        else append(*b, "other");
    }
    return builder_to_string(*b);
}

ask :: (db: int, $sql: string, args: ..Any, $call := #caller_code) -> string #expand {
    TEXT :: #run describe(call);
    return TEXT;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    database := 1;
    more: [] Any;
    a := ask(database, "select", database);
    b := ask(database, sql = "select", ..more);
    if a == "line 33: database text database" && b == "line 34: database sql=text spread" print("PASS %\n", ID);
    else print("FAIL %: [%] and [%]\n", ID, a, b);
}
