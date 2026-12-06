// Maintainers only. Compiles faust/lowpass.ll, which tools/faust_to_ir.jai wrote, to an object for each platform with
// LLVM, and archives each with `zig ar` as faust/lib/<platform>/liblowpass_faust.a (lowpass_faust.lib on Windows).
// One machine makes all five, since LLVM cross-compiles. Needs bindings/llvm-faust's archive, and Zig for `ar`:
//   jaic tools/ir_to_objects.jai -import_dir ../../../../bindings -exe tools/ir_to_objects.bin && tools/ir_to_objects.bin
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "llvm-faust";

NAME :: "lowpass";

Target :: struct { platform: string; triple: string; ar_format: string; archive: string; object: string; }

TARGETS :: Target.[
    .{"linux-x64",   "x86_64-unknown-linux-gnu",   "gnu",    "liblowpass_faust.a", "lowpass.o"},
    .{"linux-arm64", "aarch64-unknown-linux-gnu",  "gnu",    "liblowpass_faust.a", "lowpass.o"},
    .{"macos-arm64", "arm64-apple-macosx11.0.0",   "darwin", "liblowpass_faust.a", "lowpass.o"},
    .{"macos-x64",   "x86_64-apple-macosx10.13.0", "darwin", "liblowpass_faust.a", "lowpass.o"},
    .{"windows-x64", "x86_64-pc-windows-msvc",     "coff",   "lowpass_faust.lib",  "lowpass.obj"},
];

main :: () {
    set_working_directory(tprint("%../faust", #filepath));
    ir, ok := read_entire_file(tprint("%.ll", NAME));
    if !ok { print("ir_to_objects: no faust/%.ll; run tools/faust_to_ir.jai first\n", NAME); exit(1); }
    llvm_init_all_targets();
    ctx := llvm_context_create();
    defer close(*ctx);
    for TARGETS {
        m, error := parse_ir(ctx, ir);
        if error { print("ir_to_objects: %\n", error); exit(1); }
        defer close(*m);
        tm, tm_error := llvm_target_machine_create(it.triple, opt = .AGGRESSIVE);
        if tm_error { print("ir_to_objects: no target machine for %: %\n", it.triple, tm_error); exit(1); }
        defer close(*tm);
        configure_module(m, tm);
        dir := tprint("lib/%", it.platform);
        make_directory_if_it_does_not_exist(dir, recursive = true);
        object := tprint("%/%", dir, it.object);
        write_error := emit_object_file(tm, m, object);
        if write_error { print("ir_to_objects: %\n", write_error); exit(1); }
        archive := tprint("%/%", dir, it.archive);
        if file_exists(archive) file_delete(archive);
        result := run_command("zig", "ar", tprint("--format=%", it.ar_format), "rcs", archive, object);
        if result.exit_code != 0 { print("ir_to_objects: zig ar failed for %\n", it.platform); exit(1); }
        file_delete(object);
        print("ir_to_objects: wrote faust/%\n", archive);
    }
}
