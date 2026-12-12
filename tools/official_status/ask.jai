// Runs tools/translate on the code of one library that users import, and keeps its report for status.jai:
//
//     jaic tools/official_status/ask.jai - <library>
//
// tools/official_status/status.sh does that for every library. Each takes a compiler run of its own, as a compiler gives back nothing of what a program took until it
// ends: 5.3 GB for sqlite, the largest. It asks this compiler, so the library's archive has to be here.
#import "Compiler";
#import "Process";
#load "../translate/command.jai";
#load "library_files.jai";

#run,stallable {
    set_build_options_dc(.{do_output = false});
    words := get_build_options().compile_time_command_line;
    if words.count != 1 { compiler_report("ask.jai takes the name of a library"); return; }
    root := repository_root();
    folder: string;
    for string.["bindings", "libs", "ports"] if file_exists(tprint("%/%/%/jai-libs.toml", root, it, words[0])) folder = tprint("%/%/%", root, it, words[0]);
    if !folder { compiler_report(tprint("no library %", words[0])); return; }
    report := report_path(root, words[0]);
    make_directory_if_it_does_not_exist(path_strip_filename(report), recursive = true);
    if !write_entire_file(report, NOT_DONE) { compiler_report(tprint("can't write %", report)); return; }

    // Not the tests and examples: they aren't on the page, and of audio-plugin's there are more than the translator compiles in one process.
    arguments: [..] string;
    array_add(*arguments, "-quiet", "-no_problems", "-report", report);
    for imported_files(folder) array_add(*arguments, tprint("%/%", folder, it));
    code := run_command_line(arguments);
    if code > 1 exit(code);   // 1 only says that something was found
    text, ok := read_entire_file(report);
    if !ok || !write_entire_file(report, tprint("%1%2", text, END_OF_REPORT)) compiler_report(tprint("can't write %", report));
}
