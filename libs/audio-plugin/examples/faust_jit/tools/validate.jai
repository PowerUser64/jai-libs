// Runs the validators on the Faust JIT example, as tools/run_pluginval.jai and tools/run_vst3_validator.jai do for
// the other examples: clap-validator on FaustJit.clap and on the test case whose program doesn't compile (less one
// test, below); pluginval at
// strictness 10 with its GUI tests (under xvfb-run on Linux) on the VST 2 and VST3 builds, and the Audio Unit on
// macOS (installed in ~/Library/Audio/Plug-Ins/Components first); and Steinberg's validator on FaustJit.vst3.
// Build the example and run its tests first (they make .build/cases/), and fetch or build the validators with
// libs/audio-plugin's tools, which put them in libs/audio-plugin/.build/. Then, from libs/audio-plugin:
//   jaic examples/faust_jit/tools/validate.jai -interp [-- clap | pluginval | vst3-validator]
// With no argument it runs all three. linux-arm64 has no pluginval release: CI builds one, as audio-plugin.yml does.
#load "../../../../../tools/build_common.jai";

main :: () {
    set_working_directory(tprint("%../../..", #filepath));      // libs/audio-plugin
    args := get_command_line_arguments();
    wanted :: (what: string) -> bool #expand {
        any := false;
        for args if it == "clap" || it == "pluginval" || it == "vst3-validator" any = true;
        if !any return true;
        for args if it == what return true;
        return false;
    }
    example := get_absolute_path("examples/faust_jit");
    if !file_exists(tprint("%/FaustJit.clap", example)) die("validate: build examples/faust_jit first");

    if wanted("clap") {
        #if OS == .WINDOWS cv := ".build/clap-validator/clap-validator.exe";
        else cv := ".build/clap-validator/clap-validator";
        if !file_exists(cv) die("validate: no %; run tools/fetch_validator.jai", cv);
        broken := tprint("%/.build/cases/broken/FaustJit.clap", example);
        if !file_exists(broken) die("validate: % isn't there; run the example's tests first", broken);
        run(cv, "validate", tprint("%/FaustJit.clap", example));
        // With no parameters, clap-validator 0.4.1's param-conversions divides by zero and stops ("attempt to divide by
        // zero. This is a bug in the validator": 4000usize.div_ceil(param_info.len()) in tests/plugin_instance/
        // params.rs; later versions skip the test for a plugin with no parameters). So it's left out for this case.
        run(cv, "validate", broken, "-x", "param-conversions");
    }
    if wanted("pluginval") {
        program, ok := read_entire_file(".build/pluginval/path.txt");
        if !ok die("validate: no pluginval; run tools/fetch_pluginval.jai first");
        #if OS == .WINDOWS      vst2 := "FaustJit.dll";
        else #if OS == .MACOS   vst2 := "FaustJit.vst";
        else                    vst2 := "FaustJit.so";
        plugins: [..] string;
        array_add(*plugins, "FaustJit.vst3");
        if host_platform() != "linux-arm64" array_add(*plugins, vst2);   // the source-built pluginval there has no VST 2
        #if OS == .MACOS array_add(*plugins, "FaustJit.component");
        for plugins run(program, "--strictness-level", "10", "--timeout-ms", "120000", "--verbose", "--validate-in-process", "--validate", tprint("%/%", example, it));
    }
    if wanted("vst3-validator") {
        #if OS == .WINDOWS validator := ".build/vst3-validator/validator.exe";
        else               validator := ".build/vst3-validator/validator";
        if !file_exists(validator) die("validate: no %; run tools/build_vst3_validator.jai", validator);
        result, out, err := run_command(validator, tprint("%/FaustJit.vst3", example), capture_and_return_output = true);
        print("%%", out, err);
        // It prints its own verdict; check that too, so a crash that exits 0 can't pass.
        if result.type != .EXITED || result.exit_code != 0 || !contains(out, " 0 tests failed") die("validate: Steinberg's validator failed on FaustJit.vst3");
    }
    print("validate: passed\n");
}
