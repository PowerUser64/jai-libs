// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs ebur128` runs this. VERSION is the release tag's version: release ebur128-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "1.2.6-1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "ebur128.lib";
    else name := "libebur128.a";
    fetch_prebuilt("ebur128", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
