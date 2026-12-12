// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs rnnoise` runs this. VERSION is the release tag's version: release rnnoise-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "0.2-2";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "rnnoise.lib";
    else name := "librnnoise.a";
    fetch_prebuilt("rnnoise", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
