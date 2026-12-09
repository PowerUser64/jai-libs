// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
//   jaic tools/fetch.jai -exe tools/fetch.bin && tools/fetch.bin
//   jaic tools/fetch.jai -interp
// Pass `-- base=<url>` to -interp, or `base=<url>` to the program, to use a mirror.
#load "../../../tools/build_common.jai";

VERSION :: "1.6.1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "opus.lib";
    else name := "libopus.a";
    fetch_prebuilt("opus", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
