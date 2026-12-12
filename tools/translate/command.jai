// The command around the module: see translate.jai. In a file of its own so that the tests can call it. Only for `#run`.

#import "Basic";
#import "File";
#import "File_Utilities";
#import "Sort";
#import "String";
Translate :: #import,dir "../translate";
#load "report.jai";
#if OS != .WINDOWS Posix :: #import "POSIX";
Environment :: #import "Extensions/Environment";

// A compile takes 100 to 300 MB that isn't given back until this process ends: the whole repository before its conversion by hand took 31 GB.
MOST_PROGRAMS :: 40;

// How much it may take before it stops compiling more, without -large: a build server has little more than 8 GB. The last program can add 1 to 2.
MOST_MEMORY :: 6 * 1024 * 1024 * 1024;

run_command_line :: (arguments: [] string) -> s32 {
    write, quiet, no_problems, text_only, host_only, large, some_values := false;
    output, part, report_path: string;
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
            case "-some_values"; some_values = true;
            case "-output"; #through;
            case "-report";
                if i >= arguments.count { print("translate: % needs a path\n", argument); return 2; }
                path, path_error := absolute(arguments[i]);
                if path_error { print("translate: %\n", path_error); return 2; }
                i += 1;
                if argument == "-output" output = path; else report_path = path;
            case;
                if begins_with(argument, "-") { print("translate: no option %\n", argument); return 2; }
                path, path_error := absolute(argument);
                if path_error { print("translate: %\n", path_error); return 2; }
                array_add(*named, path);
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
        if is_inside(output, named[0]) { print("translate: the output folder can't be in the folder to translate\n"); return 2; }
        if file_exists(output) || is_directory(output) { print("translate: % is there already: name a new folder\n", output); return 2; }
        // The copy is made under another name, and gets its own only when it's complete.
        part = tprint("%.translate-part", output);
        if file_exists(part) || is_directory(part) { print("translate: % is there, perhaps from a run that failed: delete it first\n", part); return 2; }
        if !report_path report_path = tprint("%/official_compatibility.txt", part);
    }

    texts := NewArray(files.count, string);
    was_read := NewArray(files.count, bool);
    unreadable, unwritten := 0;
    for files {
        text, ok := read_entire_file(it, log_errors = false);
        was_read[it_index] = ok;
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
        Translate.gather_facts(*facts, programs, targets, .[tprint("%/bindings", root), tprint("%/libs", root), tprint("%/ports", root)],
            memory = ifx large then 0 else MOST_MEMORY);
    }

    if output && !copy_folder(named[0], part) { print("translate: % isn't complete\n", part); return 3; }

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
        t: Translate.Translation;
        t.error = "can't be read";
        if was_read[it_index] t = Translate.translate_text(text, path, .{facts = *facts});
        if was_read[it_index] && !t.ok { print("%: not read as Jai: %\n", path, t.error); unreadable += 1; }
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
        if !no_problems for t.problems if it.kind != .SOME_VALUES || some_values print("%:%: % (%): %\n", path, it.line, it.kind, it.rule, it.message);
        if !t.edits continue;
        changed_files += 1;
        destination := "";
        if write destination = path;
        if output destination = tprint("%1%2", part, slice(path, named[0].count, path.count - named[0].count));
        if destination && !Translate.write_safely(destination, t.text) { print("%: can't be written. Is it read-only, or is there a %.translate-part beside it?\n", destination, path_filename(destination)); unwritten += 1; }
    }

    print("translate: % files, % %", files.count, changed_files, ifx write || output then "changed:" else "would change:");
    total := 0;
    for count, rule: by_rule if count { print(" % %", count, cast(Translate.Rule) rule); total += count; }
    print("%\n", ifx total then "" else " nothing");
    print("translate: not translated:");
    total = 0;
    for count, kind: by_kind if count && kind != xx Translate.Problem_Kind.SOME_VALUES { print(" % %", count, cast(Translate.Problem_Kind) kind); total += count; }
    print("%\n", ifx total then "" else " nothing found");
    differing := by_kind[Translate.Problem_Kind.SOME_VALUES];
    if differing print("translate: % places give another result there for some values, such as a NaN. -some_values and the report list them\n", differing);
    if text_only print("translate: with -text_only, what needs types wasn't decided. Its report has the list\n");
    for not_compiled array_add(*facts.failed, tprint("% (it builds other programs in #run, so it wasn't compiled)", it));
    for facts.failed { print("translate: didn't compile, so less is known about it: %\n", it); note_failed(*report, it); }
    if !total && !facts.failed print("translate: that isn't proof that it works on the official compiler: only a run there is. The README lists known misses\n");
    if report_path && !Translate.write_safely(report_path, report_text(*report)) { print("%: can't be written\n", report_path); unwritten += 1; }
    if output {
        // A file that isn't read as Jai doesn't stop it: it's in the copy as it was, and its library is `unknown` in the report.
        if unwritten print("translate: % isn't complete, so it keeps that name\n", part);
        else if !file_move(part, output) { print("translate: % can't be renamed to %\n", part, output); unwritten += 1; }
    }
    if unreadable || unwritten return 3;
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
    Walk :: struct { from: string; folders, files: [..] string; }   // relative, with a slash before
    walk: Walk;
    walk.from = from;
    visit :: (info: *File_Visit_Info, walk: *Walk) {
        path := replace(info.full_name, "\\", "/");
        if path == walk.from return;
        name := info.short_name;
        if info.is_directory && (name == ".git" || name == ".build" || name == ".cache" || name == "target" || path == tprint("%/jacket", walk.from) && is_repository(walk.from)) {
            info.descend_into_directory = false;
            return;
        }
        if name == ".git" return;   // a worktree or submodule has a file of that name
        within := copy_string(slice(path, walk.from.count, path.count - walk.from.count));
        array_add(ifx info.is_directory then *walk.folders else *walk.files, within);
    }
    // All of it before anything is written, so the copy can't be among it.
    visit_files(from, true, *walk, visit, visit_files = true, visit_directories = true, visit_symlinks = false, follow_directory_symlinks = false);

    if !make_directory_if_it_does_not_exist(to, recursive = true) { print("%: can't be made\n", to); return false; }
    failed := 0;
    for walk.folders if !make_directory_if_it_does_not_exist(tprint("%1%2", to, it), recursive = true) { print("%1%2: can't be made\n", to, it); failed += 1; }
    for walk.files {
        source, destination := tprint("%1%2", from, it), tprint("%1%2", to, it);
        ok := make_directory_if_it_does_not_exist(path_strip_filename(destination), recursive = true) && copy_file(source, destination) && copy_mode(source, destination);
        if !ok { print("%: can't be written\n", destination); failed += 1; }
    }
    return failed == 0;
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

