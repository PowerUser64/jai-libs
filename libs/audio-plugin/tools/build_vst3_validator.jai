// Builds Steinberg's VST3 validator from vst3sdk at tag v3.8.1_build_84 (commit 3cdf9ca5d1f5b1b21e0a86832aa4abe55607bd96,
// the SDK of bindings/vst3's header), into .build/vst3-validator/validator(.exe). For CI and maintainers; needs git,
// CMake and a C++ compiler, which plugins never do:
//   jaic tools/build_vst3_validator.jai -interp
// vst3sdk is MIT-licensed (its LICENSE.txt at that tag). The validator only runs beside the plugins.
#load "../../../tools/build_common.jai";

TAG :: "v3.8.1_build_84";
COMMIT :: "3cdf9ca5d1f5b1b21e0a86832aa4abe55607bd96";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS == .WINDOWS exe := "validator.exe"; else exe := "validator";
    output := tprint(".build/vst3-validator/%", exe);
    if file_exists(output) && !wants_force() { print("build_vst3_validator: % is there already\n", output); return; }

    source := ".build/vst3sdk";
    if !file_exists(tprint("%/CMakeLists.txt", source)) {
        die_if_offline("cloning the VST3 SDK", "With a network, run this again without it.");
        run("git", "clone", "--quiet", "--depth", "1", "--branch", TAG, "https://github.com/steinbergmedia/vst3sdk.git", source);
    }
    // The tag must still be the commit it was: a moved tag fails here rather than building something else.
    head := trim(run_output("git", "-C", source, "rev-parse", "HEAD"));
    if head != COMMIT die("build_vst3_validator: % is at %, not %", TAG, head, COMMIT);
    // Only what the validator needs; the superproject's commit pins each submodule's.
    die_if_offline("getting the VST3 SDK's submodules", "With a network, run this again without it.");
    run("git", "-C", source, "submodule", "--quiet", "update", "--init", "--depth", "1", "base", "cmake", "pluginterfaces", "public.sdk");

    build := tprint("%/build", source);
    run("cmake", "-S", source, "-B", build, "-DCMAKE_BUILD_TYPE=Release", "-DSMTG_ENABLE_VSTGUI_SUPPORT=OFF", "-DSMTG_ADD_VSTGUI=OFF",
        "-DSMTG_ENABLE_VST3_PLUGIN_EXAMPLES=OFF", "-DSMTG_ENABLE_VST3_HOSTING_EXAMPLES=ON", "-DSMTG_RUN_VST_VALIDATOR=OFF", "-DSMTG_CREATE_PLUGIN_LINK=OFF");
    run("cmake", "--build", build, "--config", "Release", "--target", "validator", "--parallel", "4");
    built := tprint("%/bin/Release/%", build, exe);
    if !file_exists(built) die("build_vst3_validator: the build has no %", built);
    make_directory_if_it_does_not_exist(".build/vst3-validator", recursive = true);
    if !copy_file(built, output) die("build_vst3_validator: couldn't copy % to %", built, output);
    #if OS != .WINDOWS run("chmod", "+x", output);
    print("build_vst3_validator: % is ready\n", output);
}

run_output :: (args: ..string) -> string {
    result, out, err := run_command(..args, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("% failed: %", args[0], err);
    return out;
}
