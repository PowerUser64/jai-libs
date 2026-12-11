// Compares what two modules declare, through type_info. generator.jai writes a program that imports both and calls these, once
// per name. Each difference is one line: the declaration's name and both values.
#import "Basic";

// Both are types: structs by size, alignment and fields; enums by their integer type and members; the rest by what they are.
compare_types :: (name: string, $a: Type, $b: Type) {
    a_info := cast(*Type_Info) a;
    b_info := cast(*Type_Info) b;
    if a_info.type == .STRUCT && b_info.type == .STRUCT {
        structs += 1;
        compare_numbers(tprint("% size", name), size_of(a), size_of(b));
        compare_numbers(tprint("% alignment", name), alignment_of(a), alignment_of(b));
        compare_fields(name, cast(*Type_Info_Struct) a_info, cast(*Type_Info_Struct) b_info);
    } else if a_info.type == .ENUM && b_info.type == .ENUM {
        enums += 1;
        compare_enums(name, cast(*Type_Info_Enum) a_info, cast(*Type_Info_Enum) b_info);
    } else {
        other_types += 1;
        compare_text(name, describe(a_info), describe(b_info));
    }
}

compare_procedures :: (name: string, a: Type, b: Type) {
    procedures += 1;
    compare_text(name, describe(cast(*Type_Info) a), describe(cast(*Type_Info) b));
}

// Constants, by what they print as; whole numbers of different types are the same constant.
compare_constants :: (name: string, a: $A, b: $B) {
    constants += 1;
    compare_text(name, tprint("%", a), tprint("%", b));
}

different_kinds :: (name: string) {
    facts += 1;
    difference(name, "a type, procedure or constant", "another of these");
}

compare_done :: () {
    print("@@lib compared % facts: % structs (% fields), % enums (% members), % procedures, % constants, % other types; % differ\n",
        facts, structs, fields, enums, members, procedures, constants, other_types, differences);
}

is_procedure :: (T: Type) -> bool { return (cast(*Type_Info) T).type == .PROCEDURE; }

#scope_file

// How far one byte pushes a T along. The official compiler has no align_of.
Pushed :: struct(T: Type) { byte: u8; value: T; }
alignment_of :: ($T: Type) -> int {
    for type_info(Pushed(T)).members if it.name == "value" return it.offset_in_bytes;
    return -1;
}

facts, differences, structs, fields, enums, members, procedures, constants, other_types: int;

difference :: (what: string, a: string, b: string) {
    differences += 1;
    print("@@lib differs %: ours %, generated %\n", what, a, b);
}

compare_numbers :: (what: string, a: int, b: int) {
    facts += 1;
    if a != b difference(what, tprint("%", a), tprint("%", b));
}

compare_text :: (what: string, a: string, b: string) {
    facts += 1;
    if a != b difference(what, a, b);
}

// Fields by name, so that one added or missing doesn't make all the rest look different.
compare_fields :: (name: string, a: *Type_Info_Struct, b: *Type_Info_Struct) {
    for * a_field: a.members {
        if a_field.offset_in_bytes < 0 continue;  // a constant
        fields += 1;
        what := tprint("%.%", name, a_field.name);
        b_field := field_named(b, a_field.name);
        if !b_field { facts += 1; difference(what, describe(a_field.type), "nothing"); continue; }
        compare_numbers(tprint("% offset", what), a_field.offset_in_bytes, b_field.offset_in_bytes);
        compare_text(tprint("% type", what), describe(a_field.type), describe(b_field.type));
    }
    for * b_field: b.members {
        if b_field.offset_in_bytes < 0 || field_named(a, b_field.name) continue;
        facts += 1;
        difference(tprint("%.%", name, b_field.name), "nothing", describe(b_field.type));
    }
}

field_named :: (info: *Type_Info_Struct, name: string) -> *Type_Info_Struct_Member {
    for * info.members if it.offset_in_bytes >= 0 && it.name == name return it;
    return null;
}

compare_enums :: (name: string, a: *Type_Info_Enum, b: *Type_Info_Enum) {
    compare_text(tprint("% integer type", name), describe(a.internal_type), describe(b.internal_type));
    for member, i: a.names {
        members += 1;
        what := tprint("%.%", name, member);
        at := -1;
        for b.names if it == member at = it_index;
        if at < 0 { facts += 1; difference(what, tprint("%", a.values[i]), "nothing"); continue; }
        compare_numbers(what, cast(int) a.values[i], cast(int) b.values[at]);
    }
    for member, i: b.names {
        known := false;
        for a.names if it == member known = true;
        if !known { facts += 1; difference(tprint("%.%", name, member), "nothing", tprint("%", b.values[i])); }
    }
}

// A type as text. A struct or enum is its name: its contents are compared where it's declared.
describe :: (info: *Type_Info) -> string {
    if info.type == {
        case .INTEGER;
            integer := cast(*Type_Info_Integer) info;
            return tprint("%1%2", ifx integer.signed then "s" else "u", info.runtime_size * 8);
        case .FLOAT;   return tprint("float%", info.runtime_size * 8);
        case .BOOL;    return "bool";
        case .VOID;    return "void";
        case .STRING;  return "string";
        case .STRUCT;  return (cast(*Type_Info_Struct) info).name;
        case .ENUM;    return (cast(*Type_Info_Enum) info).name;
        case .POINTER; return tprint("*%", describe((cast(*Type_Info_Pointer) info).pointer_to));
        case .ARRAY;
            array := cast(*Type_Info_Array) info;
            return tprint("[%] %", array.array_count, describe(array.element_type));
        case .PROCEDURE;
            procedure := cast(*Type_Info_Procedure) info;
            b: String_Builder;
            append(*b, "(");
            for procedure.argument_types {
                if it_index append(*b, ", ");
                append(*b, describe(it));
            }
            append(*b, ")");
            for procedure.return_types {
                returned := describe(it);
                if returned != "void" print_to_builder(*b, " -> %", returned);
            }
            if procedure.procedure_flags & .IS_C_CALL append(*b, " #c_call");
            return builder_to_string(*b);
    }
    return tprint("a type of kind %", info.type);  // the official compiler has no cast from a *Type_Info to a Type
}
