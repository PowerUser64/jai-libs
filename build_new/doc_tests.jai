// Builds and runs the examples that doc_examples.jai finds.

// Returns how many there are.
test_doc_examples :: (l: Library) -> int {
    sources: [..] Doc_Source;
    found := 0;
    for module_folders(l) {
        module := ifx it == l.folder then l.name else tprint("%/%", l.name, file_name_of(it));
        for file: files_in(from_anywhere(it), ".jai") {
            path := tprint("%/%", it, file);
            text, ok := read_entire_file(from_anywhere(path));
            if !ok { fail(tprint("examples in %", path), "it can't be read"); continue; }
            for e: doc_examples_in(text) {
                s: Doc_Source;
                s.example = e;
                s.module = copy_string(module);
                s.what = copy_string(tprint("doc example %:%", path, e.line));
                found += 1;
                add_once(*tests_there, s.what);
                if !is_chosen(s.what, chosen_tests) continue;
                s.file = copy_string(tprint("%-line-%.jai", with_dashes(tprint("%/%", module, cut(file, 0, file.count - 4))), e.line));
                array_add(*sources, s);
            }
        }
    }
    if !sources.count return found;

    folder := tprint("docs-%", tests_run);
    problem := make_folders(this_run, folder);
    for sources if !problem.count && !it.example.problem.count && !has(it.example.options, "ignore")
        problem = write_file(this_run, tprint("%/%", folder, it.file), text_of_doc_example(it.example, it.module));
    if problem.count { fail(tprint("doc examples of %", l.name), problem); return found; }

    runs := NewArray(sources.count, bool);
    to_run, to_check := NewArray(sources.count, string), NewArray(sources.count, string);
    for sources if !it.example.problem.count && !has(it.example.options, "ignore") {
        runs[it_index] = !has(it.example.options, "no_run");
        if runs[it_index] to_run[it_index] = it.file;
        else              to_check[it_index] = it.file;
    }
    rules := rules_for_library(l, tests = true);
    program := compile_examples(l, rules, folder, "run", sources, to_run, runs, only_check = false);
    // By themselves, as such an example can name a library that a user would have to build first, which no linker finds here.
    checked := compile_examples(l, rules, folder, "checked", sources, to_check, runs, only_check = true);
    for p: Program.[program, checked] {
        imports := undeclared_imports(p, rules);
        if imports.count fail(tprint("imports of the doc examples of %", l.name), imports);
    }

    planned := NewArray(sources.count, Planned);
    for * planned if program.ok && to_run[it_index].count {
        it.name = copy_string(tprint("%", it_index));
        it.what = sources[it_index].what;
        it.number, it.files, it.plan.problem = next_folder();
        it.mark = copy_string(tprint("%-%", this_process(), tests_run));
    }
    runner_problem := ifx program.ok then run_planned(l.folder, program.path, planned) else "";
    for * planned {
        s := *sources[it_index];
        if s.example.problem.count                  fail(s.what, s.example.problem);
        else if has(s.example.options, "ignore")    skip(s.what, "it says ignore");
        else if !(ifx runs[it_index] then program.ok else checked.ok) fail(s.what, "it compiles, but not in one program with the others");
        else if !runs[it_index]                     pass(tprint("%: type-checked", s.what));
        else if it.plan.problem.count               fail(s.what, it.plan.problem);
        else if !it.told                            fail(s.what, unknown_end(runner_problem));
        else                                        judge(it);
    }
    return found;
}

#scope_file

Doc_Source :: struct {
    example: Doc_Example;
    module: string;      // what a user imports: zstd, or sqlite/orm
    what: string;        // for the results
    file: string;        // what it's compiled in
}

// The library's folder, and those of the modules in it.
module_folders :: (l: Library) -> [..] string {
    folders: [..] string;
    array_add(*folders, l.folder);
    for folders_in(from_anywhere(l.folder)) {
        if has(NO_MODULES_OF_OURS, it) || begins(it, ".") continue;
        inside := tprint("%/%", l.folder, it);
        if file_exists(from_anywhere(tprint("%/module.jai", inside))) array_add(*folders, copy_string(inside));
    }
    return folders;
}

NO_MODULES_OF_OURS :: string.["c", "lib", "vendor", "tests", "examples", "tools", "benches", "target"];

// Compiles those that have a name, in one program. If it doesn't compile, the ones that are wrong get a problem and lose their name, and it's the program of the others.
compile_examples :: (l: Library, rules: Import_Rules, folder: string, which: string, sources: [] Doc_Source, names: [] string, runs: [] bool, only_check: bool) -> Program {
    count := 0;
    for names if it.count count += 1;
    nothing: Program;
    nothing.ok = !count;
    if !count return nothing;
    program := compile_docs(l, rules, folder, which, names, runs, only_check);
    if program.ok return program;

    print("note  the program with all of the doc examples of % to be % doesn't compile, so each is tried by itself\n", l.name, which);
    wrong := 0;
    one := NewArray(names.count, string);
    for * sources if names[it_index].count {
        one[it_index] = names[it_index];
        compiles := compile_docs(l, rules, folder, tprint("%", it_index), one, runs, only_check = true).ok;
        one[it_index] = "";
        if compiles continue;
        wrong += 1;
        names[it_index] = "";
        it.example.problem = "it doesn't compile: see the compiler's messages above";
    }
    if !wrong return program;
    if wrong == count { nothing.ok = true; return nothing; }
    return compile_docs(l, rules, folder, tprint("%-others", which), names, runs, only_check);
}

compile_docs :: (l: Library, rules: Import_Rules, folder: string, which: string, names: [] string, runs: [] bool, only_check: bool) -> Program {
    nothing: Program;
    main_file := tprint("%/%.jai", folder, which);
    problem := write_file(this_run, main_file, text_of_doc_program(names, runs));
    if problem.count { print("%\n", problem); return nothing; }
    files: [..] string;
    array_add(*files, path_of(this_run, main_file));
    r := test_program(l, l.folder, files, rules);
    r.label = copy_string(tprint("doc examples of % (%)", l.name, which));
    r.tests = false;
    if !only_check r.name = "doc_examples";
    return compile(r);
}

with_dashes :: (path: string) -> string {
    r := copy_string(path);
    for i: 0..r.count-1 if r[i] == #char "/" r[i] = #char "-";
    return r;
}
