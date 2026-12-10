// Builds denoise.jai into Denoise.clap, Denoise.vst3 and, on macOS, Denoise.component, beside this
// file:
//   jaic examples/denoise/build.jai -import_dir ..     (from libs/audio-plugin)
// Needs bindings/rnnoise's archive for this platform, in bindings/rnnoise/lib/ (from the repository's root:
// jaic build.jai -interp -- libs rnnoise, or examples audio-plugin, which reads this folder's jai-libs.toml).
#import "Basic";
#import "File_Utilities";
#import "String";
#import "audio-plugin/build";

// On Linux, keep the archive's symbols out of the library's exports, so another RNNoise in the host's process can't be
// bound in place of this one's.
#if OS == .LINUX LINK :: string.["-Wl,--exclude-libs,ALL"];
else LINK :: string.[];

#run {
    if !build_plugin(.{ source = "denoise.jai", name = "Denoise", link_args = LINK }) exit(1);
    // RNNoise's license must go with a build, like the font's, which build_plugin puts in this folder.
    here := path_strip_filename(#filepath);
    target := tprint("%Denoise-licenses/rnnoise-COPYING", here);
    if !copy_file(tprint("%../../../../bindings/rnnoise/vendor/licenses/rnnoise-COPYING", here), target) {
        print("couldn't write %\n", target);
        exit(1);
    }
    print("wrote %\n", target);
};
