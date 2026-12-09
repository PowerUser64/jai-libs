// Installs the Faust examples' ahead-of-time DSP for this platform (examples/*/faust/lib/<platform>/), checked against
// tools/prebuilts.sha256. `jaic build.jai -interp -- libs audio-plugin` runs this. tools/faust_aot.jai makes these files, and
// the release is published by hand, as docs/MAKING_BINDINGS.md says. VERSION is audio-plugin's own in jai-libs.toml.
#load "../../../tools/build_common.jai";

VERSION :: "0.1.0-1";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS == .WINDOWS name := "reverb_faust.lib";
    else name := "libreverb_faust.a";
    fetch_prebuilt("audio-plugin", VERSION, "tools/prebuilts.sha256", tprint("examples/faust_reverb/faust/lib/%/%", host_platform(), name), "examples", member = "audio-plugin/examples/", only_containing = "/faust/lib/");
}
