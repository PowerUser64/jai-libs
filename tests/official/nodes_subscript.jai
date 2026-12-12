// Question: what does compiler_get_nodes give for `it.limits["cpu"]`, `it.sizes[2]` and `-3`? The ORM turns the first two into a path in JSON. It
// takes an integer literal that is negative as an s64 for one of 2^63 or more, unless its text starts with a minus.
#import "Basic";
#import "Compiler";
#import "Program_Print";

ID :: "nodes_subscript";
WANTED :: "it.limits<cpu>.max it.sizes<2><0> small small huge";

shape :: (node: *Code_Node) -> string {
    if !node return "nothing";
    if node.kind == {
        case .DIRECTIVE_CODE; return shape((cast(*Code_Directive_Code) node).expression);
        case .IDENT;          return (cast(*Code_Ident) node).name;
        case .BINARY_OPERATOR;
            b := cast(*Code_Binary_Operator) node;
            if b.operator_type == #char "." return tprint("%.%", shape(b.left), shape(b.right));
            if b.operator_type == .ARRAY_SUBSCRIPT && b.right.kind == .LITERAL {
                literal := cast(*Code_Literal) b.right;
                if literal.value_type == .STRING return tprint("%<%>", shape(b.left), literal._string);
                if literal.value_type == .NUMBER return tprint("%<%>", shape(b.left), literal._s64);
            }
            return tprint("(% ? %)", shape(b.left), shape(b.right));
    }
    return "another kind";
}

size :: (node: *Code_Node) -> string {
    if node.kind == .DIRECTIVE_CODE return size((cast(*Code_Directive_Code) node).expression);
    if node.kind == .UNARY_OPERATOR return size((cast(*Code_Unary_Operator) node).subexpression);
    if node.kind != .LITERAL return "another kind";
    if (cast(*Code_Literal) node)._s64 >= 0 return "small";
    b: String_Builder;
    print_expression(*b, node);
    text := builder_to_string(*b);
    return ifx text.count && text[0] == #char "-" then "small" else "huge";
}

all :: () -> string {
    return tprint("% % % % %", shape(compiler_get_nodes(#code it.limits["cpu"].max)), shape(compiler_get_nodes(#code it.sizes[2][0])),
                  size(compiler_get_nodes(#code 3)), size(compiler_get_nodes(#code -3)), size(compiler_get_nodes(#code 0xffff_ffff_ffff_ffff)));
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    GOT :: #run all();
    if GOT == WANTED print("PASS %\n", ID); else print("FAIL %: [%]\n", ID, GOT);
}
