// Installs the published archive for this platform into lib/<platform>/, checked against tools/prebuilts.sha256.
// `jaic build.jai -interp -- libs tree-sitter` runs this. VERSION is the release tag's version: release tree-sitter-<VERSION>.
#load "../../../tools/build_common.jai";

VERSION :: "0.27.2-1"; // where the archive is: jai-libs.toml names the next release, which changes only Jai. Publishing it changes this line too

main :: () {
    set_working_directory(tprint("%..", #filepath));
    dest := tprint("lib/%", host_platform());
    #if OS == .WINDOWS name := "tree-sitter.lib";
    else name := "libtree-sitter.a";
    fetch_prebuilt("tree-sitter", VERSION, "tools/prebuilts.sha256", tprint("%/%", dest, name), dest);
}
