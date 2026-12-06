// Builds faust_jit.jai into FaustJit.clap, FaustJit.vst3, the VST 2 build and, on macOS, FaustJit.component, beside
// this file:
//   jaic examples/faust_jit/build.jai -import_dir ..     (from libs/audio-plugin)
// Needs bindings/faust's archive (bindings/faust/tools/fetch.jai), which holds libfaust and LLVM: see the README.
#import "audio-plugin/build";

// libfaust and its LLVM are nearly all kept however little is called (see bindings/faust's README), so drop what the
// linker can, and on Linux strip the symbols and keep the archive's symbols out of the library's exports, so another
// LLVM in the host's process can't be bound in place of this one's.
#if OS == .LINUX        LINK :: string.["--gc-sections", "-Wl,--exclude-libs,ALL", "-s"];
else                    LINK :: string.["--gc-sections"];

#run build_plugin(.{source = "faust_jit.jai", name = "FaustJit", link_args = LINK});
