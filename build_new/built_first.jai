// What a library's tests need to have been built: programs that they start, and build scripts, such as those of audio-plugin's test plugins. A test mustn't start a compiler, so the build compiles them first,
// each in a workspace of its own, as `tests_need` in the manifest lists them:
//
//     tests_need = ["tests/probe/build", "tests/probe/allocates"]
//
// A script writes its own files, beside itself, and they stay there for the next run. So a test that only looked whether its plugin is there could take yesterday's for it. That's why two files say what this
// run has built. The variable JAI_LIBS_BUILT has the path of the first:
//
//     <path>            a line for each that was built: its name in the manifest, a tab, and its program, or nothing for a script
//     <path>.started    empty, and written before the first was built: what a script wrote in this run is at least as new. For a bundle look at the binary in it, as a script writes over files and the folder's
//                       own time stays
//
// It's set for every test, also when nothing is listed, with an empty file then. So a test that finds it unset is being run by something else, such as `jacket test`, and only then may it build what it needs by
// itself. If it could be empty here, a name that's missing in a manifest would have a test start a compiler, and nobody would notice.

BUILT_VARIABLE :: "JAI_LIBS_BUILT";

// One that can't be built is a failure by itself, and isn't in the list, so the tests that need it fail too.
build_what_tests_need :: (l: Library, rules: Import_Rules) {
    LIST :: "built";
    set_environment(BUILT_VARIABLE, path_of(this_run, LIST));   // whatever happens: without the file, a test that needs something fails
    problem := write_file(this_run, tprint("%.started", LIST), "");
    built: [..] string;
    if !problem.count for l.tests_need {
        what := tprint("needed by the tests: %/%", l.folder, it);
        file := copy_string(from_anywhere(tprint("%/%.jai", l.folder, it)));
        if !file_exists(file) { fail(what, tprint("% lists it in tests_need, and there's no such file", MANIFEST)); continue; }
        files: [..] string;
        array_add(*files, file);
        r := test_program(l, l.folder, files, rules);
        r.label  = copy_string(what);
        r.run_in = copy_string(folder_of(file));
        r.tests  = false;
        r.optimized = false;
        r.name   = with_dashes(tprint("needed_%", it));
        r.may_write_nothing = true;
        program := compile(r);
        imports := undeclared_imports(program, rules);
        if imports.count fail(tprint("imports of what's %", what), imports);
        if !program.ok { fail(what, "it doesn't compile: see the compiler's messages above"); continue; }
        array_add(*built, copy_string(tprint("%\t%", it, program.path)));
        pass(what);
    }
    if !problem.count problem = write_file(this_run, LIST, ifx built.count then tprint("%\n", joined(built, "\n")) else "");
    if problem.count fail(tprint("what the tests of % need", l.name), problem);
}
