// Tries a few of jai-libs' libraries on the compiler that is compiling this file. Everything happens at compile time, and no
// executable is written for this file. README.md says what each line means.
//
//     <compiler> run_libs.jai                         everything
//     <compiler> run_libs.jai - midi blake3           only these libraries (the questions and the kit's own check always run)
//     <compiler> run_libs.jai - keep                  don't delete the programs built
//
// Each compile is a compiler process of its own, and each test a process of its own, so one failure hides nothing else. What
// is printed is our own text only. The compiler's messages for what failed go to .out/messages/, and nowhere else.

#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

#load "generator.jai";
#load "plugin.jai";

COMPILE_TIMEOUT_MS :: 300_000;
RUN_TIMEOUT_MS     :: 120_000;
WORKER :: "@@lib ";  // lines a child prints for us start with this

Example :: struct {
    name: string;
    arguments: [] string;  // paths in the staged library's folder; none means run it plainly
    expected: string;      // text its output must hold, when it's run with arguments
    compile_only: bool;    // it needs something the kit doesn't have
}

// A program beside the examples, named by its path under .out/stage/.
Program :: struct {
    path: string;          // without ".jai"
    golden: bool;          // it must print exactly what is in the file beside it that ends in ".stdout"
}

Library :: struct {
    name: string;          // its folder in libs/
    inside: string;        // or it's a module in the folder of this library, which comes before it
    raw: bool;             // has a c/ module of its own
    archive: string;       // the static archive's path in the library, without its ending
    c_source: string;      // its C file in csrc/, for BuildCpp
    packed: string;        // or the packed archive it comes in
    models: bool;          // put models/ in it
    examples: [] Example;
    tests: [] string;
    shared: string;        // a file in tests/ that the others need beside them, or "". It may have tests of its own
    steps: bool;           // has programs in steps/<its name, / as _>/, from the simplest on. They run before its tests
    programs: [] Program;
}

OFFLINE_MODEL :: "models/sherpa-onnx-zipformer-small-en-2023-06-26";
CLIP          :: "models/sherpa-onnx-zipformer-small-en-2023-06-26/test_wavs/0.wav";
CLIP_TEXT     :: "AFTER EARLY NIGHTFALL THE YELLOW LAMPS WOULD LIGHT UP HERE AND THERE THE SQUALID QUARTER OF THE BROTHELS";

libraries: [..] Library;

list_libraries :: () {
    l: Library;
    l.name = "sherpa-onnx";
    l.raw = true;
    l.archive = "lib/linux-x64/libsherpa-onnx";
    l.packed = "archives/sherpa-onnx-linux-x64.tar.gz";
    l.models = true;
    add_example(*l, "hello");
    add_example(*l, "transcribe_file", CLIP_TEXT, OFFLINE_MODEL, CLIP);
    add_example(*l, "vad", "YELLOW LAMPS", "models/silero_vad_v5.onnx", OFFLINE_MODEL, CLIP);
    for string.["streaming", "keywords", "speaker_id", "tts"] {
        add_example(*l, it);
        l.examples[l.examples.count-1].compile_only = true;
    }
    // The files that need no model first.
    add_tests(*l, "basic", "api", "linking", "compile_time", "models");
    l.shared = "counting";
    array_add(*libraries, l);

    l = .{};
    l.name = "midi";
    add_example(*l, "hello");
    add_example(*l, "dump_smf");
    add_example(*l, "write_melody");
    add_tests(*l, "messages", "mpe", "notes", "smf", "ump");
    array_add(*libraries, l);

    l = .{};
    l.name = "ebur128";
    l.raw = true;
    l.archive = "lib/linux-x64/libebur128";
    l.c_source = "ebur128_all.c";
    add_example(*l, "hello");
    add_example(*l, "normalize");
    add_tests(*l, "api", "compile_time", "ebu_3341", "ebu_3342");
    l.shared = "signals";
    array_add(*libraries, l);

    l = .{};
    l.name = "blake3";
    l.raw = true;
    l.archive = "lib/linux-x64/libblake3";
    l.c_source = "blake3_all.c";
    add_example(*l, "hello");
    add_tests(*l, "api", "compile_time", "vectors", "zero_value");
    array_add(*libraries, l);

    // SQLite is built without the vec1 extension, so nothing here searches vectors. The modules come in the order in which they
    // build on each other: the binding, the ORM's JSON code, which needs no database, and the ORM. Its steps go from a model's SQL
    // to filters, so that a failure in one hides nothing before it.
    l = .{};
    l.name = "sqlite";
    l.raw = true;
    l.archive = "lib/linux-x64/libsqlite3";
    l.c_source = "sqlite_all.c";
    add_example(*l, "hello");
    add_example(*l, "notes");
    add_tests(*l, "basics", "errors", "conventions", "files", "ownership", "functions", "callbacks", "vectors", "compile_time");
    l.shared = "basics";
    array_add(*libraries, l);

    l = .{};
    l.name = "sqlite/orm/json";
    l.inside = "sqlite";
    add_tests(*l, "json");
    l.shared = "random";
    array_add(*libraries, l);

    l = .{};
    l.name = "sqlite/orm";
    l.inside = "sqlite";
    l.steps = true;
    add_program(*l, "sqlite/orm/tests/query_holes/by_jacket", golden = true);
    add_program(*l, "sqlite/orm/tests/query_holes/by_the_orm", golden = true);
    add_program(*l, "sqlite/orm/tests/query_holes/baked_constant", golden = true);
    add_program(*l, "sqlite/examples/orm");
    add_tests(*l, "helpers", "model", "values", "fetch", "crud", "cache", "migrate", "plan", "filter", "relations", "extras", "transaction", "transaction_check",
        "ownership", "compile_check", "realworld");
    l.shared = "helpers";
    array_add(*libraries, l);

    l = .{};
    l.name = "sqlite/vector";
    l.inside = "sqlite";
    array_add(*libraries, l);
}

add_program :: (l: *Library, path: string, golden := false) {
    list: [..] Program;
    array_add(*list, ..l.programs);
    array_add(*list, .{path, golden});
    l.programs = list;
}

add_example :: (l: *Library, name: string, expected := "", arguments: ..string) {
    e: Example;
    e.name = name;
    e.expected = expected;
    e.arguments = array_copy(arguments);
    list: [..] Example;
    array_add(*list, ..l.examples);
    array_add(*list, e);
    l.examples = list;
}

