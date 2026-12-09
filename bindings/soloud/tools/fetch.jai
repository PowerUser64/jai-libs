// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs soloud` runs this. VERSION is the release tag's version: release soloud-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "e82fd32-1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "soloud.lib";
    else name := "libsoloud.a";
    fetch_prebuilt("soloud", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
