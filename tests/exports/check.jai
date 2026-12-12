// Does each library export what it means to, and nothing else? A `#scope_export` too early once made tree-sitter's imports and a counter public, and every program could trip
// over them. The public names of each module that a user can import are in lists/<library>.txt. From the repository's root, with Jacket and the archives (`jaic build.jai -interp -- libs`):
//
//     jaic tests/exports/check.jai                  compare every library with its list
//     jaic tests/exports/check.jai - zstd dsp       these
//     jaic tests/exports/check.jai - -write [...]   write the lists again. Then read the diff: each new line is a promise to users
//
// A name is public if a program that imports only that module has it. All words of the library's own files are tried, so nothing has to be declared in a particular way to be
// found. What a module imports without a name doesn't become public through it. Each is tried for Linux, Windows and macOS. The raw C modules, `x/c`, are left out: they're
// generated, and meant to be public as a whole.
//
// All modules are asked about in one program for each system, each from a small module of its own in .build/exports, which imports only that one. A program for each of them
// gives the same answers, and took 16 GB where this takes 3 (2026-12-12, 46 modules): Jacket doesn't give a workspace's memory back. If the program doesn't compile, the
// modules are asked in halves, down to the one that's at fault.
//
// What it passes over: a name that isn't written as one word in the library's files, as when #insert puts it together; one that every program has already, or that's in KEYWORDS below;
// another overload of a name that's listed, and operators; members of a struct or an enum; and what a name is or means, beyond "a module" and "a variable".
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Hash_Table";
#import "Sort";
#import "String";

SYSTEMS :: string.["linux", "windows", "macos"];

// Folders of a library that aren't modules for users.
NOT_MODULES :: string.["c", "tests", "examples", "tools", "vendor", "benches", "target", "lib", "data", ".build"];

// Not looked at: libs/shell is paused. libs/uniform/upstream is another project's code, which libs/uniform uses. sqlite/orm/json is the ORM's own: what users
// are to have of it is public in sqlite/orm.
LEFT_OUT :: string.["shell", "uniform/upstream", "sqlite/orm/json"];

// Words that can't be asked about with #exists.
KEYWORDS :: string.["if", "ifx", "else", "then", "while", "for", "case", "break", "continue", "return", "struct", "union", "enum", "enum_flags", "using", "cast", "xx", "null", "true", "false", "void", "defer", "inline", "no_inline",
    "remove", "push_context", "size_of", "type_of", "type_info", "initializer_of", "is_constant", "context", "interface", "operator", "code_of", "it", "it_index", "main", "align_of", "offset_of",
    "bool", "string", "int", "float", "float16", "float32", "float64", "s8", "s16", "s32", "s64", "u8", "u16", "u32", "u64", "Type", "Any", "Code"];

// What fixtures/ has for users. The neighbour has a name that's only a word in a comment of the other: it would be in that one's list too if two modules got into each other's way here.
EXAMPLE :: #string END
== example_exports
Color
Example
Shown_Module (a module)
loaded_after_a_module_scope
not_on_macos linux windows
only_on_linux linux
only_on_windows windows
shown
shown_count (a variable)
== example_neighbour
only_the_neighbours
END

Public :: struct { name: string; systems: int; kind: string; }   // systems: a bit for each of SYSTEMS

// A module to ask about. Without a name, it's what every program has.
Asked :: struct {
    name: string;
    library: string;
    words: [..] string;
    kinds: Table(string, string);   // what the first column says of some words
    found: [SYSTEMS.count] [..] string;
    problem: string;
}

root: string;

