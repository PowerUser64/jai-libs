// Writes the two halves of the ABI check from vendor/include/vst3_c_api.h. Maintainers only:
//   jaic tools/make_abi_check.jai -interp
//
// tests/abi/abi_dump.c    a C program that prints, from the header, every struct's size, alignment and field
//                         offsets and sizes (and, for numbers, whether signed, unsigned or floating), every typedef's size, the bytes of every numeric constant, enum value and IID,
//                         and every string constant
// tests/abi/dump.jai      the same table, printed from this binding's c/module.jai
//
// Both are generated from the header's list of declarations, but each takes its numbers from its own compiler: C's
// from sizeof/offsetof and the header's macros, Jai's from type_info and the generated constants. tests/abi.jai
// compares the Jai table with tests/abi/reference-*.txt, which abi_dump.c printed (see tools/check_abi.jai).
#import "Basic";
#import "String";
#import "File";
#import "Hash_Table";

HEADER :: "vendor/include/vst3_c_api.h";

Kind :: enum {
    STRUCT;
    TYPEDEF;
    CONSTANT;
    ENUM_VALUE;
    IID;
    STRING;
}

Entry :: struct {
    kind: Kind;
    c_name: string; // the C spelling: struct tag, typedef, constant
    jai_name: string; // the name in c/module.jai, as printed in the table
    fields: [..] Field; // STRUCT only
    enum_type: string; // ENUM_VALUE only: the C enum's typedef
}

Field :: struct {
    c_name: string;
    jai_name: string;
    c_type: string; // as declared, without `const`; "" for a function pointer
    is_array: bool;
}

// What a field's line says besides its offset and size: for a number, its kind (signed, unsigned or float); for a
// plain `char`, only "char", since C leaves its signedness to the platform (unsigned on Linux arm64, signed elsewhere).
Field_Kind :: enum { OTHER; NUMBER; CHAR; }

// What the header's scalar typedefs end in.
NUMBER_BASES :: string.["int8_t", "uint8_t", "int16_t", "uint16_t", "int32_t", "uint32_t", "int64_t", "uint64_t",
    "unsigned char", "int", "unsigned", "float", "double"];

typedefs: Table(string, string); // name -> what it names, for `typedef <type> <name>;` with no pointer or array

field_kind :: (f: Field) -> Field_Kind {
    if f.is_array || !f.c_type return .OTHER;
    t := f.c_type;
    if contains(t, "*") || begins_with(t, "struct ") || begins_with(t, "union ") return .OTHER;
    for 1..10 {
        found, next := table_find(*typedefs, t);
        if !found break;
        t = next;
    }
    if t == "char" return .CHAR;
    for NUMBER_BASES if t == it return .NUMBER;
    return .OTHER;
}

