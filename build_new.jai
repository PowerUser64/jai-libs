// The new build: one program for both Jai compilers, which never starts a compiler. It stands beside build.jai, which CI still uses, until
// it does everything that one does; then it takes its name. docs/BUILD_PLAN.md (branch ci/build-inproc) has the design.
//
//     jai  build_new.jai - <command> [library] [word...]     with the official compiler
//     jaic build_new.jai - <command> [library] [word...]     with Jacket
//
//     list                 every library: its version, whether this platform's archive is here, and what it needs
//     all [library...]     everything for every library, or for those named, in steps that go on after one fails: libs, then test and examples of each, then integration and demo when
//                          none was named. Words: those of libs but keep and force, and jobs=<n>, show and optimized for the tests. It needs far more memory than one library: build_new/all.jai
//     libs [library...]    provide the archive of each, or of every library: its own, and those of the libraries it needs: keep what's here and good, else download the published one
//                          and check it. Words: `offline`, `prebuilt-only` (fail on an archive that isn't the published one), `base=<url>` (download from there)
//                          One that's here without a record of where it's from, as after unpacking a package by hand, is compared with the published one, and refused if it's another.
//                          `libs <library> keep` says that it's yours on purpose
//                          `force` builds one library from source instead, and then `jobs=<n>` and other words with a "=" are for its script: build_new/source.jai
//     shared <library>     make its shared library for `#run` from the archive that's here. Linux, and maintainers only. Words for its script: `local`, `all`
//     examples <library>   build its examples, and run those that need no arguments. Words: as for libs, for what an example folder needs
//     imports <library>    check that its examples and tests import only what's declared, compiling them and writing nothing
//     test <library> [jobs=<n>] [only=<part of a name>[,<another>...]] [show] [optimized]
//                          find its @test procedures and the programs with an expected output, and run each in a process of its own. The procedures run several at once, `n` or
//                          as many as there are processors. Examples in doc comments are tests too. With `only`, those whose name or file holds one of the texts, and each text has to
//                          find something. `show` prints what passing ones printed as well, and `optimized` compiles them with optimization
//     test <library> in=<example>
//                          the same for the tests of an example that's a project of its own, examples/<example> with a jai-libs.toml. Words: those of `test`, and as for libs, for what it needs
//     rejections <library> [<part>/<parts>]
//                          try its programs that must not compile. A second step says if they were rejected for the right reason: rejections.jai
//     generate <library> [check]
//                          run its tools/generate.jai, and replace its raw module if that isn't what comes out, saying what changed. `check` replaces nothing, and fails instead. Words: as for libs
//     integration          a program that uses every library of bindings/ and libs/ together, and checks each. What it does with models is at its top: tests/integration/all_bindings.jai
//     demo                 many of them working on one job: tests/demo/demo.jai
//
// One library a run, but for `libs`, which compiles next to nothing, and `all`. A compiler gives back none of the memory that a program took to compile until it ends, so a run with many of them
// can outgrow the machine.
//
// Everything is compiled in this compiler run, each program in a workspace of its own (build_new/compile.jai). What it starts is only what it
// has compiled, and the system's downloading and unpacking programs (build_new/archive_tool.jai).
//
// How it went is in .build/results/<command>-<library>.txt too, whose last line starts with DONE if the run got to its end. Check for that as well
// as the exit code: build_new/results.jai says why.
//
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";
#load "build_new/text.jai";
#load "build_new/disk.jai";
#load "build_new/libraries.jai";
#load "build_new/packages.jai";
#load "build_new/owned.jai";
#if OS == .WINDOWS #load "build_new/owned_windows.jai";
else               #load "build_new/owned_posix.jai";
#load "build_new/install.jai";
#load "build_new/signals.jai";
#load "build_new/lock.jai";
#load "build_new/results.jai";
#load "build_new/compile.jai";
#load "build_new/imports.jai";
#load "build_new/archives.jai";
#load "build_new/source.jai";
#load "build_new/examples.jai";
#load "build_new/test_notes.jai";
#load "build_new/test_jobs.jai";
#load "build_new/test_verdict.jai";
#load "build_new/start.jai";
#load "build_new/tests.jai";
#load "build_new/built_first.jai";
#load "build_new/program_header.jai";
#load "build_new/programs.jai";
#load "build_new/doc_examples.jai";
#load "build_new/doc_tests.jai";
#load "build_new/readme_blocks.jai";
#load "build_new/readme_programs.jai";
#load "build_new/combined.jai";
#load "build_new/rejections.jai";
#load "build_new/generator.jai";
#load "build_new/git_state.jai";
#load "build_new/generate.jai";
#load "build_new/all.jai";

#run,stallable build();

COMMANDS :: string.["list", "all", "libs", "shared", "examples", "imports", "test", "rejections", "generate", "integration", "demo"];

