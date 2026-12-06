// Builds a shared library from this machine's Linux archive, so that compile-time code can use FFmpeg: with one in
// place, `#run ffmpeg_version()` works and the final program still links the archive. It's opt-in and isn't committed,
// at about 13 MB:
//   jaic tools/make_shared.jai -interp
//
// Needs `zig`, for a glibc 2.28 floor (`-- local` uses `cc`, for this machine only). FFmpeg's assembly has non-PIC
// relocations, hence -Bsymbolic and -z notext. Only Linux has this: see "Using it at compile time" in the README.
#load "../../tools/build_common.jai";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS != .LINUX die("this only makes Linux shared libraries");
    archive := tprint("ffmpeg/lib/%/libffmpeg.a", host_platform());
    output := tprint("ffmpeg/lib/%/libffmpeg.so", host_platform());
    make_shared_library(archive, output, "-Wl,-Bsymbolic", "-Wl,-z,notext", "-lm", "-lpthread");
}
