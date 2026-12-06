// Maintainers only; run through tools/faust_aot.jai, which builds this. The second of Faust ahead of time's two
// steps: compiles faust/<name>.ll, which faust_to_ir.jai wrote beside the .dsp, to an object for each platform with
// LLVM, and archives each with `zig ar` as faust/lib/<platform>/lib<name>_faust.a (<name>_faust.lib on Windows). One
// machine makes all five, since LLVM cross-compiles. Needs bindings/llvm-faust's archive, and Zig for `ar`.
//   ir_to_objects <path/to/faust folder> <name>
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "llvm-faust";

Target :: struct { platform: string; triple: string; ar_format: string; archive: string; object: string; }

main :: () {
    args := get_command_line_arguments();
    if args.count != 3 { print("usage: ir_to_objects <path/to/faust folder> <name>\n"); exit(1); }
    dir, name := args[1], args[2];
    set_working_directory(dir);
    targets := Target.[
        .{"linux-x64",   "x86_64-unknown-linux-gnu",   "gnu",    tprint("lib%_faust.a", name), tprint("%.o", name)},
        .{"linux-arm64", "aarch64-unknown-linux-gnu",  "gnu",    tprint("lib%_faust.a", name), tprint("%.o", name)},
        .{"macos-arm64", "arm64-apple-macosx11.0.0",   "darwin", tprint("lib%_faust.a", name), tprint("%.o", name)},
        .{"macos-x64",   "x86_64-apple-macosx10.13.0", "darwin", tprint("lib%_faust.a", name), tprint("%.o", name)},
        .{"windows-x64", "x86_64-pc-windows-msvc",     "coff",   tprint("%_faust.lib", name),  tprint("%.obj", name)},
    ];
    ir, ok := read_entire_file(tprint("%.ll", name));
    if !ok { print("ir_to_objects: no %/%.ll; run faust_to_ir first\n", dir, name); exit(1); }
    llvm_init_all_targets();
    ctx := llvm_context_create();
    defer close(*ctx);
    for targets {
        m, error := parse_ir(ctx, ir);
        if error { print("ir_to_objects: %\n", error); exit(1); }
        defer close(*m);
        tm, tm_error := llvm_target_machine_create(it.triple, opt = .AGGRESSIVE);
        if tm_error { print("ir_to_objects: no target machine for %: %\n", it.triple, tm_error); exit(1); }
        defer close(*tm);
        configure_module(m, tm);
        lib_dir := tprint("lib/%", it.platform);
        make_directory_if_it_does_not_exist(lib_dir, recursive = true);
        object := tprint("%/%", lib_dir, it.object);
        write_error := emit_object_file(tm, m, object);
        if write_error { print("ir_to_objects: %\n", write_error); exit(1); }
        archive := tprint("%/%", lib_dir, it.archive);
        if file_exists(archive) file_delete(archive);
        result := run_command("zig", "ar", tprint("--format=%", it.ar_format), "rcs", archive, object);
        if result.exit_code != 0 { print("ir_to_objects: zig ar failed for %\n", it.platform); exit(1); }
        file_delete(object);
        size := file_size_of(archive);
        print("ir_to_objects: wrote %/% (% bytes)\n", dir, archive, size);
    }
}

file_size_of :: (path: string) -> s64 {
    data, ok := read_entire_file(path);
    return ifx ok then data.count else -1;
}
