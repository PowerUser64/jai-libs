// Runs the two VST3 validators on the gain example and the probe, as CI does, after:
//   jaic tools/fetch_pluginval.jai -interp       (or a pluginval built from source, on linux-arm64)
//   jaic tools/build_vst3_validator.jai -interp
//   jaic examples/gain/build.jai -import_dir ..  and  jaic tests/probe/build.jai -import_dir ..
// then:
//   jaic tools/validate_vst3.jai -interp
//
// pluginval runs at strictness 10, its highest: every test it has, at several sample rates and block sizes, with
// parameters fuzzed from other threads while processing. For the probe, "Parameter thread safety" and "Fuzz
// parameters" are left out (tests/probe/pluginval_disabled.txt): they set every parameter at random while processing,
// and the probe's hidden Allocate parameter exists to make process allocate, which stops the plugin on purpose.
// Steinberg's validator runs its normal suite on both and its extensive one (-e) on the gain example.
#import "Basic";
#import "File_Utilities";
#import "Process";
#import "String";

failures: [..] string;

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS == .WINDOWS {
        pluginval := ".build/pluginval/pluginval.exe";
        validator := ".build/vst3-validator/validator.exe";
    } else #if OS == .MACOS {
        pluginval := ".build/pluginval/pluginval.app/Contents/MacOS/pluginval";
        validator := ".build/vst3-validator/validator";
    } else {
        pluginval := ".build/pluginval/pluginval";
        validator := ".build/vst3-validator/validator";
    }
    for string.[pluginval, validator, "examples/gain/Gain.vst3", "tests/probe/Probe.vst3"] {
        if !file_exists(it) { print("validate_vst3: % isn't there; see the top of this file\n", it); exit(1); }
    }
    // pluginval reads relative paths from somewhere else than the working directory: give it whole ones.
    here := get_working_directory();
    full :: (here: string, path: string) -> string { return tprint("%/%", here, path); }
    step("pluginval, Gain.vst3", pluginval, "--strictness-level", "10", "--validate-in-process", "--validate", full(here, "examples/gain/Gain.vst3"));
    step("pluginval, Probe.vst3", pluginval, "--strictness-level", "10", "--validate-in-process", "--disabled-tests", full(here, "tests/probe/pluginval_disabled.txt"), "--validate", full(here, "tests/probe/Probe.vst3"));
    step("validator, Gain.vst3", validator, "examples/gain/Gain.vst3");
    step("validator -e, Gain.vst3", validator, "-e", "examples/gain/Gain.vst3");
    step("validator, Probe.vst3", validator, "tests/probe/Probe.vst3");
    print("\n");
    if failures.count {
        print("validate_vst3: % failed:\n", failures.count);
        for failures print("  %\n", it);
        exit(1);
    }
    print("validate_vst3: all passed\n");
}

step :: (what: string, args: ..string) {
    print("\n==== % ====\n$ %\n", what, join(..args, " ",, temp));
    result, out, err, _ := run_command(..args, capture_and_return_output = true);
    print("%", out);
    if err print("%", err);
    ok := result.type == .EXITED && result.exit_code == 0;
    // Each prints its own verdict; check that too, so a crash that exits 0 can't pass.
    if ok && contains(args[0], "pluginval") && !contains(out, "SUCCESS") ok = false;
    if ok && contains(args[0], "validator") && !contains(out, " 0 tests failed") ok = false;
    print("==== %: % ====\n", what, ifx ok then "passed" else "FAILED");
    if !ok array_add(*failures, what);
}
