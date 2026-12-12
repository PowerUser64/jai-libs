// Writes the two halves of the ABI check. Maintainers only:
//   jaic tools/make_abi_check.jai -interp
//
// tests/abi/abi_dump.c    a C program that prints, from the headers, every struct's size, alignment and field offsets,
//                         every typedef's and enum's size, every enum's values in order, the numeric constants and
//                         every URI
// tests/abi/dump.jai      the same table, printed from this binding's c/module.jai
//
// The list of declarations comes from c/module.jai (each top-level struct, alias, enum and constant, and each struct's
// fields), with C names found by mapping the headers' identifiers through tools/names.jai, and the enums' values from the
// headers' own `typedef enum` blocks. Each half takes its numbers from its own compiler: C's from sizeof, offsetof and
// the macros, Jai's from type_info and the generated constants. tests/abi.jai compares the Jai table with
// tests/abi/reference.txt, which abi_dump.c printed (see tools/check_abi.jai).
#import "Basic";
#import "String";
#import "File";
#import "Hash_Table";
#load "names.jai";

Kind :: enum { STRUCT; TYPEDEF; ENUM; CONSTANT; STRING; }

Entry :: struct {
    kind: Kind;
    jai: string;
    c: string;
    fields: [..] string;        // STRUCT: Jai field names
    values: [..] string;        // ENUM: C member names, in order
}