add_tests :: (l: *Library, names: ..string) { l.tests = array_copy(names); }

here: string;      // this file's folder, ending in "/"
out: string;       // here + ".out"
stage: string;     // out + "/stage": the import path, where each library's folder is copied
compiler: string;
testing_missing := false; // the compiler said that `#import "Extensions/Testing"` finds nothing, or found another module than ours
keep_programs := false;
message_files := 0;

passed, failed, skipped, unasked: int;
Tally :: struct { name: string; passed: int; failed: int; skipped: int; unasked: int; }
tallies: [..] Tally;

#run,stallable run_libs();

run_libs :: () {
    set_build_options_dc(.{do_output = false});
    here = #filepath;
    if here.count && here[here.count-1] != #char "/" && here[here.count-1] != #char "\\" here = tprint("%/", here);
    out = tprint("%.out", here);
    stage = tprint("%/stage", out);
    compiler = get_path_of_running_executable();

    words := get_build_options().compile_time_command_line;
    for words if it == "-" { words = array_view(words, it_index + 1); break; }
    if words.count == 4 && words[0] == "worker-module" { worker_module(words[1], words[2], words[3]); return; }
    if words.count == 4 && words[0] == "worker-tests"  { worker_tests(words[1], words[2], words[3]); return; }

    if plugin_worker(words) return;

    list_libraries();
    wanted: [..] string;
    for words {
        if it == "keep" { keep_programs = true; continue; }
        known := it == PLUGIN;
        for l: libraries if l.name == it && !l.inside.count known = true;
        if known array_add(*wanted, it);
        else print("note: no library named \"%\" in this kit\n", it);
    }

    start := seconds_since_init();
    make_folder(out);
    make_folder(tprint("%/messages", out));
    make_folder(tprint("%/questions", out));
    make_folder(tprint("%.build", here));  // for this file's own children
    if file_exists(stage) {
        print("STOPPED: .out/stage is here from an earlier run. Delete .out/ and run again.\n");
        exit(1);
    }
    make_folder(stage);
    print("=== jai-libs library trial: OS=% CPU=% ===\n", OS, CPU);

    stage_testing();
    begin("questions");
    ask_questions();

    begin("kit");
    say_how_imports_are_found();
    check_the_kit();

    for * libraries {
        if wanted.count && !has(wanted, it.name) && !(it.inside.count && has(wanted, it.inside)) continue;
        begin(it.name);
        try_library(it);
    }

    if !wanted.count || has(wanted, PLUGIN) {
        begin(PLUGIN);
        try_the_plugin();
    }

    generate := !wanted.count;
    for GENERATED_LIBRARIES if has(wanted, it) generate = true;
    if generate {
        begin("generator");
        try_the_generator(wanted);
    }

    print("=== summary ===\n");
    for tallies print("SUMMARY %: % PASS, % FAIL, % SKIP, % UNASKED\n", it.name, it.passed, it.failed, it.skipped, it.unasked);
    print("=== % PASS, % FAIL, % SKIP, % UNASKED in % s ===\n", passed, failed, skipped, unasked, cast(int) (seconds_since_init() - start));
}

// ---- Reporting ----

begin :: (name: string) {
    print("--- % ---\n", name);
    t: Tally;
    t.name = name;
    array_add(*tallies, t);
}

tally :: () -> *Tally { return *tallies[tallies.count-1]; }

pass :: (format: string, args: ..Any) { report("PASS", format, ..args); passed += 1;  tally().passed += 1; }
fail :: (format: string, args: ..Any) { report("FAIL", format, ..args); failed += 1;  tally().failed += 1; }
skipped_step :: (format: string, args: ..Any) { report("SKIP", format, ..args); skipped += 1; tally().skipped += 1; }
// Something else went wrong first, so this says nothing about what was asked.
not_asked :: (format: string, args: ..Any) { report("UNASKED", format, ..args); unasked += 1; tally().unasked += 1; }
info :: (format: string, args: ..Any) { report("INFO", format, ..args); }

// One line, without this machine's folders in it, and not too long.
report :: (kind: string, format: string, args: ..Any) {
    text := without(tprint(format, ..args), here);
    if text.count > 700 text.count = 700;
    print("% %\n", kind, text);
}

// ---- The compiler, as a child ----

Compile :: struct {
    ok: bool;
    reason: string;   // why not, in our own words
    output: string;
    program: string;  // the executable, if one was asked for and written
    about_source: bool;  // it failed, and the compiler named an error in a file of ours, or a module it can't find
}

// Runs the compiler with these arguments in .out/work/<label>, and expects an executable named `exe` there unless it's "".
// The first argument is the source file. The compiler keeps its object files in .build/ beside it, and the official one doesn't make
// that folder where it can't, so it's made here for every file under .out/.
compile :: (label: string, exe: string, arguments: ..string) -> Compile {
    result: Compile;
    if begins(arguments[0], out) make_folder(tprint("%.build", folder_of(arguments[0])));
    dir := work_folder(label);
    command: [..] string;
    array_add(*command, compiler);
    array_add(*command, ..arguments);
    process, output, error, timed_out := run_command(..command, working_directory = dir,
        capture_and_return_output = true, timeout_ms = COMPILE_TIMEOUT_MS);
    result.output = tprint("%\n%", output, error);
    if exe.count {
        path := tprint("%/%", dir, exe);
        if !file_exists(path) path = tprint("%.exe", path);
        if file_exists(path) result.program = path;
    }
    result.ok = !timed_out && process.exit_code == 0 && process.signal == 0 && (!exe.count || result.program.count > 0);
    if result.ok return result;

    ended := tprint("compiler exit %", process.exit_code);
    if timed_out             ended = "the compiler timed out";
    else if process.signal   ended = tprint("the compiler ended by signal %", process.signal);
    result.reason = tprint("% (%)", explain(result.output), ended);
    result.about_source = first_place(result.output).count > 0 || missing_module(result.output).count > 0;
    save_messages(label, result.output);
    return result;
}

save_messages :: (label: string, text: string) {
    message_files += 1;
    name := tprint("%-%", formatInt(message_files, minimum_digits = 3), flat(label));
    write_entire_file(tprint("%/messages/%.txt", out, name), tprint("--- messages for % ---\n%\n--- end of messages for % ---\n", label, text, label));
}

