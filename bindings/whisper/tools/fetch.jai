// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
//   jaic tools/fetch.jai -exe tools/fetch.bin && tools/fetch.bin     under a minute once downloaded
//   jaic tools/fetch.jai -interp                                     no link step, but much slower to unpack
// Pass `-- base=<url>` to -interp, or `base=<url>` to the program, to use a mirror.
#load "../../../tools/build_common.jai";

// The release the archives are published under: the whisper release, plus "-N" for a later packaging of it.
VERSION :: "1.9.6-1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS == .WINDOWS name := "whisper.lib"; else name := "libwhisper.a";
    dest := tprint("lib/%", host_platform());
    fetch_prebuilt("whisper", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