main :: () {
    set_working_directory(tprint("%..", #filepath));
    generated, ok := read_entire_file("c/module.jai");
    assert(ok, "run tools/generate.jai first");

    // Every C identifier of the headers, by its Jai name.
    c_names: Table(string, string);
    headers: [..] string;
    for HEADERS {
        text, read := read_entire_file(tprint("vendor/include/lv2/%", it));
        assert(read);
        array_add(*headers, text);
        i := 0;
        while i < text.count {
            if is_ident_char(text[i]) && (i == 0 || !is_ident_char(text[i - 1])) {
                start := i;
                while i < text.count && is_ident_char(text[i]) i += 1;
                word := slice(text, start, i - start);
                if begins_with(word, "LV2") table_set(*c_names, jai_name(word), word);
                continue;
            }
            i += 1;
        }
    }

    entries: [..] Entry;
    lines := split(generated, "\n");
    i := 0;
    in_uris := false;
    while i < lines.count {
        line := lines[i];
        i += 1;
        if begins_with(line, "// ---- The URIs") in_uris = true;
        if !line || !is_ident_char(line[0]) continue;
        colon := 0;
        while colon < line.count && is_ident_char(line[colon]) colon += 1;
        if colon >= line.count || (line[colon] != #char " " && line[colon] != #char ":") continue;
        name := slice(line, 0, colon);
        found, c := table_find(*c_names, name);
        assert(found, "no C name for %", name);
        rest := slice(line, colon, line.count - colon);
        e: Entry;
        e.jai = name;
        e.c = c;
        if begins_with(rest, " :: struct") {
            e.kind = .STRUCT;
            while i < lines.count && lines[i] != "}" {
                f := lines[i];
                i += 1;
                // Top-level members have one space of indent; a union's have two.
                if f.count < 2 || f[0] != #char " " || !is_ident_char(f[1]) continue;
                array_add(*e.fields, slice(f, 1, find_index_from_left(f, ":") - 1));
            }
        } else if begins_with(rest, " :: enum") {
            e.kind = .ENUM;
            e.values = enum_values(headers, c);
        } else if contains(rest, "\"") {
            assert(in_uris, "a string constant % outside the URIs", name);
            e.kind = .STRING;
        } else if begins_with(rest, " :: 0x") || begins_with(rest, " :: cast") || begins_with(rest, ": u32 :") || begins_with(rest, ": u32 :") {
            e.kind = .CONSTANT;
        } else if begins_with(rest, " :: ") {
            e.kind = .TYPEDEF;
        } else {
            assert(false, "can't tell what % is: %", name, line);
        }
        array_add(*entries, e);
    }

    counts: [5] int;
    for entries counts[it.kind] += 1;
    print("structs %, typedefs %, enums %, constants %, URIs %\n", counts[0], counts[1], counts[2], counts[3], counts[4]);
    assert(counts[Kind.STRUCT] > 40 && counts[Kind.STRING] > 400, "headers changed shape");

    c: String_Builder;
    append(*c, C_PRELUDE);
    j: String_Builder;
    append(*j, JAI_PRELUDE);
    for e: entries {
        if e.kind == {
            case .STRUCT;
                print_to_builder(*c, "    printf(\"struct %1 size @u align @u\\n\", (unsigned) sizeof(%2), (unsigned) ALIGNOF(%2));\n", e.jai, e.c);
                for f: e.fields {
                    c_field := ifx f == "_context" then "context" else f;   // the generator's name for a C++ keyword
                    print_to_builder(*c, "    printf(\"field %1.%2 @u\\n\", (unsigned) offsetof(%3, %4));\n", e.jai, f, e.c, c_field);
                }
                print_to_builder(*j, "    dump_struct(*b, C.%, \"%\");\n", e.jai, e.jai);
            case .TYPEDEF;
                print_to_builder(*c, "    printf(\"typedef %1 size @u\\n\", (unsigned) sizeof(%2));\n", e.jai, e.c);
                print_to_builder(*j, "    print_to_builder(*b, \"typedef % size @\\n\", size_of(C.%));\n", e.jai, e.jai);
            case .ENUM;
                print_to_builder(*c, "    printf(\"enum %1 size @u values @u\\n\", (unsigned) sizeof(%2), %3u);\n", e.jai, e.c, e.values.count);
                for v: e.values print_to_builder(*c, "    printf(\"enum %1 #%2 @lld\\n\", (long long) %3);\n", e.jai, it_index, v);
                print_to_builder(*j, "    dump_enum(*b, C.%, \"%\");\n", e.jai, e.jai);
            case .CONSTANT;
                print_to_builder(*c, "    printf(\"const %1 @lld\\n\", (long long) (%2));\n", e.jai, e.c);
                print_to_builder(*j, "    print_to_builder(*b, \"const % @\\n\", cast(s64) C.%);\n", e.jai, e.jai);
            case .STRING;
                print_to_builder(*c, "    printf(\"string %1 @s\\n\", %2);\n", e.jai, e.c);
                print_to_builder(*j, "    print_to_builder(*b, \"string % @\\n\", C.%);\n", e.jai, e.jai);
        }
    }
    append(*c, "    return 0;\n}\n");
    append(*j, "    return builder_to_string(*b);\n}\n");

    make_directory_if_it_does_not_exist("tests/abi");
    // "@" stands for a literal "%" in the templates above, which print_to_builder would read as an argument.
    write_entire_file("tests/abi/abi_dump.c", replace(builder_to_string(*c), "@", "%"));
    write_entire_file("tests/abi/dump.jai", replace(builder_to_string(*j), "@", "%"));
}

// The member names of the C enum typedef'd as `name`, in order, from its `typedef enum { ... } name;` block.
enum_values :: (headers: [] string, name: string) -> [..] string {
    result: [..] string;
    for text: headers {
        end := find_index_from_left(text, tprint("} %;", name));
        if end < 0 continue;
        start := find_index_from_right(slice(text, 0, end), "typedef enum");
        assert(start >= 0, "no typedef enum before %", name);
        body := slice(text, start, end - start);
        brace := find_index_from_left(body, "{");
        body = slice(body, brace + 1, body.count - brace - 1);
        for line: split(body, "\n") {
            t := trim(line);
            if !begins_with(t, "LV2") continue;
            n := 0;
            while n < t.count && is_ident_char(t[n]) n += 1;
            array_add(*result, slice(t, 0, n));
        }
        assert(result.count > 0, "% has no values", name);
        return result;
    }
    assert(false, "no enum % in the headers", name);
    return result;
}

C_PRELUDE :: #string END
/* Generated by tools/make_abi_check.jai from the LV2 headers. Prints this C compiler's view of them. */
#include <stddef.h>
#include <stdio.h>
#include "lv2/all.h"   /* with -I vendor/include */

#define ALIGNOF(T) offsetof(struct { char c; T t; }, t)

int main(void) {
END

JAI_PRELUDE :: #string END
// Generated by tools/make_abi_check.jai from the LV2 headers. Prints this binding's view of them, in the format of
// abi_dump.c.
#import "Basic";
#import "String";
C :: #import "lv2/c";

#scope_file
// The official compiler has no align_of or offset_of.
After_A_Byte :: struct (T: Type) { byte: u8; value: T; }
alignment_of :: ($T: Type) -> int { return type_info(After_A_Byte(T)).members[1].offset_in_bytes; }

dump_struct :: (b: *String_Builder, $T: Type, name: string) {
    print_to_builder(b, "struct % size % align %\n", name, size_of(T), alignment_of(T));
    info := type_info(T);
    for m: info.members {
        if m.flags & .CONSTANT continue;
        print_to_builder(b, "field %.% %\n", name, m.name, m.offset_in_bytes);
    }
}

dump_enum :: (b: *String_Builder, $T: Type, name: string) {
    info := type_info(T);
    print_to_builder(b, "enum % size % values %\n", name, size_of(T), info.values.count);
    for info.values print_to_builder(b, "enum % #% %\n", name, it_index, it);
}

#scope_export
// This binding's view of the headers, one line per fact, in abi_dump.c's format.
abi_dump :: () -> string {
    b: String_Builder;
END
