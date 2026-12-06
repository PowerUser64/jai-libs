// Builds a shared library from this machine's Linux archive, so that compile-time code can use FFmpeg: with one in
// place, `#run ffmpeg_version()` works and the final program still links the archive. It's opt-in and isn't committed,
// at about 13 MB:
//   jaic tools/make_shared.jai -interp
//
// Needs `cc`. FFmpeg's assembly has non-PIC relocations, hence -Bsymbolic and -z notext. Only Linux has this: see "Using
// it at compile time" in the README.
#load "../../tools/build_common.jai";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    #if OS != .LINUX die("this only makes Linux shared libraries");
    archive := tprint("ffmpeg/lib/%/libffmpeg.a", host_platform());
    if !file_exists(archive) die("% isn't here. Run: jaic tools/build_libs.jai -interp", archive);
    output := tprint("ffmpeg/lib/%/libffmpeg.so", host_platform());
    run("cc", "-shared", "-o", output, "-Wl,--whole-archive", archive, "-Wl,--no-whole-archive", "-Wl,-Bsymbolic", "-Wl,-z,notext", "-Wl,-z,noexecstack", "-lm", "-lpthread");
    print("wrote %\n", output);
}
