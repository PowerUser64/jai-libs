// The new build: one program for both Jai compilers, which never starts a compiler. It stands beside build.jai, which CI still uses, until
// it does everything that one does; then it takes its name. docs/BUILD_PLAN.md (branch ci/build-inproc) has the design.
//
//     jai  build_new.jai - <command> [library] [word...]     with the official compiler
//     jaic build_new.jai - <command> [library] [word...]     with Jacket
//
//     list                 every library: its version, whether this platform's archive is here, and what it needs
//     libs <library>       provide its archive, and those of the libraries it needs: keep what's here and good, else download the published one
//                          and check it. Words: `offline`, `prebuilt-only` (fail on an archive that wasn't fetched), `base=<url>` (download from there).
//                          `force` builds it from source instead, and then `jobs=<n>` and other words with a "=" are for its script: build_new/source.jai
//     shared <library>     make its shared library for `#run` from the archive that's here. Linux, and maintainers only. Words for its script: `local`, `all`
//     examples <library>   build its examples, and run those that need no arguments. Words: as for libs, for what an example folder needs
//     imports <library>    check that its examples and tests import only what's declared, compiling them and writing nothing
//     test <library>       find its @test procedures and the programs with an expected output, and run each in a process of its own
//     rejections <library> [<part>/<parts>]
//                          try its programs that must not compile. A second step says if they were rejected for the right reason: rejections.jai
//
// One library a run. A compiler gives back none of the memory that a program took to compile until it ends, so a run with many of them
// can outgrow the machine.
//
// Everything is compiled in this compiler run, each program in a workspace of its own (build_new/compile.jai). What it starts is only what it
// has compiled, and the system's downloading and unpacking programs (build_new/archive_tool.jai).
//
// How it went is in .build/results/<command>-<library>.txt too, whose last line starts with DONE if the run got to its end. Check for that as well
// as the exit code: build_new/results.jai says why.
//
// Not here yet, and said plainly when asked for: examples in doc comments, tests that start a compiler (all of libs/audio-plugin's), and the combined programs.
// libs/shell is paused by the user, and refused.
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
#load "build_new/test_process.jai";
#load "build_new/tests.jai";
#load "build_new/program_header.jai";
#load "build_new/programs.jai";
#load "build_new/rejections.jai";
#load "build_new/combined.jai";

#run,stallable build();

COMMANDS :: string.["list", "libs", "shared", "examples", "imports", "test", "rejections", "integration", "demo"];

// Libraries whose own code starts a compiler, so this can't build them yet.
BUILT_WITH_A_COMPILER :: string.["libs/audio-plugin"];

build :: () {
    set_build_options_dc(.{do_output = false});
    problem := find_libraries(#filepath);
    if problem.count { refuse(problem); return; }
    set_working_directory(repository);

    // What follows a lone "-". Both compilers give only those words; this drops up to a "-" in case one ever gives more.
    words := get_build_options().compile_time_command_line;
    for words if it == "-" { words = array_view(words, it_index + 1); break; }
    if !words.count { refuse("nothing was asked for"); return; }
    command := words[0];
    if command == "all" { refuse("this build does one library a run, so it has no `all`"); return; }
    if command == "generate" { refuse(tprint("`%` isn't in this build yet", command)); return; }
    if !has(COMMANDS, command) { refuse(tprint("there's no command `%`", command)); return; }

    options: Provide_Options;
    options.offline = environment("JAI_LIBS_OFFLINE").count > 0;
    chosen, for_script: [..] string;
    part, parts: int;
    for words {
        if it_index == 0 continue;
        if it == "offline"            options.offline = true;
        else if it == "prebuilt-only" options.prebuilt_only = true;
        else if begins(it, "base=")   options.base = from(it, 5);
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
    // Whole-repository programs, so they don't take a library, and don't hold one a run. They start their own run in the repository, not one library's.
    if command == "integration" || command == "demo" {
        if chosen.count { refuse(tprint("`%` is one whole program, so it takes no library name", command)); return; }
        end_children_with_this();
        problem = begin_combined_run();
        if !problem.count problem = begin_results(command, command);
        if problem.count { refuse(problem); return; }
        print("% on %\n", command, HOST);
        build_combined(command, options);
        end_run(false);
        error := finish_results(command, command);
        unlock(run_lock);
        if error.count compiler_report(error);
        return;
    }
    if !chosen.count { refuse(tprint("`%` needs the name of a library", command)); return; }
    if chosen.count > 1 { refuse(tprint("one library a run, and this names %: %. Run it once for each: the compiler keeps the memory of every program until it ends", chosen.count, joined(chosen, ", "))); return; }
    l := find_library(chosen[0]);
    if has(PAUSED, l.folder) { refuse(tprint("% is paused by the user, and this build doesn't touch it", l.name)); return; }
    if has(BUILT_WITH_A_COMPILER, l.folder) && command != "libs" { refuse(tprint("`% %` can't run here yet: its plugins are built by scripts that start the compiler. The old build does it", command, l.name)); return; }

    results_name := ifx parts then tprint("%-%-of-%", l.name, part, parts) else l.name;
    end_children_with_this();
    // First the lock, as a second run would write the same results.
    problem = begin_run(l);
    if !problem.count problem = begin_results(command, results_name);
    if problem.count { refuse(problem); return; }
    print("% % on %\n", command, l.name, HOST);
    if command == {
        case "libs";     provide_archive(l, options);
        case "shared";   make_shared_library(l, for_script);
        case "examples"; build_examples(l, options);
        case "imports";  check_imports(l);
        case "test";     test_library(l);
        case "rejections"; try_rejections(l, part, parts);
    }
    end_run(keep = command == "rejections");   // check_rejections is in it
    error := finish_results(command, results_name);
    unlock(run_lock);
    if error.count compiler_report(error);
}

// Says why nothing was done, and makes the compiler exit with an error.
refuse :: (why: string) {
    print("build_new.jai: %\n\nusage: <your Jai compiler> build_new.jai - <command> [library] [word...]\n", why);
    print("  list | libs <library> | shared <library> | examples <library> | imports <library> | test <library> | rejections <library> [<part>/<parts>]\n");
    print("  words: offline, prebuilt-only, base=<url>, force. The top of build_new.jai explains them\n");
    compiler_report(why);
}

list_libraries :: () {
    for libraries {
        state := "no archive needed";
        if it.archive.count state = ifx archive_missing(it) then "archive missing" else "archive here";
        if has(PAUSED, it.folder) state = "paused, refused";
        needs := ifx it.needs.count then tprint(", needs %", joined(it.needs, " ")) else "";
        print("%1  %2  %3%4\n", it.folder, it.version, state, needs);
    }
    print("DONE list: % libraries\n", libraries.count);
}

main :: () {}
