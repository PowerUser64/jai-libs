// Building an archive from source, and the shared library that some libraries have so that `#run` can call them. Maintainers and publishing only: everybody else gets the published ones.
//
//     libs <library> force [jobs=<n>]    builds its archive with its tools/build_libs.jai, whatever is there. Other words with a "=" go to that script too: each says at its top what it takes
//     shared <library> [local] [all]     makes the shared library from the archive that's here, with its tools/make_shared.jai (Linux)
//
// Those scripts are the old build's too. They start C compilers, linkers, cmake and the like, and write wherever they need to in their library. So, as with a generator, a script is compiled in this compiler
// run and works on a copy of its library in this run's folder, beside copies of what it uses from other libraries. tools/build_common_new.jai is there under the name tools/build_common.jai: it's what
// the scripts load, without a Jai compiler to start and without the modules that only Jacket has. Nothing in the library changes until the script has ended well and the archive is there and whole. Then:
//
//   - lib/<platform> moves to lib/<platform>.before-build, the new files move in, with the archive last, and what was there before is deleted. If this is killed on the way, the next `libs`
//     sorts it out: see the top of archives.jai;
//   - what the script took from the sources into vendor/ and tests/corpus/ replaces what's in the library, if that differs, and is named. On linux-x64 only: that's where the files in git are made;
//   - what it downloaded stays in .build/downloads, for the next build and for `offline`. The scripts check each download whenever they use it.
//
// A shared library that was there is gone after a build from source, as it was made from another archive.
//
// What needs another library's archive to be built gets it first: what its jai-libs.toml names, kept or downloaded as ever, and what the script names in a line that starts with BUILT_FIRST, kept or built
// from source, as a script that has it compiles against just that.

BUILT_FIRST :: "// Built first: ";
BUILD_SCRIPT  :: "tools/build_libs.jai";
SHARED_SCRIPT :: "tools/make_shared.jai";
SCRIPT_HELPERS :: "tools/build_common.jai";          // what the scripts load
OUR_HELPERS    :: "tools/build_common_new.jai";      // what they get

