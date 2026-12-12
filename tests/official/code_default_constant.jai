// Question: may a constant hold a #code, be the default of a `$where: Code` parameter, and be told from a filter that was passed?
#import "Basic";
#import "Compiler";

ID :: "code_default_constant";

ALL_ROWS :: #code true;
NO_ORDER :: #code null;

is_literal_code :: (code: Code) -> bool {
    node := compiler_get_nodes(code);
    while node && node.kind == .DIRECTIVE_CODE node = (cast(*Code_Directive_Code) node).expression;
    return node && node.kind == .LITERAL;
}

select :: ($T: Type, $where: Code = ALL_ROWS, $order_by: Code = NO_ORDER) -> int #expand {
    ANSWER :: #run (ifx is_literal_code(where) then 1 else 0) + (ifx is_literal_code(order_by) then 2 else 0);
    return ANSWER;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    a, b, c := select(int), select(int, #code it.x > 1), select(int, order_by = #code it.x);
    if a == 3 && b == 2 && c == 1 print("PASS %\n", ID); else print("FAIL %: % % %\n", ID, a, b, c);
}
