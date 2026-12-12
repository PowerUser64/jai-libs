// Tries one of jai-libs' libraries on the compiler that is compiling this file. Everything happens at compile time, and no
// executable is written for this file. README.md says what each line means.
//
//     <compiler> run_libs.jai - base                  the kit's own check
//     <compiler> run_libs.jai - zstd                  one library: a process and a folder of its own each, see run_libs.sh
//     <compiler> run_libs.jai - zstd keep             don't delete the programs built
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
MAX_HUNG_TESTS     :: 2;  // in one test program: the rest of it isn't run, so that the library's time goes to something else
WORKER :: "@@lib ";  // lines a child prints for us start with this

Example :: struct {
    file: string;          // in the library's folder, without its ending
    arguments: [] string;  // paths in the staged library's folder, with ">" in front of one that it writes; none means run it plainly
    expected: string;      // text its output must hold
    compile_only: bool;    // it needs something the kit doesn't have, or would use a real device
}

// A program beside the examples, named by its path under .out/stage/.
Program :: struct {
    path: string;          // without ".jai"
    golden: bool;          // it must print exactly what is in the file beside it that ends in ".stdout"
}

Library :: struct {
    name: string;          // its folder in libs/, or a module inside one, such as "sqlite/orm": see top_of
    raw: bool;             // has a c/ module of its own
    archive: string;       // the static archive's path in the library, without its ending; "" if it has none
    needs: [] string;      // other libraries that its code or its tests import
    models: bool;          // models/ is put in it
    examples: [..] Example;
    tests: [] string;
    shared: [] string;     // files in tests/ that the others need beside them
    steps: bool;           // has programs in steps/<its name, / as _>/, from the simplest on. They run before its tests
    programs: [..] Program;
    as_it_is: bool;        // its archive isn't repaired with csrc/crt_extras.c: whether it links by itself is the question
}

TINY_EN :: "models/ggml-tiny.en.bin";
JFK     :: "models/jfk.wav";
OFFLINE_MODEL :: "models/sherpa-onnx-zipformer-small-en-2023-06-26";
ONLINE_MODEL  :: "models/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17";
CLIP          :: "models/sherpa-onnx-zipformer-small-en-2023-06-26/test_wavs/0.wav";
CLIP_TEXT     :: "AFTER EARLY NIGHTFALL THE YELLOW LAMPS WOULD LIGHT UP HERE AND THERE THE SQUALID QUARTER OF THE BROTHELS";

libraries: [..] Library;

