// Builds denoise.jai into Denoise.clap, Denoise.vst3, the VST 2 build and, on macOS, Denoise.component, beside this
// file:
//   jaic examples/denoise/build.jai -import_dir ..     (from libs/audio-plugin)
// Needs bindings/rnnoise's archive for this platform, in bindings/rnnoise/lib/ (committed, or built with its
// tools/build_libs.jai).
#import "audio-plugin/build";

// On Linux, keep the archive's symbols out of the library's exports, so another RNNoise in the host's process can't be
// bound in place of this one's.
#if OS == .LINUX LINK :: string.["-Wl,--exclude-libs,ALL"];
else LINK :: string.[];

#run build_plugin(.{ source = "denoise.jai", name = "Denoise", link_args = LINK });
