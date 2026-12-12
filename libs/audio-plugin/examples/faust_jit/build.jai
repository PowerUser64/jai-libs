// Builds faust_jit.jai into FaustJit.clap, FaustJit.vst3 and, on macOS, FaustJit.component, beside
// this file:
//   jaic examples/faust_jit/build.jai -import_dir ..     (from libs/audio-plugin)
// Needs bindings/faust's archive (bindings/faust/tools/fetch.jai), which holds libfaust and LLVM: see the README.
#import "Basic";
#import "String";
#import "audio-plugin/build";
#load "../license_texts.jai";

// libfaust and its LLVM are nearly all kept however little is called (see bindings/faust's README), so drop what the
// linker can, and on Linux strip the symbols and keep the archive's symbols out of the library's exports, so another
// LLVM in the host's process can't be bound in place of this one's.
#if OS == .LINUX        LINK :: string.["--gc-sections", "-Wl,--exclude-libs,ALL", "-s"];
else                    LINK :: string.["--gc-sections"];

#run {
    if !build_plugin(.{source = "faust_jit.jai", name = "FaustJit", link_args = LINK}) exit(1);
    // The texts that the faust binding has, and those of the formats, go into the folder in which build_plugin puts the font's. They aren't all
    // that libfaust's license asks for: see the README.
    if !copy_license_texts(tprint("%FaustJit-licenses", path_strip_filename(#filepath)), "faust", "clap", "vst3") exit(1);
};
