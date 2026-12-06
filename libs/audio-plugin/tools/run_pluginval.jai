// Runs pluginval (fetched by tools/fetch_pluginval.jai) on the VST 2 builds of the gain example and the probe, and on
// macOS on their Audio Units too, at strictness 10 with the GUI tests skipped (the plugins have no GUI). Build them
// first; pluginval finds an Audio Unit through the system, so install the .components in
// ~/Library/Audio/Plug-Ins/Components as well. For CI and maintainers:
//   jaic tools/run_pluginval.jai -interp
#load "../../../tools/build_common.jai";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    program, ok := read_entire_file(".build/pluginval/path.txt");
    if !ok die("run_pluginval: no pluginval; run tools/fetch_pluginval.jai first");
    #if OS == .WINDOWS      suffix := ".dll";
    else #if OS == .MACOS   suffix := ".vst";
    else                    suffix := ".so";
    for string.["examples/gain/Gain", "tests/probe/Probe"] {
        plugin := get_absolute_path(tprint("%1%2", it, suffix));
        if !plugin die("run_pluginval: % isn't built", it);
        run(program, "--strictness-level", "10", "--skip-gui-tests", "--validate-in-process", "--validate", plugin);
    }
    #if OS == .MACOS {
        for string.["examples/gain/Gain", "tests/probe/Probe"] {
            plugin := get_absolute_path(tprint("%.component", it));
            if !plugin die("run_pluginval: %.component isn't built", it);
            run(program, "--strictness-level", "10", "--skip-gui-tests", "--validate-in-process", "--validate", plugin);
        }
    }
    print("run_pluginval: all the plugins passed\n");
}