// In the order to try them: the most wanted first. libraries.txt has the same order.
list_libraries :: () {
    add :: (name: string, kind: string, examples: string, tests: string, shared := "", needs := "") -> *Library {
        l: Library;
        l.name = name;
        l.raw = kind != "jai";
        if kind == "c" l.archive = tprint("lib/linux-x64/lib%", name);
        l.needs = words_of(needs);
        l.tests = words_of(tests);
        l.shared = words_of(shared);
        for words_of(examples) {  // an example after "-" is only compiled
            e: Example;
            e.file = tprint("examples/%", it);
            if it[0] == #char "-" { e.file = tprint("examples/%", cut(it, 1, it.count - 1)); e.compile_only = true; }
            array_add(*l.examples, e);
        }
        array_add(*libraries, l);
        return *libraries[libraries.count-1];
    }
    l := add("llvm-faust", "c", "hello loop emit_object", "basics builders ownership");
    l.as_it_is = true;
    l = add("faust", "c", "", "faust_tests jit_target");
    l.as_it_is = true;
    for string.["tests/exceptions", "examples/hello", "examples/params", "examples/sine_wav"] {  // the first is the smallest that throws
        e: Example;
        e.file = it;
        array_add(*l.examples, e);
    }
    l.examples[0].expected = "threw and caught 3 times";
    l = add("onnxruntime", "c", "hello -inspect", "api errors inference linking models onnx_node_tests threads", "models");
    l = add("blake3", "c", "hello", "api compile_time vectors zero_value");
    l = add("ggml", "c", "hello", "api linking");
    l = add("whisper", "c", "hello transcribe_file", "api linking models", "golden", "ggml");
    l.models = true;
    l.examples[1].arguments = string_list(TINY_EN, JFK);
    l.examples[1].expected = "ask not what your country can do for you";
    l = add("llama", "c", "hello -generate -chat -embed", "api linking models sampler", "golden", "ggml");
    l = add("zstd", "c", "hello streaming dictionary", "api compile_time dictionary vectors", "data vectors");
    l = add("sodium", "c", "hello encrypt_file public_key", "api compile_time dispatch tamper vectors");
    l = add("opus", "c", "hello encode_wav decode_file", "codec compile_time ogg raw_ogg vectors with_ffmpeg", "signals opus_compare", "ffmpeg");
    l = add("soxr", "c", "hello realtime", "api planar signal streaming variable_rate", "streaming signal", "testkit");
    l = add("rnnoise", "c", "hello", "api oracle quality speech streaming", "signals oracle", "soxr");
    add_program(l, "rnnoise/examples/resample/resample");
    l = add("miniaudio", "c", "-list_devices sine -record", "decode loopback null_backend");
    l = add("soloud", "c", "hello render_to_wav -play_tone", "api compile_time render", "api");
    l = add("taglib", "c", "hello -show_tags", "api id3v2 riff_flac", "media id3v2", "testkit");
    l = add("box2d", "c", "hello queries", "api casts_and_movers determinism physics raw_callbacks");
    l = add("chromaprint", "c", "hello -compare", "api compile_time fingerprinting vectors", "pcm");
    l = add("kbtextshape", "c", "hello wrap", "api compile_time golden harfbuzz raw_callbacks", "golden harfbuzz");
    l = add("dsp", "jai", "hello eq filter_response tone delay spectrum convolve_reverb_ir log_mel analytic_envelope compressor oversampled_drive spectral_gate",
        "basics convert convolve correlate delay dynamics features fft filter_design hilbert levels noise oscillator oversample realtime smooth spectral window automation filter atan2 pow", "filter_design");
    l = add("font", "jai", "hello render_text", "cache golden kerning layout raster tables", "common");
    l = add("realtime", "jai", "hello producer_consumer", "pool queue ring seqlock triple_buffer");
    plain: Example;
    plain.file = "tests/plain_atomics";
    plain.expected = "refusals: ok";
    array_add(*l.examples, plain);
    stops: Example;
    stops.file = "tests/producer_stops_with_full_ring";
    array_add(*l.examples, stops);
    l = add("lv2", "types", "hello", "abi atoms");
    l = add("vst3", "types", "hello", "abi com ids strings");
    l = add("clap", "types", "hello", "api layout_values");
    l = add("staffpad-timestretch", "jai", "hello streaming -stretch_wav", "oracle properties", "cases golden");
    l = add("ebur128", "c", "hello normalize", "api compile_time ebu_3341 ebu_3342", "signals");

    l = add("uniform", "jai", "hello", "api cases fixes safety");
    l = add("tree-sitter", "c", "hello incremental queries", "compile_time corpus edits nodes queries syntax_errors", "", "uniform");
    l = add("midi", "jai", "hello dump_smf write_melody", "messages mpe notes smf ump");
    l = add("testkit", "jai", "hello", "approx files golden signal timing");
    l = add("audio-unit", "types", "hello", "api layout_values");
    l = add("sherpa-onnx", "c", "hello transcribe_file vad streaming -keywords -speaker_id -tts", "basic api linking compile_time models", "counting");
    l.models = true;
    l.examples[1].arguments = string_list(OFFLINE_MODEL, CLIP);
    l.examples[1].expected = CLIP_TEXT;
    l.examples[2].arguments = string_list("models/silero_vad_v5.onnx", OFFLINE_MODEL, CLIP);
    l.examples[2].expected = "YELLOW LAMPS";
    l.examples[3].arguments = string_list(ONLINE_MODEL, CLIP);
    l.examples[3].expected = "YELLOW LAMPS";
    l = add("ffmpeg", "c", "hello generate decode_raw probe transcode", "basics compile_time conventions processing raw_callbacks real_tasks roundtrip", "common");
    l.as_it_is = true;
    l.examples[1].arguments = string_list(">sample.mkv");  // each makes what the next one reads
    l.examples[2].arguments = string_list("sample.mkv", ">sample.yuv");
    l.examples[3].arguments = string_list("sample.mkv");
    l.examples[4].arguments = string_list("sample.mkv", ">sample.mp4");
    l = add("git2", "c", "-hello -history -sync -workflows -clone_https", "api blame_config merging objects remote repository workflows");
    l.as_it_is = true;

    // SQLite: the binding, the ORM's JSON code, which needs no database, and the ORM, each in a process of its own. The ORM's steps go from a model's SQL to filters, so
    // that a failure in one hides nothing before it.
    l = add("sqlite", "c", "hello notes vectors", "basics errors conventions files ownership functions callbacks vectors compile_time");
    l.archive = "lib/linux-x64/libsqlite3";
    l = add("sqlite/vector", "jai", "", "errors exact approximate mutations", "helpers");
    l = add("sqlite/orm/json", "jai", "", "json", "random");
    l = add("sqlite/orm", "jai", "", "model values fetch crud cache migrate plan filter relations extras transaction transaction_check ownership compile_check realworld vectors vector_models vector_realworld", "helpers");
    l.steps = true;
    add_program(l, "sqlite/orm/tests/query_holes/by_jacket", golden = true);
    add_program(l, "sqlite/orm/tests/query_holes/by_the_orm", golden = true);
    add_program(l, "sqlite/orm/tests/query_holes/baked_constant", golden = true);
    add_program(l, "sqlite/examples/orm");

    l = add("shell", "jai", "-log_grep -own_commands", "commands posix text processes failures sh_only", "", "uniform");
}