main :: () {
    set_working_directory(tprint("%..", #filepath));
    header, ok := read_entire_file(HEADER);
    if !ok {
        print("can't read %\n", HEADER);
        exit(1);
    }
    lines := split(header, "\n");
    for *lines if ends_with(it.*, "\r") it.count -= 1;

    entries: [..] Entry;
    i := 0;
    while i < lines.count {
        line := lines[i];
        next := ifx i + 1 < lines.count then lines[i + 1] else "";
        if (begins_with(line, "struct Steinberg_") || begins_with(line, "typedef struct Steinberg_")) && next == "{" {
            tag := slice(line, find_index_from_left(line, "Steinberg_"), line.count);
            tag = trim(tag);
            e: Entry;
            e.kind = .STRUCT;
            e.c_name = tag;
            e.jai_name = strip_name(tag);
            i += 2;
            while i < lines.count && !begins_with(lines[i], "}") {
                f := trim(lines[i]);
                i += 1;
                if !ends_with(f, ";") || f == "};" || begins_with(f, "/*") continue;
                name: string;
                c_type: string;
                is_array := false;
                marker := "(SMTG_STDMETHODCALLTYPE* ";
                at := find_index_from_left(f, marker);
                if at >= 0 {
                    rest := slice(f, at + marker.count, f.count);
                    name = slice(rest, 0, find_index_from_left(rest, ")"));
                } else {
                    f.count -= 1;
                    bracket := find_index_from_left(f, "[");
                    if bracket >= 0 { f.count = bracket; is_array = true; }
                    space := find_index_from_right(f, " ");
                    name = slice(f, space + 1, f.count);
                    c_type = trim(slice(f, 0, space));
                    if begins_with(c_type, "const ") c_type = trim(slice(c_type, 6, c_type.count - 6));
                }
                jai := strip_name(name);
                prefix := tprint("%_", e.jai_name);
                if begins_with(jai, prefix) && name != jai jai = slice(jai, prefix.count, jai.count); // union members
                array_add(*e.fields, .{ name, jai, c_type, is_array });
            }
            array_add(*entries, e);
        } else if line == "typedef enum" && next == "{" {
            values: [..] string;
            i += 2;
            while i < lines.count && !begins_with(lines[i], "}") {
                v := trim(lines[i]);
                i += 1;
                if !begins_with(v, "Steinberg_") continue;
                end := 0;
                while end < v.count && is_ident_char(v[end]) end += 1;
                array_add(*values, slice(v, 0, end));
            }
            type := trim(slice(lines[i], 1, lines[i].count - 2)); // "} Name;"
            enum_jai := strip_name(type);
            for values {
                member := strip_name(it);
                prefix := tprint("%_", enum_jai);
                assert(begins_with(member, prefix), "enum value % doesn't start with %", it, prefix);
                array_add(*entries, .{ kind = .ENUM_VALUE, c_name = it, jai_name = tprint("%.%", enum_jai, slice(member, prefix.count, member.count)), enum_type = type });
            }
        } else if begins_with(line, "typedef ") && ends_with(line, ";") && !contains(line, "(") {
            t := line;
            t.count -= 1;
            bracket := find_index_from_left(t, "[");
            if bracket >= 0 t.count = bracket;
            name := slice(t, find_index_from_right(t, " ") + 1, t.count);
            if bracket < 0 && !contains(t, "*") table_set(*typedefs, name, trim(slice(t, 8, find_index_from_right(t, " ") - 8)));
            if begins_with(name, "Steinberg_") array_add(*entries, .{ kind = .TYPEDEF, c_name = name, jai_name = strip_name(name) });
        } else if begins_with(line, "static const ") {
            eq := find_index_from_left(line, " = ");
            left := slice(line, 0, eq);
            name := slice(left, find_index_from_right(left, " ") + 1, left.count);
            jai := strip_name(name);
            kind := Kind.CONSTANT;
            if begins_with(line, "static const Steinberg_TUID ") kind = .IID;
            else if contains(line, "= \"") kind = .STRING;
            // The C header gives kPlatformString as "MAC" on every platform; c/module.jai has it per OS, tested apart.
            if name == "Steinberg_kPlatformString" {
                i += 1;
                continue;
            }
            // Result codes appear in both #if branches; the first copy of each is enough.
            dup := false;
            for entries if it.c_name == name dup = true;
            if !dup array_add(*entries, .{ kind = kind, c_name = name, jai_name = jai });
        }
        i += 1;
    }

    counts: [6] int;
    for entries counts[it.kind] += 1;
    print("structs %, typedefs %, constants %, enum values %, IIDs %, strings %\n", counts[0], counts[1], counts[2], counts[3], counts[4], counts[5]);
    assert(counts[Kind.STRUCT] > 100 && counts[Kind.IID] > 60, "header changed shape");

    c: String_Builder;
    append(*c, C_PRELUDE);
    for e: entries {
        if e.kind == {
            case .STRUCT;
                print_to_builder(*c, "    printf(\"struct %1 size @u align @u\\n\", (unsigned) sizeof(struct %2), (unsigned) ALIGNOF(struct %2));\n", e.jai_name, e.c_name);
                for f: e.fields {
                    print_to_builder(*c, "    printf(\"field %1.%2 @u size @u", e.jai_name, f.jai_name);
                    kind := field_kind(f);
                    if kind == .NUMBER append(*c, " @s");
                    if kind == .CHAR append(*c, " char");
                    print_to_builder(*c, "\\n\", (unsigned) offsetof(struct %1, %2), (unsigned) sizeof(((struct %1*) 0)->%2)", e.c_name, f.c_name);
                    if kind == .NUMBER print_to_builder(*c, ", ((%1) 1 / 2 != 0) ? \"float\" : ((%1) -1 < (%1) 0) ? \"signed\" : \"unsigned\"", f.c_type);
                    append(*c, ");\n");
                }
            case .TYPEDEF;
                print_to_builder(*c, "    printf(\"typedef %1 size @u\\n\", (unsigned) sizeof(%2));\n", e.jai_name, e.c_name);
            case .CONSTANT;
                print_to_builder(*c, "    { const void* p = &%2; bytes(\"const %1\", p, sizeof %2); }\n", e.jai_name, e.c_name);
            case .ENUM_VALUE;
                print_to_builder(*c, "    { %3 v = %2; bytes(\"enum %1\", &v, sizeof v); }\n", e.jai_name, e.c_name, e.enum_type);
            case .IID;
                print_to_builder(*c, "    bytes(\"iid %1\", %2, sizeof %2);\n", e.jai_name, e.c_name);
            case .STRING;
                print_to_builder(*c, "    printf(\"string %1 @s\\n\", %2);\n", e.jai_name, e.c_name);
        }
    }
    append(*c, "    return 0;\n}\n");

    j: String_Builder;
    append(*j, JAI_PRELUDE);
    // Which fields get a kind after their size, as abi_dump.c decides from the header's types; the kind itself comes
    // from this binding's types.
    for kind: Field_Kind.[.NUMBER, .CHAR] {
        print_to_builder(*j, "    %_FIELDS :: string.[\n", ifx kind == .NUMBER then "NUMBER" else "CHAR");
        for e: entries if e.kind == .STRUCT for f: e.fields if field_kind(f) == kind print_to_builder(*j, "        \"%.%\",\n", e.jai_name, f.jai_name);
        append(*j, "    ];\n");
    }
    for e: entries {
        if e.kind == {
            case .STRUCT; print_to_builder(*j, "    dump_struct(*b, C.%, NUMBER_FIELDS, CHAR_FIELDS);\n", e.jai_name);
            case .TYPEDEF; print_to_builder(*j, "    print_to_builder(*b, \"typedef % size @\\n\", size_of(C.%));\n", e.jai_name, e.jai_name);
            case .CONSTANT; print_to_builder(*j, "    { v := C.%1; dump_bytes(*b, \"const %1\", *v, size_of(type_of(v))); }\n", e.jai_name);
            case .ENUM_VALUE; print_to_builder(*j, "    { v := C.%1; dump_bytes(*b, \"enum %1\", *v, size_of(type_of(v))); }\n", e.jai_name);
            case .IID; print_to_builder(*j, "    { v := C.%1; dump_bytes(*b, \"iid %1\", *v, size_of(type_of(v))); }\n", e.jai_name);
            case .STRING; print_to_builder(*j, "    print_to_builder(*b, \"string % @\\n\", C.%);\n", e.jai_name, e.jai_name);
        }
    }
    append(*j, "    return builder_to_string(*b);\n}\n\n");
    append(*j, "// Every vtable's Vst3_Methods, checked against the vtable: one line per difference.\n");
    append(*j, "methods_mismatches :: () -> [..] string {\n    out: [..] string;\n");
    for e: entries if e.kind == .STRUCT && ends_with(e.c_name, "Vtbl") print_to_builder(*j, "    check_methods(*out, C.%);\n", e.jai_name);
    append(*j, "    return out;\n}\n");

    make_directory_if_it_does_not_exist("tests/abi");
    // "@" stands for a literal "%" in the templates above, which print_to_builder would read as an argument.
    write_entire_file("tests/abi/abi_dump.c", replace(builder_to_string(*c), "@", "%"));
    write_entire_file("tests/abi/dump.jai", replace(builder_to_string(*j), "@", "%"));
}

C_PRELUDE :: #string END
/* Generated by tools/make_abi_check.jai from vst3_c_api.h. Prints this C compiler's view of the header. */
#include <stddef.h>
#include <stdio.h>
#include "../../vendor/include/vst3_c_api.h"

#define ALIGNOF(T) offsetof(struct { char c; T t; }, t)

static void bytes(const char* label, const void* p, size_t n) {
    const unsigned char* b = (const unsigned char*) p;
    size_t i;
    printf("%s", label);
    printf(" ");
    for (i = 0; i < n; i++) printf("%02x", b[i]);
    printf("\n");
}

int main(void) {
END

JAI_PRELUDE :: #string END
// Generated by tools/make_abi_check.jai from vst3_c_api.h. Prints this binding's view of the header, in the format
// of abi_dump.c.
#import "Basic";
#import "String";
#import "vst3";
C :: #import "vst3/c";

#scope_file
// The official compiler has no align_of or offset_of.
After_A_Byte :: struct (T: Type) { byte: u8; value: T; }
alignment_of :: ($T: Type) -> int { return type_info(After_A_Byte(T)).members[1].offset_in_bytes; }

dump_struct :: (b: *String_Builder, $T: Type, number_fields: [] string, char_fields: [] string) {
    print_to_builder(b, "struct % size % align %\n", name_of(T), size_of(T), alignment_of(T));
    dump_fields(b, name_of(T), type_info(T), 0, number_fields, char_fields);
}

name_of :: ($T: Type) -> string { return (cast(*Type_Info_Struct) type_info(T)).name; }

dump_fields :: (b: *String_Builder, struct_name: string, info: *Type_Info_Struct, base: s64, NUMBER_FIELDS: [] string, CHAR_FIELDS: [] string) {
    for m: info.members {
        if m.flags & .CONSTANT continue;
        // An anonymous union is `using anonymous_N: union {...}` here, and its members are the struct's in C.
        if begins_with(m.name, "anonymous_") && m.type.type == .STRUCT {
            dump_fields(b, struct_name, cast(*Type_Info_Struct) m.type, base + m.offset_in_bytes, NUMBER_FIELDS, CHAR_FIELDS);
            continue;
        }
        print_to_builder(b, "field %.% % size %", struct_name, m.name, base + m.offset_in_bytes, m.type.runtime_size);
        full := tprint("%.%", struct_name, m.name);
        if array_find(CHAR_FIELDS, full) append(b, " char");
        else if array_find(NUMBER_FIELDS, full) print_to_builder(b, " %", number_kind(m.type));
        append(b, "\n");
    }
}

// What abi_dump.c prints for a number: "float", "signed" or "unsigned".
number_kind :: (info: *Type_Info) -> string {
    if info.type == .FLOAT return "float";
    if info.type == .BOOL return "unsigned";
    if info.type == .ENUM info = (cast(*Type_Info_Enum) info).internal_type;
    if info.type == .INTEGER return ifx (cast(*Type_Info_Integer) info).signed then "signed" else "unsigned";
    return tprint("not a number (%)", info.type);
}

dump_bytes :: (b: *String_Builder, label: string, p: *void, n: s64) {
    append(b, label);
    append(b, " ");
    bytes := cast(*u8) p;
    for 0..n-1 print_to_builder(b, "%", formatInt(bytes[it], base = 16, minimum_digits = 2));
    append(b, "\n");
}

Methods_Owner :: struct { using unknown: C.FUnknown; }

check_methods :: (out: *[..] string, $V: Type) {
    M :: Vst3_Methods(V, Methods_Owner);
    vi := cast(*Type_Info_Struct) type_info(V);
    mi := cast(*Type_Info_Struct) type_info(M);
    if size_of(M) != size_of(V) || mi.members.count != vi.members.count {
        array_add(out, tprint("%: % members in % bytes, against % in %", vi.name, mi.members.count, size_of(M), vi.members.count, size_of(V)));
        return;
    }
    for v, i: vi.members {
        m := mi.members[i];
        vp := cast(*Type_Info_Procedure) v.type;
        mp := cast(*Type_Info_Procedure) m.type;
        same := m.name == v.name && m.offset_in_bytes == v.offset_in_bytes && vp.argument_types.count == mp.argument_types.count
            && vp.return_types.count == mp.return_types.count && vp.procedure_flags == mp.procedure_flags;
        if same for 1..vp.argument_types.count-1 if vp.argument_types[it] != mp.argument_types[it] same = false;
        if same for vp.return_types if it != mp.return_types[it_index] same = false;
        if same && mp.argument_types[0] != type_info(*Methods_Owner) same = false;
        if !same array_add(out, tprint("%.%: % against %", vi.name, v.name, cast(Type) m.type, cast(Type) v.type));
    }
}

#scope_export
// This binding's view of the header, one line per fact, in abi_dump.c's format.
abi_dump :: () -> string {
    b: String_Builder;
END

strip_name :: (name: string) -> string {
    if begins_with(name, "Steinberg_Vst_") return slice(name, 14, name.count - 14);
    if begins_with(name, "Steinberg_") return slice(name, 10, name.count - 10);
    return name;
}

is_ident_char :: (c: u8) -> bool {
    return (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "_";
}
