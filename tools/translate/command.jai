// The command around the module: see translate.jai. In a file of its own so that the tests can call it. Only for `#run`.

#import "Basic";
#import "File";
#import "File_Utilities";
#import "Sort";
#import "String";
Translate :: #import,dir "../translate";
#load "report.jai";
#if OS != .WINDOWS Posix :: #import "POSIX";

// A compile takes 100 to 300 MB that isn't given back until this process ends: the whole repository before its conversion by hand took 31 GB.
MOST_PROGRAMS :: 40;

run_command_line :: (arguments: [] string) -> s32 {
    write, quiet, no_problems, text_only, host_only, large := false;
    output, report_path: string;
    named: [..] string;
    i := 0;
    while i < arguments.count {
        argument := arguments[i];
        i += 1;
        if argument == {
            case "-write";       write = true;
            case "-quiet";       quiet = true;
            case "-no_problems"; no_problems = true;
            case "-text_only";   text_only = true;
            case "-host_only";   host_only = true;
            case "-large";       large = true;
            case "-output"; #through;
            case "-report";
                if i >= arguments.count { print("translate: % needs a path\n", argument); return 2; }
                path := absolute(arguments[i]);
                i += 1;
                if argument == "-output" output = path; else report_path = path;
            case;
                if begins_with(argument, "-") { print("translate: no option %\n", argument); return 2; }
                array_add(*named, absolute(argument));
        }
    }
    if !named { print("translate: name the files or folders to translate. tools/translate/translate.jai has the options\n"); return 2; }

    files: [..] string;
    for named {
        if is_directory(it) collect_files(it, *files);
        else if file_exists(it) array_add(*files, it);
        else { print("translate: no file or folder %\n", it); return 2; }
    }
    if output {
        if write || named.count != 1 || !is_directory(named[0]) { print("translate: -output takes one folder, and not -write\n"); return 2; }
        if is_inside(output, named[0]) || is_inside(named[0], output) { print("translate: the output folder and the folder to translate can't hold each other\n"); return 2; }
        if file_exists(output) || is_directory(output) { print("translate: % is there already: name a new folder\n", output); return 2; }
        if !report_path report_path = tprint("%/official_compatibility.txt", output);
    }

    texts := NewArray(files.count, string);
    unreadable := 0;
    for files {
        text, ok := read_entire_file(it, log_errors = false);
        if ok texts[it_index] = text;
        else { print("%: can't be read\n", it); unreadable += 1; }
    }

    facts: Translate.Facts;
    not_compiled: [..] string;   // programs that the compiler could have said more about
    if !text_only {
        root := repository_root();
        targets: [] Translate.Target = Translate.DEFAULT_TARGETS;
        if host_only targets = Translate.Target.[.{OS, CPU}];
        programs := programs_of(files, texts, *not_compiled);
        if programs.count > MOST_PROGRAMS && !large {
            print("translate: the compiler would have to compile % programs for % systems, at up to 0.3 GB of memory each. Name fewer folders at a time, or add -large\n", programs.count, targets.count);
            return 2;
        }
        Translate.gather_facts(*facts, programs, targets, .[tprint("%/bindings", root), tprint("%/libs", root), tprint("%/ports", root)]);
    }

    if output && !copy_folder(named[0], output) return 3;

    kept, kept_error := read_kept();
    if kept_error { print("translate: %\n", kept_error); return 3; }

    report: Report;
    report.text_only = text_only;
    report.only_shown = !write && !output;
    wrongly_kept := 0;
    changed_files := 0;
    by_rule: [#run enum_highest_value(Translate.Rule) + 1] int;
    by_kind: [#run enum_highest_value(Translate.Problem_Kind) + 1] int;
    for path: files {
        text := texts[it_index];
        t := Translate.translate_text(text, path, .{facts = *facts});
        if !t.ok { print("%: not read as Jai: %\n", path, t.error); unreadable += 1; }
        for kept if it.path == path_in_repository(path) {
            if !is_as_kept(t, it.rules) { print("%: not what kept.txt says, %\n", path, it.rules); wrongly_kept += 1; }
            // Even then it isn't translated: somebody meant it to stay.
            t.edits.count = 0;
            t.changes.count = 0;
            t.text = text;
        }
        note_file(*report, path, text, t);
        for t.changes by_rule[it.rule] += 1;
        for t.problems by_kind[it.kind] += 1;
        if t.edits && !quiet print_differences(path, text, t);
        if !no_problems for t.problems print("%:%: % (%): %\n", path, it.line, it.kind, it.rule, it.message);
        if !t.edits continue;
        changed_files += 1;
        destination := "";
        if write destination = path;
        if output destination = tprint("%1%2", output, slice(path, named[0].count, path.count - named[0].count));
        if destination && !write_entire_file(destination, t.text) { print("%: can't be written\n", destination); unreadable += 1; }
    }

    print("translate: % files, % %", files.count, changed_files, ifx write || output then "changed:" else "would change:");
    total := 0;
    for count, rule: by_rule if count { print(" % %", count, cast(Translate.Rule) rule); total += count; }
    print("%\n", ifx total then "" else " nothing");
    print("translate: not translated:");
    total = 0;
    for count, kind: by_kind if count { print(" % %", count, cast(Translate.Problem_Kind) kind); total += count; }
    print("%\n", ifx total then "" else " nothing found");
    if text_only print("translate: with -text_only, what needs types wasn't decided. Its report has the list\n");
    for not_compiled array_add(*facts.failed, tprint("% (it builds other programs in #run, so it wasn't compiled)", it));
    for facts.failed { print("translate: didn't compile, so less is known about it: %\n", it); array_add(*report.failed, it); }
    if report_path && !write_entire_file(report_path, report_text(*report)) { print("%: can't be written\n", report_path); unreadable += 1; }
    if unreadable return 3;
    return ifx total || wrongly_kept || (changed_files && !write && !output) then cast(s32) 1 else 0;
}

// The lines each group of edits touches, before and after.
print_differences :: (path: string, text: string, t: Translate.Translation) {
    print("--- %\n", path);
    i := 0;
    while i < t.edits.count {
        // Edits on the same or neighbouring lines are shown together.
        from := line_start(text, t.edits[i].start);
        to := line_end(text, t.edits[i].end);
        j := i + 1;
        while j < t.edits.count && t.edits[j].start <= to { to = max(to, line_end(text, t.edits[j].end)); j += 1; }
        line := 1;
        for 0..from-1 if text[it] == #char "\n" line += 1;

        b: String_Builder;
        at := from;
        for i..j-1 {
            append(*b, slice(text, at, t.edits[it].start - at));
            append(*b, t.edits[it].text);
            at = t.edits[it].end;
        }
        append(*b, slice(text, at, to - at));
        print("@@ line %\n", line);
        print_lines("-", slice(text, from, to - from));
        print_lines("+", builder_to_string(*b,, temp));
        i = j;
    }
}

print_lines :: (mark: string, text: string) {
    rest := text;
    if !rest return;
    if rest[rest.count - 1] == #char "\n" rest.count -= 1;
    for split(rest, "\n",, temp) print("%1%2\n", mark, trim_right(it, "\r"));
}

line_start :: (text: string, at: int) -> int {
    i := at;
    while i > 0 && text[i - 1] != #char "\n" i -= 1;
    return i;
}

line_end :: (text: string, at: int) -> int {
    i := at;
    if i > 0 && text[i - 1] == #char "\n" return i;
    while i < text.count && text[i] != #char "\n" i += 1;
    return min(i + 1, text.count);
}

// kept.txt: files to leave as they are, with the rules that would change them.
Kept :: struct { path: string; rules: string; }

KEPT_FOLDER :: "tests/official/";   // the only one whose files may be kept

read_kept :: () -> [] Kept, error: string {
    text, ok := read_entire_file(tprint("%kept.txt", #filepath), log_errors = false);
    if !ok return .[], "kept.txt can't be read";
    kept, error := read_kept_text(text);
    return kept, error;
}

read_kept_text :: (text: string) -> [] Kept, error: string {
    kept: [..] Kept;
    for split(text, "\n") {
        line := trim_right(it, "\r");
        if !line || begins_with(line, "#") continue;
        found, path, rules := split_from_left(line, "\t");
        if !found || !rules return kept, tprint("kept.txt:%: no path, tab and rules", it_index + 1);
        if !begins_with(path, KEPT_FOLDER) || contains(path, "..") return kept, tprint("kept.txt:%: % isn't in %", it_index + 1, path, KEPT_FOLDER);
        array_add(*kept, .{path, rules});
    }
    return kept, "";
}

// Does the translation hold what its line in kept.txt says? Every rule that edits it is named there, and every rule named has something to say: an edit, or a
// problem where the compiler wasn't asked.
is_as_kept :: (t: Translate.Translation, rules: string) -> bool {
    named := split(rules, ",",, temp);
    for t.changes {
        found := false;
        for name: named if name == tprint("%", it.rule) found = true;
        if !found return false;
    }
    for name: named {
        found := false;
        for t.changes  if name == tprint("%", it.rule) found = true;
        for t.problems if name == tprint("%", it.rule) found = true;
        if !found return false;
    }
    return true;
}

// The path from the root of the repository that holds the file, or "" if none does.
path_in_repository :: (path: string) -> string {
    folder := path;
    while true {
        slash := find_index_from_right(folder, #char "/");
        if slash <= 0 return "";
        folder = slice(path, 0, slash);
        if is_repository(folder) return slice(path, slash + 1, path.count - slash - 1);
    }
    return "";
}

// Is the path this file's business? The same folders as .github/official-forms/check.jai.
is_source_folder :: (root: string, path: string, name: string) -> bool {
    return !(begins_with(name, ".") || name == "target" || path == tprint("%/jacket", root) && is_repository(root));
}

is_repository :: (folder: string) -> bool { return file_exists(tprint("%/build.jai", folder)) && is_directory(tprint("%/bindings", folder)); }

collect_files :: (folder: string, files: *[..] string) {
    Walk :: struct { root: string; files: *[..] string; }
    walk := Walk.{folder, files};
    visit :: (info: *File_Visit_Info, walk: *Walk) {
        path := replace(info.full_name, "\\", "/");
        if info.is_directory {
            if path != walk.root && !is_source_folder(walk.root, path, info.short_name) info.descend_into_directory = false;
        } else if ends_with(path, ".jai") array_add(walk.files, path);
    }
    first := files.count;
    visit_files(folder, true, *walk, visit, visit_files = true, visit_directories = true, visit_symlinks = false, follow_directory_symlinks = false);
    quick_sort(array_view(files.*, first), compare_strings);   // in the same order on every system
}

// Everything in `from` but build output and git's own folder. Links aren't copied: they'd reach outside.
copy_folder :: (from: string, to: string) -> bool {
    Walk :: struct { from: string; to: string; failed: int; }
    walk := Walk.{from, to, 0};
    visit :: (info: *File_Visit_Info, walk: *Walk) {
        path := replace(info.full_name, "\\", "/");
        if path == walk.from return;
        name := info.short_name;
        if info.is_directory && (name == ".git" || name == ".build" || name == ".cache" || name == "target" || path == tprint("%/jacket", walk.from) && is_repository(walk.from)) {
            info.descend_into_directory = false;
            return;
        }
        if name == ".git" return;   // a worktree or submodule has a file of that name
        destination := tprint("%1%2", walk.to, slice(path, walk.from.count, path.count - walk.from.count));
        ok := ifx info.is_directory then make_directory_if_it_does_not_exist(destination, recursive = true)
              else make_directory_if_it_does_not_exist(path_strip_filename(destination), recursive = true) && copy_file(path, destination) && copy_mode(path, destination);
        if !ok { print("%: can't be written\n", destination); walk.failed += 1; }
    }
    if !make_directory_if_it_does_not_exist(to, recursive = true) { print("%: can't be made\n", to); return false; }
    visit_files(from, true, *walk, visit, visit_files = true, visit_directories = true, visit_symlinks = false, follow_directory_symlinks = false);
    return walk.failed == 0;
}

// A script stays one that can be run. Windows has no such thing.
copy_mode :: (from: string, to: string) -> bool {
    #if OS != .WINDOWS {
        info: Posix.stat_t;
        if Posix.stat(temp_c_string(from), *info) != 0 return false;
        return Posix.chmod(temp_c_string(to), info.st_mode & 0x1FF) == 0;
    }
    return true;
}

is_inside :: (path: string, folder: string) -> bool { return path == folder || begins_with(path, tprint("%/", folder)); }

absolute :: (path: string) -> string {
    p := replace(path, "\\", "/");
    if !(begins_with(p, "/") || p.count > 2 && p[1] == #char ":") p = tprint("%/%", replace(get_working_directory(), "\\", "/"), p);
    p = Translate.normalized_path(p);
    while p.count > 1 && ends_with(p, "/") p.count -= 1;
    return p;
}

// What to compile, so that every file where it could matter is in some program. A file that others load goes with them. The test
// files of a `tests` folder are one program, as `jacket test` builds them. What tests that something doesn't compile is left alone.
programs_of :: (files: [] string, texts: [] string, not_compiled: *[..] string) -> [] Translate.Program {
    loads := NewArray(files.count, [..] int);   // by index in `files`
    is_loaded := NewArray(files.count, bool);
    for path, i: files for Translate.loaded_files(texts[i]) {
        target := Translate.normalized_path(tprint("%1%2", path_strip_filename(path), it));
        for other, k: files if other == target { array_add(*loads[i], k); is_loaded[k] = true; }
    }
    wanted := NewArray(files.count, Translate.Wanted);
    for texts wanted[it_index] = Translate.wanted_facts(it);

    reach :: (i: int, loads: [] [..] int, wanted: [] Translate.Wanted, seen: [] bool) -> Translate.Wanted {
        if seen[i] return .NOTHING;
        seen[i] = true;
        most := wanted[i];
        for loads[i] most = max(most, reach(it, loads, wanted, seen));
        return most;
    }

    metaprogram := NewArray(files.count, bool);
    for texts metaprogram[it_index] = Translate.is_metaprogram(it);

    programs, for_systems: [..] Translate.Program;
    test_folders: [..] string;
    test_programs: [..] Translate.Program;   // by index in `test_folders`
    test_wanted: [..] bool;
    for path, i: files {
        if is_loaded[i] || contains(texts[i], "// test: compile_fail") continue;
        seen := NewArray(files.count, bool,, temp);
        most := reach(i, loads, wanted, seen);
        // Compiling a program runs its #run. One that builds others there would do it, or call `exit` and end this one.
        runs := metaprogram[i];
        for loads[i] if metaprogram[it] runs = true;
        if runs { if most == .CODE array_add(not_compiled, path); continue; }
        folder := path_strip_filename(path);
        if ends_with(folder, "/tests/") && !has_main(texts[i]) {
            k := -1;
            for test_folders if it == folder k = it_index;
            if k < 0 { k = test_folders.count; array_add(*test_folders, folder); array_add(*test_programs, .{}); array_add(*test_wanted, false); }
            array_add(*test_programs[k].files, path);
            if most == .CODE test_wanted[k] = true;
            continue;
        }
        if most == .NOTHING continue;

        program: Translate.Program;
        array_add(*program.files, path);
        program.imported = contains(texts[i], "#module_parameters");   // perhaps only in a comment: importing works for any module
        if most == .CODE { array_add(*programs, program); continue; }
        for seen if it && wanted[it_index] == .SYSTEMS array_add(*program.only_for, files[it_index]);
        // The library's own module usually brings the file in, on the right systems, and is sure to compile.
        for other, k: files if ends_with(other, "/module.jai") && other != path && is_inside(path, slice(other, 0, other.count - 11)) {
            first: Translate.Program;
            array_add(*first.files, other);
            first.imported = contains(texts[k], "#module_parameters");
            first.only_for = program.only_for;
            array_add(*for_systems, first);
        }
        array_add(*for_systems, program);
    }
    for test_programs if test_wanted[it_index] array_add(*programs, it);
    array_add(*programs, ..for_systems);
    return programs;
}

has_main :: (text: string) -> bool { return begins_with(text, "main ::") || contains(text, "\nmain ::"); }

// Two folders up from this file.
repository_root :: () -> string {
    return Translate.normalized_path(tprint("%1../..", #filepath));
}
