// Question: do the compiler's syntax nodes have the members, kinds and operators that the ORM's filters (`#code it.age > 3`) and its check of
// `for transaction` read? Prints those of our list that are missing, and nothing else of what is there.
#import "Basic";
#import "String";
#import "Compiler";

ID :: "nodes_members";

// A type, and the paths wanted in it. A path goes through pointers, arrays and `using`.
Wanted :: struct { type: string; paths: string; }
WANTED :: Wanted.[
    .{"Code_Node", "kind,node_flags,type,l0,c0,l1,c1"},
    .{"Code_Ident", "name,resolved_declaration"},
    .{"Code_Binary_Operator", "kind,operator_type,left,right"},
    .{"Code_Unary_Operator", "operator_type,subexpression"},
    .{"Code_Literal", "value_type,value_flags,_s64,_float64,_string,values._string,array_literal_info.array_members,struct_literal_info.arguments"},
    .{"Code_Procedure_Call", "procedure_expression,arguments_unsorted.expression,arguments_unsorted.name.name,resolved_procedure_expression"},
    .{"Code_Directive_Code", "expression"},
    .{"Code_Block", "statements"},
    .{"Code_Cast", "expression"},
    .{"Code_If", "if_flags,then_block,else_block"},
    .{"Code_For", "iteration_expression,block,ident_it.name,ident_it_index.name,for_flags"},
    .{"Code_Return", "arguments_unsorted.expression"},
    .{"Code_Declaration", "name,expression,type_inst.result"},
    .{"Code_Compound_Declaration", "comma_separated_assignment,declaration_properties.expression"},
    .{"Code_Comma_Separated_Arguments", "arguments.node"},
    .{"Code_Procedure_Header", "name,arguments.name,parameter_usings"},
    .{"Code_Using", "expression,filter_type"},
];

// The names wanted in the enum that a member has.
WANTED_NAMES :: Wanted.[
    .{"Code_Node.kind", "IDENT,LITERAL,BINARY_OPERATOR,UNARY_OPERATOR,PROCEDURE_CALL,DIRECTIVE_CODE,CAST,BLOCK,IF,FOR,WHILE,DEFER,RETURN,DECLARATION,COMPOUND_DECLARATION,COMMA_SEPARATED_ARGUMENTS,PROCEDURE_HEADER,USING"},
    .{"Code_Node.node_flags", "EXPRESSION_IS_SPREAD"},
    .{"Code_Binary_Operator.operator_type", "LOGICAL_AND,LOGICAL_OR,IS_EQUAL,IS_NOT_EQUAL,LESS_OR_EQUAL,GREATER_OR_EQUAL,SHIFT_LEFT,SHIFT_RIGHT,PLUS_ASSIGN,MINUS_ASSIGN,TIMES_ASSIGN,DIV_ASSIGN"},
    .{"Code_Unary_Operator.operator_type", "POSTFIX_DEREFERENCE"},
    .{"Code_Literal.value_type", "NUMBER,STRING,BOOLEAN,POINTER,ARRAY,STRUCT"},
    .{"Code_Literal.value_flags", "FLOAT"},
    .{"Code_If.if_flags", "IS_IFX"},
    .{"Code_For.for_flags", "POINTER"},
    .{"Code_Using.filter_type", "NONE"},
];

find :: (start: *Type_Info, path: string) -> *Type_Info {
    t := start;
    for part: split(path, ".") {
        while t {
            if t.type == .POINTER    t = (cast(*Type_Info_Pointer) t).pointer_to;
            else if t.type == .ARRAY t = (cast(*Type_Info_Array) t).element_type;
            else break;
        }
        t = member_of(t, part);
        if !t return null;
    }
    return t;
}

member_of :: (t: *Type_Info, name: string) -> *Type_Info {
    if !t || t.type != .STRUCT return null;
    for (cast(*Type_Info_Struct) t).members {
        if it.name == name return it.type;
        if it.flags & .USING {
            inner := member_of(it.type, name);
            if inner return inner;
        }
    }
    return null;
}

// type_info of each type, or null where the Compiler module has no such name.
#insert #run -> string {
    b: String_Builder;
    append(*b, "info_of :: (name: string) -> *Type_Info {\n");
    for WANTED print_to_builder(*b, "    if name == \"%1\" { #if #exists(%1) return type_info(%1); else return null; }\n", it.type);
    append(*b, "    return null;\n}\n");
    return builder_to_string(*b);
};

missing :: () -> string {
    b: String_Builder;
    count := 0;
    for WANTED {
        info := info_of(it.type);
        if !info {
            print_to_builder(*b, " %", it.type);
            count += 1;
            continue;
        }
        for path: split(it.paths, ",") if !find(info, path) {
            print_to_builder(*b, " %.%", it.type, path);
            count += 1;
        }
    }
    for WANTED_NAMES {
        found, left, right := split_from_left(it.type, #char ".");
        info := info_of(left);
        if !info continue;
        t := find(info, right);
        if !t continue;
        if t.type != .ENUM {
            print_to_builder(*b, " %(not an enum)", it.type);
            count += 1;
            continue;
        }
        for name: split(it.paths, ",") {
            has := false;
            for (cast(*Type_Info_Enum) t).names if it == name has = true;
            if has continue;
            print_to_builder(*b, " %=%", it.type, name);
            count += 1;
        }
    }
    if !count return "";
    return tprint("% missing:%", count, builder_to_string(*b));
}

ANSWER :: #run missing();

main :: () {
    if ANSWER print("FAIL %: %\n", ID, ANSWER); else print("PASS %\n", ID);
}
