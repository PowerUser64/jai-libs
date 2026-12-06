// Maintainers only. Faust ahead of time: compiles a Faust .dsp file, once, into a small archive per platform that a
// plugin links, so the plugin has no Faust compiler, LLVM or JIT in it and building it needs only Jacket and a linker.
// From libs/audio-plugin, with the .dsp's path absolute or relative to libs/audio-plugin:
//   jaic tools/faust_aot.jai -interp -- examples/faust_reverb/reverb.dsp [name]
// `name` (default: the file's name without .dsp) names the procedures (computereverb, ...) and the archives. Writes,
// in a faust/ folder beside the .dsp:
//   <name>.ll                                  the DSP as LLVM IR, from libfaust's LLVM backend
//   dsp.jai                                    Jai declarations for its procedures, its state's size and its controls
//   lib/<platform>/lib<name>_faust.a           its code for linux-x64, linux-arm64, macos-arm64 and macos-x64
//   lib/windows-x64/<name>_faust.lib           and windows-x64, all made on this one machine
// Two programs do it, tools/faust_aot/faust_to_ir.jai and ir_to_objects.jai, because libfaust's archive holds its own
// copy of LLVM, which would clash with llvm-faust's in one program; this builds and runs both. Needs bindings/faust's
// and bindings/llvm-faust's archives (see their READMEs), and Zig, for `zig ar`. The output is reproducible: the same
// .dsp, Faust and LLVM give the same bytes.
#load "../../../tools/build_common.jai";

main :: () {
    args := get_command_line_arguments();
    dsp := "";
    name := "";
    for args {
        if it_index == 0 || it == "--" continue;
        if !dsp dsp = it;
        else if !name name = it;
        else die("faust_aot: too many arguments; usage: jaic tools/faust_aot.jai -interp -- <path/to/effect.dsp> [name]");
    }
    if !dsp || !ends_with(dsp, ".dsp") die("usage: jaic tools/faust_aot.jai -interp -- <path/to/effect.dsp> [name]");
    // -interp starts in this file's folder, so a relative path is taken from libs/audio-plugin, as the usage shows.
    set_working_directory(tprint("%..", #filepath));
    dsp_path := get_absolute_path(dsp);
    if !dsp_path die("faust_aot: there's no %", dsp);
    slash := find_index_from_right(dsp_path, #char "/");
    dir := slice(dsp_path, 0, slash + 1);
    if !name name = slice(dsp_path, slash + 1, dsp_path.count - slash - 1 - ".dsp".count);
    for 0..name.count - 1 {
        c := name[it];
        if !(is_alnum(c) || c == #char "_") die("faust_aot: the name \"%\" must be letters, digits and _, to name C symbols", name);
    }

    bindings := get_absolute_path("../../bindings");
    for string.["faust", "llvm-faust"] {
        if !file_exists(tprint("%/%/lib/%", bindings, it, host_platform()))
            die("faust_aot: no bindings/%/lib/%; get or build its archive first (see bindings/%/README.md)", it, host_platform(), it);
    }
    make_directory_if_it_does_not_exist(".build/faust_aot", recursive = true);
    out := get_absolute_path(".build/faust_aot");
    #if OS == .WINDOWS exe := ".exe"; else exe := "";
    to_ir := tprint("%/faust_to_ir%", out, exe);
    to_objects := tprint("%/ir_to_objects%", out, exe);
    run("jaic", "tools/faust_aot/faust_to_ir.jai", "-import_dir", bindings, "-exe", to_ir);
    run("jaic", "tools/faust_aot/ir_to_objects.jai", "-import_dir", bindings, "-exe", to_objects);
    run(to_ir, dsp_path, name);
    run(to_objects, tprint("%faust", dir), name);
    print("faust_aot: done; commit %faust/ and record the licenses of the libraries listed above\n", dir);
}
