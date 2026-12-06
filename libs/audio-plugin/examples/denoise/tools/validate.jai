// Runs the validators on the denoise example, as tools/run_pluginval.jai and tools/run_vst3_validator.jai do for the
// other examples: clap-validator on Denoise.clap; pluginval at strictness 10 (with its GUI tests, under xvfb-run on
// Linux; without them on macos-x64, as PLUGINVAL_SKIP_GUI there says) on the VST 2 and VST3 builds, and the Audio Unit
// on macOS (installed in ~/Library/Audio/Plug-Ins/Components first); and Steinberg's validator on Denoise.vst3.
// Build the example first, and fetch or build the validators with libs/audio-plugin's tools, which put them in
// libs/audio-plugin/.build/. Then, from libs/audio-plugin:
//   jaic examples/denoise/tools/validate.jai -interp [-- clap | pluginval | vst3-validator]
// With no argument it runs all three. linux-arm64 has no pluginval release: CI builds one, as audio-plugin.yml does.
#load "../../../../../tools/build_common.jai";
#import "Extensions/Environment";

main :: () {
    set_working_directory(tprint("%../../..", #filepath)); // libs/audio-plugin
    args := get_command_line_arguments();
    wanted :: (what: string) -> bool #expand {
        any := false;
        for args if it == "clap" || it == "pluginval" || it == "vst3-validator" any = true;
        if !any return true;
        for args if it == what return true;
        return false;
    }
    example := get_absolute_path("examples/denoise");
    if !file_exists(tprint("%/Denoise.clap", example)) die("validate: build examples/denoise first");

    if wanted("clap") {
        #if OS == .WINDOWS cv := ".build/clap-validator/clap-validator.exe";
        else cv := ".build/clap-validator/clap-validator";
        if !file_exists(cv) die("validate: no %; run tools/fetch_validator.jai", cv);
        run(cv, "validate", tprint("%/Denoise.clap", example));
    }
    if wanted("pluginval") {
        program, ok := read_entire_file(".build/pluginval/path.txt");
        if !ok die("validate: no pluginval; run tools/fetch_pluginval.jai first");
        #if OS == .WINDOWS vst2 := "Denoise.dll";
        else #if OS == .MACOS vst2 := "Denoise.vst";
        else vst2 := "Denoise.so";
        plugins: [..] string;
        array_add(*plugins, "Denoise.vst3");
        if host_platform() != "linux-arm64" array_add(*plugins, vst2); // the source-built pluginval there has no VST 2
        #if OS == .MACOS array_add(*plugins, "Denoise.component");
        skip_gui := environment_variable("PLUGINVAL_SKIP_GUI") == "1";
        for plugins {
            command: [..] string;
            array_add(*command, program, "--strictness-level", "10", "--timeout-ms", "120000", "--verbose", "--validate-in-process");
            if skip_gui array_add(*command, "--skip-gui-tests");
            array_add(*command, "--validate", tprint("%/%", example, it));
            run(..command);
        }
    }
    if wanted("vst3-validator") {
        #if OS == .WINDOWS validator := ".build/vst3-validator/validator.exe";
        else validator := ".build/vst3-validator/validator";
        if !file_exists(validator) die("validate: no %; run tools/build_vst3_validator.jai", validator);
        result, out, err := run_command(validator, tprint("%/Denoise.vst3", example), capture_and_return_output = true);
        print("%%", out, err);
        // It prints its own verdict; check that too, so a crash that exits 0 can't pass.
        if result.type != .EXITED || result.exit_code != 0 || !contains(out, " 0 tests failed") die("validate: Steinberg's validator failed on Denoise.vst3");
    }
    print("validate: passed\n");
}
