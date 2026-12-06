// Installs the prebuilt archive for this machine into lib/<platform>/. It does nothing if it is there.
//   jaic tools/fetch.jai -exe .build/fetch && .build/fetch   (quick; the archive is large)
//   .build/fetch base=<url>                                  (from a mirror)
//
// Archives are checked against tools/prebuilts.sha256, which the publish-prebuilts workflow fills in. Until that has
// run, this stops and says so; build the archive instead with tools/build_libs.jai.
#load "../../../tools/build_common.jai";

// The release the archives are published under: ggml's version, plus "-N" for a later packaging of it.
VERSION :: "1.0.0";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS == .WINDOWS name := "ggml.lib"; else name := "libggml.a";
    dest := tprint("lib/%", host_platform());
    fetch_prebuilt("ggml", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