// What the script named, or "" when it names nothing.
built_first :: (script: string) -> [..] string {
    names: [..] string;
    for lines_of(script) if begins(it, BUILT_FIRST) for parts_of(from(it, BUILT_FIRST.count), #char " ") if it.count add_once(*names, it);
    return names;
}

// A word for the script. `target`, `platform` and `zig` would build for another platform, whose folder isn't this run's to write.
is_script_option :: (word: string) -> bool {
    equals := find_byte(word, #char "=");
    if equals <= 0 || !is_plain_name(cut(word, 0, equals)) return false;
    return !has(string.["target", "platform", "zig", "work", "base"], cut(word, 0, equals));
}

// The caller holds the library's lock, and has provided what it needs.
build_from_source :: (l: Library, options: Provide_Options) -> good: string, problem: string {
    script, read := read_entire_file(from_anywhere(tprint("%/%", l.folder, BUILD_SCRIPT)), log_errors = false);
    if !read return "", tprint("it has no %, or it can't be read", BUILD_SCRIPT);
    first := built_first(script);
    for first {
        other := find_library(it);
        if !other return "", tprint("% says that % is built first, and no library has that name", BUILD_SCRIPT, it);
        if !archive_missing(other) { print("note  building % with the archive of % that's here\n", l.name, other.name); continue; }
        needed := options;
        needed.from_source = true;
        needed.script_options = .[];
        if !provide_archive(other, needed) return "", tprint("% is built first, and couldn't be", other.name);
    }

    copy, problem := copy_for_script(l, first);
    if problem.count return "", problem;
    words: [..] string;
    array_add(*words, "force");
    array_add(*words, ..options.script_options);
    problem = run_script(l, copy, BUILD_SCRIPT, words);
    keep_downloads(l, copy);
    if problem.count return "", problem;

    // Where the script left it, in the copy.
    made := copy_string(tprint("%/%", copy, lib_folder(l)));
    files: [..] string;
    problem = add_files_below(path_of(this_run, made), "", *files);
    if problem.count return "", problem;
    if !has(files, archive_file(l)) return "", tprint("% said that all was well, but wrote no %", BUILD_SCRIPT, archive_path(l));
    if has(files, STAMP) return "", tprint("% wrote a %, which is for what's downloaded", BUILD_SCRIPT, STAMP);
    if has(files, BUILT_RECORD) return "", tprint("% wrote a %, which is the build's own record", BUILD_SCRIPT, BUILT_RECORD);
    for files if !is_plain_path(it) return "", tprint("% wrote a file with a name that can't be used: %", BUILD_SCRIPT, it);
    whole, details := run_archive_tool(l, "whole", path_of(this_run, tprint("%/%", made, archive_file(l))));
    if !whole return "", one_line(details);

    problem = replace_lib_folder(l, made, files);
    if problem.count return "", problem;
    problem = replace_what_came_from_source(l, copy);
    if problem.count return "", tprint("the archive is here, built from source, but %", problem);
    // Its record, as for one that its user keeps: otherwise the next `libs` takes it for one of unknown origin, compares it with the published one, and refuses it.
    recorded, output := run_archive_tool(l, "keep", l.name, tprint("%", this_process()), "built");
    if !recorded return "", tprint("the archive is here, built from source, but its record couldn't be written: %", last_line(output));
    if file_exists(from_anywhere(tprint("%/%", l.folder, SHARED_SCRIPT))) && OS == .LINUX print("note  % has no shared library now, so `#run` can't call it. To make one: shared %\n", l.name, l.name);
    return tprint("built from source, % files, the archive with %", files.count, one_line(details)), "";
}

make_shared_library :: (l: Library, words: [] string) {
    what := copy_string(tprint("shared library of %", l.name));
    if !file_exists(from_anywhere(tprint("%/%", l.folder, SHARED_SCRIPT))) { fail(what, tprint("it has no %, so it has none", SHARED_SCRIPT)); return; }
    #if OS != .LINUX { fail(what, "only Linux has them"); return; }
    if archive_missing(l) { fail(what, tprint("it's made from the archive, and that isn't here. %", how_to_get_archive(l))); return; }
    held, problem := take_lock(l);
    if !held { fail(what, problem); return; }
    defer release_lock(l);

    copy: string;
    copy, problem = copy_for_script(l, .[], with_archive = true);
    if !problem.count problem = run_script(l, copy, SHARED_SCRIPT, words);
    if problem.count { fail(what, problem); return; }
    made := copy_string(tprint("%/%", copy, lib_folder(l)));
    name := "";
    for files_in(path_of(this_run, made), ".so") {
        if name.count { fail(what, tprint("% wrote more than one: % and %", SHARED_SCRIPT, name, it)); return; }
        name = it;
    }
    if !name.count { fail(what, tprint("% said that all was well, but wrote none", SHARED_SCRIPT)); return; }
    // The record of a download has its checksum, and another one would make the next `libs` fetch it all again.
    stamp := stamp_text(from_anywhere(lib_folder(l)));
    for lines_of(stamp) {
        _, listed, two := checksum_and_name(it);
        if it_index && two && listed == name { fail(what, tprint("% was downloaded with its archive, so it stays. Build the archive first: libs % force", name, l.name)); return; }
    }
    problem = move_file(this_run, tprint("%/%", made, name), owned(l.folder, .LIB), name, replace = true);
    if problem.count { fail(what, problem); return; }
    // A record of an archive built here lists what lib/ holds, and now that has one more file.
    if has_built_record(from_anywhere(lib_folder(l))) {
        recorded, output := run_archive_tool(l, "keep", l.name, tprint("%", this_process()), ifx is_built_from_source(from_anywhere(lib_folder(l))) then "built" else "");
        if !recorded { fail(what, tprint("made, but the record of the archive built here couldn't be written again: %", last_line(output))); return; }
    }
    pass(tprint("%: made, %", what, from_anywhere(tprint("%/%", lib_folder(l), name))));
}

#scope_file

copies := 0;

// Short, as Windows' compilers stop at 260 letters, and sources have deep folders. Returns the copy's folder in this run's, which is laid out as the repository is.
copy_for_script :: (l: Library, first: [] string, with_archive := false) -> copy: string, problem: string {
    copies += 1;
    copy := copy_string(tprint("s%", copies));
    files, problem := library_files(from_anywhere(l.folder));
    if problem.count return copy, problem;
    for files {
        problem = copy_into_run(this_run, tprint("%/%/%", copy, l.folder, it), from_anywhere(tprint("%/%", l.folder, it)));
        if problem.count return copy, problem;
    }
    for string.["tools", "build_new"] for file: files_in(from_anywhere(it), "") {
        name := tprint("%/%", it, file);
        if name == SCRIPT_HELPERS continue;
        problem = copy_into_run(this_run, tprint("%/%", copy, ifx name == OUR_HELPERS then SCRIPT_HELPERS else name), from_anywhere(name));
        if problem.count return copy, problem;
    }
    problem = write_file(this_run, tprint("%/original.txt", copy), repository);   // for path_map_flag
    if problem.count return copy, problem;
    if with_archive problem = copy_into_run(this_run, tprint("%/%", copy, archive_path(l)), from_anywhere(archive_path(l)));
    if problem.count return copy, problem;

    others := linked_with(l, on_windows = OS == .WINDOWS);
    for first add_once(*others, it);
    for others {
        other := find_library(it);
        if !other || other.folder == l.folder continue;
        for string.["vendor", "tools"] {
            problem = copy_folder(copy, tprint("%/%", other.folder, it));
            if problem.count return copy, problem;
        }
        problem = copy_folder(copy, lib_folder(other));
        if problem.count return copy, problem;
        // A library that's built first can have downloaded what this one wants too, as llvm-faust has for faust.
        if has(first, it) problem = copy_downloads(copy, l, other);
        if problem.count return copy, problem;
    }
    problem = copy_downloads(copy, l, l);
    return copy, problem;
}

// `folder` is a path in the repository, and needn't be there.
copy_folder :: (copy: string, folder: string) -> problem: string {
    source := copy_string(from_anywhere(folder));
    if link_at(source) == .NOTHING_THERE return "";
    files: [..] string;
    problem := add_files_below(source, "", *files);
    for files if !problem.count problem = copy_into_run(this_run, tprint("%/%/%", copy, folder, it), tprint("%/%", source, it));
    return problem;
}

copy_downloads :: (copy: string, l: Library, owner: Library) -> problem: string {
    source := path_of(owned(owner.folder, .DOWNLOADS));
    if link_at(source) == .NOTHING_THERE return "";
    files: [..] string;
    problem := add_files_below(source, "", *files);
    for files if !problem.count {
        name := tprint("%/%/.build/%", copy, l.folder, it);
        if kind_of(this_run, name) == .NOTHING problem = copy_into_run(this_run, name, tprint("%/%", source, it));
    }
    return problem;
}

// The script prints as it goes, as a build can take hours, and has no time limit for that reason.
run_script :: (l: Library, copy: string, script: string, words: [] string) -> problem: string {
    r: Compile_Request;
    r.label  = copy_string(tprint("%/%", l.folder, script));
    r.files  = string.[path_of(this_run, tprint("%/%/%", copy, l.folder, script))];
    r.run_in = path_of(this_run, tprint("%/%", copy, l.folder));
    r.name   = "script";
    program := compile(r);
    if !program.ok return tprint("% doesn't compile: see the compiler's messages above", script);
    command: [..] string;
    array_add(*command, program.path);
    array_add(*command, ..words);
    keep_results_so_far(tprint("running %", r.label));
    print("---- % ----\n", r.label);
    // Not start.jai's way, which keeps what it prints and starts it in a group of its own, away from Ctrl-C: a build from source prints as it goes and is stopped with the build.
    // So this has run_command's risk in #run on Jacket that start.jai describes: the build can hang before the script has begun, and then has to be stopped by hand.
    result := run_command(..command, working_directory = r.run_in);
    print("---- the end of % ----\n", r.label);
    if result.type == .EXITED && result.exit_code == 0 return "";
    if result.type == .FAILED_TO_LAUNCH return tprint("% was compiled, and couldn't be started", script);
    if result.type != .EXITED return tprint("% was ended by signal %: see what it printed above", script, result.signal);
    return tprint("% ended with exit code %: see what it printed above", script, result.exit_code);
}

// After a build that failed too, as its downloads are as good. A script deletes one that isn't what it should be, so what's there has been checked, or hasn't been looked at yet and will be.
keep_downloads :: (l: Library, copy: string) {
    text, ok := read_entire_file(path_of(this_run, tprint("%/downloaded.txt", copy)), log_errors = false);
    if !ok return;
    below := with_plain_slashes(path_of(this_run, tprint("%/%/.build/", copy, l.folder)));
    place := owned(l.folder, .DOWNLOADS);
    problem := make_place(place, new = false);
    for lines_of(text) {
        path := with_plain_slashes(it);
        if problem.count || !begins(path, below) continue;
        name := copy_string(from(path, below.count));
        from_name := copy_string(tprint("%/%/.build/%", copy, l.folder, name));
        if !is_plain_path(name) || kind_of(this_run, from_name) != .FILE continue;
        problem = move_file(this_run, from_name, place, name, replace = true);
    }
    if problem.count print("note  what was downloaded can't be kept for the next time: %\n", problem);
}

// `made` is a folder in this run's, and `files` are what's in it.
replace_lib_folder :: (l: Library, made: string, files: [] string) -> problem: string {
    lib    := owned(l.folder, .LIB);
    before := owned(l.folder, .LIB_BEFORE_BUILD);
    after  := owned(l.folder, .LIB_AFTER_BUILD);
    // With nothing there before, an empty folder says the same: that this isn't done.
    problem: string;
    if kind_of(lib) == .NOTHING problem = make_place(before, new = true);
    else                        problem = move_place(lib, before);
    if problem.count return problem;
    problem = make_place(lib, new = true);
    marker := archive_file(l);
    for files if !problem.count && it != marker problem = move_file(this_run, tprint("%/%", made, it), lib, it);
    if !problem.count problem = move_file(this_run, tprint("%/%", made, marker), lib, marker);
    if problem.count {
        undoing := clear_place(lib);
        if !undoing.count undoing = move_place(before, lib);
        if undoing.count return tprint("%. And what was there before couldn't be put back: %. It's in %", problem, undoing, path_of(before));
        return tprint("%. What was there before is there again", problem);
    }
    // Renamed first, in one step, so that if this is killed while deleting, the next `libs` knows that the build had finished.
    problem = move_place(before, after);
    if !problem.count problem = clear_place(after);
    if problem.count return tprint("the archive is here, built from source, but what was there before can't be removed: %", problem);
    return "";
}

replace_what_came_from_source :: (l: Library, copy: string) -> problem: string {
    top := copy_string(tprint("%/%", copy, l.folder));
    for folder: string.["vendor", "tests/corpus"] {
        in_copy := path_of(this_run, tprint("%/%", top, folder));
        if link_at(in_copy) == .NOTHING_THERE continue;
        files: [..] string;
        problem := add_files_below(in_copy, "", *files);
        if problem.count return problem;
        for files {
            name := copy_string(tprint("%/%", folder, it));
            theirs, ok := read_entire_file(tprint("%/%", in_copy, it));
            if !ok return tprint("can't read %/%", in_copy, it);
            ours, there := read_entire_file(from_anywhere(tprint("%/%", l.folder, name)), log_errors = false);
            if there && ours == theirs continue;
            if HOST != "linux-x64" { print("note  %/% isn't what the sources have. A build on linux-x64 replaces it\n", l.folder, name); continue; }
            problem = replace_from_source(l.folder, name, this_run, tprint("%/%", top, name));
            if problem.count return problem;
            print("note  %/%: written, as it isn't what the sources have. Read what changed\n", l.folder, name);
        }
    }
    return "";
}
