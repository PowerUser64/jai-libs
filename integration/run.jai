// The final test of the whole repository: each binding's tests and examples, then all of them in one program.
//   jaic integration/run.jai -interp                 everything
//   jaic integration/run.jai -interp -- sqlite faust just these bindings, without the combined program
// Run it after the archives are in place. Fetch or build the big ones first; each binding's README says how.
#import "Basic";
#import "File_Utilities";
#import "Process";
#import "String";

Binding :: struct {
    name: string;
    module: string;
    run: [] string;      // examples run with no arguments, needing no downloads
    compile: [] string;  // examples that only compile here, since they need a model or an input file
}

BINDINGS :: Binding.[
    .{"blake3", "blake3", .["hello"], .[]},
    .{"sqlite", "sqlite", .["hello", "notes"], .[]},
    .{"ffmpeg", "ffmpeg", .["hello", "generate"], .["decode_raw", "probe", "transcode"]},
    .{"sherpa-onnx", "sherpa-onnx", .["hello"], .["keywords", "speaker_id", "streaming", "transcribe_file", "tts", "vad"]},
    .{"llvm-faust", "llvm-faust", .["hello", "loop", "emit_object"], .[]},
    .{"faust", "faust", .["hello", "params", "sine_wav"], .[]},
];

failed: [..] string;

step :: (what: string, args: ..string, cwd := "") -> bool {
    result, out, err := run_command(..args, working_directory = cwd, capture_and_return_output = true);
    ok := result.type == .EXITED && result.exit_code == 0;
    print("%  %\n", ifx ok then "ok  " else "FAIL", what);
    if !ok {
        print("%\n%\n", out, err);
        array_add(*failed, what);
    }
    return ok;
}

archive_exists :: (b: Binding) -> bool {
    visit :: (info: *File_Visit_Info, found: *bool) {
        if ends_with(info.short_name, ".a") || ends_with(info.short_name, ".lib") found.* = true;
    }
    found := false;
    visit_files(tprint("%/%/lib/%", b.name, b.module, HOST), true, *found, visit);
    return found;
}

#if OS == .LINUX && CPU == .X64        HOST :: "linux-x64";
else #if OS == .LINUX && CPU == .ARM64 HOST :: "linux-arm64";
else #if OS == .MACOS && CPU == .ARM64 HOST :: "macos-arm64";
else #if OS == .MACOS && CPU == .X64   HOST :: "macos-x64";
else #if OS == .WINDOWS                HOST :: "windows-x64";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    args := get_command_line_arguments();
    only: [..] string;
    for args if it_index > 0 array_add(*only, it);

    import_flags: [..] string;
    all_present := true;
    for b: BINDINGS {
        array_add(*import_flags, "-import_dir", b.name);
        if only.count && !array_find(only, b.name) continue;
        print("\n== % ==\n", b.name);
        if !archive_exists(b) {
            print("FAIL  no archive for % in %/%/lib; see %/README.md\n", HOST, b.name, b.module, b.name);
            array_add(*failed, tprint("% archive", b.name));
            all_present = false;
            continue;
        }
        step(tprint("% tests", b.name), "jacket", "test", cwd = b.name);
        for name: b.run {
            exe := tprint("examples/%.bin", name);
            if step(tprint("% builds %", b.name, name), "jaic", tprint("examples/%.jai", name), "-import_dir", ".", "-exe", exe, cwd = b.name)
                step(tprint("% runs %", b.name, name), tprint("%/%/%", get_working_directory(), b.name, exe), cwd = b.name);
        }
        for name: b.compile
            step(tprint("% builds %", b.name, name), "jaic", tprint("examples/%.jai", name), "-import_dir", ".", "-exe", tprint("examples/%.bin", name), cwd = b.name);
    }

    if !only.count {
        print("\n== all bindings in one program ==\n");
        if all_present {
            command: [..] string;
            array_add(*command, "jaic", "integration/all_bindings.jai");
            array_add(*command, ..import_flags);
            array_add(*command, "-exe", "integration/all_bindings.bin");
            if step("combined program builds", ..command)
                step("combined program runs", tprint("%/integration/all_bindings.bin", get_working_directory()));
        } else {
            print("FAIL  skipped: an archive is missing\n");
            array_add(*failed, "combined program");
        }
    }

    print("\n");
    if failed.count {
        print("% FAILED: %\n", failed.count, failed);
        exit(1);
    }
    print("ALL PASSED on %\n", HOST);
}
