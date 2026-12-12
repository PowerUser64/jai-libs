// Compares a library with the copy of it that its generator has worked in, for build_new/generate.jai, which compiles this. It only reads, and is compiled because it reads megabytes.
//
//     generated_tool <the library's folder> <the copy's folder>
//
// Prints one line for each thing that the build has to know, and others for people:
//     REPLACE <file>     a generated file that isn't what the library has
//     PROBLEM <what>     anything that a generator mustn't do, or that mustn't be in a raw module
//     END                always last
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#load "text.jai";
#load "disk.jai";
#load "generated_files.jai";
#load "../tools/raw_module.jai";

main :: () {
    args := get_command_line_arguments();
    if args.count != 3 { print("usage: generated_tool <library> <copy>\n"); exit(2); }
    library, copy := args[1], args[2];
    ours, ours_problem := library_files(library);
    theirs, theirs_problem := library_files(copy);
    if ours_problem.count   print("PROBLEM %\n", ours_problem);
    if theirs_problem.count print("PROBLEM its generator made a link: %\n", theirs_problem);
    for ours {
        old, read := read_entire_file(tprint("%/%", library, it));
        if !read { print("PROBLEM %/% can't be read\n", library, it); continue; }
        generated := is_generated(it, old);
        path := tprint("%/%", copy, it);
        if !has(theirs, it) { print("PROBLEM its generator %\n", tprint(ifx generated then "doesn't write %" else "deletes %", it)); continue; }
        new, new_read := read_entire_file(path);
        if !new_read { print("PROBLEM % can't be read\n", path); continue; }
        if generated check_generated_text(it, new);
        if old == new continue;
        if !generated { print("PROBLEM its generator changes %, which isn't generated\n", it); continue; }
        show_difference(it, old, new);
        print("REPLACE %\n", it);
    }
    for theirs if !has(ours, it) {
        if it == RAW_MODULE {
            new, new_read := read_entire_file(tprint("%/%", copy, it));
            if !new_read { print("PROBLEM %/% can't be read\n", copy, it); continue; }
            check_generated_text(it, new);
            print("% is new, with % declarations\nREPLACE %\n", it, declarations(new).count, it);
            continue;
        }
        if may_be_generated(it) print("PROBLEM its generator writes %, which isn't in the library. If it belongs there, make it first, with this line in it: % Don't edit.\n", it, GENERATED_MARK);
        else                    print("PROBLEM its generator leaves % behind. A file that it only needs as it runs goes in .build\n", it);
    }
    print("END\n");
}

check_generated_text :: (name: string, text: string) {
    if !is_generated(name, text) print("PROBLEM % doesn't begin with \"%\"\n", name, GENERATED_MARK);
    for faults_in_raw_file(text, name == RAW_MODULE) print("PROBLEM %:%\n", name, it);
}

// ---- What changed, by declaration ----

Declaration :: struct { name: string; code: string; }   // its code without comments, and with one space for any number of them

MOST_NAMES :: 20;
MOST_SHOWN :: 5;

show_difference :: (name: string, old: string, new: string) {
    print("---- % ----\n", name);
    before, after := declarations(old), declarations(new);
    added, gone, changed: [..] string;
    shown := 0;
    for a: after if !find_declaration(before, a.name) array_add(*added, a.name);
    for b: before {
        a := find_declaration(after, b.name);
        if !a { array_add(*gone, b.name); continue; }
        if a.code != b.code array_add(*changed, b.name);
    }
    list("new",     added);
    list("gone",    gone);
    list("changed", changed);
    for changed {
        if it_index == MOST_SHOWN break;
        if it == DIRECTIVES continue;
        print("  was: %\n  now: %\n", shortened(find_declaration(before, it).code), shortened(find_declaration(after, it).code));
    }
    if !added.count && !gone.count && !changed.count print("no declaration is new, gone or changed: only comments, blanks or their order\n");
    // The first lines that differ, as that can be in a comment.
    a, b := lines_of(old), lines_of(new);
    i := 0;
    while i < a.count && i < b.count && a[i] == b[i] i += 1;
    print("first at line %\n  was: %\n  now: %\n", i + 1, ifx i < a.count then shortened(a[i]) else "(the end)", ifx i < b.count then shortened(b[i]) else "(the end)");
}

list :: (what: string, names: [] string) {
    if !names.count return;
    print("% %:", names.count, what);
    for names {
        if it_index == MOST_NAMES { print(" and % more", names.count - MOST_NAMES); break; }
        print(" %", it);
    }
    print("\n");
}

shortened :: (s: string) -> string { return ifx s.count > 200 then tprint("%...", cut(s, 0, 200)) else s; }

find_declaration :: (list: [] Declaration, name: string) -> *Declaration {
    for * list if it.name == name return it;
    return null;
}

DIRECTIVES :: "(lines that begin with #)";   // layout checks, imports, scopes and loads, all together

// Those at the top of a file. A name that's there twice, as under an #if for each
// platform, is one.
declarations :: (text: string) -> [..] Declaration {
    found: [..] Declaration;
    b: String_Builder;
    name := "(the beginning)";
    depth := 0;
    for lines_of(text) {
        code := code_in(it);
        if !code.count continue;
        starts := ifx depth then "" else declared_name(code);
        if !depth && !starts.count && code[0] == #char "#" starts = DIRECTIVES;
        if starts.count {
            add_declaration(*found, name, builder_to_string(*b));
            name = copy_string(starts);
        }
        append(*b, code);
        append(*b, " ");
        in_text := false;
        for i: 0..code.count-1 {
            if code[i] == #char "\"" && (!i || code[i-1] != #char "\\") in_text = !in_text;
            if in_text continue;
            if code[i] == #char "{" depth += 1;
            if code[i] == #char "}" depth -= 1;
        }
    }
    add_declaration(*found, name, builder_to_string(*b));
    return found;
}

add_declaration :: (found: *[..] Declaration, name: string, code: string) {
    if !code.count return;
    already := find_declaration(found.*, name);
    if already { already.code = copy_string(tprint("%1%2", already.code, code)); return; }
    d: Declaration;
    d.name = name;
    d.code = code;
    array_add(found, d);
}

// A line without its comment and with single spaces. What's in quotes is as it was, as a link there has a // in it.
code_in :: (line: string) -> string {
    b: String_Builder;
    in_text, space := false;
    i := 0;
    while i < line.count {
        c := line[i];
        if !in_text {
            if c == #char "/" && i + 1 < line.count && line[i+1] == #char "/" break;
            if is_blank(c) { space = true; i += 1; continue; }
        }
        if space { append(*b, " "); space = false; }
        append(*b, cut(line, i, 1));
        if in_text && c == #char "\\" && i + 1 < line.count { append(*b, cut(line, i + 1, 1)); i += 2; continue; }
        if c == #char "\"" in_text = !in_text;
        i += 1;
    }
    return builder_to_string(*b);
}
