// The build system for the whole repository. Run it from anywhere:
//
//     jaic build.jai -interp                     everything: archives, tests, examples, integration test, demo
//     jaic build.jai -interp -- <command> [binding...] [force]
//
// Commands:
//     list         the bindings, and whether this platform's archive is in place
//     libs         provide archives: keep what exists, else download a published one, else build from source
//     test         each binding's `jacket test`
//     examples     build each binding's examples, and run those needing no downloads or input
//     integration  tests/integration/all_bindings.jai: every binding in one program, checked
//     demo         tests/demo/demo.jai: every binding working together on one job
//     all          all of the above, in order (the default)
//
// Libraries live in bindings/<name>/, ports/<name>/ and libs/<name>/. Name them to limit `libs`, `test` and `examples`, such as `-- test sqlite faust`. With `force`, `libs` rebuilds
// from source even when an archive exists. With `prebuilt-only`, `libs` fails rather than building anything. Building from source needs a C/C++ compiler and the tools each binding's
// README lists; everything else needs only Jacket and a linker.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";

Binding :: struct {
    name: string;
    folder: string;      // relative to the repo root: bindings/<name>, ports/<name> for a library rewritten in Jai, or libs/<name> for one written in Jai
    archive: string;     // file base name: lib<archive>.a, or <archive>.lib on Windows. Empty for pure Jai: nothing to provide
    run: [] string;      // examples that run with no arguments, needing no downloads
    compile: [] string;  // examples that only compile here, since they need a model or an input file
}

BINDINGS :: Binding.[
    .{"blake3", "bindings/blake3", "blake3", .["hello"], .[]},
    .{"sqlite", "bindings/sqlite", "sqlite3", .["hello", "notes", "orm", "vectors"], .["orm_tracker/main"]},
    .{"ffmpeg", "bindings/ffmpeg", "ffmpeg", .["hello", "generate"], .["decode_raw", "probe", "transcode"]},
    .{"sherpa-onnx", "bindings/sherpa-onnx", "sherpa-onnx", .["hello"], .["keywords", "speaker_id", "streaming", "transcribe_file", "tts", "vad"]},
    .{"llvm-faust", "bindings/llvm-faust", "llvm-faust", .["hello", "loop", "emit_object"], .[]},
    .{"faust", "bindings/faust", "faust", .["hello", "params", "sine_wav"], .[]},
    .{"soloud", "bindings/soloud", "soloud", .["hello", "render_to_wav"], .["play_tone"]},
    .{"chromaprint", "bindings/chromaprint", "chromaprint", .["hello"], .["compare"]},
    .{"soxr", "bindings/soxr", "soxr", .["hello", "realtime"], .[]},
    .{"ebur128", "bindings/ebur128", "ebur128", .["hello", "normalize"], .[]},
    .{"zstd", "bindings/zstd", "zstd", .["hello", "streaming", "dictionary"], .[]},
    .{"box2d", "bindings/box2d", "box2d", .["hello", "queries"], .[]},
    .{"tree-sitter", "bindings/tree-sitter", "tree-sitter", .["hello", "incremental", "queries"], .[]},
    .{"sodium", "bindings/sodium", "sodium", .["hello", "encrypt_file", "public_key"], .[]},
    .{"taglib", "bindings/taglib", "taglib", .["hello"], .["show_tags"]},
    .{"git2", "bindings/git2", "git2", .["hello", "history", "sync", "workflows"], .["clone_https"]},
    .{"onnxruntime", "bindings/onnxruntime", "onnxruntime", .["hello"], .["inspect"]},
    // Types and Jai code only: there is no archive.
    .{"vst3", "bindings/vst3", "", .["hello"], .[]},
    .{"vst2", "bindings/vst2", "", .["hello"], .[]},
    .{"clap", "bindings/clap", "", .["hello"], .[]},
    .{"audio-unit", "bindings/audio-unit", "", .["hello"], .[]},
    // In libs/, pure Jai: a plugin's example is its build script, which compiles the plugin.
    .{"audio-plugin", "libs/audio-plugin", "", .[], .["gain/build", "faust_lowpass/build", "synth/build"]},
    .{"dsp", "libs/dsp", "", .["hello"], .[]},
    // GPL, so it stays out of the combined test and demo: importing it would put those programs under the GPL too.
    .{"staffpad-timestretch", "ports/staffpad-timestretch", "", .["hello", "streaming"], .["stretch_wav"]},
];

