// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs opus` runs this. VERSION is the release tag's version: release opus-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "1.6.1-1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "opus.lib";
    else name := "libopus.a";
    fetch_prebuilt("opus", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
