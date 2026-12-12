// Installs the prebuilt archive for this machine into lib/<platform>/. It does nothing if it is there.
//   jaic tools/fetch.jai -exe .build/fetch && .build/fetch   (quick; the archive is large)
//   jaic tools/fetch.jai -interp                             (works too, slowly: minutes)
//   .build/fetch base=<url>                                  (from a mirror)
//
// Archives are checked against tools/prebuilts.sha256, which the publish-prebuilts workflow fills in. Until that has
// run, this stops and says so; build the archive instead with tools/build_libs.jai.
#load "../../../tools/build_common.jai";

VERSION :: "1.28.2-4";

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);
    #if OS == .WINDOWS name := "onnxruntime.lib";
    else name := "libonnxruntime.a";
    dest := tprint("lib/%", host_platform());
    fetch_prebuilt("onnxruntime", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
