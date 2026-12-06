// Runs Steinberg's VST3 validator (built by tools/build_vst3_validator.jai) on the VST3 bundles of the example plugins
// and the probe: its normal suite on all, and its extensive one (-e) on the gain example. Build them first. For CI
// and maintainers:
//   jaic tools/run_vst3_validator.jai -interp
// pluginval runs on them through tools/run_pluginval.jai -- vst3.
#import "Basic";
#import "File_Utilities";
#import "Process";
#import "String";

failures: [..] string;

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS == .WINDOWS validator := ".build/vst3-validator/validator.exe";
    else               validator := ".build/vst3-validator/validator";
    for string.[validator, "examples/gain/Gain.vst3", "tests/probe/Probe.vst3", "examples/faust_lowpass/Lowpass.vst3", "examples/faust_reverb/Reverb.vst3", "examples/synth/Synth.vst3"] {
        if !file_exists(it) { print("run_vst3_validator: % isn't there; see the top of this file\n", it); exit(1); }
    }
    step("validator, Gain.vst3", validator, "examples/gain/Gain.vst3");
    step("validator -e, Gain.vst3", validator, "-e", "examples/gain/Gain.vst3");
    step("validator, Probe.vst3", validator, "tests/probe/Probe.vst3");
    step("validator, Lowpass.vst3", validator, "examples/faust_lowpass/Lowpass.vst3");
    step("validator, Reverb.vst3", validator, "examples/faust_reverb/Reverb.vst3");
    step("validator, Synth.vst3", validator, "examples/synth/Synth.vst3");
    print("\n");
    if failures.count {
        print("run_vst3_validator: % failed:\n", failures.count);
        for failures print("  %\n", it);
        exit(1);
    }
    print("run_vst3_validator: all passed\n");
}

step :: (what: string, args: ..string) {
    print("\n==== % ====\n$ %\n", what, join(..args, " ",, temp));
    result, out, err, _ := run_command(..args, capture_and_return_output = true);
    print("%", out);
    if err print("%", err);
    ok := result.type == .EXITED && result.exit_code == 0;
    // It prints its own verdict; check that too, so a crash that exits 0 can't pass.
    if ok && !contains(out, " 0 tests failed") ok = false;
    print("==== %: % ====\n", what, ifx ok then "passed" else "FAILED");
    if !ok array_add(*failures, what);
}
