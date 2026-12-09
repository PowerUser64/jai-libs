// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
//   jaic tools/fetch.jai -exe tools/fetch.bin && tools/fetch.bin
//   jaic tools/fetch.jai -interp                                     no link step, but slower to unpack
// Pass `-- base=<url>` to -interp, or `base=<url>` to the program, to use a mirror.
#load "../../../tools/build_common.jai";

VERSION :: "0.2";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "rnnoise.lib";
    else name := "librnnoise.a";
    fetch_prebuilt("rnnoise", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
