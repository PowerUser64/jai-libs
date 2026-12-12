// Tries one of jai-libs' libraries on the compiler that is compiling this file. Everything happens at compile time, and no
// executable is written for this file. README.md says what each line means.
//
//     <compiler> run_libs.jai - base                  the kit's own check
//     <compiler> run_libs.jai - zstd                  one library: a process and a folder of its own each, see run_libs.sh
//     <compiler> run_libs.jai - zstd keep             don't delete the programs built
//     <compiler> run_libs.jai - zstd public           start with the public name for the raw module (see Raw_Form below)
//     <compiler> run_libs.jai - zstd files            compile each test file by itself
//
// Each compile is a compiler process of its own, and each test a process of its own, so one failure hides nothing else. What
// is printed is our own text only. The compiler's messages for what failed go to .out/messages/, and nowhere else.

#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";
#import "System";

#load "plugin.jai";

COMPILE_TIMEOUT_MS :: 90_000;
RUN_TIMEOUT_MS     :: 60_000;
WORKER :: "@@lib ";  // lines a child prints for us start with this

Example :: struct {
    file: string;          // in the library's folder, without its ending
    arguments: [] string;  // paths in the staged library's folder; none means run it plainly
    expected: string;      // text its output must hold
    compile_only: bool;    // it needs something the kit doesn't have, or would use a real device
}

Library :: struct {
    name: string;
    raw: bool;             // has a c/ module of its own
    archive: string;       // the static archive's path in the library, without its ending; "" if it has none
    needs: [] string;      // other libraries that its code or its tests import
    models: bool;          // models/ is put in it
    examples: [..] Example;
    tests: [] string;
    shared: [] string;     // files in tests/ that the others need beside them
    left_out: [] string;   // tests that would open a real device
}

TINY_EN :: "models/ggml-tiny.en.bin";
JFK     :: "models/jfk.wav";

libraries: [..] Library;

// In the order to try them: the most wanted first. libraries.txt has the same order.
list_libraries :: () {
    add :: (name: string, kind: string, examples: string, tests: string, shared := "", needs := "", left_out := "") -> *Library {
        l: Library;
        l.name = name;
        l.raw = kind != "jai";
        if kind == "c" l.archive = tprint("lib/linux-x64/lib%", name);
        l.needs = words_of(needs);
        l.tests = words_of(tests);
        l.shared = words_of(shared);
        l.left_out = words_of(left_out);
        for words_of(examples) {  // an example after "-" is only compiled
            e: Example;
            e.file = tprint("examples/%", it);
            if it[0] == #char "-" { e.file = tprint("examples/%", cut(it, 1, it.count - 1)); e.compile_only = true; }
            array_add(*l.examples, e);
        }
        array_add(*libraries, l);
        return *libraries[libraries.count-1];
    }
    l := add("onnxruntime", "c", "hello -inspect", "api errors inference linking models onnx_node_tests threads", "models");
    l = add("blake3", "c", "hello", "api compile_time vectors zero_value");
    l = add("ggml", "c", "hello", "api linking");
    l = add("whisper", "c", "hello transcribe_file", "api linking models", "golden", "ggml");
    l.models = true;
    l.examples[1].arguments = string_list(TINY_EN, JFK);
    l.examples[1].expected = "ask not what your country can do for you";
    l = add("llama", "c", "hello -generate -chat -embed", "api linking models sampler", "golden", "ggml");
    l = add("zstd", "c", "hello streaming dictionary", "api compile_time dictionary vectors", "data vectors");
    l = add("sodium", "c", "hello encrypt_file public_key", "api compile_time dispatch tamper vectors");
    l = add("opus", "c", "hello encode_wav decode_file", "codec compile_time ogg vectors", "signals opus_compare");
    l = add("soxr", "c", "hello realtime", "api planar signal streaming variable_rate", "streaming signal", "testkit");
    l = add("rnnoise", "c", "hello", "api oracle quality speech streaming", "signals oracle");
    l = add("miniaudio", "c", "-list_devices sine -record", "decode loopback null_backend", "", "", "default_backend_opens_or_fails_clearly");
    l = add("soloud", "c", "hello render_to_wav -play_tone", "api compile_time render", "api", "", "init_or_null_always_ends_up_with_an_engine");
    l = add("tree-sitter", "c", "hello incremental queries", "compile_time corpus edits nodes queries syntax_errors");
    l = add("taglib", "c", "hello -show_tags", "api id3v2 riff_flac", "media id3v2", "testkit");
    l = add("box2d", "c", "hello queries", "api casts_and_movers determinism physics");
    l = add("chromaprint", "c", "hello -compare", "api compile_time fingerprinting vectors", "pcm");
    l = add("kbtextshape", "c", "hello wrap", "api compile_time golden harfbuzz", "golden harfbuzz");
    l = add("dsp", "jai", "hello eq filter_response tone delay spectrum convolve_reverb_ir log_mel analytic_envelope compressor oversampled_drive spectral_gate",
        "basics convert convolve correlate delay dynamics features fft filter_design hilbert levels noise oscillator oversample realtime smooth spectral window automation filter", "filter_design");
    l = add("font", "jai", "hello render_text", "cache golden kerning layout raster tables", "common");
    l = add("realtime", "jai", "hello producer_consumer", "pool queue ring seqlock triple_buffer");
    plain: Example;
    plain.file = "tests/plain_atomics";
    plain.expected = "refusals: ok";
    array_add(*l.examples, plain);
    l = add("lv2", "types", "hello", "abi atoms");
    l = add("vst3", "types", "hello", "abi com ids strings");
    l = add("clap", "types", "hello", "api layout_values");
    l = add("staffpad-timestretch", "jai", "hello streaming -stretch_wav", "oracle properties", "cases golden");
    l = add("ebur128", "c", "hello normalize", "api compile_time ebu_3341 ebu_3342", "signals");
}

