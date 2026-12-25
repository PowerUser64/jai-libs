// Maintainers only. Faust ahead of time: compiles a Faust .dsp file, once, into a small archive per platform that a
// plugin links, so the plugin has no Faust compiler, LLVM or JIT in it and building it needs only Jacket and a linker.
// From libs/audio-plugin, with the .dsp's path absolute or relative to libs/audio-plugin:
//   jaic tools/faust_aot.jai - examples/faust_reverb/reverb.dsp [name]
// `name` (default: the file's name without .dsp) names the procedures (computereverb, ...) and the archives. Writes,
// in a faust/ folder beside the .dsp:
//   <name>.ll                                  the DSP as LLVM IR, from libfaust's LLVM backend
//   dsp.jai                                    Jai declarations for its procedures, its state's size and its controls
//   lib/<platform>/lib<name>_faust.a           its code for linux-x64, linux-arm64, macos-arm64 and macos-x64
//   lib/windows-x64/<name>_faust.lib           and windows-x64, all made on this one machine
// Two programs do it, tools/faust_aot/faust_to_ir.jai and ir_to_objects.jai, because libfaust's archive holds its own
// copy of LLVM, which would clash with llvm-faust's in one program. This compiles both while it is itself compiled,
// each in a workspace of this compiler (no other compiler is started), into .build/faust_aot/, and runs them. Needs
// bindings/faust's and bindings/llvm-faust's archives (see their READMEs), and Zig, for `zig ar`. The output is
// reproducible: the same .dsp, Faust and LLVM give the same bytes.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";

#run,stallable faust_aot();

faust_aot :: () {
    set_build_options_dc(.{do_output = false});
    USAGE :: "usage, from libs/audio-plugin: jaic tools/faust_aot.jai - <path/to/effect.dsp> [name]";
    args := get_build_options().compile_time_command_line;
    if args.count < 1 || args.count > 2 || !ends_with(args[0], ".dsp") { stop(USAGE); return; }
    // A relative path is taken from libs/audio-plugin, as the usage shows.
    here := get_absolute_path(tprint("%..", #filepath));
    set_working_directory(here);
    dsp_path := get_absolute_path(args[0]);
    if !dsp_path || !file_exists(dsp_path) { stop(tprint("faust_aot: there's no %", args[0])); return; }
    slash := find_index_from_right(dsp_path, #char "/");
    dir := slice(dsp_path, 0, slash + 1);
    name := ifx args.count == 2 then args[1] else slice(dsp_path, slash + 1, dsp_path.count - slash - 1 - ".dsp".count);
    for 0..name.count - 1 {
        c := name[it];
        if !(is_alnum(c) || c == #char "_") { stop(tprint("faust_aot: the name \"%\" must be letters, digits and _, to name C symbols", name)); return; }
    }

    bindings := get_absolute_path("../../bindings");
    for string.["faust", "llvm-faust"] {
        if !file_exists(tprint("%/%/lib/%", bindings, it, HOST)) {
            stop(tprint("faust_aot: no bindings/%/lib/%; get or build its archive first (see bindings/%/README.md)", it, HOST, it));
            return;
        }
    }
    out := tprint("%/.build/faust_aot", here);
    make_directory_if_it_does_not_exist(out, recursive = true);
    to_ir, to_ir_ok := compile_program(tprint("%/tools/faust_aot/faust_to_ir.jai", here), "faust_to_ir", out, bindings);
    if !to_ir_ok { stop("faust_aot: tools/faust_aot/faust_to_ir.jai doesn't compile: see the compiler's messages above"); return; }
    to_objects, to_objects_ok := compile_program(tprint("%/tools/faust_aot/ir_to_objects.jai", here), "ir_to_objects", out, bindings);
    if !to_objects_ok { stop("faust_aot: tools/faust_aot/ir_to_objects.jai doesn't compile: see the compiler's messages above"); return; }
    // run_command from #run: on Jacket it copies the compiler with fork(), which can hang, rarely, before the program starts (build_new/start.jai). If it
    // does, stop it and run this again.
    if !run(to_ir, dsp_path, name) return;
    if !run(to_objects, tprint("%faust", dir), name) return;
    print("faust_aot: done; commit %faust/ and record the licenses of the libraries listed above\n", dir);
}

#scope_file

#if OS == .LINUX && CPU == .X64        HOST :: "linux-x64";
else #if OS == .LINUX && CPU == .ARM64 HOST :: "linux-arm64";
else #if OS == .MACOS && CPU == .ARM64 HOST :: "macos-arm64";
else #if OS == .MACOS && CPU == .X64   HOST :: "macos-x64";
else #if OS == .WINDOWS && CPU == .X64 HOST :: "windows-x64";

stop :: (message: string) { compiler_report(message); }

// Compiles one program in a workspace of its own, into `out`, with `bindings` first on its import path: in Build_Options, where a module's #run sees it too. Returns the executable.
compile_program :: (source: string, name: string, out: string, bindings: string) -> executable: string, ok: bool {
    w := compiler_create_workspace(name);
    options := get_build_options(w);
    options.output_type = .EXECUTABLE;
    options.output_executable_name = name;   // .exe is added on Windows
    options.output_path = out;
    options.intermediate_path = tprint("%/%-objects", out, name);
    options.compile_time_command_line = .[];
    paths: [..] string;
    array_add(*paths, bindings);
    array_add(*paths, ..options.import_path);
    options.import_path = paths;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(source, w);
    ok := false;
    while true {
        message := compiler_wait_for_message();
        if !message || message.workspace != w continue;
        if message.kind == .COMPLETE { ok = (cast(*Message_Complete) message).error_code == .NONE; break; }
    }
    compiler_end_intercept(w);
    #if OS == .WINDOWS executable := tprint("%/%.exe", out, name); else executable := tprint("%/%", out, name);
    return executable, ok && file_exists(executable);
}

// Runs a program, echoing it and what it printed. False, with the compiler told, if it failed.
run :: (args: ..string) -> bool {
    print("$");
    for args print(" %", it);
    print("\n");
    result, output, error := run_command(..args, capture_and_return_output = true);
    if output.count print("%", output);
    if error.count print("%", error);
    if result.type == .EXITED && result.exit_code == 0 return true;
    stop(tprint("faust_aot: % failed (%)", args[0], result));
    return false;
}
