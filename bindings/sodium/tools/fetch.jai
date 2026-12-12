// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs sodium` runs this. VERSION is the release tag's version: release sodium-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "1.0.22-2";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "sodium.lib";
    else name := "libsodium.a";
    fetch_prebuilt("sodium", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
