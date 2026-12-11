// build_meta.jai: a prototype of jai-libs' future build system (docs/BUILD_PLAN.md), written so that the same file
// runs on both Jai compilers. It does all its work at compile time and writes no executable of its own.
//
//     <compiler> build_meta.jai - list           one line per library under fixture/
//     <compiler> build_meta.jai - imports        check each library's imports against its jai-libs.toml
//     <compiler> build_meta.jai - test <lib>     find, build and run one library's @test procedures
//     <compiler> build_meta.jai - all            all of the above, compared with fixture/expected.txt
//     <compiler> build_meta.jai                  the same as "- all"
//
// Anything that compiles fixture code runs in a child compiler (this compiler, started again with this file and a
// "worker-..." command), because a failed workspace makes the whole compile fail on both compilers: one broken library
// must not hide the others' results. Output is our own text only (see README.md).

#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

COMPILE_TIMEOUT_MS :: 300_000;
TEST_TIMEOUT_MS    :: 20_000;
WORKER             :: "@@meta ";  // lines a child prints for us start with this

Fixture_Library :: struct {
    folder: string;      // the folder under fixture/
    name: string;
    version: string;
    needs: [..] string;
    problem: string;     // set when jai-libs.toml couldn't be read
}

here: string;            // this file's folder, ending in "/"
fixture: string;         // here + "fixture"
out_root: string;        // here + ".out"
libraries: [..] Fixture_Library;
results: [..] string;    // every PASS, FAIL and LIB line printed, for the comparison in "all"

#run,stallable build_meta();

