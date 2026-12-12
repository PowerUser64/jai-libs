// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs dear-imgui` runs this. VERSION is the release tag's version: release dear-imgui-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "1.93.1-1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "dear-imgui.lib";
    else name := "libdear-imgui.a";
    fetch_prebuilt("dear-imgui", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
