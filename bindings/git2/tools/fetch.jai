// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs git2` runs this. VERSION is the release tag's version: release git2-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "1.9.7-2";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "git2.lib";
    else name := "libgit2.a";
    fetch_prebuilt("git2", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