#run,stallable {
    set_build_options_dc(.{do_output = false});
    root = tprint("%/../..", trim_right(path_strip_filename(#filepath), "/"));
    words := get_build_options().compile_time_command_line;
    write := false;
    wanted: [..] string;
    for words if it == "-write" write = true; else array_add(*wanted, it);

    asked: [..] *Asked;
    everywhere := New(Asked);   // asked[0], with every word of the others
    array_add(*asked, everywhere);
    if !wanted.count for string.["example_exports", "example_neighbour"] add_modules(*asked, tprint("%/tests/exports/fixtures/%", root, it), it);
    libraries: [..] string;
    for group: string.["bindings", "libs", "ports"] for names_in(tprint("%/%", root, group)) {
        folder := tprint("%/%/%", root, group, it);
        if !file_exists(tprint("%/jai-libs.toml", folder)) || array_find(LEFT_OUT, it) || (wanted.count && !array_find(wanted, it)) continue;
        array_add(*libraries, it);
        add_modules(*asked, folder, it);
    }
    seen: Table(string, bool);
    for asked for word: it.words if !table_contains(*seen, word) { table_set(*seen, word, true); array_add(*everywhere.words, word); }
    for SYSTEMS ask(asked, it_index);
    if everywhere.problem.count { print("FAILED: %, with no library in it\n", everywhere.problem); exit(1); }

    if !wanted.count {
        now := join(listing(asked, "example_exports"), listing(asked, "example_neighbour"));
        if compare("the fixture", EXAMPLE, now) { print("FAILED: this check is wrong about its own fixture\n"); exit(1); }
    }
    modules, wrong := 0;
    for libraries {
        now := listing(asked, it, *modules, *wrong);
        path := tprint("%/tests/exports/lists/%.txt", root, it);
        if write { make_directory_if_it_does_not_exist(path_strip_filename(path)); write_entire_file(path, now); continue; }
        if !file_exists(path) { print("FAILED %: there's no tests/exports/lists/%.txt. Write it with: jaic tests/exports/check.jai - -write %\n", it, it, it); wrong += 1; continue; }
        wrong += compare(it, replace(read_entire_file(path), "\r", ""), now);
    }
    if libraries.count < ifx wanted.count then wanted.count else 30 { print("only % libraries found\n", libraries.count); exit(1); }
    print("%: % modules of % libraries%\n", ifx wrong then "FAILED" else "OK", modules, libraries.count, ifx write then ", written" else "");
    if wrong exit(1);
}

add_modules :: (asked: *[..] *Asked, folder: string, library: string) {
    for modules_in(folder, library) {
        one := New(Asked);
        one.name = it;
        one.library = library;
        collect_words(folder, *one.words, *one.kinds);
        quick_sort(one.words, compare_strings);
        array_add(asked, one);
    }
}

// A library's list, as it is now.
listing :: (asked: [] *Asked, library: string, modules: *int = null, wrong: *int = null) -> string {
    b: String_Builder;
    for module: asked if module.name.count && module.library == library {
        if module.problem.count { print("FAILED %: %\n", module.name, module.problem); if wrong wrong.* += 1; continue; }
        if modules modules.* += 1;
        print_to_builder(*b, "== %\n", module.name);
        for public_names(module, asked[0]) {
            print_to_builder(*b, "%", it.name);
            if it.kind.count print_to_builder(*b, " (%)", it.kind);
            if it.systems != 7 for system: SYSTEMS if it.systems & (1 << it_index) print_to_builder(*b, " %", system);
            append(*b, "\n");
        }
    }
    return builder_to_string(*b);
}

// Says each line that's in one and not in the other. Returns how many.
compare :: (library: string, listed: string, now: string) -> int {
    differences := 0;
    tell :: (library: string, these: string, those: string, what: string) -> int {
        known: Table(string, bool);
        for in_sections(those) table_set(*known, it, true);
        n := 0;
        for in_sections(these) if !table_contains(*known, it) { print("FAILED %: %\n", it, what); n += 1; }
        return n;
    }
    differences += tell(library, now, listed, "public, and not in the list. Hide it with #scope_module or #scope_file, or add it with -write if users are to have it");
    differences += tell(library, listed, now, "in the list, and not public any more. If it's meant to go, users need to be told, and -write takes it out");
    return differences;
}

// Each line with its module before it.
in_sections :: (text: string) -> [..] string {
    lines: [..] string;
    module := "";
    for split(text, "\n") if it.count {
        if begins_with(it, "== ") module = advance(it, 3);
        else array_add(*lines, tprint("% %", module, it));
    }
    return lines;
}

names_in :: (folder: string) -> [..] string {
    names: [..] string;
    visit_files(folder, false, *names, (info: *File_Visit_Info, names: *[..] string) {
        if info.is_directory array_add(names, copy_string(info.short_name));
    }, visit_files = false, visit_directories = true);
    quick_sort(names, compare_strings);
    return names;
}

// "sqlite", "sqlite/orm": the library's own module and those in folders below it.
modules_in :: (folder: string, name: string) -> [..] string {
    modules: [..] string;
    if array_find(LEFT_OUT, name) return modules;
    if file_exists(tprint("%/module.jai", folder)) array_add(*modules, name);
    for names_in(folder) if !array_find(NOT_MODULES, it) array_add(*modules, ..modules_in(tprint("%/%", folder, it), tprint("%/%", name, it)));
    return modules;
}

// What the module gives, and not every program has.
public_names :: (module: *Asked, everywhere: *Asked) -> [..] Public {
    names: [..] Public;
    for 0..SYSTEMS.count - 1 {
        system_bit := 1 << it;
        for word: module.found[it] {
            if array_find(everywhere.found[it], word) continue;
            known := false;
            for * n: names if n.name == word { n.systems |= system_bit; known = true; }
            if !known { kind := table_find_pointer(*module.kinds, word); array_add(*names, .{word, system_bit, ifx kind then kind.* else ""}); }
        }
    }
    quick_sort(names, (a: Public, b: Public) -> int { return compare_strings(a.name, b.name); });
    return names;
}

// Every word of the library's files. And what the first column says of some: that it's an imported module, or a variable.
collect_words :: (folder: string, words: *[..] string, kinds: *Table(string, string)) {
    seen: Table(string, bool);
    for file_list(folder, recursive = true) {
        if !ends_with(it, ".jai") continue;
        inside := advance(it, folder.count + 1);
        skip := false;
        for part: split(replace(inside, "\\", "/"), "/") if array_find(NOT_MODULES, part) skip = true;
        if skip continue;
        for line: split(read_entire_file(it), "\n") {
            i := 0;
            first := true;
            while i < line.count {
                if !is_alpha(line[i]) && line[i] != #char "_" { i += 1; continue; }
                start := i;
                while i < line.count && (is_alnum(line[i]) || line[i] == #char "_") i += 1;
                word := string.{i - start, line.data + start};
                if first {
                    rest := trim_left(string.{line.count - i, line.data + i});
                    if begins_with(rest, "::") && begins_with(trim_left(advance(rest, 2)), "#import") table_set(kinds, word, "a module");
                    else if begins_with(rest, ":") && !begins_with(rest, "::") && start == 0         table_set(kinds, word, "a variable");
                    first = false;
                }
                if table_contains(*seen, word) || array_find(KEYWORDS, word) continue;
                table_set(*seen, word, true);
                array_add(words, word);
            }
        }
    }
}

// Asks what each module gives, for one system, into `found` or `problem`.
ask :: (asked: [] *Asked, system: int) {
    problem := ask_together(asked, system);
    if !problem.count return;
    if asked.count == 1 { if !asked[0].problem.count asked[0].problem = tprint("for %: %", SYSTEMS[system], problem); return; }
    half := asked.count / 2;
    ask(array_view(asked, 0, half), system);
    ask(array_view(asked, half, asked.count - half), system);
}

// One program, with a module for each in `asked` that imports only that one, or nothing. It declares Asking_<number>_<word> for each word that's a name there, and the compiler's
// messages name those. Asking in #run wouldn't do: what runs there is compiled for this system, whatever the target is.
ask_together :: (asked: [] *Asked, system: int) -> problem: string {
    folder := tprint("%/.build/exports", root);
    make_directory_if_it_does_not_exist(folder, recursive = true);
    program: String_Builder;
    for module, number: asked {
        array_reset(*module.found[system]);
        b: String_Builder;
        if module.name.count print_to_builder(*b, "#import \"%\";\n", module.name);
        for module.words print_to_builder(*b, "#if #exists(%1) Asking_%2_%1 :: 1;\n", it, number);
        print_to_builder(*b, "Asking_%_ :: 1;\n", number);
        path := tprint("%/ask_%.jai", folder, number);
        if !write_entire_file(path, builder_to_string(*b)) return tprint("% can't be written", path);
        print_to_builder(*program, "Ask_% :: #import,file \"%\";\n", number, path);
    }
    append(*program, "main :: () {}\n");

    w := compiler_create_workspace("exports");
    o := get_build_options(w);
    o.output_type = .NO_OUTPUT;
    o.compile_time_command_line = .[];
    if SYSTEMS[system] == {
        case "linux";   o.os_target = .LINUX;
        case "windows"; o.os_target = .WINDOWS;
        case "macos";   o.os_target = .MACOS;
    }
    paths: [..] string;
    for string.["bindings", "libs", "ports", "tests/exports/fixtures"] array_add(*paths, tprint("%/%", root, it));
    array_add(*paths, ..o.import_path);
    o.import_path = paths;
    set_build_options(o, w);
    compiler_begin_intercept(w);
    add_build_string(builder_to_string(*program), w);
    ended := NewArray(asked.count, int);
    good := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .TYPECHECKED for (cast(*Message_Typechecked) message).declarations {
            name := it.expression.name;
            if !begins_with(name, "Asking_") continue;
            rest := advance(name, 7);
            underscore := find_index_from_left(rest, "_");
            number := string_to_int(slice(rest, 0, underscore));
            word := advance(rest, underscore + 1);
            if word.count array_add(*asked[number].found[system], copy_string(word)); else ended[number] += 1;
        }
        if message.kind == .COMPLETE { good = (cast(*Message_Complete) message).error_code == .NONE; break; }
    }
    compiler_end_intercept(w);
    if !good return "a program that imports it doesn't compile";
    for ended if it != 1 return tprint("the program that asks gave % answers instead of one", it);
    return "";
}
