// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs taglib` runs this. VERSION is the release tag's version: release taglib-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "2.3.2-3";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "taglib.lib";
    else name := "libtaglib.a";
    fetch_prebuilt("taglib", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
