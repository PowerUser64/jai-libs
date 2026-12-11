// Regenerates c/module.jai from vendor/include/vst3_c_api.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler on PATH for Bindings_Generator. There is no archive: the header is types, constants and vtables.
//
// Bindings_Generator handles the structs, vtables, enums and numeric constants. Three kinds of declaration it can't
// emit, or would emit for this machine only, are written here instead, from the header's own text:
//   - interface IDs (`static const Steinberg_TUID X_iid = SMTG_INLINE_UID(...)`): byte order differs on Windows
//   - result codes (`Steinberg_kResultOk`, ...): COM values on Windows, small integers elsewhere
//   - string constants (`static const Steinberg_Vst_CString ... = "..."`), and kPlatformString, which is per OS
// Then the output is patched where the generator's reading of C doesn't match the ABI or reads badly in Jai:
//   - array parameters (`const Steinberg_TUID iid`, `Steinberg_Vst_String128 name`) decay to pointers in C, so they
//     become `*TUID` and `*String128`, not arrays passed by value
//   - `char16_t` is int16_t in the C header; UTF-16 code units are u16 here. `int8` is `char`, signed: s8
//   - enum members and union members lose the repeated enclosing name: `MediaTypes.kAudio`, `event.noteOn`
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";

HEADER :: "vendor/include/vst3_c_api.h";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    header, ok := read_entire_file(HEADER);
    if !ok {
        print("can't read %\n", HEADER);
        exit(1);
    }

    lines := split(header, "\n");
    for *lines if ends_with(it.*, "\r") it.count -= 1;

    // What the generator reads: the header minus the declarations handled here.
    filtered: String_Builder;
    iids: String_Builder;
    strings: String_Builder;
    results_com: String_Builder;
    results_other: String_Builder;
    iid_count, string_count, result_count := 0;
    in_result_block := false;
    com_branch := false;
    for line: lines {
        if line == "#if SMTG_COM_COMPATIBLE" && !in_result_block && iid_count == 0 && result_count == 0 && contains_next_result(lines, it_index) {
            in_result_block = true;
            com_branch = true;
        } else if in_result_block && line == "#else" {
            com_branch = false;
        } else if in_result_block && line == "#endif" {
            in_result_block = false;
        }

        if begins_with(line, "static const Steinberg_TUID ") {
            // static const Steinberg_TUID Steinberg_FUnknown_iid = SMTG_INLINE_UID (0x00000000, 0x00000000, 0xC0000000, 0x00000046);
            name, args := parse_assignment(line);
            assert(begins_with(args, "SMTG_INLINE_UID (") && ends_with(args, ")"), "unexpected IID line: %", line);
            args = slice(args, 17, args.count - 18);
            print_to_builder(*iids, "% :: #run inline_uid(%);\n", name, args);
            iid_count += 1;
            continue;
        }
        if begins_with(line, "static const Steinberg_tresult ") {
            assert(in_result_block, "result code outside the SMTG_COM_COMPATIBLE block: %", line);
            name, value := parse_assignment(line);
            if ends_with(value, "L") value.count -= 1;
            builder := ifx com_branch then *results_com else *results_other;
            // COM's codes are unsigned hex in C, wrapping into the signed tresult.
            if begins_with(value, "0x") print_to_builder(builder, "    %: tresult : #run cast,no_check(s32) cast(u32) %;\n", name, value);
            else print_to_builder(builder, "    %: tresult : %;\n", name, value);
            result_count += 1;
            continue;
        }
        if begins_with(line, "static const Steinberg_FIDString Steinberg_kPlatformString ") continue; // per OS, below
        if begins_with(line, "static const ") && contains(line, "= \"") {
            name, value := parse_assignment(line);
            print_to_builder(*strings, "% :: %;\n", name, value);
            string_count += 1;
            continue;
        }
        append(*filtered, line);
        append(*filtered, "\n");
    }
    assert(iid_count > 60 && string_count > 500 && result_count == 18, "header changed shape: % IIDs, % strings, % results", iid_count, string_count, result_count);

    make_directory_if_it_does_not_exist(".build");
    write_entire_file(".build/vst3_c_api_generator_input.h", builder_to_string(*filtered));

    o: Generate_Bindings_Options;
    o.generate_library_declarations = false; // nothing to link: no foreign procedures in this header
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, ".build/vst3_c_api_generator_input.h");
    array_add(*o.strip_prefixes, "Steinberg_Vst_");
    array_add(*o.strip_prefixes, "Steinberg_");
    o.alias_original_enum_names = false;
    if !generate_bindings(o, "c/module.jai") exit(1);

    generated, _ := read_entire_file("c/module.jai");
    out: String_Builder;
    append(*out, patch(generated));

    append(*out, "\n#scope_export\n\n// ---- Written by tools/generate.jai from the header's text, not by Bindings_Generator ----\n\n");
    append(*out, "// SMTG_COM_COMPATIBLE is _WIN32 in the header: Windows uses COM's byte order for IDs and COM's result codes.\n");
    append(*out, "#if OS == .WINDOWS {\n    SMTG_COM_COMPATIBLE :: 1;\n");
    append(*out, builder_to_string(*results_com));
    append(*out, "} else {\n    SMTG_COM_COMPATIBLE :: 0;\n");
    append(*out, builder_to_string(*results_other));
    append(*out, "}\n\n");
    append(*out, "#if OS == .WINDOWS      kPlatformString :: kPlatformStringWin;\n");
    append(*out, "else #if OS == .MACOS   kPlatformString :: kPlatformStringMac;\n");
    append(*out, "else                    kPlatformString :: kPlatformStringLinux;\n\n");
    append(*out, INLINE_UID);
    append(*out, builder_to_string(*iids));
    append(*out, "\n");
    append(*out, builder_to_string(*strings));
    write_entire_file("c/module.jai", drop_align_on_procedure_fields(builder_to_string(*out)));
    print("c/module.jai: % IIDs, % result codes, % string constants added\n", iid_count, result_count, string_count);
}