// Without links in it. For what isn't there yet, of the nearest folder that is. On Windows links stay: there the copy's list of files is made before the copy is.
real_path :: (path: string) -> string {
    #if OS != .WINDOWS {
        there := path;
        while there.count > 1 {
            resolved: [4097] u8;   // PATH_MAX and a zero
            if Posix.realpath(temp_c_string(there), resolved.data) {
                return tprint("%1%2", to_string(resolved.data), slice(path, there.count, path.count - there.count));
            }
            slash := find_index_from_right(there, #char "/");
            if slash <= 0 break;
            there = slice(there, 0, slash);
        }
    }
    return path;
}

is_inside :: (path: string, folder: string) -> bool { return path == folder || begins_with(path, tprint("%/", folder)); }

// A relative path is meant from where the command was started. By the time this runs, the working folder is this file's, and only PWD still says it.
absolute :: (path: string) -> string, error: string {
    whole, error := absolute_from(path, Environment.environment_variable("PWD"), command_line());
    return whole, error;
}

absolute_from :: (path: string, pwd: string, command_line: [] string) -> string, error: string {
    p := replace(path, "\\", "/");
    if !is_absolute_path(p) {
        started_in := replace(pwd, "\\", "/");
        refused := check_start(started_in, command_line);
        if refused return "", tprint("% is relative, and %. Give its whole path", path, refused);
        p = tprint("%/%", started_in, p);
    }
    p = Translate.normalized_path(p);
    while p.count > 1 && ends_with(p, "/") p.count -= 1;
    return real_path(p), "";   // the compiler names files without links, and what it says is found by name
}

is_absolute_path :: (path: string) -> bool { return begins_with(path, "/") || path.count > 2 && path[1] == #char ":"; }

// Why PWD can't be used, or "". A program that starts this in another folder may have left the variable as it was: where the system tells the command line, the source file
// in it has to be found from there.
check_start :: (started_in: string, command_line: [] string) -> string {
    if !started_in || !is_absolute_path(started_in) || !is_directory(started_in) return "PWD doesn't say where this was started";
    #if OS == .LINUX {
        if !command_line return "/proc/self/cmdline can't be read";
        for command_line {
            if !ends_with(it, ".jai") continue;
            if !is_absolute_path(it) && !file_exists(tprint("%/%", started_in, it)) return tprint("PWD says %, and this was started elsewhere", started_in);
            break;
        }
    }
    return "";
}

// The compiler's own, with its name first. Only on Linux, and empty where it can't be read.
command_line :: () -> [] string {
    #if OS == .LINUX {
        // A file there has no size, so read_entire_file would read nothing.
        line: [16384] u8;
        file := Posix.open("/proc/self/cmdline", Posix.O_RDONLY);
        if file < 0 return .[];
        defer Posix.close(file);
        count := Posix.read(file, line.data, line.count);
        if count <= 0 return .[];
        words := split(string.{count, line.data}, "\0",, temp);
        for * words it.* = copy_string(it.*,, temp);
        return words;
    }
    return .[];
}

// What to compile, so that every file where it could matter is in some program. A file that others load goes with them. The test
// files of a `tests` folder are one program, as `jacket test` builds them. What tests that something doesn't compile is left alone.
programs_of :: (files: [] string, texts: [] string, not_compiled: *[..] string) -> [] Translate.Program {
    loads := NewArray(files.count, [..] int);   // by index in `files`
    is_loaded := NewArray(files.count, bool);
    for path, i: files for Translate.loaded_files(texts[i]) {
        target := Translate.normalized_path(tprint("%1%2", path_strip_filename(path), it));
        for other, k: files if other == target {
            array_add(*loads[i], k);
            // A tool may load a file of the tests, and the other tests need it all the same.
            folder := path_strip_filename(other);
            if !(ends_with(folder, "/tests/") && !has_main(texts[k]) && path_strip_filename(path) != folder) is_loaded[k] = true;
        }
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
        if is_loaded[i] || contains(texts[i], "// test: compile_fail") || contains(path, "/compile_fail/") continue;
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
    // What users import first, in case the memory doesn't last.
    sorted: [..] Translate.Program;
    for imported: bool.[true, false] for programs {
        _, rest := library_of(it.files[0]);
        if (place_of(rest) == "module") == imported array_add(*sorted, it);
    }
    for test_programs if test_wanted[it_index] array_add(*sorted, it);
    array_add(*sorted, ..for_systems);
    return sorted;
}

has_main :: (text: string) -> bool { return contains(text, "main") && Translate.declares_main(text); }

// Two folders up from this file.
repository_root :: () -> string {
    return Translate.normalized_path(tprint("%1../..", #filepath));
}
