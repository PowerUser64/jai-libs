// Builds and runs check.jai beside this, if bindings/faust's archive is there; if not, says so and skips (exit 0).
// From libs/audio-plugin, after building examples/faust_reverb:
//   jaic tests/faust_jit/run.jai -interp
// CI fetches the archive first (bindings/faust/tools/fetch.jai), so there it always runs.
#load "../../../../tools/build_common.jai";

main :: () {
    set_working_directory(tprint("%../..", #filepath));
    bindings := get_absolute_path("../../bindings");
    if !file_exists(tprint("%/faust/lib/%", bindings, host_platform())) {
        print("faust_jit: SKIPPED: no bindings/faust/lib/%, so no libfaust to compare with; get it with\n", host_platform());
        print("    jaic tools/fetch.jai -exe tools/fetch.bin && tools/fetch.bin      (in bindings/faust)\n");
        return;
    }
    make_directory_if_it_does_not_exist(".build", recursive = true);
    #if OS == .WINDOWS exe := ".build/faust_jit_check.exe"; else exe := ".build/faust_jit_check";
    run("jaic", "tests/faust_jit/check.jai", "-import_dir", "..", "-import_dir", bindings, "-exe", exe);
    run(get_absolute_path(exe));
}