build_meta :: () {
    set_build_options_dc(.{do_output = false});
    here = folder_of(#filepath);
    fixture = tprint("%fixture", here);
    out_root = tprint("%.out", here);

    words := metaprogram_words();
    if !words.count words = string.["all"];  // no arguments: everything
    command := words[0];
    find_libraries();

    if command == "worker-imports" && words.count == 2 { worker_imports(words[1]); return; }
    if command == "worker-tests"   && words.count == 2 { worker_tests(words[1]);   return; }

    make_directory_if_it_does_not_exist(out_root);
    start := seconds_since_init();
    if command == "list" && words.count == 1 {
        print("=== build_meta list: % libraries in fixture/ ===\n", libraries.count);
        list_libraries();
    } else if command == "imports" && words.count == 1 {
        print("=== build_meta imports: % libraries ===\n", libraries.count);
        for libraries check_imports(it);
    } else if command == "test" && words.count == 2 {
        library := find_library(words[1]);
        if !library { print("FAIL test %: no library with that folder name in fixture/\n", words[1]); exit(1); }
        print("=== build_meta test % ===\n", library.folder);
        run_tests(library);
    } else if command == "all" && words.count == 1 {
        print("=== build_meta all: % libraries, OS=% CPU=% ===\n", libraries.count, OS, CPU);
        list_libraries();
        for libraries check_imports(it);
        for libraries run_tests(*it);
        if !compare_with_expected(start) exit(1);
        return;
    } else {
        usage();
        exit(2);
    }
    print_counts(command, start);
}

usage :: () {
    print("usage: <compiler> build_meta.jai - list | imports | test <library> | all\n");
}

// What follows a lone "-". Both compilers give only those words; drop up to a "-" in case one ever gives more.
metaprogram_words :: () -> [] string {
    all := get_build_options().compile_time_command_line;
    for all if it == "-" return array_view(all, it_index + 1);
    return all;
}

emit_result :: (line: string) {
    print("%\n", line);
    array_add(*results, copy_string(line));
}

print_counts :: (command: string, start: float64) {
    pass, fail := count_results();
    print("=== % done: % PASS, % FAIL in % ms ===\n", command, pass, fail, milliseconds_since(start));
}

count_results :: () -> int, int {
    pass, fail: int;
    for results {
        if begins(it, "PASS ") pass += 1;
        if begins(it, "FAIL ") fail += 1;
    }
    return pass, fail;
}

milliseconds_since :: (start: float64) -> int { return cast(int) ((seconds_since_init() - start) * 1000); }

// ---------------------------------------------------------------------------------------------------------------
// Libraries and jai-libs.toml

find_libraries :: () {
    folders: [..] string;
    visit_files(fixture, false, *folders, (info: *File_Visit_Info, folders: *[..] string) {
        if info.is_directory array_add(folders, copy_string(info.short_name));
    }, visit_directories = true, follow_directory_symlinks = false);
    sort_names(folders);
    for folders {
        toml := tprint("%/%/jai-libs.toml", fixture, it);
        if !file_exists(toml) continue;  // e.g. checks/, the test helper
        library: Fixture_Library;
        library.folder = it;
        read_toml(*library, toml);
        array_add(*libraries, library);
    }
}

find_library :: (folder: string) -> *Fixture_Library {
    for * libraries if it.folder == folder return it;
    return null;
}

// The subset of TOML a jai-libs.toml uses here: comments, blank lines, and top-level `key = "text"` or
// `key = ["a", "b"]`. Keys after a [section] header are ignored; unknown keys too.
read_toml :: (library: *Fixture_Library, path: string) {
    text, ok := read_entire_file(path);
    if !ok { library.problem = "jai-libs.toml can't be read"; return; }
    in_section := false;
    for line_raw: lines_of(text) {
        line := trimmed(strip_comment(line_raw));
        if !line.count continue;
        if line[0] == #char "[" { in_section = true; continue; }
        if in_section continue;
        equals := find_byte(line, #char "=");
        if equals < 0 { library.problem = tprint("jai-libs.toml has a line without \"=\": %", line); continue; }
        key := trimmed(cut(line, 0, equals));
        value := trimmed(cut(line, equals + 1, line.count - equals - 1));
        if key == "name"    library.name = unquote(library, value);
        if key == "version" library.version = unquote(library, value);
        if key == "needs" {
            if value.count < 2 || value[0] != #char "[" || value[value.count-1] != #char "]" {
                library.problem = "needs is not a list in [ ]";
                continue;
            }
            inside := trimmed(cut(value, 1, value.count - 2));
            while inside.count {
                comma := find_byte(inside, #char ",");
                item := inside;
                if comma >= 0 item = cut(inside, 0, comma);
                item = trimmed(item);
                if item.count array_add(*library.needs, unquote(library, item));
                if comma < 0 break;
                inside = trimmed(cut(inside, comma + 1, inside.count - comma - 1));
            }
        }
    }
    if !library.name.count && !library.problem.count library.problem = "jai-libs.toml has no name";
    if library.name.count && library.name != library.folder && !library.problem.count
        library.problem = tprint("its name \"%\" differs from its folder", library.name);
}

// The text inside "..." (a # inside quotes isn't expected in this subset).
unquote :: (library: *Fixture_Library, value: string) -> string {
    if value.count >= 2 && value[0] == #char "\"" && value[value.count-1] == #char "\""
        return copy_string(cut(value, 1, value.count - 2));
    library.problem = tprint("a value isn't in quotes: %", value);
    return "";
}

strip_comment :: (line: string) -> string {
    in_quotes := false;
    for i: 0..line.count-1 {
        if line[i] == #char "\"" in_quotes = !in_quotes;
        if line[i] == #char "#" && !in_quotes return cut(line, 0, i);
    }
    return line;
}

list_libraries :: () {
    for libraries {
        if it.problem.count { emit_result(tprint("FAIL list %: %", it.folder, it.problem)); continue; }
        emit_result(tprint("LIB % % needs %", it.name, it.version, join_or_dash(it.needs, ",")));
        for need: it.needs if !find_library(need) emit_result(tprint("FAIL list %: needs %, which isn't in fixture/", it.folder, need));
    }
}

// The library, what it needs, what those need, and so on: everything its programs may bring in.
allowed_libraries :: (library: Fixture_Library) -> [..] string {
    allowed: [..] string;
    array_add(*allowed, library.folder);
    i := 0;
    while i < allowed.count {
        current := find_library(allowed[i]);
        if current for current.needs add_once(*allowed, it);
        i += 1;
    }
    return allowed;
}

// ---------------------------------------------------------------------------------------------------------------
// imports: parent side. A child compiler compiles each example and reports which fixture libraries it brought in.

check_imports :: (library: Fixture_Library) {
    if library.problem.count { emit_result(tprint("FAIL imports %: its jai-libs.toml has a problem", library.folder)); return; }
    lines, exit_text := run_worker("worker-imports", library.folder);
    allowed := allowed_libraries(library);
    problems: [..] string;
    examples := 0;
    done := false;
    for lines {
        fields := words_of(it);
        if fields.count == 1 && fields[0] == "done" done = true;
        if fields.count == 3 && fields[0] == "example" {
            examples += 1;
            if fields[2] != "NONE" add_once(*problems, tprint("% did not compile", fields[1]));
        }
        if fields.count == 4 && fields[0] == "uses" && !list_has(allowed, fields[2]) {
            if fields[3] == "load" add_once(*problems, tprint("loads a file of % without declaring it", fields[2]));
            else                   add_once(*problems, tprint("imports % without declaring it", fields[2]));
        }
    }
    if !done add_once(*problems, tprint("the import check stopped early (child compile %)", exit_text));
    else if !examples add_once(*problems, tprint("no example in fixture/%/examples to check", library.folder));
    if !problems.count emit_result(tprint("PASS imports %", library.folder));
    for problems emit_result(tprint("FAIL imports %: %", library.folder, it));
}

// ---------------------------------------------------------------------------------------------------------------
// test: parent side. A child compiler finds the @test procedures; we write a runner, build it with a child
// compiler, and run it once per test.

run_tests :: (library: *Fixture_Library) {
    if library.problem.count { emit_result(tprint("FAIL test %: its jai-libs.toml has a problem", library.folder)); return; }
    lines, exit_text := run_worker("worker-tests", library.folder);
    names: [..] string;
    files: [..] string;
    status := "";
    done := false;
    for lines {
        fields := words_of(it);
        if fields.count == 1 && fields[0] == "done" done = true;
        if fields.count == 2 && fields[0] == "test" add_once(*names, fields[1]);
        if fields.count == 2 && fields[0] == "file" array_add(*files, fields[1]);
        if fields.count == 2 && fields[0] == "compiled" status = fields[1];
    }
    tests_dir := tprint("fixture/%/tests", library.folder);
    if !done { emit_result(tprint("FAIL test %: test discovery stopped early (child compile %)", library.folder, exit_text)); return; }
    if !files.count { emit_result(tprint("FAIL test %: no .jai files in %", library.folder, tests_dir)); return; }
    if status != "NONE" { emit_result(tprint("FAIL test %: % did not compile", library.folder, tests_dir)); return; }
    if !names.count { emit_result(tprint("FAIL test %: no @test procedures in %", library.folder, tests_dir)); return; }

    // The runner #loads the test files by paths relative to itself, and calls the test named on its command line.
    runner_dir := tprint("%/%/runner", out_root, library.folder);
    make_directory_if_it_does_not_exist(runner_dir);
    b: String_Builder;
    print_to_builder(*b, "// Generated by build_meta.jai for the fixture library %. Runs the @test procedure named\n", library.folder);
    append(*b, "// on its command line, then prints the result line from the checks module.\n");
    append(*b, "#import \"Basic\";\n#import \"checks\";\n");
    for files print_to_builder(*b, "#load \"../../../%\";\n", it);
    append(*b, "\nmain :: () {\n");
    append(*b, "    arguments := get_command_line_arguments();\n");
    append(*b, "    if arguments.count < 2 { print(\"@@meta runner: no test named\\n\"); exit(2); }\n");
    append(*b, "    name := arguments[1];\n");
    for names {
        if it_index == 0 append(*b, "    if ");
        else append(*b, "    else if ");
        print_to_builder(*b, "name == \"%1\" %1();\n", it);
    }
    append(*b, "    else { print(\"@@meta runner: no test named %\\n\", name); exit(2); }\n");
    append(*b, "    checks_finish();\n}\n");
    runner_source := tprint("%/runner.jai", runner_dir);
    write_entire_file(runner_source, builder_to_string(*b));

    exe := tprint("%/runner", runner_dir);
    exe_windows := tprint("%.exe", exe);
    for string.[exe, exe_windows] if file_exists(it) file_delete(it);
    compiler := get_path_of_running_executable();
    built, built_out, built_err, built_timed_out := run_command(compiler, runner_source, "-import_dir", fixture,
        "-output_path", runner_dir, "-exe", "runner",
        working_directory = runner_dir, capture_and_return_output = true, timeout_ms = COMPILE_TIMEOUT_MS);
    if !file_exists(exe) exe = exe_windows;
    if built_timed_out || built.exit_code != 0 || !file_exists(exe) {
        emit_result(tprint("FAIL test %: the generated runner did not build (child compile %)", library.folder,
            ifx built_timed_out then "timed out" else tprint("exit %", built.exit_code)));
        return;
    }

    for names {
        ran, ran_out, ran_err, timed_out := run_command(exe, it, working_directory = runner_dir,
            capture_and_return_output = true, timeout_ms = TEST_TIMEOUT_MS);
        result := last_result(ran_out);
        if !result.count result = last_result(ran_err);
        line: string;
        if timed_out                       line = tprint("FAIL test %.%: timed out after % s", library.folder, it, TEST_TIMEOUT_MS / 1000);
        else if result == "PASS"           line = tprint("PASS test %.%", library.folder, it);
        else if begins(result, "FAIL ")    line = tprint("FAIL test %.%: %", library.folder, it, cut(result, 5, result.count - 5));
        else if ran.signal != 0            line = tprint("FAIL test %.%: ended by signal % without a result", library.folder, it, ran.signal);
        else                               line = tprint("FAIL test %.%: ended (exit %) without a result", library.folder, it, ran.exit_code);
        emit_result(line);
    }
}

// The text after the last "@@meta result " line.
last_result :: (text: string) -> string {
    found := "";
    prefix := tprint("%result ", WORKER);
    for lines_of(text) if begins(it, prefix) found = trimmed(cut(it, prefix.count, it.count - prefix.count));
    return found;
}

// Starts this compiler on this file with "- <command> <folder>", and returns the lines it printed for us (without
// the prefix) and how it ended. Its own messages, if any, are never printed.
run_worker :: (command: string, folder: string) -> [..] string, string {
    dir := tprint("%/%/%", out_root, folder, command);
    make_directory_if_it_does_not_exist(tprint("%/%", out_root, folder));
    make_directory_if_it_does_not_exist(dir);
    compiler := get_path_of_running_executable();
    result, output, error, timed_out := run_command(compiler, tprint("%build_meta.jai", here),
        "-output_path", dir, "-exe", "worker", "-", command, folder,
        working_directory = dir, capture_and_return_output = true, timeout_ms = COMPILE_TIMEOUT_MS);
    lines: [..] string;
    // Our lines are expected on standard output; standard error is read too, in case a compiler sends a
    // metaprogram's output there.
    for text: string.[output, error]
        for lines_of(text) if begins(it, WORKER) array_add(*lines, trimmed(cut(it, WORKER.count, it.count - WORKER.count)));
    exit_text := ifx timed_out then "timed out" else tprint("exit %", result.exit_code);
    return lines, exit_text;
}

// ---------------------------------------------------------------------------------------------------------------
// Workers: run inside a child compiler. Each prints only "@@meta ..." lines, in our own words.

// For each example: compile it in a workspace and report every fixture library it brought in, from the compiler's
// import and file messages. A file whose enclosing import is the main program (empty, or on Jacket the import of the
// example itself) came in by #load; anything else came in by #import. The example file itself is skipped: it lives in
// its own library's folder. Only module_name, fully_pathed_filename and enclosing_import are read: the official
// compiler sends no import message for the main program, and module_type differs between the compilers.
worker_imports :: (folder: string) {
    examples := jai_files_in(tprint("%/%/examples", fixture, folder));
    for examples {
        source := tprint("%/%/examples/%", fixture, folder, it);
        relative := tprint("fixture/%/examples/%", folder, it);
        w := compiler_create_workspace(tprint("imports of %", relative));
        options := get_build_options(w);
        options.output_type = .NO_OUTPUT;
        paths: [..] string;
        array_add(*paths, ..options.import_path);
        array_add(*paths, fixture);
        options.import_path = paths;
        set_build_options(options, w);
        compiler_begin_intercept(w);
        add_build_file(source, w);
        uses: [..] string;  // "<library> import" or "<library> load"
        status := "no-complete-message";
        while true {
            message := compiler_wait_for_message();
            if message.workspace != w continue;
            if message.kind == {
              case .IMPORT;
                m := cast(*Message_Import) message;
                owner := library_of_path(m.fully_pathed_filename);
                if owner.count add_once(*uses, tprint("% import", owner));
              case .FILE;
                f := cast(*Message_File) message;
                owner := library_of_path(f.fully_pathed_filename);
                is_build_file := normalized_path(f.fully_pathed_filename) == normalized_path(source);
                if owner.count && !is_build_file {
                    how := ifx is_main_program(f.enclosing_import, source) then "load" else "import";
                    add_once(*uses, tprint("% %", owner, how));
                }
              case .COMPLETE;
                complete := cast(*Message_Complete) message;
                status = ifx complete.error_code == .NONE then "NONE" else "FAILED";
                break;
            }
        }
        compiler_end_intercept(w);
        for uses print("%uses % %\n", WORKER, relative, it);
        print("%example % %\n", WORKER, relative, status);
    }
    print("%done\n", WORKER);
}

is_main_program :: (enclosing: *Message_Import, source: string) -> bool {
    if !enclosing return true;
    if !enclosing.module_name.count return true;
    return normalized_path(enclosing.fully_pathed_filename) == normalized_path(source);
}

// Compiles the library's tests/*.jai together in one workspace (no output) and reports each procedure noted @test,
// from the compiler's typechecked messages. A stand-in main is added once everything else has type-checked.
worker_tests :: (folder: string) {
    files := jai_files_in(tprint("%/%/tests", fixture, folder));
    for files print("%file fixture/%/tests/%\n", WORKER, folder, it);
    if !files.count { print("%done\n", WORKER); return; }
    w := compiler_create_workspace(tprint("tests of %", folder));
    options := get_build_options(w);
    options.output_type = .NO_OUTPUT;
    paths: [..] string;
    array_add(*paths, ..options.import_path);
    array_add(*paths, fixture);
    options.import_path = paths;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    for files add_build_file(tprint("%/%/tests/%", fixture, folder, it), w);
    names: [..] string;
    added := false;
    status := "no-complete-message";
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == {
          case .TYPECHECKED;
            typechecked := cast(*Message_Typechecked) message;
            for typechecked.procedure_headers {
                header := it.expression;
                for note: header.notes if note.text == "test" add_once(*names, copy_string(header.name));
            }
          case .PHASE;
            phase := cast(*Message_Phase) message;
            if phase.phase == .TYPECHECKED_ALL_WE_CAN && !added {
                added = true;
                add_build_string("main :: () {}\n", w);
            }
          case .COMPLETE;
            complete := cast(*Message_Complete) message;
            status = ifx complete.error_code == .NONE then "NONE" else "FAILED";
            break;
        }
    }
    compiler_end_intercept(w);
    for names print("%test %\n", WORKER, it);
    print("%compiled %\n", WORKER, status);
    print("%done\n", WORKER);
}

// The fixture library whose folder holds this file, or "" (standard modules, the checks helper, generated text).
library_of_path :: (path: string) -> string {
    p := normalized_path(path);
    root := normalized_path(fixture);
    for libraries if begins(p, tprint("%/%/", root, it.folder)) return it.folder;
    // In case the compiler spells the folder differently (a link, a relative start): match the tail.
    for libraries if contains(p, tprint("/fixture/%/", it.folder)) return it.folder;
    return "";
}

// Forward slashes, no "//" or "/./".
normalized_path :: (path: string) -> string {
    b: String_Builder;
    i := 0;
    last: u8 = 0;
    while i < path.count {
        c := path[i];
        if c == #char "\\" c = #char "/";
        if c == #char "/" && last == #char "/" { i += 1; continue; }
        if c == #char "." && last == #char "/" && i + 1 < path.count && (path[i+1] == #char "/" || path[i+1] == #char "\\") {
            i += 2;
            continue;
        }
        append(*b, c);
        last = c;
        i += 1;
    }
    return builder_to_string(*b);
}