// On Windows, sherpa-onnx's programs also link onnxruntime's archive, so providing one provides the other.
Windows_Need :: struct { binding: string; needs: string; }
WINDOWS_NEEDS :: Windows_Need.[.{"sherpa-onnx", "onnxruntime"}];

#if OS == .LINUX && CPU == .X64        HOST :: "linux-x64";
else #if OS == .LINUX && CPU == .ARM64 HOST :: "linux-arm64";
else #if OS == .MACOS && CPU == .ARM64 HOST :: "macos-arm64";
else #if OS == .MACOS && CPU == .X64   HOST :: "macos-x64";
else #if OS == .WINDOWS && CPU == .X64 HOST :: "windows-x64";
else #assert(false, "no prebuilt archives exist for this OS and CPU");

root: string;
failed: [..] string;
passed := 0;

// Runs a command with its output hidden unless it fails, and records the outcome. Paths in `args` are relative to `cwd`.
step :: (what: string, args: ..string, cwd := "", show_output := false) -> bool {
    start := seconds_since_init();
    result, out, err := run_command(..args, working_directory = cwd, capture_and_return_output = true);
    ok := result.type == .EXITED && result.exit_code == 0;
    print("%  % (%s)\n", ifx ok then "ok  " else "FAIL", what, formatFloat(seconds_since_init() - start, trailing_width = 1));
    if show_output && ok print("%", out);
    if !ok {
        if result.type == .FAILED_TO_LAUNCH print("could not start %; is it on PATH?\n", args[0]);
        else print("% with code % (%)\n", result.type, result.exit_code, formatInt(cast,no_check(u32) result.exit_code, base = 16));
        print("%\n%\n", out, err);
        array_add(*failed, what);
    } else {
        passed += 1;
    }
    return ok;
}

has_archive :: (b: Binding) -> bool { return b.archive.count > 0; }

archive_missing :: (b: Binding) -> bool { return has_archive(b) && !file_exists(archive_path(b)); }

archive_path :: (b: Binding) -> string {
    #if OS == .WINDOWS file := tprint("%.lib", b.archive); else file := tprint("lib%.a", b.archive);
    return tprint("%/lib/%/%", b.folder, HOST, file);
}

has_published_archive :: (b: Binding) -> bool {
    sums, ok := read_entire_file(tprint("%/tools/prebuilts.sha256", b.folder), log_errors = false);
    return ok && contains(sums, tprint("%-%.tar.gz", b.name, HOST));
}

provide_archive :: (b: Binding, force: bool, prebuilt_only: bool) -> bool {
    if !has_archive(b) {
        print("ok    % is pure Jai, with no archive\n", b.name);
        passed += 1;
        return true;
    }
    #if OS == .WINDOWS for need: WINDOWS_NEEDS if need.binding == b.name for BINDINGS if it.name == need.needs {
        if !provide_archive(it, false, prebuilt_only) return false;
    }
    if force return step(tprint("% built from source", b.name), "jaic", "tools/build_libs.jai", "-interp", "--", "force", cwd = b.folder);
    if file_exists(archive_path(b)) {
        print("ok    % archive present\n", b.name);
        passed += 1;
        return true;
    }
    if has_published_archive(b) {
        // Compiled first: unpacking large archives under -interp takes minutes.
        fetcher := "tools/fetch.bin";
        if step(tprint("% fetcher builds", b.name), "jaic", "tools/fetch.jai", "-exe", fetcher, cwd = b.folder) {
            if step(tprint("% archive downloaded", b.name), tprint("%/%/%", root, b.folder, fetcher), cwd = b.folder) return true;
        }
        if !prebuilt_only print("falling back to building % from source\n", b.name);
    }
    if prebuilt_only {
        print("FAIL  % has no usable published archive for %\n", b.name, HOST);
        array_add(*failed, tprint("% archive", b.name));
        return false;
    }
    return step(tprint("% built from source", b.name), "jaic", "tools/build_libs.jai", "-interp", cwd = b.folder);
}

