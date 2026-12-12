// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs zstd` runs this. VERSION is the release tag's version: release zstd-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "1.6.0-2";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "zstd.lib";
    else name := "libzstd.a";
    fetch_prebuilt("zstd", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
