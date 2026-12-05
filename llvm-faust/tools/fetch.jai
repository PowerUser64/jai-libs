// Installs the published archive for this platform into llvm-faust/lib/<platform>/, checked against tools/prebuilts.sha256.
//   jaic tools/fetch.jai -exe tools/fetch.bin && tools/fetch.bin     under a minute once downloaded
//   jaic tools/fetch.jai -interp                                     no link step, but much slower to unpack
// Pass `-- base=<url>` to -interp, or `base=<url>` to the program, to use a mirror.
#load "../../tools/build_common.jai";

VERSION :: "23.1.3-1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("llvm-faust/lib/%", host_platform());
    #if OS == .WINDOWS name := "llvm-faust.lib";
    else name := "libllvm-faust.a";
    fetch_prebuilt("llvm-faust", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