jai_files_in :: (dir: string) -> [..] string {
    files: [..] string;
    if !file_exists(dir) return files;
    visit_files(dir, false, *files, (info: *File_Visit_Info, files: *[..] string) {
        if !info.is_directory && ends(info.short_name, ".jai") array_add(files, copy_string(info.short_name));
    }, visit_directories = true, follow_directory_symlinks = false);
    sort_names(files);
    return files;
}

// ---------------------------------------------------------------------------------------------------------------
// The comparison with fixture/expected.txt ("all" only).

compare_with_expected :: (start: float64) -> bool {
    text, ok := read_entire_file(tprint("%/expected.txt", fixture));
    expected: [..] string;
    if ok for lines_of(text) {
        line := trimmed(it);
        if line.count && line[0] != #char "#" array_add(*expected, line);
    }
    missing, unexpected: [..] string;
    for expected if !list_has(results, it) array_add(*missing, it);
    for results if !list_has(expected, it) array_add(*unexpected, it);
    if !ok print("MISMATCH: fixture/expected.txt can't be read\n");
    for missing    print("MISSING %\n", it);
    for unexpected print("UNEXPECTED %\n", it);
    pass, fail := count_results();
    matches := ok && !missing.count && !unexpected.count;
    print("=== all done: % PASS, % FAIL, % LIB lines; matches fixture/expected.txt: % (% missing, % unexpected); % ms ===\n",
        pass, fail, results.count - pass - fail, ifx matches then "yes" else "no", missing.count, unexpected.count,
        milliseconds_since(start));
    return matches;
}

