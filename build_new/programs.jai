// Tests that are whole programs: those with an expected output, which `test` runs, and those that must not compile, or must compile with a warning,
// which `rejections` tries. program_header.jai has what their first line can say. A file in a folder below tests/ with neither such a line nor an
// expected output is something that tests load.

Test_Files :: struct {
    unit: [..] string;                 // absolute paths, as all of these
    with_output: [..] string;
    must_not_compile: [..] string;
    must_warn: [..] string;
}

test_files_in :: (folder: string) -> Test_Files {
    files: Test_Files;
    tests := from_anywhere(tprint("%/tests", folder));
    for files_in(tests, ".jai") add_program(*files, tests, it, is_unit_folder = true);
    add_programs_below(*files, tests);
    return files;
}

// Compiles and runs one, and compares what it prints.
run_program_with_output :: (l: Library, folder: string, file: string, rules: Import_Rules) {
    what := tprint("program %", in_repository(file));
    h := header_of(file);
    if h.problem.count     { fail(what, h.problem); return; }
    if h.skip_reason.count { skip(what, h.skip_reason); return; }
    program := compile(program_request(l, folder, file, rules));
    compare_output(l, folder, what, file, program, rules, h);
}

program_request :: (l: Library, folder: string, file: string, rules: Import_Rules) -> Compile_Request {
    r := test_program(l, folder, string.[], rules);
    files: [..] string;
    array_add(*files, file);
    r.files = files;
    r.label = in_repository(file);
    r.run_in = copy_string(folder_of(file));
    r.tests = false;
    r.name = copy_string(tprint("program_%", without_jai(file_name_of(file))));
    return r;
}

compare_output :: (l: Library, folder: string, what: string, file: string, program: Program, rules: Import_Rules, h: Program_Header) {
    imports := undeclared_imports(program, rules);
    if imports.count fail(tprint("imports of %", what), imports);
    if !program.ok { fail(what, "it doesn't compile: see the compiler's messages above"); return; }
    number, files, problem := next_folder();
    if problem.count { fail(what, tprint("can't make a folder for what it prints: %", problem)); return; }
    keep_results_so_far(tprint("running %", what));
    tests_that_ran += 1;
    ended, unknown := run_by_itself(number, copy_string(from_anywhere(folder)), h.timeout_s, program.path);
    expected := without_jai(file);
    wanted_code := 0;
    why := "";
    code_text, has_code := expected_text(expected, "exit");
    if has_code {
        wanted_code = whole_number(trimmed(code_text));
        if wanted_code < 0 why = "its .exit file doesn't hold a number";
    }
    if unknown.count                    why = unknown_end(unknown);
    else if ended.how == .LOST          why = unknown_end("something else took its exit code, or it couldn't be ended");
    else if ended.timed_out             why = tprint("timed out after % s", h.timeout_s);
    else if ended.how == .NOT_STARTED   why = "it couldn't be started";
    else if ended.how == .SIGNALED      why = tprint("ended by signal %", ended.code);
    else if !why.count && ended.code != wanted_code why = tprint("ended with exit code %, not %", ended.code, wanted_code);
    if !why.count why = difference(expected, "stdout", ended.output);
    if !why.count why = difference(expected, "stderr", ended.error);
    if why.count || show_passed show_output(file_name_of(file), number, files, ended.output, ended.error);
    if why.count fail(what, why);
    else         pass(what);
}

in_repository :: (path: string) -> string { return copy_string(from(path, repository.count + 1)); }

#scope_file

without_jai :: (path: string) -> string { return cut(path, 0, path.count - 4); }

expected_text :: (base: string, kind: string) -> string, there: bool {
    path := tprint("%.%", base, kind);
    if !file_exists(path) return "", false;
    text, ok := read_entire_file(path);
    return ifx ok then text else "(a file that can't be read)", true;
}

// Compared with each accepted output: <name>.stdout, and .stdout.2 and so on where machines differ. Line ends may be either kind.
difference :: (base: string, kind: string, got: string) -> string {
    want, there := expected_text(base, kind);
    if !there return "";
    got_lines := lines_of(got);
    if same_lines(lines_of(want), got_lines) && ends(want, "\n") == ends(got, "\n") return "";
    for 2..9 {
        another, another_there := expected_text(base, tprint("%.%", kind, it));
        if another_there && same_lines(lines_of(another), got_lines) && ends(another, "\n") == ends(got, "\n") return "";
    }
    want_lines := lines_of(want);
    i := 0;
    while i < want_lines.count && i < got_lines.count && want_lines[i] == got_lines[i] i += 1;
    return tprint("its % isn't as expected, first at line %: \"%\", not \"%\"", kind, i + 1,
        ifx i < got_lines.count then got_lines[i] else "(nothing)", ifx i < want_lines.count then want_lines[i] else "(nothing)");
}

same_lines :: (a: [] string, b: [] string) -> bool {
    if a.count != b.count return false;
    for a if it != b[it_index] return false;
    return true;
}

add_program :: (files: *Test_Files, folder: string, name: string, is_unit_folder: bool) {
    path := copy_string(tprint("%/%", folder, name));
    h := header_of(path);
    expected := false;
    for string.["stdout", "stderr", "exit"] if file_exists(tprint("%.%", without_jai(path), it)) expected = true;
    if h.must_not_compile || ends(folder, "/compile_fail") array_add(*files.must_not_compile, path);
    else if h.warns.count array_add(*files.must_warn, path);
    else if expected      array_add(*files.with_output, path);
    else if h.problem.count && !is_unit_folder array_add(*files.with_output, path);   // where its problem is reported
    else if is_unit_folder array_add(*files.unit, path);
}

add_programs_below :: (files: *Test_Files, folder: string) {
    for folders_in(folder) {
        inside := copy_string(tprint("%/%", folder, it));
        for files_in(inside, ".jai") add_program(files, inside, it, is_unit_folder = false);
        add_programs_below(files, inside);
    }
}
