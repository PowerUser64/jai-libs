// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs miniaudio` runs this. VERSION is the release tag's version: release miniaudio-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "0.11.26-2";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "miniaudio.lib";
    else name := "libminiaudio.a";
    fetch_prebuilt("miniaudio", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
