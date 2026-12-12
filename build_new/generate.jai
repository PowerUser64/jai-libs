// `generate`: runs a library's tools/generate.jai, which writes its raw module, c/module.jai, from the headers in vendor/include. The raw modules stay in git, so nobody who uses a library needs this.
//
//     generate <library>         replaces what's in git if it isn't what comes out, and says what changed
//     generate <library> check   writes nothing in the library, and fails if it isn't
//
// The generator works on a copy of the library in this run's own folder, where its generated files are missing. So one that writes nothing, writes somewhere else in the library or leaves another file
// behind is noticed, and the library is as it was if anything goes wrong. Then, before anything is replaced:
//
//   - the repository has to be as it was, going by git, as a generator could write somewhere with an absolute path. Where git isn't there the result says so;
//   - every file of the copy is compared with the library's, and those of the archives, the needed headers and the tools with the repository's (generated_tool.jai, which is compiled, as it reads megabytes);
//   - the raw module has no name that users couldn't reach or that's a reserved word on the official compiler (tools/raw_module.jai);
//   - the raw module is type-checked as a program of its own. When it's only imported, the compiler looks at what's used and no more, so a mistake in it can stay hidden.
//
// The wrapper and the tests aren't tried, as a new header often needs changes there: that's what `test` is for, afterwards.
//
// A generator that can't run on Windows says so in a line that starts with NOT_ON_WINDOWS, and is skipped there.
//
// What can't be caught here: a generator whose own compile-time code calls exit(0), as with `#run exit(0)`, ends the compiler there, with exit code 0 and nothing generated. The results file then says
// UNFINISHED. So whoever runs this in a script looks at the last line of .build/results/generate-<library>.txt, which has to start with DONE, as generated.yml does.
//
// What depends on the compiler's own generator is in generator.jai.

COPY :: "copy";      // in this run's folder: <library> and tools, as in the repository

generate_library :: (l: *Library, options: Provide_Options, only_check: bool) {
    what := copy_string(tprint("generated files of %", l.name));
    script, read := read_entire_file(from_anywhere(tprint("%/tools/generate.jai", l.folder)), log_errors = false);
    if !read { fail(what, "it has no tools/generate.jai, or it can't be read, so it has none"); return; }
    reason := why_not_run(script, on_windows = OS == .WINDOWS);
    if reason.count { skip(what, tprint("its generator doesn't run on Windows: %", reason)); return; }
    // The generator looks up in the archive which of the headers' procedures exist.
    if !provide_archive(l, options) { fail(what, "its generator needs its archive"); return; }

    problem := copy_for_generator(l, files_it_writes(script));
    if problem.count { fail(what, problem); return; }
    before := ask_git();
    problem = run_generator(l.folder, COPY);
    if problem.count { fail(what, problem); return; }
    // It works in a copy, but could have an absolute path.
    if !before.why_not.count {
        after := ask_git();
        if after.why_not.count { fail(what, tprint("git can't say any more whether it changed something outside its copy: %", after.why_not)); return; }
        if before.differences != after.differences || before.untracked.count != after.untracked.count || in_one_only(before.untracked, after.untracked).count {
            others := in_one_only(before.changed, after.changed);
            array_add(*others, ..in_one_only(before.untracked, after.untracked));
            if !others.count array_add(*others, ..after.changed);
            fail(what, tprint("something changed in the repository while its generator ran, which may only write in its copy: %. Nothing was replaced", joined(others, ", ")));
            return;
        }
    }
    replaced, problems, compared := compare_generated(l);
    if !compared { fail(what, "what came out couldn't be compared: see above"); return; }
    for problems fail(what, it);

    if !raw_module_compiles(l) { fail(what, tprint("% came out of the generator with mistakes: see the compiler's messages above", RAW_MODULE)); return; }
    if problems.count return;
    if !replaced.count {
        needed: [..] string;
        for linked_with(l, on_windows = OS == .WINDOWS) { n := find_library(it); if n array_add(*needed, n.folder); }
        text, not_in_git := what_was_compared(before.why_not, for_this_generator(before.untracked, l.folder, needed), for_this_generator(before.changed, l.folder, needed), only_check);
        if not_in_git.count fail(what, not_in_git);
        else                pass(tprint("%: %", what, text));
        return;
    }
    if !text_is_comparable() {
        not_compared(tprint("%: they come out and compile. Not compared any further and not replaced, as the ones in git are made with Jacket on linux-x64", what));
        return;
    }
    if only_check {
        for replaced fail(tprint("%/%", l.folder, it), "it isn't what the generator writes: see above. Run the same command without `check` to have that");
        return;
    }
    for replaced {
        text, ok := read_entire_file(path_of(this_run, tprint("%/%/%", COPY, l.folder, it)));
        if ok problem = replace_generated(l.folder, it, text);
        else  problem = "what came out can't be read";
        if problem.count { fail(tprint("%/%", l.folder, it), problem); continue; }
        pass(tprint("%/%: written. Read what changed, and run: test %", l.folder, it, l.name));
    }
}

