// Installs the prebuilt archive for this machine into lib/<platform>/. It does nothing if it is there.
//   jaic tools/fetch.jai -exe .build/fetch && .build/fetch   (quick; the archive is large)
//   .build/fetch base=<url>                                  (from a mirror)
//
// Archives are checked against tools/prebuilts.sha256, which the publish-prebuilts workflow fills in. Until that has
// run, this stops and says so; build the archive instead with tools/build_libs.jai.
//
// Programs also link the ggml binding's archive, beside this one, so this gets that too, through the repository's
// build.jai (published archives only).
#load "../../../tools/build_common.jai";

// The release the archives are published under: the whisper release, plus "-N" for a later packaging of it.
VERSION :: "1.9.6";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS == .WINDOWS name := "whisper.lib"; else name := "libwhisper.a";
    dest := tprint("lib/%", host_platform());
    fetch_prebuilt("whisper", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
    run("jaic", "build.jai", "-interp", "--", "libs", "ggml", "prebuilt-only", cwd = "../..");
}