add_program :: (l: *Library, path: string, golden := false) { array_add(*l.programs, .{path, golden}); }

// "sqlite" of "sqlite/orm": the folder of libs/ that a module is in, with its archive.
top_of :: (name: string) -> string {
    for i: 0..name.count-1 if name[i] == #char "/" return cut(name, 0, i);
    return name;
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
test_timeout_ms: s32 = RUN_TIMEOUT_MS;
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
        check_the_lists();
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
    // The report shows the first message of each separate failure: one for each reason, which has the first place in our files. Names of symbols that are missing are one reason.
    reason := explain(result.output);
    if begins(reason, "linking failed: ") && contains(reason, "undefined symbols") reason = "undefined symbols";
    new := !has(reasons_seen, reason);
    if new array_add(*reasons_seen, reason);
    save_messages(ifx new then tprint("NEW-%", label) else label, result.output);
    return result;
}

reasons_seen: [..] string;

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
        for folder: string.["stage/", "questions/", "steps/"] {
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

// What programs take for the user's home folder and for temporary files is a folder of ours from the first program on: none of them may read or write the user's. The compiler
// gets the same from then on, which it doesn't need. git2's and shell's tests run only if a shell started from here sees them (home_is_ours).
home_set := false;
home_is_ours := false;

#if OS != .WINDOWS {
    kit_libc :: #system_library "libc";
    kit_setenv :: (name: *u8, value: *u8, overwrite: s32) -> s32 #foreign kit_libc "setenv";
}

point_home_into_the_kit :: () {
    if home_set return;
    home_set = true;
    #if OS != .WINDOWS {
        home := tprint("%/home", out);
        temporary := tprint("%/temporary", out);
        make_folder(home);
        make_folder(temporary);
        for string.["HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME"] kit_setenv(temp_c_string(it), temp_c_string(home), 1);
        kit_setenv("TMPDIR".data, temp_c_string(temporary), 1);
        seen, output, error, timed_out := run_command("sh", "-c", "printf '%s\n%s\n' \"$HOME\" \"$TMPDIR\"", working_directory = out, capture_and_return_output = true, timeout_ms = 10_000);
        home_is_ours = !timed_out && seen.exit_code == 0 && output == tprint("%\n%\n", home, temporary);
        if !home_is_ours info("kit: HOME and TMPDIR couldn't be set for the programs");
    }
}

Run :: struct {
    ok: bool;        // exit code 0
    timed_out: bool;
    ended: string;   // how it ended, if not
    output: string;  // both streams
    printed: string; // standard output
    errors: string;  // standard error
}

run_program :: (label: string, program: string, arguments: ..string, folder := "", timeout_ms: s32 = RUN_TIMEOUT_MS) -> Run {
    result: Run;
    point_home_into_the_kit();
    command: [..] string;
    array_add(*command, program);
    array_add(*command, ..arguments);
    process, output, error, timed_out := run_command(..command, working_directory = ifx folder.count then folder else work_folder(tprint("% run", label)),
        capture_and_return_output = true, timeout_ms = timeout_ms);
    result.output = tprint("%\n%", output, error);
    result.printed = output;
    result.errors = error;
    result.timed_out = timed_out;
    result.ok = !timed_out && process.exit_code == 0 && process.signal == 0;
    if timed_out           result.ended = tprint("timed out after % s", timeout_ms / 1000);
    else if process.signal result.ended = tprint("ended by signal %", process.signal);
    else                   result.ended = tprint("exit %", process.exit_code);
    return result;
}

// What a test's program said that ended without a result, for the report: how it ended, then its standard error and its output, each with the first lines and more of the last,
// as that's where it stopped.
NO_RESULT_FIRST :: 10;
NO_RESULT_LAST  :: 50;