#scope_file

copy_for_generator :: (l: *Library, listed: [] string) -> problem: string {
    files, problem := library_files(from_anywhere(l.folder));
    if problem.count return problem;
    for files {
        source := from_anywhere(tprint("%/%", l.folder, it));
        if ends(it, ".jai") {
            text, ok := read_entire_file(source);
            if !ok return tprint("can't read %", source);
            if is_for_generator(it, text, listed) continue;
        }
        problem = copy_into_run(this_run, tprint("%/%/%", COPY, l.folder, it), source);
        if problem.count return problem;
    }
    problem = make_folders(this_run, tprint("%/%/c", COPY, l.folder));
    if problem.count return problem;

    // What the scripts load. The folder has nothing that's large, but for the tools' own tests.
    for string.["tools", "tools/translate"] for file: files_in(from_anywhere(it), ".jai") {
        problem = copy_into_run(this_run, tprint("%/%/%", COPY, it, file), from_anywhere(tprint("%/%", it, file)));
        if problem.count return problem;
    }
    // All of lib/<platform>, as a generator looks in a shared library before an archive, and that can hide names which the archive has (sodium's does). Copies, and not links: a generator
    // that wrote to one would change the real one. For what the library needs too, with its headers: llama's and whisper's include ggml's, and c/link.jai looks for some of those archives.
    for linked_with(l, on_windows = OS == .WINDOWS) {
        needed := find_library(it);
        if !needed continue;
        problem = copy_folder_for_generator(lib_folder(needed));
        if !problem.count && needed.folder != l.folder problem = copy_folder_for_generator(tprint("%/vendor", needed.folder));
        if problem.count return problem;
    }
    return "";
}

// `folder` is a path in the repository, and needn't be there.
copy_folder_for_generator :: (folder: string) -> problem: string {
    from_folder := copy_string(from_anywhere(folder));
    if link_at(from_folder) == .NOTHING_THERE return "";
    files: [..] string;
    problem := add_files_below(from_folder, "", *files);
    for files if !problem.count problem = copy_into_run(this_run, tprint("%/%/%", COPY, folder, it), tprint("%/%", from_folder, it));
    return problem;
}

// The generated files that differ from the library's, and what's wrong with what came out. What differs in them is printed.
compare_generated :: (l: *Library) -> replaced: [..] string, problems: [..] string, ok: bool {
    replaced, problems: [..] string;
    r: Compile_Request;
    r.label  = "the comparison of generated files";
    r.files  = string.[copy_string(from_anywhere("build_new/generated_tool.jai"))];
    r.run_in = copy_string(from_anywhere("build_new"));
    r.name   = "generated_tool";
    tool := compile(r);
    if !tool.ok return replaced, problems, false;
    COMPARISON_TIME_LIMIT_S :: 300;
    ended, unknown := run_by_itself("comparison", repository, COMPARISON_TIME_LIMIT_S, tool.path, repository, path_of(this_run, COPY), l.folder);
    if unknown.count { print("%\n", unknown_end(unknown)); return replaced, problems, false; }
    said := read_comparison(ended.output, !how_it_failed(ended, COMPARISON_TIME_LIMIT_S).count);
    for said.others print("%\n", it);
    if !said.whole print("%\n%\n", how_it_failed(ended, COMPARISON_TIME_LIMIT_S), ended.error);
    return said.replaced, said.problems, said.whole;
}

raw_module_compiles :: (l: *Library) -> bool {
    if !file_exists(path_of(this_run, tprint("%/%/%", COPY, l.folder, RAW_MODULE))) return true;   // which has been told
    file := tprint("%/check_raw_module.jai", COPY);
    problem := write_file(this_run, file, tprint("#load \"%/%\";\nmain :: () {}\n", l.folder, RAW_MODULE));
    if problem.count { print("%\n", problem); return false; }
    r: Compile_Request;
    r.label        = copy_string(tprint("%/% as a program of its own", l.folder, RAW_MODULE));
    r.files        = string.[path_of(this_run, file)];
    r.import_paths = import_paths_for(folder_of(l.folder), rules_for_library(l.*, tests = false));
    r.run_in       = path_of(this_run, COPY);
    return compile(r).ok;
}
