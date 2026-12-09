// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs box2d` runs this. VERSION is the release tag's version: release box2d-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "3.2.0-1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "box2d.lib";
    else name := "libbox2d.a";
    fetch_prebuilt("box2d", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