save_no_result :: (label: string, ran: Run) {
    no_results += 1;
    b: String_Builder;
    print_to_builder(*b, "%: %\n", label, ran.ended);
    for 0..1 {
        lines := lines_of(ifx it == 0 then ran.errors else ran.printed);
        print_to_builder(*b, "  %, % lines:\n", ifx it == 0 then "standard error" else "standard output", lines.count);
        for lines {
            if it_index == NO_RESULT_FIRST && lines.count > NO_RESULT_FIRST + NO_RESULT_LAST print_to_builder(*b, "    ... % lines left out\n", lines.count - NO_RESULT_FIRST - NO_RESULT_LAST);
            if it_index >= NO_RESULT_FIRST && it_index < lines.count - NO_RESULT_LAST continue;
            shown := it;
            if shown.count > 400 shown.count = 400;
            print_to_builder(*b, "    %\n", shown);
        }
    }
    make_folder(tprint("%/no_result", out));
    write_entire_file(tprint("%/no_result/%-%.txt", out, formatInt(no_results, minimum_digits = 3), flat(label)), builder_to_string(*b));
}

no_results := 0;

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
        text := read_entire_file(tprint("%/%", folder, it));
        dep := folder_dependency(text);
        import_path := ifx dep.count then "" else tprint("%/modules", folder);
        if dep.count {  // a library imported by its folder, and no import path that holds it
            make_folder(tprint("%/deps", own));
            copy_folder(tprint("%/modules/%", folder, dep), tprint("%/deps/%", own, dep));
        }
        for lines_of(text) if begins(it, "// Setup: ") {
            setup := cut(it, 10, it.count - 10);
            if setup == {
                case "another version on the import path"; import_path = tprint("%/other", folder);
                case "an identical copy on the import path"; import_path = tprint("%/modules", folder);
                case "a file c.jai on the import path";      import_path = tprint("%/single", folder);
                case "its own folder on the import path";    import_path = tprint("%/deps", own);
                case "a link on the import path";
                    make_folder(tprint("%/links", own));
                    import_path = tprint("%/links", own);
                    linked := run_command("ln", "-s", tprint("%/modules/trial_raw", folder), tprint("%/trial_raw", import_path));
                    if linked.exit_code != 0 fail("kit: couldn't make a link for question %", id);
                // From .out/work/<label>/, where the compiler is started.
                case "relative import path"; import_path = "../../../questions/modules";
                case "modules beside";
                    copy_folder(tprint("%/modules", folder), tprint("%/modules", own));
                    import_path = "";
                case; fail("kit: question % has a setup that this driver doesn't know", id);
            }
        }
        command: [..] string;
        array_add(*command, tprint("%/%", own, it));
        if import_path.count array_add(*command, "-import_dir", import_path);
        array_add(*command, "-import_dir", stage, "-output_path", work_folder(label), "-exe", "question");
        built = compile(label, "question", ..command);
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

// Nothing of the repository is missing silently: each library folder has an entry or a reason, and so has each of its test files and examples.
check_the_lists :: () {
    problems: [..] string;
    entries: [..] string;
    for lines_of(read_entire_file(tprint("%libraries.txt", here))) {
        words := words_of(it);
        name := cut(words[0], find(words[0], "/") + 1, words[0].count - find(words[0], "/") - 1);
        array_add(*entries, name);
        known := name == PLUGIN;
        for l: libraries if l.name == name {
            known = true;
            for l.needs if !has(words, it) array_add(*problems, tprint("% needs %, and libraries.txt doesn't say so", name, it));
        }
        if !known array_add(*problems, tprint("run_libs.jai has no entry for %", name));
    }
    for l: libraries if !has(entries, l.name) array_add(*problems, tprint("libraries.txt lacks %", l.name));

    reasons: [..] string;   // "<library or module> <path>"
    for line: lines_of(read_entire_file(tprint("%left_out.txt", here))) {
        if line[0] == #char "#" continue;
        words := words_of(line);
        first := ifx words[0] == "+" then 1 else 0;
        if words.count < first + 3 { array_add(*problems, tprint("a line of left_out.txt has no reason: %", line)); continue; }
        array_add(*reasons, tprint("% %", words[first], words[first + 1]));
    }
    folders := lines_of(read_entire_file(tprint("%FOLDERS.txt", here)));
    for folders {
        name := cut(it, find(it, "/") + 1, it.count - find(it, "/") - 1);
        if !has(entries, name) && !has(reasons, tprint("% .", name)) array_add(*problems, tprint("% has neither an entry nor a reason", it));
    }
    files := lines_of(read_entire_file(tprint("%INVENTORY.txt", here)));
    for files {
        words := words_of(it);
        if words.count != 2 { array_add(*problems, tprint("a line of INVENTORY.txt is odd: %", it)); continue; }
        if !is_tried(words[0], words[1]) && !is_given_a_reason(reasons, words[0], words[1]) array_add(*problems, tprint("% % is neither tried nor given a reason", words[0], words[1]));
    }
    if problems.count || folders.count < 20 || files.count < 200
        fail("kit check: the lists of what's tried: % folders, % files, % problems, first: %", folders.count, files.count, problems.count, ifx problems.count then problems[0] else "too few");
    else pass("kit check: each of the repository's % libraries, and of their % test files and examples, is tried or has a reason", folders.count, files.count);
    for problems if it_index > 0 && it_index < 30 info("kit check: and: %", it);
}