run_tests :: (b: Binding) {
    if archive_missing(b) { missing(b); return; }
    step(tprint("% tests", b.name), "jacket", "test", cwd = b.folder);
}

run_examples :: (b: Binding) {
    if archive_missing(b) { missing(b); return; }
    for name: b.run {
        exe := tprint("examples/%.bin", name);
        if step(tprint("% builds %", b.name, name), "jaic", tprint("examples/%.jai", name), "-import_dir", "..", "-exe", exe, cwd = b.folder)
            step(tprint("% runs %", b.name, name), tprint("%/%/%", root, b.folder, exe), cwd = b.folder);
    }
    for name: b.compile
        step(tprint("% builds %", b.name, name), "jaic", tprint("examples/%.jai", name), "-import_dir", "..", "-exe", tprint("examples/%.bin", name), cwd = b.folder);
}

missing :: (b: Binding) {
    print("FAIL  % has no archive for %. Run: jaic build.jai -interp -- libs %\n", b.name, HOST, b.name);
    array_add(*failed, tprint("% archive", b.name));
}

// Builds a program that imports every binding, then runs it from the repo root. Ports aren't on its import path.
build_and_run_combined :: (label: string, source: string, exe: string, show_output := false) {
    for BINDINGS if archive_missing(it) { missing(it); return; }
    command: [..] string;
    array_add(*command, "jaic", source);
    array_add(*command, "-import_dir", "bindings");
    array_add(*command, "-exe", exe);
    if step(tprint("% builds", label), ..command) step(tprint("% runs", label), tprint("%/%", root, exe), show_output = show_output);
}

main :: () {
    set_working_directory(#filepath);
    root = get_working_directory();

    command := "all";
    force := false;
    prebuilt_only := false;
    chosen: [..] Binding;
    args := get_command_line_arguments();
    for arg, index: args {
        if index == 0 continue;
        if arg == "force" { force = true; continue; }
        if arg == "prebuilt-only" { prebuilt_only = true; continue; }
        found := false;
        for BINDINGS if it.name == arg { array_add(*chosen, it); found = true; }
        if found continue;
        if array_find(string.["list", "libs", "test", "examples", "integration", "demo", "all"], arg) command = arg;
        else { print("unknown command or binding: %. See the top of build.jai.\n", arg); exit(2); }
    }
    if !chosen.count for BINDINGS array_add(*chosen, it);

    wants :: (command: string, name: string) -> bool { return command == "all" || command == name; }

    if command == "list" {
        for chosen print("%  %\n", ifx !has_archive(it) then "no archive" else ifx file_exists(archive_path(it)) then "present" else "missing", it.name);
        return;
    }
    if wants(command, "libs") {
        print("\n== archives for % ==\n", HOST);
        for chosen provide_archive(it, force, prebuilt_only);
    }
    if wants(command, "test") {
        print("\n== tests ==\n");
        for chosen run_tests(it);
    }
    if wants(command, "examples") {
        print("\n== examples ==\n");
        for chosen run_examples(it);
    }
    if wants(command, "integration") {
        print("\n== every binding in one program ==\n");
        build_and_run_combined("integration test", "tests/integration/all_bindings.jai", "tests/integration/all_bindings.bin");
    }
    if wants(command, "demo") {
        print("\n== demo ==\n");
        build_and_run_combined("demo", "tests/demo/demo.jai", "tests/demo/demo.bin", show_output = true);
    }

    print("\n");
    if failed.count {
        print("% FAILED, % passed:\n", failed.count, passed);
        for failed print("  %\n", it);
        exit(1);
    }
    print("ALL % PASSED on %\n", passed, HOST);
}
