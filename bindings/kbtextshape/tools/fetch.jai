// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs kbtextshape` runs this. VERSION is the release tag's version: release kbtextshape-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "2.33-2";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "kbtextshape.lib";
    else name := "libkbtextshape.a";
    fetch_prebuilt("kbtextshape", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
