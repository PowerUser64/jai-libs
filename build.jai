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
//     integration  integration/all_bindings.jai: every binding in one program, checked
//     demo         demo/demo.jai: every binding working together on one job
//     all          all of the above, in order (the default)
//
// Name bindings to limit `libs`, `test` and `examples`, such as `-- test sqlite faust`. With `force`, `libs` rebuilds
// from source even when an archive exists. With `prebuilt-only`, `libs` fails rather than building anything. Building from source needs a C/C++ compiler and the tools each binding's
// README lists; everything else needs only Jacket and a linker.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";

Binding :: struct {
    name: string;
    archive: string;     // file base name: lib<archive>.a, or <archive>.lib on Windows. Empty for pure Jai: nothing to provide
    run: [] string;      // examples that run with no arguments, needing no downloads
    compile: [] string;  // examples that only compile here, since they need a model or an input file
}

BINDINGS :: Binding.[
    .{"blake3", "blake3", .["hello"], .[]},
    .{"sqlite", "sqlite3", .["hello", "notes", "orm"], .["orm_tracker/main"]},
    .{"ffmpeg", "ffmpeg", .["hello", "generate"], .["decode_raw", "probe", "transcode"]},
    .{"sherpa-onnx", "sherpa-onnx", .["hello"], .["keywords", "speaker_id", "streaming", "transcribe_file", "tts", "vad"]},
    .{"llvm-faust", "llvm-faust", .["hello", "loop", "emit_object"], .[]},
    .{"faust", "faust", .["hello", "params", "sine_wav"], .[]},
    .{"soloud", "soloud", .["hello", "render_to_wav"], .["play_tone"]},
    .{"chromaprint", "chromaprint", .["hello"], .["compare"]},
    // GPL, so it stays out of the combined test and demo: importing it would put those programs under the GPL too.
    .{"audacity-timestretch", "", .["hello", "streaming"], .["stretch_wav"]},
];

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
    return tprint("%/%/lib/%/%", b.name, b.name, HOST, file);
}

has_published_archive :: (b: Binding) -> bool {
    sums, ok := read_entire_file(tprint("%/tools/prebuilts.sha256", b.name), log_errors = false);
    return ok && contains(sums, tprint("%-%.tar.gz", b.name, HOST));
}

provide_archive :: (b: Binding, force: bool, prebuilt_only: bool) -> bool {
    if !has_archive(b) {
        print("ok    % is pure Jai, with no archive\n", b.name);
        passed += 1;
        return true;
    }
    if force return step(tprint("% built from source", b.name), "jaic", "tools/build_libs.jai", "-interp", "--", "force", cwd = b.name);
    if file_exists(archive_path(b)) {
        print("ok    % archive present\n", b.name);
        passed += 1;
        return true;
    }
    if has_published_archive(b) {
        // Compiled first: unpacking large archives under -interp takes minutes.
        fetcher := "tools/fetch.bin";
        if step(tprint("% fetcher builds", b.name), "jaic", "tools/fetch.jai", "-exe", fetcher, cwd = b.name) {
            if step(tprint("% archive downloaded", b.name), tprint("%/%/%", root, b.name, fetcher), cwd = b.name) return true;
        }
        if !prebuilt_only print("falling back to building % from source\n", b.name);
    }
    if prebuilt_only {
        print("FAIL  % has no usable published archive for %\n", b.name, HOST);
        array_add(*failed, tprint("% archive", b.name));
        return false;
    }
    return step(tprint("% built from source", b.name), "jaic", "tools/build_libs.jai", "-interp", cwd = b.name);
}

run_tests :: (b: Binding) {
    if archive_missing(b) { missing(b); return; }
    step(tprint("% tests", b.name), "jacket", "test", cwd = b.name);
}

run_examples :: (b: Binding) {
    if archive_missing(b) { missing(b); return; }
    for name: b.run {
        exe := tprint("examples/%.bin", name);
        if step(tprint("% builds %", b.name, name), "jaic", tprint("examples/%.jai", name), "-import_dir", ".", "-exe", exe, cwd = b.name)
            step(tprint("% runs %", b.name, name), tprint("%/%/%", root, b.name, exe), cwd = b.name);
    }
    for name: b.compile
        step(tprint("% builds %", b.name, name), "jaic", tprint("examples/%.jai", name), "-import_dir", ".", "-exe", tprint("examples/%.bin", name), cwd = b.name);
}

missing :: (b: Binding) {
    print("FAIL  % has no archive for %. Run: jaic build.jai -interp -- libs %\n", b.name, HOST, b.name);
    array_add(*failed, tprint("% archive", b.name));
}

// Builds a program that imports every binding, then runs it from the repo root.
build_and_run_combined :: (label: string, source: string, exe: string, show_output := false) {
    for BINDINGS if archive_missing(it) { missing(it); return; }
    command: [..] string;
    array_add(*command, "jaic", source);
    for BINDINGS if has_archive(it) array_add(*command, "-import_dir", it.name);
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
        build_and_run_combined("integration test", "integration/all_bindings.jai", "integration/all_bindings.bin");
    }
    if wants(command, "demo") {
        print("\n== demo ==\n");
        build_and_run_combined("demo", "demo/demo.jai", "demo/demo.bin", show_output = true);
    }

    print("\n");
    if failed.count {
        print("% FAILED, % passed:\n", failed.count, passed);
        for failed print("  %\n", it);
        exit(1);
    }
    print("ALL % PASSED on %\n", passed, HOST);
}