// What kind of failure the messages show. Only names of C symbols and places in our own files are taken from them.
explain :: (text: string) -> string {
    if contains(text, "isn't here") && contains(text, "archive") return "the library's own check says its archive isn't in place";
    symbols := undefined_symbols(text);
    if symbols.count {
        b: String_Builder;
        for symbols if it_index < 20 print_to_builder(*b, " %", it);
        return tprint("linking failed: % undefined symbols, first:%", symbols.count, builder_to_string(*b));
    }
    for string.["cannot find -l", "unable to find library", "cannot find /", "cannot open "] {
        if contains(text, it) return "linking failed: the linker couldn't find a library or file";
    }
    for line: lines_of(text) {
        at := find(line, "csrc/");
        if at < 0 || !contains(line, "error") || contains(line, ".jai:") continue;
        place := cut(line, at + 5, line.count - at - 5);
        end := find(place, ": ");
        if end > 0 return tprint("the C compiler reported an error, first at %", cut(place, 0, end));
    }
    // The raw modules' own layout checks, in their own words: "X.y is at byte 8, and at 4 in C".
    for line: lines_of(text) {
        if !ends(line, " in C") continue;
        for mark: string.["ssertion failed: ", "ssertion failed "] {
            at := find(line, mark);
            if at >= 0 return tprint("a layout check failed: %", cut(line, at + mark.count, line.count - at - mark.count));
        }
    }
    module := missing_module(text);
    if module.count return tprint("no module \"%\" is found", module);
    place := first_place(text);
    if place.count return tprint("didn't compile, first at %", place);
    if contains(text, "Unable to open output file") return "the compiler couldn't write its object files";
    for string.["elocation", "inker", "ld:"] if contains(text, it) return "linking failed, for another reason";
    return "didn't compile, at no place in our own files";
}

undefined_symbols :: (text: string) -> [..] string {
    symbols: [..] string;
    for line: lines_of(text) {
        for mark: string.["undefined reference to ", "undefined symbol: "] {
            at := find(line, mark);
            if at < 0 continue;
            name := c_name(cut(line, at + mark.count, line.count - at - mark.count));
            if name.count && !has(symbols, name) array_add(*symbols, name);
        }
    }
    return symbols;
}

// The module in a message that says it can't be found, or "". The message has to name it: an import is blamed for nothing else.
missing_module :: (text: string) -> string {
    for line: lines_of(text) {
        // The official compiler: Unable to find a module called 'X' in ... Jacket: module `X` not found
        mark := "nable to find a module called '";
        at := find(line, mark);
        if at < 0 && contains(line, "` not found") { mark = "module `"; at = find(line, mark); }
        if at < 0 continue;
        name := cut(line, at + mark.count, line.count - at - mark.count);
        n := 0;
        while n < name.count && name[n] != #char "'" && name[n] != #char "`" n += 1;
        return cut(name, 0, n);
    }
    return "";
}