INLINE_UID :: #string END
// SMTG_INLINE_UID: the 16 bytes of an interface ID from its four 32-bit words, in this platform's order.
inline_uid :: (l1: u32, l2: u32, l3: u32, l4: u32) -> TUID #no_context {
    be :: (out: *TUID, at: int, v: u32) #no_context {
        out.*[at] = xx ((v >> 24) & 0xFF); out.*[at+1] = xx ((v >> 16) & 0xFF);
        out.*[at+2] = xx ((v >> 8) & 0xFF); out.*[at+3] = xx (v & 0xFF);
    }
    result: TUID;
    #if SMTG_COM_COMPATIBLE {
        // GUID layout: Data1 (u32), Data2 and Data3 (u16) little-endian, then Data4 as bytes.
        result[0] = xx (l1 & 0xFF);         result[1] = xx ((l1 >> 8) & 0xFF);
        result[2] = xx ((l1 >> 16) & 0xFF); result[3] = xx ((l1 >> 24) & 0xFF);
        result[4] = xx ((l2 >> 16) & 0xFF); result[5] = xx ((l2 >> 24) & 0xFF);
        result[6] = xx (l2 & 0xFF);         result[7] = xx ((l2 >> 8) & 0xFF);
    } else {
        be(*result, 0, l1);
        be(*result, 4, l2);
    }
    be(*result, 8, l3);
    be(*result, 12, l4);
    return result;
}

END

contains_next_result :: (lines: [] string, index: int) -> bool {
    return index + 1 < lines.count && begins_with(lines[index + 1], "static const Steinberg_tresult ");
}

// "static const T Steinberg_Name = value;" -> stripped name, value
parse_assignment :: (line: string) -> name: string, value: string {
    eq := find_index_from_left(line, " = ");
    assert(eq > 0 && ends_with(line, ";"), "unexpected line: %", line);
    left := slice(line, 0, eq);
    space := find_index_from_right(left, " ");
    name := slice(left, space + 1, left.count - space - 1);
    value := slice(line, eq + 3, line.count - eq - 4);
    return strip_name(name), value;
}

strip_name :: (name: string) -> string {
    if begins_with(name, "Steinberg_Vst_") return slice(name, 14, name.count - 14);
    if begins_with(name, "Steinberg_") return slice(name, 10, name.count - 10);
    return name;
}

is_ident_char :: (c: u8) -> bool {
    return (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "_";
}

// Removes `prefix` where it begins an identifier in `line`.
drop_prefix_at_word_starts :: (line: string, prefix: string) -> string {
    b: String_Builder;
    i := 0;
    while i < line.count {
        rest := slice(line, i, line.count - i);
        if (i == 0 || !is_ident_char(line[i - 1])) && begins_with(rest, prefix) && rest.count > prefix.count && is_ident_char(rest[prefix.count]) {
            i += prefix.count;
            continue;
        }
        append(*b, line[i]);
        i += 1;
    }
    return builder_to_string(*b);
}

patch :: (generated: string) -> string {
    out: String_Builder;
    enum_name := "";
    struct_name := "";
    replaced_tuid_params := 0;
    for line_in: split(generated, "\n") {
        line := line_in;
        if line == "SMTG_COM_COMPATIBLE :: 0x0;" || line == "SMTG_COM_COMPATIBLE :: 0x1;" continue; // written per OS below
        if line == "char16_t :: s16;" line = "char16_t :: u16;";
        if line == "int8 :: u8;" line = "int8 :: s8;";

        if !begins_with(line, " ") && !begins_with(line, "}") && !begins_with(line, "//") {
            space := find_index_from_left(line, " :: ");
            if space > 0 && contains(line, ":: enum ") enum_name = slice(line, 0, space);
            else if space > 0 && contains(line, ":: struct ") struct_name = slice(line, 0, space);
        }
        if line == "}" {
            enum_name = "";
            struct_name = "";
        }

        if enum_name && begins_with(line, " ") line = drop_prefix_at_word_starts(line, tprint("%_", enum_name));
        if struct_name && begins_with(line, "  ") line = drop_prefix_at_word_starts(line, tprint("%_", struct_name));

        if contains(line, "#c_call") {
            before := line;
            line = replace(line, ": TUID,", ": *TUID,");
            line = replace(line, ": TUID)", ": *TUID)");
            line = replace(line, ": String128,", ": *String128,");
            line = replace(line, ": String128)", ": *String128)");
            line = replace(line, " string: ", " string_: "); // parameter names that are a type or a keyword in Jai
            line = replace(line, " context: ", " context_: ");
            if line != before replaced_tuid_params += 1;
        }
        append(*out, line);
        append(*out, "\n");
    }
    assert(replaced_tuid_params > 60, "expected TUID parameters in every queryInterface, found %", replaced_tuid_params);
    return builder_to_string(*out);
}

// The official Jai compiler rejects `#align` on a procedure-typed field ("Invalid directive in procedure header"), which
// Bindings_Generator writes on a struct's first member when the C struct has an explicit alignment. A function pointer is
// 8-byte aligned anyway on every platform this repository targets, so dropping it moves nothing.
drop_align_on_procedure_fields :: (text: string) -> string {
    lines := split(text, "\n");
    for * line: lines {
        at := find_index_from_left(line.*, " #c_call #align ");
        if at < 0 || !ends_with(line.*, ";") continue;
        line.* = tprint("% #c_call;", slice(line.*, 0, at));
    }
    return join(..lines, separator = "\n");
}
