// Runs pluginval (fetched by tools/fetch_pluginval.jai) on the VST 2 builds of the gain example and the probe, or with
// `-- vst3` on their VST3 bundles, at strictness 10 with the GUI tests skipped (the plugins have no GUI). Build them
// first. For CI and maintainers:
//   jaic tools/run_pluginval.jai -interp [-- vst3]
// For the probe's VST3 bundle, "Parameter thread safety" and "Fuzz parameters" are left out
// (tests/probe/pluginval_disabled.txt): they set every parameter at random while processing, and the probe's hidden
// Allocate parameter makes process allocate, which stops the plugin by design (tests/vst3.jai checks that it does).
#load "../../../tools/build_common.jai";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    program, ok := read_entire_file(".build/pluginval/path.txt");
    if !ok die("run_pluginval: no pluginval; run tools/fetch_pluginval.jai first");
    vst3 := false;
    for get_command_line_arguments() if it == "vst3" vst3 = true;
    #if OS == .WINDOWS      suffix := ".dll";
    else #if OS == .MACOS   suffix := ".vst";
    else                    suffix := ".so";
    if vst3 suffix = ".vst3";
    for string.["examples/gain/Gain", "tests/probe/Probe"] {
        plugin := get_absolute_path(tprint("%1%2", it, suffix));
        if !plugin die("run_pluginval: % isn't built", it);
        if vst3 && it == "tests/probe/Probe" {
            disabled := get_absolute_path("tests/probe/pluginval_disabled.txt");
            run(program, "--strictness-level", "10", "--skip-gui-tests", "--validate-in-process", "--disabled-tests", disabled, "--validate", plugin);
        } else {
            run(program, "--strictness-level", "10", "--skip-gui-tests", "--validate-in-process", "--validate", plugin);
        }
    }
    print("run_pluginval: both plugins passed\n");
}
