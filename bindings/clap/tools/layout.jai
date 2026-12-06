// Writes tests/layout_values.jai: the size, alignment and field offsets of every CLAP struct, and the value of every
// integer constant and string id, as a C compiler computes them from vendor/include. Maintainers only:
//   jaic tools/layout.jai -interp            uses `cc`
//
// The list of what to measure comes from c/module.jai, but every number comes from the C compiler, which knows nothing
// of Jai or of the generator, so the test then compares Jai's layout with C's. It writes a C program to
// .build/layout.c, which prints the test file. `-- emit-only` writes the C program and stops, for compiling it for
// other targets by hand (see the README).
#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Process";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    args := get_command_line_arguments();
    emit_only := args.count > 1 && args[args.count - 1] == "emit-only";

    generated := read_entire_file("c/module.jai");
    lines := split(generated, "\n");

    c: String_Builder;
    append(*c, #string C
#include <stdio.h>
#include <stddef.h>
#include <stdint.h>
#include "clap/all.h"
int main(void) {
C);
    out :: (c: *String_Builder, format: string, args: ..Any) { print_to_builder(c, format, ..args); }

    // Layout, from the generator's own #assert lines, whose numbers are dropped.
    structs := 0;
    fields := 0;
    for line: lines {
        if !begins_with(line, "#assert(") continue;
        inner := slice(line, 8, line.count - 8);
        if begins_with(inner, "size_of(") || begins_with(inner, "align_of(") {
            is_size := begins_with(inner, "size_of(");
            open := find_index_from_left(inner, "(");
            name := slice(inner, open + 1, find_index_from_left(inner, ")") - open - 1);
            if is_size {
                out(*c, "    printf(\"    check_size(C.%1, $zu, $zu);\\n\", sizeof(struct %1), _Alignof(struct %1));\n", name);
                structs += 1;
            }
        } else if begins_with(inner, "offset_of(") {
            comma := find_index_from_left(inner, ", \"");
            name := slice(inner, 10, comma - 10);
            field_start := comma + 3;
            field := slice(inner, field_start, find_index_from_left(slice(inner, field_start, inner.count - field_start), "\""));
            if begins_with(field, "anonymous_") continue;   // a C anonymous union has no name to take the offset of
            out(*c, "    printf(\"    check_offset(C.%1, \\\"%2\\\", $zu);\\n\", offsetof(struct %1, %2));\n", name, field);
            fields += 1;
        }
    }

    // Integer constants: enum members under their C names, and top-level constants.
    constants := 0;
    enum_name := "";
    for line: lines {
        if contains(line, " :: enum ") || contains(line, " :: enum_flags ") {
            enum_name = slice(line, 0, find_index_from_left(line, " ::"));
            continue;
        }
        if line == "}" { enum_name = ""; continue; }
        if enum_name && begins_with(line, " CLAP_") && contains(line, " :: ") {
            name := slice(line, 1, find_index_from_left(line, " ::") - 1);
            out(*c, "    printf(\"    check_constant(xx Clap_C.%1.%2, $lld);\\n\", (long long) %2);\n", enum_name, name);
            constants += 1;
            continue;
        }
        if begins_with(line, "CLAP_") && !contains(line, "\"") && !contains(line, ".{") {
            colon := find_index_from_left(line, ":");
            name := slice(line, 0, colon);
            if contains(name, " ") continue;
            if contains(line, "::") && !is_number_definition(line) continue;
            out(*c, "    printf(\"    check_constant(xx Clap_C.%1, $lld);\\n\", (long long) %1);\n", name);
            constants += 1;
        }
    }

    // String ids.
    ids := 0;
    for line: lines {
        if !begins_with(line, "CLAP_") || !contains(line, " :: \"") continue;
        name := slice(line, 0, find_index_from_left(line, " ::"));
        out(*c, "    printf(\"    check_string(C.%1, \\\"$s\\\");\\n\", %1);\n", name);
        ids += 1;
    }
    append(*c, "    return 0;\n}\n");

    make_directory_if_it_does_not_exist(".build");
    // `$` stands for C's `%`, which print would read as its own.
    write_entire_file(".build/layout.c", replace(builder_to_string(*c), "$", "%"));
    if emit_only { print("wrote .build/layout.c\n"); return; }

    cc := "cc";
    result, _, err := run_command(cc, "-std=c11", "-Ivendor/include", ".build/layout.c", "-o", ".build/layout", capture_and_return_output = true);
    if result.exit_code != 0 { print("layout: % failed:\n%\n", cc, err); exit(1); }
    ran, body := run_command("./.build/layout", capture_and_return_output = true);
    if ran.exit_code != 0 { print("layout: .build/layout failed\n"); exit(1); }
    version_result, version_text := run_command(cc, "--version", capture_and_return_output = true);
    compiler := trim(slice(version_text, 0, max(0, find_index_from_left(version_text, "\n"))));

    test: String_Builder;
    print_to_builder(*test, #string HEADER
// Generated by tools/layout.jai with %1, on %2, from the headers in vendor/include. Don't edit.
// Every number here is the C compiler's: sizeof, _Alignof and offsetof, and the constants' values as C sees them.
// % structs, % fields, % integer constants, % string ids.
#import "Basic";
#import "Extensions/Testing";
Clap_C :: #import "clap/c";

layout_matches_c :: (t: *Test) {
HEADER, compiler, HOST, structs, fields, constants, ids);
    append(*test, replace(body, "(C.", "(Clap_C."));
    append(*test, "} @test\n\n");
    append(*test, CHECKS);
    write_entire_file("tests/layout_values.jai", builder_to_string(*test));
    print("layout: wrote tests/layout_values.jai: % structs, % fields, % constants, % string ids\n", structs, fields, constants, ids);
}

#if OS == .LINUX && CPU == .X64        HOST :: "linux-x64";
else #if OS == .LINUX && CPU == .ARM64 HOST :: "linux-arm64";
else #if OS == .MACOS && CPU == .ARM64 HOST :: "macos-arm64";
else #if OS == .MACOS && CPU == .X64   HOST :: "macos-x64";
else                                   HOST :: "windows-x64";

// `NAME :: 12;` or `NAME: T : cast(T) (...)`.
is_number_definition :: (line: string) -> bool {
    rest := slice(line, find_index_from_left(line, "::") + 2, line.count);
    rest = trim(rest);
    return rest.count > 0 && ((rest[0] >= #char "0" && rest[0] <= #char "9") || rest[0] == #char "-");
}

// The checks the test makes, each naming what it checks when it fails.
CHECKS :: #string JAI
#scope_file
check_size :: ($T: Type, size: int, alignment: int) {
    expect(size_of(T) == size, tprint("size_of(%) is %, C says %", T, size_of(T), size));
    expect(align_of(T) == alignment, tprint("align_of(%) is %, C says %", T, align_of(T), alignment));
}

check_offset :: ($T: Type, $field: string, offset: int) {
    expect(offset_of(T, field) == offset, tprint("offset_of(%, \"%\") is %, C says %", T, field, offset_of(T, field), offset));
}

check_constant :: (value: s64, expected: s64, call := #caller_location) {
    expect(value == expected, tprint("the constant at tests/layout_values.jai:% is %, C says %", call.line_number, value, expected));
}

check_string :: (value: string, expected: string) {
    expect(value == expected, tprint("a string id is \"%\", C says \"%\"", value, expected));
}
JAI
