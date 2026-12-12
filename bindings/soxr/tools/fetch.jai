// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs soxr` runs this. VERSION is the release tag's version: release soxr-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "0.1.3-2";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "soxr.lib";
    else name := "libsoxr.a";
    fetch_prebuilt("soxr", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
