// Question: what tree does `#code it.age > least && it.name == "x"` give compiler_get_nodes? The ORM turns such trees into SQL.
// Prints its own code back in brackets, worked out from the nodes.
#import "Basic";
#import "Compiler";

ID :: "nodes_filter";
WANTED :: "((it.age > least) && (it.name == 'x'))";

shape :: (node: *Code_Node) -> string {
    if !node return "nothing";
    if node.kind == {
        case .DIRECTIVE_CODE; return shape((cast(*Code_Directive_Code) node).expression);
        case .IDENT;          return (cast(*Code_Ident) node).name;
        case .LITERAL;
            literal := cast(*Code_Literal) node;
            if literal.value_type == .STRING return tprint("'%'", literal._string);
            return "a literal";
        case .BINARY_OPERATOR;
            b := cast(*Code_Binary_Operator) node;
            left, right := shape(b.left), shape(b.right);
            if b.operator_type == {
                case #char ".";    return tprint("%.%", left, right);
                case #char ">";    return tprint("(% > %)", left, right);
                case .LOGICAL_AND; return tprint("(% && %)", left, right);
                case .IS_EQUAL;    return tprint("(% == %)", left, right);
            }
            return tprint("(% ? %)", left, right);
    }
    return "another kind";
}

shape_of_code :: (code: Code) -> string { return shape(compiler_get_nodes(code)); }

filter :: ($where: Code) -> string #expand {
    SHAPE :: #run shape_of_code(where);
    return SHAPE;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    got := filter(#code it.age > least && it.name == "x");
    if got == WANTED print("PASS %: neither `it` nor `least` has to exist\n", ID); else print("FAIL %: [%]\n", ID, got);
}
