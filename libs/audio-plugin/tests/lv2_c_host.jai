// A host written in C on lilv, the LV2 project's own host library (tests/lv2_c_host/host.c, which says what it checks), run on the gain example, the probe, the delay and tests/param_scales. The build
// makes their bundles before the tests (tests_need); this compiles host.c against lilv (pkg-config lilv-0: liblilv-dev on Ubuntu, `brew install lilv` on macOS) and runs it with only those bundles and
// the LV2 specifications on its LV2 path. Skipped, saying why, where there's no lilv, which has no package for Windows.
#import "Basic";
#import "File";
#import "Process";
#import "String";
#import "Extensions/Testing";
// find_built is helper/built.jai, which clap.jai loads for every test in this folder.

lilv_runs_the_bundles :: (t: *Test) {
    #if OS == .WINDOWS skip(t, "lilv isn't packaged for Windows");
    root := tprint("%..", #filepath);   // libs/audio-plugin
    bundles: [..] string;
    bundles.allocator = temp;
    for BUNDLES {
        bundle := tprint("%/%", root, it.bundle);
        by_build, _, problem := find_built(it.script, bundle);
        if !by_build skip(t, "the build makes the bundles, so run it with `jaic build_new.jai - test audio-plugin`");
        require(problem == "", problem);
        array_add(*bundles, bundle);
    }
    found, flags := run_command("pkg-config", "--cflags", "--libs", "lilv-0", capture_and_return_output = true,, temp);
    if found.type != .EXITED || found.exit_code != 0 skip(t, "pkg-config finds no lilv-0 here: install liblilv-dev (Ubuntu) or lilv (Homebrew)");

    dir := copy_string(temp_dir(t),, temp);
    path := tprint("%/lv2_path", dir);
    require(make_directory_if_it_does_not_exist(path), path);
    for bundles {
        copied := run_command("cp", "-R", it, tprint("%/", path));   // cp keeps a macOS bundle's signature's links
        require(copied.type == .EXITED && copied.exit_code == 0, tprint("copying %", it));
    }
    host := tprint("%/lv2_c_host", dir);
    command: [..] string;
    command.allocator = temp;
    array_add(*command, "cc", "-std=c11", "-Wall", "-Wextra", "-o", host, tprint("%/tests/lv2_c_host/host.c", root));
    for split(trim(flags), " ",, temp) if it array_add(*command, it);
    array_add(*command, "-lm");
    compiled, compiled_out, compiled_err := run_command(..command, capture_and_return_output = true,, temp);
    require(compiled.type == .EXITED && compiled.exit_code == 0, tprint("compiling host.c:\n%\n%", compiled_out, compiled_err));

    // The specifications lilv needs to know a port's classes, from the LV2 package, wherever it is: where its pkg-config file says, and the usual places.
    specs := "/usr/lib/lv2:/usr/local/lib/lv2:/opt/homebrew/lib/lv2";
    asked, lv2dir := run_command("pkg-config", "--variable=lv2dir", "lv2", capture_and_return_output = true,, temp);
    if asked.type == .EXITED && asked.exit_code == 0 && trim(lv2dir) specs = tprint("%:%", trim(lv2dir), specs);
    ran, out, err := run_command(host, tprint("%:%", path, specs), capture_and_return_output = true,, temp);
    print("%", out);   // each plugin's "done", for `show`
    expect(ran.type == .EXITED && ran.exit_code == 0 && contains(out, "all checks passed"), tprint("the host (%, %) found faults: see what it printed\n%", ran.type, ran.exit_code, err));
} @test

#scope_file

Lv2_Bundle :: struct { script: string; bundle: string; }
BUNDLES :: Lv2_Bundle.[
    .{"examples/gain/build", "examples/gain/Gain.lv2"},
    .{"tests/probe/build", "tests/probe/Probe.lv2"},
    .{"tests/latency/build", "tests/latency/Delay.lv2"},
    .{"tests/param_scales/build", "tests/param_scales/Scales.lv2"},
];
