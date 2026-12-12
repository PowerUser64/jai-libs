// `integration` and `demo`: one program each that uses the libraries of bindings/ and libs/ together, so a clash between two of them shows. Ports aren't on their import path, as one is GPL.
//
// Both write beside themselves, in this run's folder, and find the repository above that. The folder is kept after `demo`, whose files are its result, until the next run.

Combined :: struct { command, source, label: string; }   // `label` is how the program calls itself in its last line

COMBINED :: Combined.[
    .{"integration", "tests/integration/all_bindings.jai", "integration test"},
    .{"demo",        "tests/demo/demo.jai",                "demo"},
];

// Both take seconds, so this names a hang rather than waiting for a CI job's limit.
COMBINED_TIME_LIMIT_S :: 300;

is_combined :: (command: string) -> bool {
    for COMBINED if it.command == command return true;
    return false;
}

build_combined :: (command: string) {
    source, label := "";
    for COMBINED if it.command == command { source = it.source; label = it.label; }
    missing := 0;
    for libraries if !begins(it.folder, "ports/") && !has(PAUSED, it.folder) && archive_missing(it) {
        fail(tprint("archive of %", it.name), tprint("it isn't here. %", how_to_get_archive(it)));
        missing += 1;
    }
    if missing return;

    r: Compile_Request;
    r.label = command;
    files: [..] string;
    array_add(*files, copy_string(from_anywhere(source)));
    r.files = files;
    r.import_paths = string.[copy_string(from_anywhere("bindings")), copy_string(from_anywhere("libs"))];
    r.run_in = copy_string(from_anywhere(folder_of(source)));
    r.name = copy_string(command);
    program := compile(r);
    if !program.ok { fail(command, "it doesn't compile: see the compiler's messages above"); return; }

    keep_results_so_far(tprint("running %", command));
    ended, unknown := run_by_itself("combined", repository, COMBINED_TIME_LIMIT_S, program.path);
    print("%", ended.output);
    if ended.error.count print("---- standard error ----\n%\n", ended.error);
    why := ifx unknown.count then unknown_end(unknown) else how_it_failed(ended, COMBINED_TIME_LIMIT_S);
    if why.count fail(command, why);
    else {
        // One of the libraries could end the program with 0.
        count := checks_passed(ended.output, label);
        if count > 0       pass(tprint("%: % checks", command, count));
        else if count == 0 fail(command, "it ended with exit code 0, and had checked nothing");
        else               fail(command, tprint("it ended early: exit code 0, and no line says \"%: <number> checks passed\"", label));
    }
}
