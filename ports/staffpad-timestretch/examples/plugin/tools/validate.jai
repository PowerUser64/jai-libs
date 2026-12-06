// SPDX-License-Identifier: GPL-2.0-or-later
// Runs the validators on the built pitch-shift plugin: clap-validator on PitchShift.clap; pluginval at strictness 10,
// with its editor tests, on the VST 2 build, PitchShift.vst3 and on macOS PitchShift.component; and Steinberg's
// validator, its normal and extensive suites, on PitchShift.vst3. It uses the validators libs/audio-plugin's tools
// fetch or build into libs/audio-plugin/.build (fetch_validator.jai, fetch_pluginval.jai, build_vst3_validator.jai);
// on Linux run it under xvfb-run, since pluginval opens the editor. For CI and maintainers, from this folder:
//   jaic tools/validate.jai -interp [-- clap | pluginval | vst3]
// The validators only run beside the plugin: nothing of them is linked into it.
#load "../../../../../tools/build_common.jai";

main :: () {
    here := tprint("%..", #filepath);
    set_working_directory(here);
    tools := get_absolute_path("../../../../libs/audio-plugin");
    which := "all";
    args := get_command_line_arguments();
    if args.count > 1 which = args[args.count - 1];
    if !contains("all clap pluginval vst3", which) die("validate: say clap, pluginval or vst3, or nothing for all");

    #if OS == .WINDOWS { vst2 := "PitchShift.dll"; exe := ".exe"; }
    else #if OS == .MACOS { vst2 := "PitchShift.vst"; exe := ""; }
    else { vst2 := "PitchShift.so"; exe := ""; }
    for string.["PitchShift.clap", vst2, "PitchShift.vst3"] if !file_exists(it) die("validate: % isn't built; run jaic build.jai -import_dir ../../../../libs", it);

    if which == "all" || which == "clap" {
        validator := tprint("%/.build/clap-validator/clap-validator%", tools, exe);
        if !file_exists(validator) die("validate: no %", validator);
        run(validator, "validate", get_absolute_path("PitchShift.clap"));
    }
    if which == "all" || which == "pluginval" {
        path, ok := read_entire_file(tprint("%/.build/pluginval/path.txt", tools));
        if !ok die("validate: no pluginval; run libs/audio-plugin/tools/fetch_pluginval.jai");
        program := tprint("%/%", tools, path);
        plugins: [..] string;
        // linux-arm64 has only a pluginval built from source, which hosts VST3 alone.
        if host_platform() != "linux-arm64" array_add(*plugins, vst2);
        array_add(*plugins, "PitchShift.vst3");
        #if OS == .MACOS array_add(*plugins, "PitchShift.component");
        for plugins run(program, "--strictness-level", "10", "--timeout-ms", "120000", "--verbose", "--validate-in-process", "--validate", get_absolute_path(it));
    }
    if which == "all" || which == "vst3" {
        validator := tprint("%/.build/vst3-validator/validator%", tools, exe);
        if !file_exists(validator) die("validate: no %", validator);
        for string.["", "-e"] {
            command: [..] string;
            array_add(*command, validator);
            if it array_add(*command, it);
            array_add(*command, "PitchShift.vst3");
            result, out, err := run_command(..command, capture_and_return_output = true);
            print("%%", out, err);
            // It prints its own verdict; check that too, so a crash that exits 0 can't pass.
            if result.type != .EXITED || result.exit_code != 0 || !contains(out, " 0 tests failed") die("validate: Steinberg's validator % failed", it);
        }
    }
    print("validate: % passed\n", which);
}