// ---------------------------------------------------------------------------------------------------------------
// Small string helpers of our own (no String module, so nothing depends on its procedures' names).

folder_of :: (path: string) -> string {
    if path.count && path[path.count-1] != #char "/" && path[path.count-1] != #char "\\" return tprint("%/", path);
    return path;
}

cut :: (s: string, start: int, count: int) -> string {
    r: string;
    r.data = s.data + start;
    r.count = count;
    return r;
}

trimmed :: (s: string) -> string {
    r := s;
    while r.count && is_blank(r[0]) { r.data += 1; r.count -= 1; }
    while r.count && is_blank(r[r.count-1]) r.count -= 1;
    return r;
}

is_blank :: (c: u8) -> bool { return c == #char " " || c == #char "\t" || c == #char "\r" || c == #char "\n"; }

find_byte :: (s: string, c: u8) -> int {
    for i: 0..s.count-1 if s[i] == c return i;
    return -1;
}

begins :: (s: string, prefix: string) -> bool {
    if s.count < prefix.count return false;
    for i: 0..prefix.count-1 if s[i] != prefix[i] return false;
    return true;
}

ends :: (s: string, suffix: string) -> bool {
    if s.count < suffix.count return false;
    for i: 0..suffix.count-1 if s[s.count - suffix.count + i] != suffix[i] return false;
    return true;
}

contains :: (haystack: string, needle: string) -> bool {
    if needle.count > haystack.count return false;
    for i: 0..haystack.count - needle.count {
        match := true;
        for j: 0..needle.count-1 if haystack[i + j] != needle[j] { match = false; break; }
        if match return true;
    }
    return false;
}

lines_of :: (text: string) -> [..] string {
    lines: [..] string;
    rest := text;
    while rest.count {
        end := find_byte(rest, #char "\n");
        if end < 0 end = rest.count;
        line := cut(rest, 0, end);
        if line.count && line[line.count-1] == #char "\r" line.count -= 1;
        array_add(*lines, line);
        if end >= rest.count break;
        rest = cut(rest, end + 1, rest.count - end - 1);
    }
    return lines;
}

words_of :: (line: string) -> [..] string {
    words: [..] string;
    rest := trimmed(line);
    while rest.count {
        end := 0;
        while end < rest.count && !is_blank(rest[end]) end += 1;
        array_add(*words, cut(rest, 0, end));
        rest = trimmed(cut(rest, end, rest.count - end));
    }
    return words;
}

list_has :: (list: [] string, s: string) -> bool {
    for list if it == s return true;
    return false;
}

add_once :: (list: *[..] string, s: string) {
    if !list_has(list.*, s) array_add(list, s);
}

join_or_dash :: (list: [] string, separator: string) -> string {
    if !list.count return "-";
    b: String_Builder;
    for list { if it_index > 0 append(*b, separator); append(*b, it); }
    return builder_to_string(*b);
}

sort_names :: (list: [] string) {
    for i: 1..list.count-1 {
        j := i;
        while j > 0 && comes_before(list[j], list[j-1]) {
            t := list[j];
            list[j] = list[j-1];
            list[j-1] = t;
            j -= 1;
        }
    }
}

comes_before :: (a: string, b: string) -> bool {
    n := ifx a.count < b.count then a.count else b.count;
    for i: 0..n-1 if a[i] != b[i] return a[i] < b[i];
    return a.count < b.count;
}

main :: () {}