is_tried :: (name: string, path: string) -> bool {
    for * l: libraries {
        if l.name == name {
            for l.tests    if path == tprint("tests/%.jai", it) return true;
            for l.shared   if path == tprint("tests/%.jai", it) return true;
            for l.examples if path == tprint("%.jai", it.file) return true;
        }
        for l.programs if begins(tprint("%.jai", it.path), tprint("%/%", name, path)) return true;
    }
    return false;
}

is_given_a_reason :: (reasons: [] string, name: string, path: string) -> bool {
    whole := tprint("%/%", name, path);
    for reasons {
        words := words_of(it);
        given := tprint("%/%", words[0], words[1]);
        if whole == given || (given[given.count-1] == #char "/" && begins(whole, given)) return true;
    }
    return false;
}

check_the_kit :: () {
    make_stage("selftest", tprint("%selftest", here));
    results, problem, outcomes_built := run_test_file("selftest", "outcomes");
    if problem.count { fail("kit check: its own tests didn't build: %", problem); return; }
    wrong: [..] string;
    ok_names   := string.["right_expectations", "right_comparisons"];
    skip_names := string.["skips"];
    // The tests that must fail, by the check that each is of.
    Group :: struct { check: string; names: [] string; wrong: int; }
    groups := Group.[
        .{"expect", string.["wrong_condition", "fails_then_passes"], 0},
        .{"expect_equal", string.["wrong_number", "wrong_sign", "wrong_string", "wrong_enum", "wrong_array", "wrong_length", "wrong_struct", "wrong_float", "wrong_float32", "integer_and_float", "float_and_integer", "big_integer_and_float",
            "nan_equal", "nan_equal_a_nan", "nan_equal_in_an_array", "nan32_equal"], 0},
        .{"expect_near", string.["wrong_near", "nan_near", "nan_near_a_nan", "number_near_nan", "nan_tolerance", "infinity_near_itself", "infinity_near_a_number", "infinity_near_its_negative"], 0},
        .{"assert_that", string.["nan_less_than", "nan_at_most", "nan_greater_than", "nan_at_least", "nan_limit", "nan32_less_than",
            "equal_less_than", "above_at_most", "equal_greater_than", "below_at_least"], 0},
    ];
    fail_names: [..] string;
    for groups array_add(*fail_names, ..it.names);
    array_add(*fail_names, "required_stops_the_test", "required_pointer_stops_the_test", "crashes", "asserts");
    everything := false;  // a wrong outcome that's no single check's
    for results {
        if it.name == "nan_in_a_condition" {
            info("kit check: `expect(a < b)` with a NaN % here", ifx it.outcome == .FAIL then "fails, as it should" else "passes");
            continue;
        }
        expected := Outcome.NONE;
        if has(ok_names, it.name)   expected = .PASS;
        if has(skip_names, it.name) expected = .SKIP;
        if has(fail_names, it.name) expected = .FAIL;
        if it.outcome != expected {
            array_add(*wrong, it.name);
            one_check := false;
            for * g: groups if has(g.names, it.name) { g.wrong += 1; one_check = true; }
            if !one_check everything = true;
        }
        if it.name == "wrong_number" info("kit check: a wrong expectation is reported as \"%\"", it.text);
    }
    total := ok_names.count + skip_names.count + fail_names.count + 1;  // and nan_in_a_condition
    if wrong.count             fail("kit check: % of its own tests had the wrong outcome:%: don't trust every result below", wrong.count, joined(wrong));
    else if results.count != total fail("kit check: found % of its own tests, expected %", results.count, total);
    else pass("kit check: % tests ended as they should: % passed, % failed, % skipped", total - 1, ok_names.count, fail_names.count, skip_names.count);

    // run_libs.sh counts the passes that this puts in doubt, by the USED lines of each library.
    if results.count != total everything = true;
    if everything info("kit check: in doubt: every result");
    else for groups if it.wrong info("kit check: in doubt: each PASS of a test that went through %", it.check);

    ignored, broken, broken_built := run_test_file("selftest", "does_not_compile");
    if broken.count pass("kit check: a test file with a type error is reported: %", broken);
    else            fail("kit check: a test file with a type error compiled");
}

// ---- One library ----

try_library :: (l: *Library) {
    root := tprint("%/%", stage, l.name);
    top := top_of(l.name);
    if !file_exists(tprint("%libs/%", here, l.name)) { fail("%: its folder isn't in the kit", l.name); return; }
    for l.needs {
        if !file_exists(tprint("%libs/%", here, it)) { fail("%: it needs %, which isn't in the kit", l.name, it); continue; }
        make_stage(it, tprint("%libs/%", here, it));
        for * other: libraries if other.name == it && other.archive.count make_archive(other, tprint("%/%", stage, it));
    }
    make_stage(top, tprint("%libs/%", here, top));
    if l.models && file_exists(tprint("%models/%", here, l.name)) copy_folder(tprint("%models/%", here, l.name), tprint("%/models", root));
    has_archive := true;
    if l.archive.count {
        has_archive = false;
        #if OS == .LINUX && CPU == .X64 has_archive = make_archive(l, root);
        else fail("% archive: this kit is for Linux x64", l.name);
    } else if top != l.name {
        for * other: libraries if other.name == top && other.archive.count make_archive(other, tprint("%/%", stage, top));
    }
    if file_exists(tprint("%extra/%", here, l.name)) copy_folder(tprint("%extra/%", here, l.name), tprint("%/tests", root));  // tests of the kit's own
    say_what_is_left_out(l.name);

    // Type checking alone: nothing is linked.
    if l.raw {
        if !check_module(l, tprint("%/c", l.name), tprint("%/c/module.jai", root)) && l.archive.count && has_archive find_what_works(l, root);
    }
    module_works := check_module(l, l.name, tprint("%/module.jai", root));
    raw_programs, raw_worked: int;       // programs that import "<library>/c" themselves
    extras_tried := l.as_it_is;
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
        }
        if !built.ok { fail("%: %", label, built.reason); continue; }
        defer discard_program(built.program);
        if e.compile_only { pass("%: compiles and links; not run", label); continue; }
        arguments: [..] string;
        missing := false;
        for a: e.arguments {
            path := tprint("%/%", root, a);
            if a[0] == #char ">" path = tprint("%/%", root, cut(a, 1, a.count - 1));
            else if !file_exists(path) missing = true;
            array_add(*arguments, path);
        }
        if missing { skipped_step("%: compiles and links; its model isn't in the kit", label); continue; }
        ran := run_program(label, built.program, ..arguments, folder = root);
        if !ran.ok {
            save_messages(tprint("% run", label), ran.output);
            save_no_result(label, ran);
            fail("%: built, but running it failed (%)", label, ran.ended);
        } else if e.expected.count && !contains(ran.output, e.expected) {
            save_messages(tprint("% run", label), ran.output);
            fail("%: ran, but its output lacks \"%\"", label, e.expected);
        } else pass("%: ran%", label, ifx e.expected.count then tprint(", and its output holds \"%\"", e.expected) else ", exit 0");
    }

    if l.steps try_steps(l);
    for l.programs try_program(it);

    // The files of a tests/ folder are one program: they use each other's names and imports. If that program doesn't compile, each file is tried
    // with only the ones it can't do without, so that one error doesn't hide the rest.
    files: [..] string;
    array_add(*files, ..l.tests);
    for l.shared if !has(files, it) array_add(*files, it);
    every := false;
    if !file_by_file && files.count > 1 {
        label := tprint("% tests", l.name);
        results, problem, built := run_test_file(l.name, files[0], files, everything = true);
        if problem.count && l.archive.count && !extras_tried && needs_extras(built.output) {
            fail("%: %", label, problem);
            extras_tried = true;
            if try_with_extras(l, root) {
                label = tprint("%, with csrc/crt_extras.c", label);
                results, problem, built = run_test_file(l.name, files[0], files, everything = true);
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
        results, problem, built := run_test_file(l.name, it, l.shared);
        if l.archive.count && !extras_tried && needs_extras(built.output) {
            fail("%: %", file, problem);
            extras_tried = true;
            if try_with_extras(l, root) {
                file = tprint("%, with csrc/crt_extras.c", file);
                results, problem, built = run_test_file(l.name, it, l.shared);
            }
        }
        if uses_raw(l, tprint("tests/%", it)) {
            raw_programs += 1;
            if !problem.count raw_worked += 1;
        }
        if problem.count { fail("%: %", file, problem); continue; }
        if !results.count { info("%: compiled; it has no tests on this platform", file); continue; }
        info("%: compiled, % tests", file, results.count);
        report_results(file, results);
    }
    if l.raw {
        info("%1: raw module: the library %2; %3 of %4 programs that import \"%1/c\" themselves compile", l.name, ifx module_works then "type-checks" else "doesn't type-check", raw_worked, raw_programs);
    }
}

joined :: (names: [] string) -> string {
    b: String_Builder;
    for names print_to_builder(*b, " %", it);
    return builder_to_string(*b);
}

// left_out.txt: the test files and examples of the repository that aren't in the kit, each with the reason. assemble.sh takes them away, and stops if a file is neither tried
// nor in that list.
say_what_is_left_out :: (name: string) {
    for line: lines_of(read_entire_file(tprint("%left_out.txt", here))) {
        if line[0] == #char "#" continue;
        words := words_of(line);
        if words.count < 3 || words[0] != name continue;
        at := words[0].count + 1 + words[1].count + 1;
        skipped_step("% %: not in the kit: %", name, words[1], cut(line, at, line.count - at));
    }
}

// Each step is a program of its own that prints `PASS <its name>`, or says what was wrong.
try_steps :: (l: *Library) {
    folder := tprint("%steps/%", here, flat(l.name));
    names := files_in(folder, ".jai");
    if !names.count fail("%: its steps aren't in the kit", l.name);
    for names {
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
        else        { fail("%: built, but running it failed (%)", label, ran.ended); save_no_result(label, ran); }
    }
}

try_program :: (p: Program) {
    built := compile(p.path, "program", tprint("%/%.jai", stage, p.path), "-import_dir", stage, "-output_path", work_folder(p.path), "-exe", "program");
    if !built.ok { fail("%: %", p.path, built.reason); return; }
    ran := run_program(p.path, built.program);
    discard_program(built.program);
    if !ran.ok {
        save_messages(tprint("% run", p.path), ran.output);
        save_no_result(p.path, ran);
        fail("%: built, but running it failed (%)", p.path, ran.ended);
        return;
    }
    if !p.golden { pass("%: ran, exit 0", p.path); return; }
    wanted := lines_of(read_entire_file(tprint("%/%.stdout", stage, p.path)));
    got := lines_of(ran.output);
    if !wanted.count { fail("%: the file with what it must print isn't in the kit", p.path); return; }
    for wanted {
        if it_index < got.count && got[it_index] == it continue;
        save_messages(tprint("% run", p.path), ran.output);
        fail("%: line % of its output isn't \"%\"", p.path, it_index + 1, it);
        return;
    }
    if got.count != wanted.count { fail("%: it printed % lines, not %", p.path, got.count, wanted.count); return; }
    pass("%: ran, and printed the % lines it should", p.path, wanted.count);
}

// chosen_tests.txt: which tests of a library run, where not all do. A line "[library]", and under it
//     run: names            these, and no others. Where there's no such line, all run but those left out
//     out <reason>: names   these don't, for this reason
// So with a `run:` line, a test that's new in the library isn't run here before somebody has looked at it.
Choice :: struct {
    only: bool;             // there's a `run:` line
    run: [..] string;
    out: [..] string;       // name, reason, name, reason, ...
}

choice_of :: (library: string) -> Choice {
    c: Choice;
    mine := false;
    for line: lines_of(read_entire_file(tprint("%chosen_tests.txt", here))) {
        if begins(line, "[") { mine = line == tprint("[%]", library); continue; }
        if !mine || begins(line, "#") continue;
        at := find(line, ": ");
        if at < 0 { fail("kit: a line of chosen_tests.txt has no names: %", line); continue; }
        names := words_of(cut(line, at + 2, line.count - at - 2));
        if begins(line, "run: ") { c.only = true; for names array_add(*c.run, it); }
        else if begins(line, "out ") for names array_add(*c.out, it, cut(line, 4, at - 4));
        else fail("kit: chosen_tests.txt has a line this driver doesn't know: %", line);
    }
    return c;
}

// Why a test isn't run, or "". `problem` if chosen_tests.txt says neither.
why_left_out :: (c: *Choice, name: string) -> why: string, problem: bool {
    i := 0;
    while i + 1 < c.out.count {
        if c.out[i] == name return c.out[i+1], false;
        i += 2;
    }
    if !c.only || has(c.run, name) return "", false;
    return "not run: it's new, and chosen_tests.txt doesn't say whether it's safe here", true;
}

report_results :: (label: string, results: [] Test_Result) {
    for r: results {
        if r.outcome == .PASS { pass("%: %", label, r.name); report("USED", "%: %:%", label, r.name, r.used); }
        else if r.outcome == .SKIP skipped_step("%: %: %", label, r.name, r.text);
        else                       fail("%: %: %", label, r.name, r.text);
    }
}

build_example :: (l: *Library, e: *Example, label: string) -> Compile {
    return compile(label, "example", tprint("%/%/%.jai", stage, l.name, e.file), "-import_dir", stage, "-output_path", work_folder(label), "-exe", "example");
}

file_by_file := false;  // the word "files": don't try the tests as one program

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
    pass("% archive: unpacked the static archive", l.name);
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
    used: string;   // which of the testing module's checks it went through
}

