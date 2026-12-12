// Question: does Program_Print.print_expression write an expression back as code that can be inserted? The ORM takes what isn't a column in a
// filter out of the tree that way, and inserts it in the caller's scope. Prints our own expression as it comes back.
#import "Basic";
#import "Compiler";
Print :: #import "Program_Print";

ID :: "nodes_text";

text_of :: (code: Code) -> string {
    node := compiler_get_nodes(code);
    while node && node.kind == .DIRECTIVE_CODE node = (cast(*Code_Directive_Code) node).expression;
    b: String_Builder;
    Print.print_expression(*b, node);
    return builder_to_string(*b);
}

Point :: struct { x: int; y: int; }
twice :: (a: int) -> int { return a * 2; }

value_of :: ($code: Code, $call := #caller_code) -> int, string #expand {
    TEXT :: #run text_of(code);
    value := #insert,scope(call) #run tprint("%;", TEXT);
    return value, TEXT;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    p := Point.{3, 4};
    list := int.[10, 20];
    got, text := value_of(#code twice(p.x + 1) * list[1] - p.y);
    if got == 156 print("PASS %: [%]\n", ID, text); else print("FAIL %: % from [%]\n", ID, got, text);
}
