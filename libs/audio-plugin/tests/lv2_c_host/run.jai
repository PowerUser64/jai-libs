// Builds host.c against lilv (pkg-config lilv-0: liblilv-dev on Ubuntu, `brew install lilv` on macOS) and runs it on
// the gain example, the probe, the delay and tests/param_scales, built first with their build scripts, with only their bundles and the
// LV2 specifications on LV2_PATH. For CI and maintainers, from libs/audio-plugin:
//   jaic tests/lv2_c_host/run.jai -interp
// lilv has no package for the Windows runners, so this is Linux and macOS only.
#load "../../../../tools/build_common.jai";

main :: () {
    #if OS == .WINDOWS { print("lv2_c_host: lilv isn't packaged for Windows; not run\n"); return; }
    set_working_directory(tprint("%../..", #filepath));
    run("jaic", "examples/gain/build.jai", "-import_dir", "..");
    run("jaic", "tests/probe/build.jai", "-import_dir", "..");
    run("jaic", "tests/latency/build.jai", "-import_dir", "..");
    run("jaic", "tests/param_scales/build.jai", "-import_dir", "..");
    path := ".build/lv2_path";
    if file_exists(path) delete_directory_tree(path);
    make_directory_if_it_does_not_exist(path, recursive = true);
    for string.["examples/gain/Gain.lv2", "tests/probe/Probe.lv2", "tests/latency/Delay.lv2", "tests/param_scales/Scales.lv2"] {
        run("cp", "-R", it, tprint("%/", path));
    }
    result, flags, err := run_command("pkg-config", "--cflags", "--libs", "lilv-0", capture_and_return_output = true);
    if result.exit_code != 0 { print("lv2_c_host: pkg-config found no lilv-0:\n%\n", err); exit(1); }
    args: [..] string;
    array_add(*args, "cc", "-std=c11", "-Wall", "-Wextra", "-o", ".build/lv2_c_host", "tests/lv2_c_host/host.c");
    for split(trim(flags), " ") if it array_add(*args, it);
    array_add(*args, "-lm");
    run(..args);
    // The specifications lilv needs to know a port's classes, from the LV2 package, wherever it is.
    specs := "/usr/lib/lv2:/usr/local/lib/lv2:/opt/homebrew/lib/lv2";
    absolute := tprint("%/%", get_working_directory(), path);
    run(".build/lv2_c_host", tprint("%:%", absolute, specs));
}