// Builds tests/<file>.jai of a staged library with a main program that runs the @test procedure named on its command line, and
// runs each one in a process of its own. Returns a problem if it doesn't build.
run_test_file :: (library: string, file: string, shared: [] string = .[], everything := false) -> [] Test_Result, problem: string, built: Compile {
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
    program := tprint("%/tests_program", dir);
    if !file_exists(program) program = tprint("%.exe", program);
    if names.count && !file_exists(program) return results, "compiled, but no program was written", built;
    sort_names(names);

    for lines_of(built.output) if begins(it, "@@lib apart ") {  // <name> <its note>
        r: Test_Result;
        rest := cut(it, 12, it.count - 12);
        r.name = c_name(rest);
        r.outcome = .SKIP;
        r.text = "left out: only Jacket's runner has tests noted so";
        if contains(rest, " compile_time") r.text = "left out: it has to run in the compiler (@compile_time), and here tests run in a program";
        if contains(rest, " should_fail")  r.text = "left out: it has to end by an assertion (@should_fail), which only Jacket's runner expects";
        array_add(*results, r);
    }

    choice := choice_of(library);
    point_home_into_the_kit();
    hung := 0;
    for names {
        r: Test_Result;
        r.name = it;
        if hung == MAX_HUNG_TESTS { r.outcome = .SKIP; r.text = tprint("not run: % tests of this program before it didn't end", hung); array_add(*results, r); continue; }
        why, problem := why_left_out(*choice, it);
        if !why.count && choice.only && !home_is_ours { why = "not run: HOME and TMPDIR couldn't be set for it, so it might touch the user's"; problem = true; }
        if why.count { r.outcome = ifx problem then Outcome.FAIL else .SKIP; r.text = ifx problem then why else tprint("left out: %", why); array_add(*results, r); continue; }
        test_label := tprint("% %", label, it);
        // The test makes this folder if it wants one.
        ran := run_program(test_label, program, it, tprint("%/files", work_folder(tprint("% run", test_label))), timeout_ms = test_timeout_ms);
        if ran.timed_out hung += 1;
        line := "";
        for text: lines_of(ran.output) {
            if begins(text, "@@lib result ") line   = cut(text, 13, text.count - 13);
            if begins(text, "@@lib used")    r.used = cut(text, 10, text.count - 10);
        }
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
            else          r.text = tprint("its program gave no result (%)", ran.ended);  // and what it said is in the report
        }
        if r.outcome == .FAIL && library != "selftest" {
            save_messages(test_label, ran.output);
            if !line.count save_no_result(test_label, ran);
        }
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
    Found :: struct { name: string; takes_test: bool; apart: string; }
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
                apart := "";  // noted for something that only Jacket's runner does: named, and not run
                for note: header.notes if begins(note.text, "should_fail") apart = "should_fail";
                for note: header.notes if note.text == "compile_time"      apart = "compile_time";
                // Other modules have procedures noted @test too, the official compiler's own among them.
                if !is_test || !has(declared, header.name) continue;
                known := false;
                for f: found if f.name == header.name known = true;
                if known continue;
                f: Found;
                f.name = copy_string(header.name);
                f.takes_test = header.arguments.count > 0;
                f.apart = apart;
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
                for found if !it.apart.count {
                    print_to_builder(*b, "    if words[1] == \"%\" { ", it.name);
                    if it.takes_test print_to_builder(*b, "%(*t); }\n", it.name);
                    else             print_to_builder(*b, "%(); }\n", it.name);
                }
                append(*b, "    Trial_Testing.testing_finish();\n}\n");
                add_build_string(builder_to_string(*b), w);
            }
          case .COMPLETE;
            for found {
                if it.apart.count print("%apart % %\n", WORKER, it.name, it.apart);
                else              print("%test %\n", WORKER, it.name);
            }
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
