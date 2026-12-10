// Regenerates c/module.jai from vendor/include/clap/all.h, which includes every CLAP header, stable and draft.
// Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs libclang, as Bindings_Generator does. CLAP is types and constants only, so there is no library to point at.
//
// Three things the generator gets wrong are fixed afterwards, and the run fails if any is left:
// - String ids such as CLAP_EXT_PARAMS (`static const char X[] = "..."`) come out as zero-filled `[n] u8` arrays. They
//   become string constants, with the text read from the headers.
// - `extern const clap_plugin_entry_t clap_entry` comes out as an ordinary zero global, which would define a second,
//   empty `clap_entry` in every plugin. It's removed: a plugin exports its own (see libs/audio-plugin).
// - `static inline` helpers come out as foreign procedures with no library. They're removed, and module.jai has them in Jai.
#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Bindings_Generator";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    o.generate_library_declarations = false;
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/clap/all.h");
    o.strip_flags = 0;   // keep the static inline helpers in the output, so they can be found and removed below
    if !generate_bindings(o, "c/module.jai") exit(1);

    // The string ids, by name, from every header.
    ids: [..] [2] string;
    for file_list("vendor/include/clap", recursive = true) {
        if !ends_with(it, ".h") continue;
        text := read_entire_file(it);
        rest := text;
        while true {
            found, _, after := split_from_left(rest, "char ");
            if !found break;
            rest = after;
            // char NAME[] = "value";   with the value perhaps on the next line
            name_end := find_index_from_left(rest, "[] =");
            if name_end < 0 continue;
            name := slice(rest, 0, name_end);
            if !is_identifier(name) continue;
            value_rest := trim_left(slice(rest, name_end + 4, rest.count - name_end - 4));
            if !begins_with(value_rest, "\"") continue;
            close := find_index_from_left(value_rest, "\";");
            if close < 0 continue;
            value := slice(value_rest, 1, close - 1);
            array_add(*ids, .[name, value]);
        }
    }

    generated := read_entire_file("c/module.jai");
    lines := split(generated, "\n");
    out: String_Builder;
    replaced := 0;
    removed := 0;
    for line: lines {
        if line == "clap_entry: clap_plugin_entry_t;" {
            append(*out, "// clap_entry, the plugin's entry point, is defined by the plugin: see bindings/clap/README.md.\n");
            removed += 1;
            continue;
        }
        if contains(line, "#foreign __UnknownLib") {
            name := slice(line, 0, find_index_from_left(line, " ::"));
            print_to_builder(*out, "// %, a static inline helper in C, is in module.jai.\n", name);
            removed += 1;
            continue;
        }
        // NAME: [n] u8;   at the top level
        if line.count && line[0] != #char " " && ends_with(line, "] u8;") && contains(line, ": [") {
            name := slice(line, 0, find_index_from_left(line, ":"));
            value := "";
            found := false;
            for ids if it[0] == name { value = it[1]; found = true; break; }
            if !found { print("generate: % has no string value in the headers\n", name); exit(1); }
            // The array's length counts the terminating zero.
            length := parse_count(slice(line, name.count + 3, line.count - name.count - 3 - 5));
            if length != value.count + 1 { print("generate: % is % bytes but \"%\" is %\n", name, length, value, value.count); exit(1); }
            print_to_builder(*out, "% :: \"%\";\n", name, value);
            replaced += 1;
            continue;
        }
        append(*out, line);
        if it_index < lines.count - 1 append(*out, "\n");
    }
    result := drop_align_on_procedure_fields(builder_to_string(*out));
    if contains(result, "__UnknownLib") || contains(result, "#elsewhere") { print("generate: a foreign declaration is left in c/module.jai\n"); exit(1); }
    if !write_entire_file("c/module.jai", result) exit(1);
    print("generate: % string ids made constants, % declarations removed\n", replaced, removed);
}

is_identifier :: (s: string) -> bool {
    if !s return false;
    for 0..s.count-1 {
        c := s[it];
        if !((c >= #char "A" && c <= #char "Z") || (c >= #char "a" && c <= #char "z") || (c >= #char "0" && c <= #char "9") || c == #char "_") return false;
    }
    return true;
}

parse_count :: (s: string) -> int {
    value, ok := string_to_int(s);
    if !ok { print("generate: \"%\" isn't a number\n", s); exit(1); }
    return value;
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
