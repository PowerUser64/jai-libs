// build_inproc.jai: the prototype of jai-libs' future build system (docs/BUILD_PLAN.md) without any child compiler. The
// same file runs on both Jai compilers. Everything is compiled inside the one compiler run that runs this file, each
// program in a workspace of its own. The only programs it starts are the test programs it has built.
//
//     <compiler> build_inproc.jai - list           one line per library under fixture/
//     <compiler> build_inproc.jai - imports        check each library's imports against its jai-libs.toml
//     <compiler> build_inproc.jai - test <lib>     find, build and run one library's @test procedures
//     <compiler> build_inproc.jai - all            all of the above, compared with fixture/expected.txt
//     <compiler> build_inproc.jai                  the same as "- all"
//
// It prints the same result lines as build_meta.jai, which starts a child compiler for each step. Two things differ: the
// compiler's own error messages for the broken library (delta) appear between our lines, and the exit code. See
// README.md ("The version without child compilers").

#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";

TEST_TIMEOUT_MS :: 20_000;
RESULT          :: "@@meta result ";  // a test program prints its result after this (fixture/checks)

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
summary: string;         // the last line printed
results: [..] string;    // every PASS, FAIL and LIB line printed, for the comparison in "all"

#run,stallable build_inproc();

build_inproc :: () {
    set_build_options_dc(.{do_output = false});
    here = folder_of(#filepath);
    fixture = tprint("%fixture", here);
    out_root = tprint("%.out/inproc", here);

    words := metaprogram_words();
    if !words.count words = string.["all"];  // no arguments: everything
    command := words[0];
    find_libraries();

    make_directory_if_it_does_not_exist(tprint("%.out", here));
    make_directory_if_it_does_not_exist(out_root);
    start := seconds_since_init();
    if command == "list" && words.count == 1 {
        print("=== build_inproc list: % libraries in fixture/ ===\n", libraries.count);
        list_libraries();
    } else if command == "imports" && words.count == 1 {
        print("=== build_inproc imports: % libraries ===\n", libraries.count);
        for libraries check_imports(it);
    } else if command == "test" && words.count == 2 {
        library := find_library(words[1]);
        if !library { fail_run(tprint("no library named % in fixture/", words[1])); return; }
        print("=== build_inproc test % ===\n", library.folder);
        run_tests(library);
    } else if command == "all" && words.count == 1 {
        print("=== build_inproc all: % libraries, OS=% CPU=% ===\n", libraries.count, OS, CPU);
        list_libraries();
        for libraries check_imports(it);
        for libraries run_tests(*it);
        // The compiler exits 1 even when everything matches, because delta fails to compile on purpose. So the exit code
        // says nothing here: the verdict is the summary line, also the last line of .out/inproc/results.txt.
        matches := compare_with_expected(start);
        write_results();
        if !matches fail_run("the results don't match fixture/expected.txt");
        return;
    } else {
        fail_run("usage: <compiler> build_inproc.jai - list | imports | test <library> | all");
        return;
    }
    print_counts(command, start);
    write_results();
}

// Makes the compiler exit non-zero. Always the last thing a run does, and never exit(): whether the official compiler keeps
// what a #run printed when it then calls exit(N) is unknown (probe run_exit_after_output).
fail_run :: (message: string) {
    compiler_report(message);
}

// The result lines and the summary, in a file, for a caller that must not depend on captured output.
write_results :: () {
    b: String_Builder;
    for results print_to_builder(*b, "%\n", it);
    print_to_builder(*b, "%\n", summary);
    write_entire_file(tprint("%/results.txt", out_root), builder_to_string(*b));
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
    summary = tprint("=== % done: % PASS, % FAIL in % ms ===", command, pass, fail, milliseconds_since(start));
    print("%\n", summary);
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
// Compiling, in this compiler run. One workspace per program.

Program :: struct {
    ok: bool;                 // the workspace completed without an error
    uses: [..] string;        // "<library> import" or "<library> load", from the compiler's import and file messages
    tests: [..] string;       // the procedures noted @test, in name order
}

// Compiles files, all in one program, with fixture/ on the import path. Without exe_dir nothing is written. With it the
// files are tests: once everything has type-checked, a main is added that calls the test named on the command line, and
// the program is written to exe_dir/runner.
//
// A file whose enclosing import is the main program (empty, or on Jacket the import of the main program itself) came in
// by #load; anything else came in by #import. Only module_name, fully_pathed_filename and enclosing_import are read: the
// official compiler sends no import message for the main program, and module_type differs between the compilers.
compile_program :: (name: string, files: [] string, exe_dir := "") -> Program {
    program: Program;
    w := compiler_create_workspace(name);
    options := get_build_options(w);
    if exe_dir.count {
        options.output_executable_name = "runner";
        options.output_path = exe_dir;
    } else {
        options.output_type = .NO_OUTPUT;
    }
    // A new array each time: the options are a copy, but the array in them would be shared.
    paths: [..] string;
    array_add(*paths, ..options.import_path);
    array_add(*paths, fixture);
    options.import_path = paths;
    set_build_options(options, w);

    compiler_begin_intercept(w);
    if exe_dir.count add_build_string(TEST_SUPPORT, w);
    for files add_build_file(it, w);
    main_added := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == {
          case .IMPORT;
            m := cast(*Message_Import) message;
            owner := library_of_path(m.fully_pathed_filename);
            if owner.count add_once(*program.uses, tprint("% import", owner));
          case .FILE;
            f := cast(*Message_File) message;
            owner := library_of_path(f.fully_pathed_filename);
            if owner.count && !is_one_of(f.fully_pathed_filename, files) {
                how := ifx is_main_program(f.enclosing_import, files) then "load" else "import";
                add_once(*program.uses, tprint("% %", owner, how));
            }
          case .TYPECHECKED;
            typechecked := cast(*Message_Typechecked) message;
            for typechecked.procedure_headers {
                header := it.expression;
                for note: header.notes if note.text == "test" add_once(*program.tests, copy_string(header.name));
            }
          case .PHASE;
            phase := cast(*Message_Phase) message;
            if exe_dir.count && phase.phase == .TYPECHECKED_ALL_WE_CAN && !main_added {
                main_added = true;
                sort_names(program.tests);  // the official compiler reports them in another order than Jacket
                add_build_string(test_main(program.tests), w);
            }
          case .COMPLETE;
            complete := cast(*Message_Complete) message;
            program.ok = complete.error_code == .NONE;
            break;
        }
    }
    compiler_end_intercept(w);
    return program;
}

// Added to a test program before it is type-checked, so the main added later needs no imports.
TEST_SUPPORT :: #string END
#import "Basic";
#import "checks";

meta_named_test :: () -> string {
    arguments := get_command_line_arguments();
    if arguments.count < 2 { print("@@meta runner: no test named\n"); exit(2); }
    return arguments[1];
}

meta_no_such_test :: (name: string) {
    print("@@meta runner: no test named %\n", name);
    exit(2);
}

meta_finish :: () { checks_finish(); }
END

test_main :: (names: [] string) -> string {
    b: String_Builder;
    append(*b, "main :: () {\n    name := meta_named_test();\n");
    for names {
        append(*b, ifx it_index then "    else if " else "    if ");
        print_to_builder(*b, "name == \"%1\" %1();\n", it);
    }
    if names.count append(*b, "    else meta_no_such_test(name);\n");
    append(*b, "    meta_finish();\n}\n");
    return builder_to_string(*b);
}

is_one_of :: (path: string, files: [] string) -> bool {
    p := normalized_path(path);
    for files if normalized_path(it) == p return true;
    return false;
}

is_main_program :: (enclosing: *Message_Import, files: [] string) -> bool {
    if !enclosing return true;
    if !enclosing.module_name.count return true;
    return is_one_of(enclosing.fully_pathed_filename, files);
}

// ---------------------------------------------------------------------------------------------------------------
// imports: compile each example and compare the fixture libraries it brought in with what jai-libs.toml allows.

check_imports :: (library: Fixture_Library) {
    if library.problem.count { emit_result(tprint("FAIL imports %: its jai-libs.toml has a problem", library.folder)); return; }
    allowed := allowed_libraries(library);
    problems: [..] string;
    examples := jai_files_in(tprint("%/%/examples", fixture, library.folder));
    for examples {
        relative := tprint("fixture/%/examples/%", library.folder, it);
        program := compile_program(tprint("imports of %", relative), string.[tprint("%/%/examples/%", fixture, library.folder, it)]);
        for use: program.uses {
            words := words_of(use);
            if list_has(allowed, words[0]) continue;
            if words[1] == "load" add_once(*problems, tprint("loads a file of % without declaring it", words[0]));
            else                  add_once(*problems, tprint("imports % without declaring it", words[0]));
        }
        if !program.ok add_once(*problems, tprint("% did not compile", relative));
    }
    if !examples.count add_once(*problems, tprint("no example in fixture/%/examples to check", library.folder));
    if !problems.count emit_result(tprint("PASS imports %", library.folder));
    for problems emit_result(tprint("FAIL imports %: %", library.folder, it));
}

// ---------------------------------------------------------------------------------------------------------------
// test: build the library's tests as one program, then run it once per test, so a crash ends one test only.

run_tests :: (library: *Fixture_Library) {
    if library.problem.count { emit_result(tprint("FAIL test %: its jai-libs.toml has a problem", library.folder)); return; }
    tests_dir := tprint("fixture/%/tests", library.folder);
    files: [..] string;
    for jai_files_in(tprint("%/%/tests", fixture, library.folder)) array_add(*files, tprint("%/%/tests/%", fixture, library.folder, it));
    if !files.count { emit_result(tprint("FAIL test %: no .jai files in %", library.folder, tests_dir)); return; }

    dir := tprint("%/%", out_root, library.folder);
    make_directory_if_it_does_not_exist(dir);
    exe := tprint("%/runner", dir);
    exe_windows := tprint("%.exe", exe);
    for string.[exe, exe_windows] if file_exists(it) file_delete(it);

    program := compile_program(tprint("tests of %", library.folder), files, dir);
    if !program.ok { emit_result(tprint("FAIL test %: % did not compile", library.folder, tests_dir)); return; }
    if !program.tests.count { emit_result(tprint("FAIL test %: no @test procedures in %", library.folder, tests_dir)); return; }
    if !file_exists(exe) exe = exe_windows;
    if !file_exists(exe) { emit_result(tprint("FAIL test %: the compiler reported no error but wrote no test program", library.folder)); return; }

    for program.tests {
        ran, ran_out, ran_err, timed_out := run_command(exe, it, working_directory = dir,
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
    for lines_of(text) if begins(it, RESULT) found = trimmed(cut(it, RESULT.count, it.count - RESULT.count));
    return found;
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
    summary = tprint("=== all done: % PASS, % FAIL, % LIB lines; matches fixture/expected.txt: % (% missing, % unexpected); % ms ===",
        pass, fail, results.count - pass - fail, ifx matches then "yes" else "no", missing.count, unexpected.count,
        milliseconds_since(start));
    print("%\n", summary);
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