// The first "<our file>:<line>" of an error in the messages. A warning's place doesn't count. Compilers name files by full or relative paths, so this looks for the folder
// names of the kit, and takes nothing that isn't in it.
first_place :: (text: string) -> string {
    for line: lines_of(text) {
        colon := find(line, ".jai:");
        if colon < 0 || !contains(line, "rror") continue;  // "Error:" or "error["
        end := colon + 5;
        while end < line.count && line[end] >= #char "0" && line[end] <= #char "9" end += 1;
        if end == colon + 5 continue;
        path := cut(line, 0, colon + 4);
        for folder: string.["stage/", "stage_simple_link/", "generated_work/", "questions/", "steps/", "generator/"] {
            at := find(path, folder);
            if at < 0 || (at > 0 && path[at-1] != #char "/") continue;
            inside := cut(path, at, path.count - at);
            rest := cut(path, at + folder.count, path.count - at - folder.count);
            in_kit := file_exists(tprint("%%", here, inside)) || file_exists(tprint("%/%", out, inside));
            if !in_kit continue;
            shown := ifx folder == "stage/" then rest else inside;
            return tprint("%:%", shown, cut(line, colon + 5, end - colon - 5));
        }
    }
    return "";
}

// The C identifier at the start of `text`, after any quote.
c_name :: (text: string) -> string {
    s := text;
    while s.count && !is_name_byte(s[0]) { s.data += 1; s.count -= 1; }
    n := 0;
    while n < s.count && is_name_byte(s[n]) n += 1;
    s.count = n;
    return s;
}

is_name_byte :: (c: u8) -> bool {
    return (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "_";
}

// ---- Running what was built ----

Run :: struct {
    ok: bool;        // exit code 0
    ended: string;   // how it ended, if not
    output: string;  // both streams
}

run_program :: (label: string, program: string, arguments: ..string) -> Run {
    result: Run;
    command: [..] string;
    array_add(*command, program);
    array_add(*command, ..arguments);
    process, output, error, timed_out := run_command(..command, working_directory = work_folder(tprint("% run", label)),
        capture_and_return_output = true, timeout_ms = RUN_TIMEOUT_MS);
    result.output = tprint("%\n%", output, error);
    result.ok = !timed_out && process.exit_code == 0 && process.signal == 0;
    if timed_out           result.ended = tprint("timed out after % s", RUN_TIMEOUT_MS / 1000);
    else if process.signal result.ended = tprint("ended by signal %", process.signal);
    else                   result.ended = tprint("exit %", process.exit_code);
    return result;
}

discard_program :: (program: string) {
    if program.count && !keep_programs file_delete(program);  // sherpa-onnx's are 40 MB each
}

// ---- Questions ----

ask_questions :: () {
    folder := tprint("%questions", here);
    for files_in(folder, ".jai") {
        id := cut(it, 0, it.count - 4);
        label := tprint("question %", id);
        // In a folder of its own that can be written to: the official compiler puts .build/ beside a program's source.
        own := tprint("%/questions/%", out, id);
        make_folder(own);
        copy_file_to(tprint("%/%", folder, it), tprint("%/%", own, it));
        if begins(id, "layout_helper") write_entire_file(tprint("%/raw_module_helper.jai", own), layout_helper());
        built := compile(label, "question", tprint("%/%", own, it), "-import_dir", tprint("%/modules", folder),
            "-import_dir", stage, "-output_path", work_folder(label), "-exe", "question");
        if id == "import_testing" && !built.ok {
            // Only these two say anything about the import.
            if missing_module(built.output) == "Extensions/Testing" || (built.about_source && contains(built.output, "JAI_LIBS_TESTING")) testing_missing = true;
        }
        if ends(id, "_reject") {
            // It must not compile, for the reason that's ours.
            if built.ok                                                  fail("question %: it compiled, and mustn't", id);
            else if contains(built.output, "is at byte 8, and at 4 in C") pass("question %: rejected, with the check's own message", id);
            else if built.about_source                                   fail("question %: it didn't compile, but not for what it's meant to show: %", id, built.reason);
            else                                                         not_asked("question %: %", id, built.reason);
            discard_program(built.program);
            continue;
        }
        if !built.ok {
            if built.about_source fail("question %: %", id, built.reason);
            else                  not_asked("question %: %", id, built.reason);
            continue;
        }
        ran := run_program(label, built.program);
        discard_program(built.program);
        line := "";
        for lines_of(ran.output) for kind: string.["PASS ", "FAIL ", "INFO "] if begins(it, tprint("%%", kind, id)) line = it;
        if !ran.ok || !line.count { fail("question %: built, but its program gave no answer (%)", id, ran.ended); continue; }
        rest := cut(line, 5, line.count - 5);
        if begins(line, "PASS ")      pass("question %", rest);
        else if begins(line, "FAIL ") fail("question %", rest);
        else                          info("question %", rest);
    }
}

// ---- The test module, and a check that it can fail ----

// On the import path under both names: the one the test files use, and one with no slash for when that isn't found.
stage_testing :: () {
    make_folder(tprint("%/Extensions", stage));
    copy_folder(tprint("%testing", here), tprint("%/Extensions/Testing", stage));
    copy_folder(tprint("%testing", here), tprint("%/jai_libs_testing", stage));
}

say_how_imports_are_found :: () {
    if testing_missing info("test module: the compiler says `#import \"Extensions/Testing\"` doesn't find ours; that line alone is replaced in copies of the test files");
    else               info("test module: the test files run unchanged, with `#import \"Extensions/Testing\"` for ours");
}

check_the_kit :: () {
    make_stage("selftest", tprint("%selftest", here));
    results, problem := run_test_file("selftest", "outcomes", "");
    if problem.count { fail("kit check: its own tests didn't build: %", problem); return; }
    wrong: [..] string;
    ok_names   := string.["right_expectations"];
    skip_names := string.["skips"];
    fail_names := string.["wrong_number", "wrong_sign", "wrong_string", "wrong_enum", "wrong_array", "wrong_length", "wrong_struct",
        "wrong_near", "wrong_condition", "fails_then_passes", "required_stops_the_test", "crashes", "asserts"];
    for results {
        expected := Outcome.NONE;
        if has(ok_names, it.name)   expected = .PASS;
        if has(skip_names, it.name) expected = .SKIP;
        if has(fail_names, it.name) expected = .FAIL;
        if it.outcome != expected array_add(*wrong, it.name);
        if it.name == "wrong_number" info("kit check: a wrong expectation is reported as \"%\"", it.text);
    }
    total := ok_names.count + skip_names.count + fail_names.count;
    if wrong.count             fail("kit check: % of its own tests had the wrong outcome, first %: don't trust the results below", wrong.count, wrong[0]);
    else if results.count != total fail("kit check: found % of its own tests, expected %", results.count, total);
    else pass("kit check: % tests ended as they should: % passed, % failed, % skipped", total, ok_names.count, fail_names.count, skip_names.count);

    ignored, broken := run_test_file("selftest", "does_not_compile", "");
    if broken.count pass("kit check: a test file with a type error is reported: %", broken);
    else            fail("kit check: a test file with a type error compiled");
}

// ---- One library ----

try_library :: (l: *Library) {
    root := tprint("%/%", stage, l.name);
    source := tprint("%libs/%", here, l.name);
    if !file_exists(source) { fail("%: its folder isn't in the kit", l.name); return; }
    if !l.inside.count make_stage(l.name, source);
    if l.models {
        if file_exists(tprint("%models", here)) copy_folder(tprint("%models", here), tprint("%/models", root));
        else info("%: no models in this kit, so what needs one is skipped", l.name);
    }

    // The archive.
    has_archive := true;
    if l.archive.count {
        has_archive = false;
        #if OS == .LINUX && CPU == .X64 has_archive = make_archive(l, root);
        else fail("% archive: this kit is for Linux x64", l.name);
    }

    // Type checking alone: nothing is linked.
    if l.raw && !check_module(l, tprint("%/c", l.name), tprint("%/c/module.jai", root)) && l.archive.count && has_archive find_what_works(l, root);
    check_module(l, l.name, tprint("%/module.jai", root));
    if l.raw && l.name == "sherpa-onnx" check_with_simple_link_file(l, root);

    // Examples: the first, with no model, shows whether the library links and runs at all.
    extras_tried := false;
    for l.examples {
        label := tprint("% example %", l.name, it.name);
        built := compile(label, "example", tprint("%/examples/%.jai", root, it.name), "-import_dir", stage,
            "-output_path", work_folder(label), "-exe", "example");
        if !built.ok && l.archive.count && !extras_tried && needs_extras(built.output) {
            fail("%: %", label, built.reason);
            extras_tried = true;
            if !try_with_extras(l, root) continue;
            label = tprint("%, with csrc/crt_extras.c", label);
            built = compile(label, "example", tprint("%/examples/%.jai", root, it.name), "-import_dir", stage,
                "-output_path", work_folder(label), "-exe", "example");
        }
        if !built.ok { fail("%: %", label, built.reason); continue; }
        defer discard_program(built.program);
        if it.compile_only { pass("%: compiles and links; not run, as it needs a model the kit doesn't have", label); continue; }
        arguments: [..] string;
        missing := false;
        for a: it.arguments {
            path := tprint("%/%", root, a);
            if !file_exists(path) missing = true;
            array_add(*arguments, path);
        }
        if missing { skipped_step("%: compiles and links; its model isn't in the kit", label); continue; }
        make_folder(tprint("%/examples", work_folder(tprint("% run", label))));    // sqlite's notes writes its database there.
        ran := run_program(label, built.program, ..arguments);
        if !ran.ok {
            save_messages(tprint("% run", label), ran.output);
            fail("%: built, but running it failed (%)", label, ran.ended);
        } else if it.expected.count && !contains(ran.output, it.expected) {
            save_messages(tprint("% run", label), ran.output);
            fail("%: ran, but its output lacks \"%\"", label, it.expected);
        } else if it.expected.count pass("%: ran, and its output holds \"%\"", label, it.expected);
        else                        pass("%: ran, exit 0", label);
    }

    if l.steps try_steps(l);
    for l.programs try_program(it);

    // The test files.
    for l.tests {
        file := tprint("% tests/%.jai", l.name, it);
        results, problem := run_test_file(l.name, it, l.shared);
        if problem.count { fail("%: %", file, problem); continue; }
        if !results.count { info("%: compiled; it has no tests on this platform", file); continue; }
        info("%: compiled, % tests", file, results.count);
        for r: results {
            if r.outcome == .PASS      pass("%: %", file, r.name);
            else if r.outcome == .SKIP skipped_step("%: %: %", file, r.name, r.text);
            else                       fail("%: %: %", file, r.name, r.text);
        }
    }
}

// Each step is a program of its own that prints `PASS <its name>`, or says what was wrong.
try_steps :: (l: *Library) {
    folder := tprint("%steps/%", here, flat(l.name));
    for files_in(folder, ".jai") {
        id := cut(it, 0, it.count - 4);
        label := tprint("% step %", l.name, id);
        // In a folder of its own that can be written to, as the questions are.
        make_folder(tprint("%/steps", out));
        own := tprint("%/steps/%", out, flat(label));
        make_folder(own);
        copy_file_to(tprint("%/%", folder, it), tprint("%/%", own, it));
        built := compile(label, "step", tprint("%/%", own, it), "-import_dir", stage, "-output_path", work_folder(label), "-exe", "step");
        if !built.ok { fail("%: %", label, built.reason); continue; }
        ran := run_program(label, built.program);
        discard_program(built.program);
        if ran.ok && contains(ran.output, tprint("PASS %", id)) { pass("%", label); continue; }
        save_messages(tprint("% run", label), ran.output);
        said := "";
        for lines_of(ran.output) if begins(it, "FAIL ") said = cut(it, 5, it.count - 5);
        if said.count fail("%: %", label, said);
        else          fail("%: built, but running it failed (%)", label, ran.ended);
    }
}

try_program :: (p: Program) {
    built := compile(p.path, "program", tprint("%/%.jai", stage, p.path), "-import_dir", stage, "-output_path", work_folder(p.path), "-exe", "program");
    if !built.ok { fail("%: %", p.path, built.reason); return; }
    ran := run_program(p.path, built.program);
    discard_program(built.program);
    if !ran.ok {
        save_messages(tprint("% run", p.path), ran.output);
        fail("%: built, but running it failed (%)", p.path, ran.ended);
        return;
    }
    if !p.golden { pass("%: ran, exit 0", p.path); return; }
    wanted := lines_of(read_entire_file(tprint("%/%.stdout", stage, p.path)));
    got := lines_of(ran.output);
    for wanted {
        if it_index < got.count && got[it_index] == it continue;
        save_messages(tprint("% run", p.path), ran.output);
        fail("%: line % of its output isn't \"%\"", p.path, it_index + 1, it);
        return;
    }
    if got.count != wanted.count { fail("%: it printed % lines, not %", p.path, got.count, wanted.count); return; }
    pass("%: ran, and printed the % lines it should", p.path, wanted.count);
}

make_archive :: (l: *Library, root: string) -> bool {
    path := tprint("%/%", root, l.archive);
    make_folder(tprint("%/lib", root));
    make_folder(tprint("%/lib/linux-x64", root));
    if l.packed.count {
        packed := tprint("%%", here, l.packed);
        if !file_exists(packed) { fail("% archive: % isn't in the kit", l.name, l.packed); return false; }
        unpacked, output, error, timed_out := run_command("tar", "-xzf", packed, "-C", root, "--strip-components=1",
            tprint("%/%.a", l.name, l.archive),
            working_directory = out, capture_and_return_output = true, timeout_ms = RUN_TIMEOUT_MS);
        if timed_out || unpacked.exit_code != 0 || !file_exists(tprint("%.a", path)) {
            fail("% archive: unpacking % with tar failed", l.name, l.packed);
            return false;
        }
        pass("% archive: unpacked the static archive (archives/FROM.txt says which)", l.name);
        return true;
    }
    // Built from source, in a copy, as the compiler may put its objects beside it.
    sources := tprint("%/csrc/%", out, l.name);
    make_folder(tprint("%/csrc", out));
    copy_folder(tprint("%sources/%", here, l.name), sources);
    copy_file_to(tprint("%csrc/%", here, l.c_source), tprint("%/%", sources, l.c_source));
    label := tprint("% archive", l.name);
    built := compile(label, "", tprint("%build_c.jai", here), "-output_path", work_folder(label), "-exe", "worker", "-", path, tprint("%/%", sources, l.c_source));
    if built.ok && contains(built.output, "@@lib c ok") && file_exists(tprint("%.a", path)) {
        pass("%: built from C source with BuildCpp", label);
        return true;
    }
    if built.ok { save_messages(label, built.output); built.reason = "BuildCpp reported a failure, or wrote no archive"; }
    fail("%: %", label, built.reason);
    return false;
}

// Type-checks every procedure of a module, or failing that, only what an importing program reaches.
check_module :: (l: *Library, module: string, file: string, import_path := "") -> bool {
    path := ifx import_path.count then import_path else stage;
    all := compile_module(tprint("% module", module), module, file, path, "all");
    if all.ok { pass("module %: every procedure type-checks (nothing linked)", module); return true; }
    reached := compile_module(tprint("% module, imported only", module), module, file, path, "reached");
    if reached.ok fail("module %: it can be imported, but not every procedure type-checks: %", module, all.reason);
    else          fail("module %: can't be imported: %", module, reached.reason);
    return reached.ok;
}

compile_module :: (label: string, module: string, file: string, import_path: string, how: string) -> Compile {
    // The raw modules are imported by file, so that this doesn't depend on `#import "library/c"`.
    result := compile(label, "", tprint("%run_libs.jai", here), "-output_path", work_folder(label), "-exe", "worker", "-",
        "worker-module", file, import_path, how);
    if result.ok && !contains(result.output, "@@lib module NONE") {
        result.ok = false;
        result.reason = "the check stopped early";
        save_messages(label, result.output);
    }
    return result;
}

// c/link.jai runs code while compiling: it looks for the archive, and for a shared build with dlopen. This is all of it that
// linking needs.
SIMPLE_LINK_FILE :: #string END
// Written by run_libs.jai in place of the library's own c/link.jai, without its compile-time checks.
%1 :: #library,no_dll "%2";
END

library_constant :: (root: string) -> string {
    text := read_entire_file(tprint("%/c/link.jai", root));
    at := find(text, " :: #library,no_dll");
    if at < 0 return "";
    start := at;
    while start > 0 && is_name_byte(text[start-1]) start -= 1;
    return cut(text, start, at - start);
}

simple_link_text :: (l: *Library, root: string, archive: string) -> string {
    text := tprint(SIMPLE_LINK_FILE, library_constant(root), archive);
    if l.name != "blake3" text = tprint("%library_m :: #system_library,link_always \"libm\";\n", text);
    return text;
}

// The same checks on a copy whose c/link.jai is the simple one: a difference in the results is that file's doing.
check_with_simple_link_file :: (l: *Library, root: string) {
    other := tprint("%/stage_simple_link", out);
    make_folder(other);
    copy := tprint("%/%", other, l.name);
    make_folder(copy);
    for files_in(root, ".jai") copy_file_to(tprint("%/%", root, it), tprint("%/%", copy, it));
    copy_folder(tprint("%/c", root), tprint("%/c", copy));
    write_entire_file(tprint("%/c/link.jai", copy), simple_link_text(l, root, tprint("../../../stage/%/%", l.name, l.archive)));
    raw   := compile_module(tprint("%/c module, simple link.jai", l.name), l.name, tprint("%/c/module.jai", copy), other, "all");
    whole := compile_module(tprint("% module, simple link.jai", l.name), l.name, tprint("%/module.jai", copy), other, "all");
    if raw.ok  pass("module %/c without link.jai's compile-time checks: every procedure type-checks", l.name);
    else       fail("module %/c without link.jai's compile-time checks: %", l.name, raw.reason);
    if whole.ok pass("module % without link.jai's compile-time checks: every procedure type-checks", l.name);
    else        fail("module % without link.jai's compile-time checks: %", l.name, whole.reason);
}

// The raw module can't be imported. Try copies of it without what may be the cause: the layout checks at its end, and c/link.jai's
// compile-time checks. The first that compiles is used from here on, so that the later steps still say something.
find_what_works :: (l: *Library, root: string) {
    module_path := tprint("%/c/module.jai", root);
    link_path := tprint("%/c/link.jai", root);
    module := read_entire_file(module_path);
    link := read_entire_file(link_path);
    simple := simple_link_text(l, root, tprint("../%", l.archive));
    unchecked := without_layout_checks(module);
    for 0..2 {
        what := "its layout checks";
        if it == 1 what = "c/link.jai's compile-time checks";
        if it == 2 what = "its layout checks and c/link.jai's compile-time checks";
        write_entire_file(module_path, ifx it == 1 then module else unchecked);
        write_entire_file(link_path, ifx it == 0 then link else simple);
        again := compile_module(tprint("%/c module, without %", l.name, what), l.name, module_path, stage, "reached");
        if again.ok { info("%/c: it can be imported without %. The steps below use a copy without them", l.name, what); return; }
    }
    write_entire_file(module_path, module);
    write_entire_file(link_path, link);
    info("%/c: it can't be imported without its layout checks and c/link.jai's compile-time checks either, so the cause is elsewhere", l.name);
}

// A raw module ends with its layout checks' helper. The checks themselves are lines that call it.
LAYOUT_HELPER_START :: "// Checks a struct's layout as this file compiles";

without_layout_checks :: (text: string) -> string {
    kept := text;
    at := find(text, LAYOUT_HELPER_START);
    if at >= 0 kept = cut(text, 0, at);
    b: String_Builder;
    for lines_of(kept) if !begins(it, "#run check_layout(") print_to_builder(*b, "%\n", it);
    return builder_to_string(*b);
}

// The helper as the raw modules have it, for the questions about it.
layout_helper :: () -> string {
    text := read_entire_file(tprint("%libs/blake3/c/module.jai", here));
    at := find(text, LAYOUT_HELPER_START);
    if at < 0 return "";
    return cut(text, at, text.count - at);
}

// What csrc/crt_extras.c defines.
EXTRA_SYMBOLS :: string.["__dso_handle", "atexit", "__popcountdi2"];

needs_extras :: (text: string) -> bool {
    for symbol: undefined_symbols(text) if has(EXTRA_SYMBOLS, symbol) return true;
    return false;
}

// The library doesn't link, for want of one of those. A C or C++ archive may need a few symbols that a C compiler's own link adds. Add an object of our own that
// defines them to the staged archive, where the linker looks whatever the order it was given, and go on, so that the later steps still
// say something. The object comes from a small archive, as that's what BuildCpp makes; `ar` moves it over.
try_with_extras :: (l: *Library, root: string) -> bool {
    make_folder(tprint("%/csrc", out));
    folder := tprint("%/csrc/crt_extras_%", out, flat(l.name));
    make_folder(folder);
    source := tprint("%/crt_extras.c", folder);
    copy_file_to(tprint("%csrc/crt_extras.c", here), source);
    label := tprint("% crt_extras", l.name);
    built := compile(label, "", tprint("%build_c.jai", here), "-output_path", work_folder(label), "-exe", "worker", "-", tprint("%/libcrt_extras", folder), source);
    moved := false;
    if built.ok {
        objects := tprint("%/objects", folder);
        make_folder(objects);
        extracted, o1, e1, t1 := run_command("ar", "x", tprint("%/libcrt_extras.a", folder), working_directory = objects,
            capture_and_return_output = true, timeout_ms = RUN_TIMEOUT_MS);
        command: [..] string;
        array_add(*command, "ar", "r", tprint("%/%.a", root, l.archive));
        for files_in(objects, "") {  // under a name of its own: `ar` replaces a member of the same name
            copy_file_to(tprint("%/%", objects, it), tprint("%/crt_extras_%", objects, it));
            array_add(*command, tprint("crt_extras_%", it));
        }
        if command.count > 3 && extracted.exit_code == 0 {
            added, o2, e2, t2 := run_command(..command, working_directory = objects, capture_and_return_output = true, timeout_ms = RUN_TIMEOUT_MS);
            moved = added.exit_code == 0;
        }
    }
    if moved info("%: csrc/crt_extras.c is now in the staged archive, and the steps below use it", l.name);
    else     info("%: csrc/crt_extras.c couldn't be built or added to the archive", l.name);
    return moved;
}

// ---- Tests ----

Outcome :: enum { NONE; PASS; FAIL; SKIP; }

Test_Result :: struct {
    name: string;
    outcome: Outcome;
    text: string;
}

// Builds tests/<file>.jai of a staged library with a main program that runs the @test procedure named on its command line, and
// runs each one in a process of its own. Returns a problem if it doesn't build.
run_test_file :: (library: string, file: string, shared: string) -> [] Test_Result, problem: string {
    results: [..] Test_Result;
    label := tprint("% tests/%.jai", library, file);
    source := tprint("%/%/tests/%.jai", stage, library, file);
    dir := work_folder(label);
    built := compile(label, "", tprint("%run_libs.jai", here), "-output_path", dir, "-exe", "worker", "-", "worker-tests", source, dir,
        ifx shared.count then tprint("%/%/tests/%.jai", stage, library, shared) else "none");
    names: [..] string;
    done := false;
    for lines_of(built.output) {
        if begins(it, "@@lib test ")        array_add(*names, cut(it, 11, it.count - 11));
        if begins(it, "@@lib tests NONE")   done = true;
    }
    if !built.ok return results, built.reason;
    if !done { save_messages(label, built.output); return results, "the build stopped early"; }
    if !names.count return results, "";
    program := tprint("%/tests_program", dir);
    if !file_exists(program) program = tprint("%.exe", program);
    if !file_exists(program) return results, "compiled, but no program was written";
    sort_names(names);

    for names {
        r: Test_Result;
        r.name = it;
        test_label := tprint("% %", label, it);
        // The test makes this folder if it wants one.
        ran := run_program(test_label, program, it, tprint("%/files", work_folder(tprint("% run", test_label))));
        line := "";
        for text: lines_of(ran.output) if begins(text, "@@lib result ") line = cut(text, 13, text.count - 13);
        if begins(line, "pass") && ran.ok        r.outcome = .PASS;
        else if begins(line, "skip ") && ran.ok { r.outcome = .SKIP; r.text = cut(line, 5, line.count - 5); }
        else if begins(line, "fail ") {
            r.outcome = .FAIL;
            r.text = cut(line, 5, line.count - 5);
            count := c_name(r.text);
            r.text = cut(r.text, count.count + 1, r.text.count - count.count - 1);
            if count != "1" r.text = tprint("% (and others: % checks failed)", r.text, count);
        } else {
            r.outcome = .FAIL;
            if line.count r.text = tprint("its checks passed, and then its program %", ran.ended);
            else          r.text = tprint("its program gave no result (%)", ran.ended);
        }
        if r.outcome == .FAIL && library != "selftest" save_messages(test_label, ran.output);
        array_add(*results, r);
    }
    discard_program(program);
    return results, "";
}

// ---- Workers: what a child compiler does ----

// Imports a module by its file and type-checks it, writing nothing. `how` is "all" or "reached".
worker_module :: (file: string, import_path: string, how: string) {
    w := compiler_create_workspace("trial module");
    options := get_build_options(w);
    options.output_type = .NO_OUTPUT;
    if how == "all" options.dead_code_elimination = .NONE;
    set_import_path(*options, import_path);
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string(tprint("Trial :: #import,file \"%\";\nmain :: () {}\n", file), w);
    print("%module %\n", WORKER, wait_for_result(w));
    compiler_end_intercept(w);
}

worker_tests :: (source: string, dir: string, shared: string) {
    w := compiler_create_workspace("trial tests");
    options := get_build_options(w);
    options.output_executable_name = "tests_program";
    options.output_path = dir;
    set_import_path(*options, tprint("%/stage", out));
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(source, w);
    if shared != "none" && shared != source add_build_file(shared, w);
    print("%tests %\n", WORKER, wait_for_result(w, names_declared_in(source)));
    compiler_end_intercept(w);
}

set_import_path :: (options: *Build_Options, first: string) {
    paths: [..] string;
    array_add(*paths, first);
    array_add(*paths, ..options.import_path);
    options.import_path = paths;
}

// The names a file declares: lines that start with a name and `::`, after any spaces. With one name more, so there's never none.
names_declared_in :: (path: string) -> [] string {
    names: [..] string;
    array_add(*names, "");
    for line: lines_of(read_entire_file(path)) {
        start := 0;
        while start < line.count && line[start] == #char " " start += 1;  // inside an #if
        n := start;
        while n < line.count && is_name_byte(line[n]) n += 1;
        if n > start && begins(cut(line, n, line.count - n), " ::") array_add(*names, cut(line, start, n - start));
    }
    return names;
}

// With `declared`, the names to take tests from, prints each @test procedure's name among them, and adds a main that calls them once everything else has been checked.
wait_for_result :: (w: Workspace, declared: [] string = .[]) -> string {
    tests := declared.count > 0;
    Found :: struct { name: string; takes_test: bool; }
    found: [..] Found;
    added := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == {
          case .TYPECHECKED;
            if !tests continue;
            typechecked := cast(*Message_Typechecked) message;
            for typechecked.procedure_headers {
                header := it.expression;
                is_test := false;
                for note: header.notes if note.text == "test" is_test = true;
                // Other modules have procedures noted @test too, the official compiler's own among them.
                if !is_test || !has(declared, header.name) continue;
                known := false;
                for f: found if f.name == header.name known = true;
                if known continue;
                f: Found;
                f.name = copy_string(header.name);
                f.takes_test = header.arguments.count > 0;
                array_add(*found, f);
            }
          case .PHASE;
            phase := cast(*Message_Phase) message;
            if tests && phase.phase == .TYPECHECKED_ALL_WE_CAN && !added {
                added = true;
                b: String_Builder;
                append(*b, "#scope_file\nTrial_Basic :: #import \"Basic\";\n");
                if testing_module_renamed() append(*b, "Trial_Testing :: #import \"jai_libs_testing\";\n");
                else                        append(*b, "Trial_Testing :: #import \"Extensions/Testing\";\n");
                append(*b, "#scope_export\nmain :: () {\n    words := Trial_Basic.get_command_line_arguments();\n");
                append(*b, "    Trial_Testing.testing_begin(words[2]);\n    t: Trial_Testing.Test;\n");
                for found {
                    print_to_builder(*b, "    if words[1] == \"%\" { ", it.name);
                    if it.takes_test print_to_builder(*b, "%(*t); }\n", it.name);
                    else             print_to_builder(*b, "%(); }\n", it.name);
                }
                append(*b, "    Trial_Testing.testing_finish();\n}\n");
                add_build_string(builder_to_string(*b), w);
            }
          case .COMPLETE;
            for found print("%test %\n", WORKER, it.name);
            complete := cast(*Message_Complete) message;
            if complete.error_code == .NONE return "NONE";
            return "FAILED";
        }
    }
    return "";
}

// The parent leaves this file when the test files' copies had to be changed.
testing_module_renamed :: () -> bool { return file_exists(tprint("%/testing_renamed.txt", out)); }

// ---- Copies ----

// Copies a library's folder to .out/stage/<name>. Files are copied as they are, except that the test files' imports are
// changed if this compiler doesn't find our test module under the name they use.
make_stage :: (name: string, source: string) {
    root := tprint("%/%", stage, name);
    copy_folder(source, root);
    if !testing_missing return;
    write_entire_file(tprint("%/testing_renamed.txt", out), "The test files' copies import jai_libs_testing.\n");
    rename_imports(root);
}

rename_imports :: (folder: string) {
    for files_in(folder, ".jai") {
        path := tprint("%/%", folder, it);
        text, ok := read_entire_file(path);
        if !ok continue;
        changed := text;
        changed = with_replaced(changed, "#import \"Extensions/Testing\"", "#import \"jai_libs_testing\"");
        if changed != text write_entire_file(path, changed);
    }
    for folders_in(folder) if it != "models" && it != "lib" && it != "c" rename_imports(tprint("%/%", folder, it));
}

copy_folder :: (from: string, to: string) {
    make_folder(to);
    for files_in(from, "")  copy_file_to(tprint("%/%", from, it), tprint("%/%", to, it));
    for folders_in(from)    copy_folder(tprint("%/%", from, it), tprint("%/%", to, it));
}

copy_file_to :: (from: string, to: string) {
    bytes, ok := read_entire_file(from);
    if !ok || !write_entire_file(to, bytes) fail("kit: couldn't copy %", from);
    free(bytes);
}

make_folder :: (path: string) { make_directory_if_it_does_not_exist(path); }

work_folder :: (label: string) -> string {
    make_folder(tprint("%/work", out));
    path := tprint("%/work/%", out, flat(label));
    make_folder(path);
    return path;
}

// A label as a file name.
flat :: (label: string) -> string {
    result := copy_string(label);
    for i: 0..result.count-1 if !is_name_byte(result[i]) && result[i] != #char "-" result[i] = #char "_";
    return result;
}

Entries :: struct { files: [..] string; folders: [..] string; }

entries_in :: (path: string) -> Entries {
    entries: Entries;
    if !file_exists(path) return entries;
    visit_files(path, false, *entries, (entry: *File_Visit_Info, entries: *Entries) {
        if entry.is_directory array_add(*entries.folders, copy_string(entry.short_name));
        else                  array_add(*entries.files, copy_string(entry.short_name));
    }, visit_directories = true, follow_directory_symlinks = false);
    sort_names(entries.files);
    sort_names(entries.folders);
    return entries;
}

files_in :: (path: string, ending: string) -> [] string {
    entries := entries_in(path);
    result: [..] string;
    for entries.files if ends(it, ending) array_add(*result, it);
    return result;
}

folders_in :: (path: string) -> [] string {
    entries := entries_in(path);
    return entries.folders;
}

// ---- Strings ----

// Up to and with the last slash.
folder_of :: (path: string) -> string {
    n := path.count;
    while n > 0 && path[n-1] != #char "/" && path[n-1] != #char "\\" n -= 1;
    return cut(path, 0, n);
}

cut :: (s: string, start: int, count: int) -> string {
    r: string;
    r.data = s.data + start;
    r.count = count;
    return r;
}

begins :: (s: string, prefix: string) -> bool {
    return s.count >= prefix.count && cut(s, 0, prefix.count) == prefix;
}

ends :: (s: string, suffix: string) -> bool {
    return s.count >= suffix.count && cut(s, s.count - suffix.count, suffix.count) == suffix;
}

find :: (s: string, part: string) -> int {
    if !part.count return 0;
    i := 0;
    while i + part.count <= s.count {
        if s[i] == part[0] && cut(s, i, part.count) == part return i;
        i += 1;
    }
    return -1;
}

contains :: (s: string, part: string) -> bool { return find(s, part) >= 0; }

with_replaced :: (s: string, old: string, new: string) -> string {
    b: String_Builder;
    rest := s;
    while true {
        at := find(rest, old);
        if at < 0 break;
        append(*b, cut(rest, 0, at));
        append(*b, new);
        rest = cut(rest, at + old.count, rest.count - at - old.count);
    }
    append(*b, rest);
    return builder_to_string(*b);
}

without :: (s: string, part: string) -> string { return with_replaced(s, part, ""); }

lines_of :: (text: string) -> [..] string {
    lines: [..] string;
    start := 0;
    for i: 0..text.count {
        if i < text.count && text[i] != #char "\n" continue;
        line := cut(text, start, i - start);
        if line.count && line[line.count-1] == #char "\r" line.count -= 1;
        if line.count array_add(*lines, line);
        start = i + 1;
    }
    return lines;
}

has :: (list: [] string, s: string) -> bool {
    for list if it == s return true;
    return false;
}

sort_names :: (list: [] string) {
    for i: 1..list.count-1 {
        j := i;
        while j > 0 && comes_before(list[j], list[j-1]) {
            t := list[j];
            list[j] = list[j-1];
            list[j-1] = t;
            j -= 1;
        }
    }
}

comes_before :: (a: string, b: string) -> bool {
    n := ifx a.count < b.count then a.count else b.count;
    for i: 0..n-1 if a[i] != b[i] return a[i] < b[i];
    return a.count < b.count;
}

main :: () {}
