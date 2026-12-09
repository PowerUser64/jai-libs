// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs chromaprint` runs this. VERSION is the release tag's version: release chromaprint-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "1.6.2-1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "chromaprint.lib";
    else name := "libchromaprint.a";
    fetch_prebuilt("chromaprint", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
