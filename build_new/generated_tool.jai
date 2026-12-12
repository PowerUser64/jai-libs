// Compares a library with the copy of it that its generator has worked in, for build_new/generate.jai, which compiles this. It only reads, and is compiled because it reads megabytes.
//
//     generated_tool <the repository> <the copy's folder> <the library, such as bindings/zstd>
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
    if args.count != 4 { print("usage: generated_tool <repository> <copy> <library>\n"); exit(2); }
    library, copy := copy_string(tprint("%/%", args[1], args[3])), copy_string(tprint("%/%", args[2], args[3]));
    ours, ours_problem := library_files(library);
    theirs, theirs_problem := files_after_generator(copy);
    if ours_problem.count   print("PROBLEM %\n", ours_problem);
    if theirs_problem.count print("PROBLEM its generator made a link: %\n", theirs_problem);
    // A link to the library's own file would be the same as it without having been generated.
    for theirs if link_at(tprint("%/%", copy, it)) != .NOT_A_LINK print("PROBLEM its generator made a link: %\n", it);
    script := read_entire_file(tprint("%/tools/generate.jai", library));
    listed := files_it_writes(script);
    for listed if !has(ours, it) && !has(theirs, it) print("PROBLEM tools/generate.jai says that it writes %, and doesn't\n", it);
    for ours {
        old, read := read_entire_file(tprint("%/%", library, it));
        if !read { print("PROBLEM %/% can't be read\n", library, it); continue; }
        new: string;
        there := has(theirs, it);
        if there {
            new, read = read_entire_file(tprint("%/%", copy, it));
            if !read { print("PROBLEM %/% can't be read\n", copy, it); continue; }
        }
        replace, problem := judge_file(it, *old, ifx there then *new else null, listed);
        if problem.count print("PROBLEM %\n", problem);
        if there && is_generated(it, old) check_generated_text(it, new);
        if replace { show_difference(it, old, new); print("REPLACE %\n", it); }
    }
    for theirs if !has(ours, it) {
        new, read := read_entire_file(tprint("%/%", copy, it));
        if !read { print("PROBLEM %/% can't be read\n", copy, it); continue; }
        replace, problem := judge_file(it, null, *new, listed);
        if problem.count print("PROBLEM %\n", problem);
        if replace { check_generated_text(it, new); print("% is new, with % declarations\nREPLACE %\n", it, declarations(new).count, it); }
    }
    compare_the_rest(args[1], args[2], args[3]);
    print("END\n");
}

// The generator was given more than its library: the archives, the headers of what it needs, and the repository's tools. Those must be as they were, and nothing new beside them.
compare_the_rest :: (repository: string, copy: string, library: string) {
    files: [..] string;
    problem := add_files_below(copy, "", *files);
    if problem.count print("PROBLEM its generator made a link: %\n", problem);
    of_library, its_archives := tprint("%/", library), tprint("%/lib/", library);
    for files {
        if begins(it, of_library) && !begins(it, its_archives) continue;    // which main has looked at
        if holds(it, "/.build/") continue;
        a, a_read := read_entire_file(tprint("%/%", copy, it));
        there := file_exists(tprint("%/%", repository, it));
        b, b_read := "", true;
        if there b, b_read = read_entire_file(tprint("%/%", repository, it));
        if !a_read || !b_read { print("PROBLEM % can't be read\n", it); continue; }
        if !there      print("PROBLEM its generator leaves % behind, outside what it may write\n", it);
        else if a != b print("PROBLEM its generator changes %, outside what it may write\n", it);
        free(a);
        if there free(b);
    }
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