build :: () {
    set_build_options_dc(.{do_output = false});
    problem := find_libraries(#filepath);
    if problem.count { refuse(problem); return; }
    set_working_directory(repository);

    // What follows a lone "-". Both compilers give only those words; this drops up to a "-" in case one ever gives more.
    words := get_build_options().compile_time_command_line;
    for words if it == "-" { words = array_view(words, it_index + 1); break; }
    if !words.count { refuse(nothing_asked(repository)); return; }
    command := words[0];
    if !has(COMMANDS, command) { refuse(tprint("there's no command `%`", command)); return; }

    options: Provide_Options;
    options.offline = environment("JAI_LIBS_OFFLINE").count > 0;
    chosen, for_script: [..] string;
    part, parts: int;
    only_check := false;
    in_example := "";
    for words {
        if it_index == 0 continue;
        if it == "offline"            options.offline = true;
        else if it == "prebuilt-only" options.prebuilt_only = true;
        else if it == "keep" && command == "libs" options.keep = true;
        else if it == "check" && command == "generate" only_check = true;
        else if begins(it, "base=")   options.base = from(it, 5);
        else if begins(it, "jobs=") && (command == "test" || command == "all") {
            tests_at_once = whole_number(from(it, 5));
            if tests_at_once < 1 { refuse(tprint("`%` isn't a number of tests to run at once, such as jobs=4", it)); return; }
        }
        else if begins(it, "in=") && command == "test" {
            in_example = from(it, 3);
            if !in_example.count { refuse("`in=` needs the name of a folder in the library's examples, such as in=denoise"); return; }
        }
        else if it == "optimized" && (command == "test" || command == "all") optimized_tests = true;
        else if it == "show" && (command == "test" || command == "all")      show_passed = true;
        else if begins(it, "only=") && command == "test" {
            texts := parts_of(from(it, 5), #char ",");
            for texts add_once(*chosen_tests, it);     // a second `only=` adds to the first
            if !texts.count { refuse("`only=` needs a part of a test's name, such as only=round_trip"); return; }
        }
        else if it == "force" && command == "libs" options.from_source = true;
        else if command == "shared" && (it == "local" || it == "all") array_add(*for_script, it);
        else if command == "libs" && is_script_option(it) array_add(*for_script, it);
        else if find_library(it)      add_once(*chosen, it);
        else if command == "rejections" && find_byte(it, #char "/") >= 0 {
            ok: bool;
            part, parts, ok = part_and_parts(it);
            if !ok { refuse(tprint("`%` isn't a part, such as 3/10", it)); return; }
        }
        else                          { refuse(tprint("no library, and no word that `%` takes, is called %", command, it)); return; }
    }
    if command == "libs" && for_script.count && !options.from_source { refuse(tprint("`%` is for building from source, so it goes with `force`", for_script[0])); return; }
    if options.from_source && options.prebuilt_only { refuse("`force` builds from source, and `prebuilt-only` says not to"); return; }
    options.script_options = for_script;
    // For what's started from here too. Anything in the repository that can reach the network looks at it.
    if options.offline set_environment("JAI_LIBS_OFFLINE", "1");

    if command == "list" {
        if chosen.count { refuse("`list` lists every library, so it takes no name"); return; }
        list_libraries();
        return;
    }
    these, refusal := which_libraries(command, chosen);
    if refusal.count { refuse(refusal); return; }
    if options.keep && chosen.count != 1 { refuse("`keep` needs the name of one library, whose archive is yours on purpose"); return; }
    if options.from_source && chosen.count != 1 { refuse("`force` needs the name of one library, whose archive is built from source"); return; }
    if options.from_source && options.keep { refuse("`force` builds the archive, and `keep` keeps the one that's here: ask for one of them"); return; }
    l: Library;
    if these.count l = these[0];

    example: *Library;
    if in_example.count {
        example, refusal = example_folder_called(l, in_example);
        if refusal.count { refuse(refusal); return; }
    }

    results_name := ifx example then tprint("%-in-%", l.name, example.name) else ifx these.count != 1 then (ifx chosen.count then "several" else "all") else ifx parts then tprint("%-%-of-%", l.name, part, parts) else l.name;
    end_children_with_this();
    // First the lock, as a second run would write the same results.
    // With several libraries, or for a program that uses them all, the repository's own .build is the one that's locked.
    problem = begin_run(ifx these.count != 1 || command == "all" then Library.{} else l);
    if !problem.count problem = begin_results(command, results_name);
    if problem.count { refuse(problem); return; }
    print("% % on %\n", command, ifx command == "all" && !chosen.count then "every library" else ifx these.count > 1 then tprint("% libraries", these.count) else ifx these.count then l.name else "every library", HOST);
    if command == {
        case "all";      run_all(these, named = chosen.count > 0, options);
        case "libs";     for these provide_archive(it, options);
        case "shared";   make_shared_library(l, for_script);
        case "examples"; build_examples(l, options);
        case "imports";  check_imports(l);
        case "test";     if example test_example_folder(l, example.*, options); else test_library(l, options);
        case "rejections"; try_rejections(l, part, parts);
        case "integration"; #through;
        case "demo";     build_combined(command);
        case "generate"; generate_library(*l, options, only_check);
    }
    end_run(keep = command == "rejections" || command == "demo");   // check_rejections is in it, or what the demo made
    error := finish_results(command, results_name);
    unlock(run_lock);
    if error.count compiler_report(error);
}

// Says why nothing was done, and makes the compiler exit with an error.
refuse :: (why: string) {
    print("build_new.jai: %\n\nusage: <your Jai compiler> build_new.jai - <command> [library] [word...]\n", why);
    print("  list | all [library...] | libs [library...] | libs <library> force [jobs=<n>] | shared <library> | examples <library> | imports <library> | test <library> [jobs=<n>] [only=<text>,...] [in=<example>] [show] [optimized] | rejections <library> [<part>/<parts>] | generate <library> [check] | integration | demo\n");
    print("  words: offline, prebuilt-only, keep, base=<url>, force. The top of build_new.jai explains them\n");
    compiler_report(why);
}

list_libraries :: () {
    for libraries {
        state := "no archive needed";
        if it.archive.count state = ifx archive_missing(it) then "archive missing" else "archive here";
        needs := ifx it.needs.count then tprint(", needs %", joined(it.needs, " ")) else "";
        print("%1  %2  %3%4\n", it.folder, it.version, state, needs);
    }
    print("DONE list: % libraries\n", libraries.count);
}

main :: () {}
