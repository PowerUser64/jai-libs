// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs ffmpeg` runs this. VERSION is the release tag's version: release ffmpeg-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "9.1-1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "ffmpeg.lib";
    else name := "libffmpeg.a";
    fetch_prebuilt("ffmpeg", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