string_list :: (items: ..string) -> [] string { return array_copy(items); }

words_of :: (text: string) -> [] string {
    words: [..] string;
    start := 0;
    for i: 0..text.count {
        if i < text.count && text[i] != #char " " continue;
        if i > start array_add(*words, cut(text, start, i - start));
        start = i + 1;
    }
    return words;
}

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
    wanted: *Library;
    base := false;
    plugin := false;
    for words {
        if it == "keep"   { keep_programs = true; continue; }
        if it == "public" { raw_form = .PUBLIC_NAME; continue; }
        if it == "base"   { base = true; continue; }
        if it == "files"  { file_by_file = true; continue; }
        if it == PLUGIN   { plugin = true; continue; }
        for * l: libraries if l.name == it wanted = l;
    }
    if !wanted && !base && !plugin { print("STOPPED: name one library of this kit, or base.\n"); exit(1); }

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
    if base {
        begin("questions");
        ask_questions();
        begin("kit");
        say_how_imports_are_found();
        check_the_kit();
    } else if plugin {
        begin(PLUGIN);
        try_the_plugin();
    } else {
        begin(wanted.name);
        try_library(wanted);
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
        for folder: string.["stage/", "questions/"] {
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

run_program :: (label: string, program: string, arguments: ..string, folder := "") -> Run {
    result: Run;
    command: [..] string;
    array_add(*command, program);
    array_add(*command, ..arguments);
    process, output, error, timed_out := run_command(..command, working_directory = ifx folder.count then folder else work_folder(tprint("% run", label)),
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
        built: Compile;
        dep := folder_dependency(read_entire_file(tprint("%/%", folder, it)));
        if dep.count {  // a library imported by its folder, and no import path that holds it
            make_folder(tprint("%/deps", own));
            copy_folder(tprint("%/modules/%", folder, dep), tprint("%/deps/%", own, dep));
            built = compile(label, "question", tprint("%/%", own, it), "-output_path", work_folder(label), "-exe", "question");
        } else built = compile(label, "question", tprint("%/%", own, it), "-import_dir", tprint("%/modules", folder),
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

// The library in a question's `#import,dir "deps/<library>"`, or "".
folder_dependency :: (text: string) -> string {
    mark := "#import,dir \"deps/";
    for line: lines_of(text) {
        at := find(line, mark);
        if at < 0 || begins(line, "//") continue;
        return c_name(cut(line, at + mark.count, line.count - at - mark.count));
    }
    return "";
}

// ---- The test module, and a check that it can fail ----

// On the import path under both names: the one the test files use, and one with no slash for when that isn't found.
stage_testing :: () {
    make_folder(tprint("%/Extensions", stage));
    copy_folder(tprint("%testing", here), tprint("%/Extensions/Testing", stage));
    copy_folder(tprint("%testing", here), tprint("%/jai_libs_testing", stage));
    for folders_in(tprint("%stubs/Extensions", here)) copy_folder(tprint("%stubs/Extensions/%", here, it), tprint("%/Extensions/%", stage, it));
}

say_how_imports_are_found :: () {
    if testing_missing info("test module: the compiler says `#import \"Extensions/Testing\"` doesn't find ours; that line alone is replaced in copies of the test files");
    else               info("test module: the test files run unchanged, with `#import \"Extensions/Testing\"` for ours");
}

check_the_kit :: () {
    make_stage("selftest", tprint("%selftest", here));
    results, problem, outcomes_built := run_test_file("selftest", "outcomes");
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

    ignored, broken, broken_built := run_test_file("selftest", "does_not_compile");
    if broken.count pass("kit check: a test file with a type error is reported: %", broken);
    else            fail("kit check: a test file with a type error compiled");
}

// ---- One library ----

try_library :: (l: *Library) {
    root := tprint("%/%", stage, l.name);
    if !file_exists(tprint("%libs/%", here, l.name)) { fail("%: its folder isn't in the kit", l.name); return; }
    for l.needs {
        if !file_exists(tprint("%libs/%", here, it)) { fail("%: it needs %, which isn't in the kit", l.name, it); continue; }
        make_stage(it, tprint("%libs/%", here, it));
        if file_exists(tprint("%/%/c/module.jai", stage, it)) write_raw_form(it, .BY_NAME);
        for * other: libraries if other.name == it && other.archive.count make_archive(other, tprint("%/%", stage, it));
    }
    make_stage(l.name, tprint("%libs/%", here, l.name));
    if l.models && file_exists(tprint("%models/%", here, l.name)) copy_folder(tprint("%models/%", here, l.name), tprint("%/models", root));
    has_archive := true;
    if l.archive.count {
        has_archive = false;
        #if OS == .LINUX && CPU == .X64 has_archive = make_archive(l, root);
        else fail("% archive: this kit is for Linux x64", l.name);
    }

    // Type checking alone: nothing is linked.
    if l.raw {
        write_raw_form(l.name, raw_form);
        if !check_module(l, tprint("%/c", l.name), tprint("%/c/module.jai", root)) && l.archive.count && has_archive find_what_works(l, root);
    }
    module_works := check_module(l, l.name, tprint("%/module.jai", root));
    if l.raw && !module_works && raw_form == .BY_NAME {
        raw_form = .PUBLIC_NAME;
        write_raw_form(l.name, raw_form);
        if check_module(l, l.name, tprint("%/module.jai", root)) info("%: its module doesn't work importing its raw module by name, and does with the public name, which the steps below use", l.name);
        else { raw_form = .BY_NAME; write_raw_form(l.name, raw_form); }
    }

    raw_programs, raw_worked: int;       // programs that import "<library>/c" themselves
    retried, retried_worked: int;        // of those that didn't compile, the ones tried with the public name
    extras_tried := false;
    for * e: l.examples {
        label := tprint("% %", l.name, e.file);
        built := build_example(l, e, label);
        if !built.ok && l.archive.count && !extras_tried && needs_extras(built.output) {
            fail("%: %", label, built.reason);
            extras_tried = true;
            if !try_with_extras(l, root) continue;
            label = tprint("%, with csrc/crt_extras.c", label);
            built = build_example(l, e, label);
        }
        if uses_raw(l, e.file) {
            raw_programs += 1;
            if built.ok raw_worked += 1;
            else if built.about_source && raw_form == .BY_NAME {
                fail("%: %", label, built.reason);
                label = tprint("%, with the public name", label);
                write_raw_form(l.name, .PUBLIC_NAME);
                built = build_example(l, e, label);
                write_raw_form(l.name, .BY_NAME);
                retried += 1;
                if built.ok retried_worked += 1;
            }
        }
        if !built.ok { fail("%: %", label, built.reason); continue; }
        defer discard_program(built.program);
        if e.compile_only { pass("%: compiles and links; not run", label); continue; }
        arguments: [..] string;
        missing := false;
        for a: e.arguments {
            path := tprint("%/%", root, a);
            if !file_exists(path) missing = true;
            array_add(*arguments, path);
        }
        if missing { skipped_step("%: compiles and links; its model isn't in the kit", label); continue; }
        ran := run_program(label, built.program, ..arguments, folder = root);
        if !ran.ok {
            save_messages(tprint("% run", label), ran.output);
            fail("%: built, but running it failed (%)", label, ran.ended);
        } else if e.expected.count && !contains(ran.output, e.expected) {
            save_messages(tprint("% run", label), ran.output);
            fail("%: ran, but its output lacks \"%\"", label, e.expected);
        } else pass("%: ran%", label, ifx e.expected.count then tprint(", and its output holds \"%\"", e.expected) else ", exit 0");
    }

    // The files of a tests/ folder are one program: they use each other's names and imports. If that program doesn't compile, each file is tried
    // with only the ones it can't do without, so that one error doesn't hide the rest.
    files: [..] string;
    array_add(*files, ..l.tests);
    for l.shared if !has(files, it) array_add(*files, it);
    every := false;
    if !file_by_file && files.count > 1 {
        label := tprint("% tests", l.name);
        results, problem, built := run_test_file(l.name, files[0], files, l.left_out, everything = true);
        if problem.count && l.archive.count && !extras_tried && needs_extras(built.output) {
            fail("%: %", label, problem);
            extras_tried = true;
            if try_with_extras(l, root) {
                label = tprint("%, with csrc/crt_extras.c", label);
                results, problem, built = run_test_file(l.name, files[0], files, l.left_out, everything = true);
            }
        }
        every = !problem.count;
        if every {
            for l.tests if uses_raw(l, tprint("tests/%", it)) { raw_programs += 1; raw_worked += 1; }
            info("%: % files, compiled as one program, % tests", label, files.count, results.count);
            report_results(label, results);
        } else info("%: as one program: %. So each file by itself", label, problem);
    }
    if !every for l.tests {
        file := tprint("% tests/%.jai", l.name, it);
        results, problem, built := run_test_file(l.name, it, l.shared, l.left_out);
        if l.archive.count && !extras_tried && needs_extras(built.output) {
            fail("%: %", file, problem);
            extras_tried = true;
            if try_with_extras(l, root) {
                file = tprint("%, with csrc/crt_extras.c", file);
                results, problem, built = run_test_file(l.name, it, l.shared, l.left_out);
            }
        }
        if uses_raw(l, tprint("tests/%", it)) {
            raw_programs += 1;
            if !problem.count raw_worked += 1;
            else if built.about_source && raw_form == .BY_NAME {
                fail("%: %", file, problem);
                file = tprint("%, with the public name", file);
                write_raw_form(l.name, .PUBLIC_NAME);
                results, problem, built = run_test_file(l.name, it, l.shared, l.left_out);
                write_raw_form(l.name, .BY_NAME);
                retried += 1;
                if !problem.count retried_worked += 1;
            }
        }
        if problem.count { fail("%: %", file, problem); continue; }
        if !results.count { info("%: compiled; it has no tests on this platform", file); continue; }
        info("%: compiled, % tests", file, results.count);
        report_results(file, results);
    }
    if l.raw {
        how := ifx raw_form == .BY_NAME then "by name" else "with the public name";
        info("%: raw module %: the library %; % of % programs that import \"%/c\" themselves compile%", l.name, how, ifx module_works || raw_form == .PUBLIC_NAME then "type-checks" else "doesn't type-check",
            raw_worked, raw_programs, l.name, ifx retried then tprint("; with the public name % of the other %", retried_worked, retried) else "");
        if l.name == "blake3" || l.name == "ggml" {
            try_raw_form(l, root, .DIR, "by `#import,dir \"c\"`");
            try_raw_form(l, root, .FIND, "by name where the import path has it, and by file otherwise");
        }
    }
}

report_results :: (label: string, results: [] Test_Result) {
    for r: results {
        if r.outcome == .PASS      pass("%: %", label, r.name);
        else if r.outcome == .SKIP skipped_step("%: %: %", label, r.name, r.text);
        else                       fail("%: %: %", label, r.name, r.text);
    }
}

build_example :: (l: *Library, e: *Example, label: string) -> Compile {
    return compile(label, "example", tprint("%/%/%.jai", stage, l.name, e.file), "-import_dir", stage, "-output_path", work_folder(label), "-exe", "example");
}

// ---- The raw module, by name or by the public name ----
//
// A binding imports its raw module by file, which on the official compiler is another module than a program's own `#import "zstd/c"`, with other
// types. docs/RAW_MODULES.md (branch ci/translate-release) has two ways out. The kit's copies are written each way; no library's committed code is.
//   BY_NAME      the library says `C :: #import "zstd/c";` too. Programs stay as they are.
//   PUBLIC_NAME  the library imports it a second time under a public name, and programs use that.
// Two more would let a library be imported by its folder too, with no import path (questions/raw_*). They're tried in blake3 and ggml:
//   DIR          `C :: #import,dir "c";`. Is that the module that a program's `#import "zstd/c"` gives?
//   FIND         by name if the import path holds it, and by file otherwise: `#if #run raw_is_on_the_import_path(...)`
Raw_Form :: enum { BY_NAME; PUBLIC_NAME; DIR; FIND; }
raw_form := Raw_Form.BY_NAME;
file_by_file := false;  // the word "files": don't try the tests as one program

PUBLIC_RAW_NAME :: "Kit_Raw_C";
BY_FILE         :: "#import,file \"c/module.jai\"";

// Writes the staged library's module.jai, tests and examples again from the kit's copies, in that form.
write_raw_form :: (name: string, form: Raw_Form) {
    text := read_entire_file(tprint("%libs/%/module.jai", here, name));
    by_name := tprint("#import \"%/c\"", name);
    // blake3, ebur128 and sherpa-onnx have a public name of their own, such as Blake3_C.
    own_public := "";
    for lines_of(text) {
        at := find(it, " :: ");
        if at > 2 && ends(cut(it, 0, at), "_C") && contains(it, BY_FILE) own_public = cut(it, 0, at);
    }
    if form != .PUBLIC_NAME {
        if own_public.count text = with_replaced(text, tprint("% :: %;", own_public, BY_FILE), "");
        if form == .BY_NAME   text = with_replaced(text, BY_FILE, by_name);
        else if form == .DIR  text = with_replaced(text, BY_FILE, "#import,dir \"c\"");
        else {
            text = with_replaced(text, tprint("C :: %;", BY_FILE), tprint("#if #run raw_is_on_the_import_path(\"%/c\") C :: %;\nelse C :: %;", name, by_name, BY_FILE));
            text = tprint("%\n%", text, FIND_HELPER);
        }
    } else if !own_public.count text = tprint("%\n#scope_export\n% :: %;\n", text, PUBLIC_RAW_NAME, BY_FILE);
    write_entire_file(tprint("%/%/module.jai", stage, name), text);

    for folder: string.["tests", "examples"] for file: files_in(tprint("%libs/%/%", here, name, folder), ".jai") {
        program := read_entire_file(tprint("%libs/%/%/%", here, name, folder, file));
        if form != .PUBLIC_NAME && own_public.count && contains(program, own_public) program = tprint("%\n% :: %;\n", program, own_public, by_name);
        if form == .PUBLIC_NAME && !own_public.count program = with_replaced(program, by_name, PUBLIC_RAW_NAME);
        if testing_missing program = with_replaced(program, "#import \"Extensions/Testing\"", "#import \"jai_libs_testing\"");
        write_entire_file(tprint("%/%/%/%", stage, name, folder, file), program);
    }
}

FIND_HELPER :: #string END
#scope_file
Find_Basic :: #import "Basic";
Find_Compiler :: #import "Compiler";
Find_Files :: #import "File_Utilities";
raw_is_on_the_import_path :: (name: string) -> bool {
    for Find_Compiler.get_build_options().import_path if Find_Files.file_exists(Find_Basic.tprint("%/%/module.jai", it, name)) return true;
    return false;
}
END

// The library again with its raw module imported that way: does it type-check, and do its tests pass?
try_raw_form :: (l: *Library, root: string, form: Raw_Form, what: string) {
    write_raw_form(l.name, form);
    module := compile_module(tprint("% module, %", l.name, what), l.name, tprint("%/module.jai", root), stage, "reached");
    if !module.ok { fail("%: raw module %: the library can't be imported: %", l.name, what, module.reason); return; }
    files: [..] string;
    array_add(*files, ..l.tests);
    for l.shared if !has(files, it) array_add(*files, it);
    results, problem := run_test_file(l.name, files[0], files, l.left_out, everything = true);
    if problem.count { fail("%: raw module %: the library can be imported, and its tests, which pass its handles to the program's own \"%/c\", don't compile: %", l.name, what, l.name, problem); return; }
    bad := 0;
    for results if it.outcome == .FAIL bad += 1;
    if bad fail("%: raw module %: % of % tests failed", l.name, what, bad, results.count);
    else   pass("%: raw module %: the library can be imported, and its % tests, which pass its handles to the program's own \"%/c\", ran without a failure", l.name, what, results.count, l.name);
}

// Whether a program of the library uses the raw module itself.
uses_raw :: (l: *Library, file: string) -> bool {
    if !l.raw return false;
    text := read_entire_file(tprint("%libs/%/%.jai", here, l.name, file));
    return contains(text, tprint("#import \"%/c\"", l.name)) || contains(text, "Blake3_C") || contains(text, "Ebur128_C");
}

make_archive :: (l: *Library, root: string) -> bool {
    path := tprint("%/%", root, l.archive);
    make_folder(tprint("%/lib", root));
    make_folder(tprint("%/lib/linux-x64", root));
    packed := tprint("%archives/%-linux-x64.tar.gz", here, l.name);
    if !file_exists(packed) { fail("% archive: it isn't in the kit", l.name); return false; }
    unpacked, output, error, timed_out := run_command("tar", "-xzf", packed, "-C", root, "--strip-components=1", tprint("%/%.a", l.name, l.archive),
        working_directory = out, capture_and_return_output = true, timeout_ms = RUN_TIMEOUT_MS);
    if timed_out || unpacked.exit_code != 0 || !file_exists(tprint("%.a", path)) { fail("% archive: unpacking it with tar failed", l.name); return false; }
    pass("% archive: unpacked the published static archive", l.name);
    return true;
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
run_test_file :: (library: string, file: string, shared: [] string = .[], left_out: [] string = .[], everything := false) -> [] Test_Result, problem: string, built: Compile {
    results: [..] Test_Result;
    label := ifx everything then tprint("% tests", library) else tprint("% tests/%.jai", library, file);
    source := tprint("%/%/tests/%.jai", stage, library, file);
    dir := work_folder(label);
    shared_files := ifx everything then "all" else "none";  // whose tests to run: every file's, or the first one's
    for shared if it != file shared_files = tprint("% %", shared_files, tprint("%/%/tests/%.jai", stage, library, it));
    built := compile(label, "", tprint("%run_libs.jai", here), "-output_path", dir, "-exe", "worker", "-", "worker-tests", source, dir,
        shared_files);
    names: [..] string;
    done := false;
    for lines_of(built.output) {
        if begins(it, "@@lib test ")        array_add(*names, cut(it, 11, it.count - 11));
        if begins(it, "@@lib tests NONE")   done = true;
    }
    if !built.ok return results, built.reason, built;
    if !done { save_messages(label, built.output); return results, "the build stopped early", built; }
    if !names.count return results, "", built;
    program := tprint("%/tests_program", dir);
    if !file_exists(program) program = tprint("%.exe", program);
    if !file_exists(program) return results, "compiled, but no program was written", built;
    sort_names(names);

    for names {
        r: Test_Result;
        r.name = it;
        if has(left_out, it) { r.outcome = .SKIP; r.text = "left out: it would open a real audio device"; array_add(*results, r); continue; }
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
    return results, "", built;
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
    declared: [..] string;
    array_add(*declared, ..names_declared_in(source));
    for words_of(shared) if it != "none" && it != "all" {
        add_build_file(it, w);
        if begins(shared, "all") array_add(*declared, ..names_declared_in(it));
    }
    print("%tests %\n", WORKER, wait_for_result(w, declared));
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
                // A test that has to end by an assertion: only Jacket's runner expects that.
                for note: header.notes if begins(note.text, "should_fail") is_test = false;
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
