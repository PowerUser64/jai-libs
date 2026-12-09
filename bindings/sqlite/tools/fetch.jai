// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs sqlite` runs this. VERSION is the release tag's version: release sqlite-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "3.54.1-1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "sqlite3.lib";
    else name := "libsqlite3.a";
    fetch_prebuilt("sqlite", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
