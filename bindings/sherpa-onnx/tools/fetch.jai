// Installs the prebuilt archive for this machine into lib/<platform>/. It does nothing if it is there.
//   jaic tools/fetch.jai -exe .build/fetch && .build/fetch   (quick; the archive is large)
//   jaic tools/fetch.jai -interp                             (works too, slowly: minutes)
//   .build/fetch base=<url>                                  (from a mirror)
//
// Archives are checked against tools/prebuilts.sha256, which the publish-prebuilts workflow fills in. Until that has
// run, this stops and says so; build the archive instead with tools/build_libs.jai.
//
// On Windows, programs also link `bindings/onnxruntime`'s archive, since this one leaves ONNX Runtime out there (see
// the README). This gets that one as well, through the repository's build.jai, published archives only.
#load "../../../tools/build_common.jai";

// The release the archives are published under: sherpa-onnx's version, then this repository's packaging revision.
VERSION :: "2.0.3";

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);
    #if OS == .WINDOWS name := "sherpa-onnx.lib";
    else name := "libsherpa-onnx.a";
    dest := tprint("lib/%", host_platform());
    fetch_prebuilt("sherpa-onnx", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
    #if OS == .WINDOWS run("jaic", "build.jai", "-interp", "--", "libs", "onnxruntime", "prebuilt-only", cwd = "../..");
}
