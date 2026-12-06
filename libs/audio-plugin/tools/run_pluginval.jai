// Runs pluginval (fetched by tools/fetch_pluginval.jai) on the VST 2 builds of the example plugins and the probe, and on
// macOS on their Audio Units too, or with `-- vst3` on their VST3 bundles instead, at strictness 10 with its GUI tests,
// which open each plugin's editor (on Linux, run this under xvfb-run). Build them first; pluginval finds an Audio Unit through the system, so install
// the .components in ~/Library/Audio/Plug-Ins/Components as well. Its "Editor Automation" test takes 36 to 54 s on macOS
// runners, past pluginval's default 30 s timeout, hence --timeout-ms. With PLUGINVAL_SKIP_GUI=1 in the environment it
// skips the GUI tests: CI sets that on macos-x64 only, to save the slowest runner's minutes, since macos-arm64 runs
// them on the same Cocoa code and the test host still opens and drags each editor there. For CI and maintainers:
//   jaic tools/run_pluginval.jai -interp [-- vst3]
#load "../../../tools/build_common.jai";
#import "Extensions/Environment";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    skip_gui := environment_variable("PLUGINVAL_SKIP_GUI") == "1";
    if skip_gui print("run_pluginval: GUI tests skipped (PLUGINVAL_SKIP_GUI=1)\n");
    validate :: (program: string, plugin: string, skip_gui: bool) {
        if skip_gui run(program, "--strictness-level", "10", "--skip-gui-tests", "--timeout-ms", "120000", "--verbose", "--validate-in-process", "--validate", plugin);
        else        run(program, "--strictness-level", "10", "--timeout-ms", "120000", "--verbose", "--validate-in-process", "--validate", plugin);
    }
    program, ok := read_entire_file(".build/pluginval/path.txt");
    if !ok die("run_pluginval: no pluginval; run tools/fetch_pluginval.jai first");
    for get_command_line_arguments() if it == "vst3" {
        for string.["examples/gain/Gain", "examples/faust_lowpass/Lowpass", "examples/faust_reverb/Reverb", "examples/synth/Synth", "tests/probe/Probe"] {
            plugin := get_absolute_path(tprint("%.vst3", it));
            if !plugin die("run_pluginval: %.vst3 isn't built", it);
            validate(program, plugin, skip_gui);
        }
        print("run_pluginval: both VST3 plugins passed\n");
        return;
    }
    #if OS == .WINDOWS      suffix := ".dll";
    else #if OS == .MACOS   suffix := ".vst";
    else                    suffix := ".so";
    for string.["examples/gain/Gain", "examples/faust_lowpass/Lowpass", "examples/faust_reverb/Reverb", "examples/synth/Synth", "tests/probe/Probe"] {
        plugin := get_absolute_path(tprint("%1%2", it, suffix));
        if !plugin die("run_pluginval: % isn't built", it);
        validate(program, plugin, skip_gui);
    }
    #if OS == .MACOS {
        for string.["examples/gain/Gain", "examples/faust_lowpass/Lowpass", "examples/faust_reverb/Reverb", "examples/synth/Synth", "tests/probe/Probe"] {
            plugin := get_absolute_path(tprint("%.component", it));
            if !plugin die("run_pluginval: %.component isn't built", it);
            validate(program, plugin, skip_gui);
        }
    }
    print("run_pluginval: all the plugins passed\n");
}
