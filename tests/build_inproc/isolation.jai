// What one workspace does to the next in the same compiler run. Each question prints one line. Compile-time code that can
// end the whole run (a crash, an endless loop, exit) is asked one at a time, since nothing after it may run.
//
//     jaic tests/build_inproc/isolation.jai - <empty folder to write in>            the questions that end by themselves
//     jaic tests/build_inproc/isolation.jai - <folder> <assert|null|segfault|loop|exit0|exit7>
//     jaic -run_budget 20000000 tests/build_inproc/isolation.jai - <folder> budget
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";

out: string;

#run,stallable {
    set_build_options_dc(.{do_output = false});
    words := get_build_options().compile_time_command_line;
    out = words[0];
    if words.count == 1 leaks(); else ends(words[1]);
}

leaks :: () {
    for string.["a", "b"] make_directory_if_it_does_not_exist(tprint("%/%/Thing", out, it), recursive = true);
    write_entire_file(tprint("%/a/Thing/module.jai", out), "WHERE :: \"a\";\n");
    write_entire_file(tprint("%/b/Thing/module.jai", out), "WHERE :: \"b\";\n");
    make_directory_if_it_does_not_exist(tprint("%/b/Params", out), recursive = true);
    write_entire_file(tprint("%/b/Params/module.jai", out), "#module_parameters(N := 0);\nVALUE :: N;\ncalls := 0;\ncount :: () -> int { calls += 1; return calls; }\n");

    USE_THING :: "#import \"Basic\";\n#import \"Thing\";\nmain :: () { print(\"%\", WHERE); }\n";
    print("module of the same name in another folder: a gives %, b gives %\n", build(USE_THING, "a"), build(USE_THING, "b"));
    print("import path of an earlier workspace: without it, the import %\n", build(USE_THING, ""));
    // Two constants put together, since the text holds its own format string.
    REST :: ");\nC :: #run count();\nmain :: () { print(\"N=% calls=%\", VALUE, C); }\n";
    with_1 := join("#import \"Basic\";\n#import \"Params\"(N = 1", REST);
    with_2 := join("#import \"Basic\";\n#import \"Params\"(N = 2", REST);
    print("module parameters, and a module's global counted up at compile time: first %, second %, the second again %\n",
          build(with_1, "b"), build(with_2, "b"), build(with_2, "b"));

    first := compiler_create_workspace("first");
    options := get_build_options(first);
    set_optimization(*options, .OPTIMIZED);
    options.array_bounds_check = .OFF;
    set_build_options(options, first);
    second := get_build_options(compiler_create_workspace("second"));
    print("options: bounds check is % in a workspace made after one that turned it off\n", second.array_bounds_check);

    before := copy_string(get_working_directory());
    build(tprint("#import \"Basic\";\n#import \"File\";\n#run set_working_directory(\"%\");\nmain :: () {}\n", out), "");
    after := get_working_directory();
    print("working folder: a #run in a workspace that changes it % for the build\n", ifx before == after then "doesn't change it" else "changes it");
    set_working_directory(before);
}

ends :: (what: string) {
    code := "";
    if what == {
        case "assert";   code = "#run assert(false, \"stop\");";
        case "null";     code = "#run { p: *int; p.* = 1; }";
        case "segfault"; code = "#if OS == .WINDOWS { crt :: #library,system \"msvcrt\"; } else { crt :: #library,system \"libc\"; }\nstrlen :: (s: *u8) -> u64 #foreign crt;\n#run strlen(null);";
        case "loop";     code = "#run { n := 0; while true n += 1; }";
        case "exit0";    code = "#run exit(0);";
        case "exit7";    code = "#run exit(7);";
        case "budget";   code = "#run { n := 0; while n < 8_000_000 n += 1; }";  // 40% of the budget, five times
    }
    times := ifx what == "budget" then 5 else 1;
    print("before: %\n", build("#import \"Basic\";\nmain :: () { print(\"built\"); }\n", ""));
    for 1..times print("% %: %\n", what, it, build(tprint("#import \"Basic\";\n%\nmain :: () { print(\"built\"); }\n", code), ""));
    print("after: %\n", build("#import \"Basic\";\nmain :: () { print(\"built\"); }\n", ""));
}

// Builds and runs a program in a workspace of its own, with one of our folders on its import path.
build :: (source: string, import_dir: string) -> string {
    w := compiler_create_workspace("program");
    options := get_build_options(w);
    options.output_executable_name = "program";
    options.output_path = out;
    options.text_output_flags = 0;
    if import_dir.count {
        paths: [..] string;
        array_add(*paths, ..options.import_path);
        array_add(*paths, tprint("%/%", out, import_dir));
        options.import_path = paths;
    }
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string(source, w);
    ok := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE { ok = (cast(*Message_Complete) message).error_code == .NONE; break; }
    }
    compiler_end_intercept(w);
    if !ok return "failed";
    result, output := run_command(tprint("%/program", out), capture_and_return_output = true, timeout_ms = 10_000);
    return output;
}

main :: () {}
