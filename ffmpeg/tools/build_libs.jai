// Builds the prebuilt archive for the host and writes it to ffmpeg/lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp                   does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force          rebuilds
//   jaic tools/build_libs.jai -interp -- jobs=10        make -j10 (default 4)
//   jaic tools/build_libs.jai -interp -- zig            linux-x64 with `zig cc`, glibc 2.28 floor (maintainer convenience)
//   jaic tools/build_libs.jai -interp -- zig-arm64      linux-arm64 cross build with `zig cc`, glibc 2.28 floor
//
// This drives FFmpeg's own ./configure and make. Those are the only non-Jai build scripts involved and only
// maintainers run them. What each host needs on PATH:
//   Linux    bash, make, a C compiler, nasm (x64)
//   macOS    Xcode Command Line Tools (bash, make, clang, libtool), nasm (x64 only)
//   Windows  a Visual Studio developer prompt (cl, link, lib), plus MSYS2 with `make diffutils` and
//            mingw-w64-x86_64-nasm. See .github/workflows/ffmpeg.yml. MSYS2 is looked for at C:/msys64, or at the
//            path given by `-- msys2=<dir>`.
#load "../../tools/build_common.jai";

VERSION :: "9.1";
URL     :: "https://ffmpeg.org/releases/ffmpeg-9.1.tar.gz";
SHA256  :: "a7a5c7219a9232e2017f7584922b50e96c1d6d7b55737184f94e394a229d13c7";

// The six libraries, merged into one archive.
LIBRARIES :: string.["avformat", "avcodec", "avfilter", "swscale", "swresample", "avutil"];

// LGPL-only native components. No --enable-gpl, no --enable-nonfree, nothing external. Keep README.md in step with this.
DECODERS :: string.[
    // video
    "h264", "hevc", "vp8", "vp9", "mpeg1video", "mpeg2video", "mpeg4", "h263", "mjpeg", "prores", "dnxhd", "theora",
    "ffv1", "ffvhuff", "huffyuv", "utvideo", "rawvideo", "qtrle",
    // images (PNG needs zlib, so it is out)
    "gif", "bmp", "tiff", "webp", "qoi", "targa", "pam", "pbm", "pgm", "pgmyuv", "ppm",
    // audio
    "aac", "aac_latm", "mp1", "mp2", "mp3", "mp3float", "flac", "alac", "vorbis", "opus", "ac3", "eac3", "wavpack",
    "pcm_alaw", "pcm_mulaw", "pcm_u8", "pcm_s16be", "pcm_s16le", "pcm_s24be", "pcm_s24le", "pcm_s32be", "pcm_s32le",
    "pcm_f32be", "pcm_f32le", "pcm_f64be", "pcm_f64le", "adpcm_ms", "adpcm_ima_wav",
    // subtitles
    "ass", "ssa", "srt", "subrip", "webvtt", "movtext",
];
ENCODERS :: string.[
    // video
    "mpeg4", "mpeg2video", "mpeg1video", "h263", "mjpeg", "prores", "prores_ks", "dnxhd", "ffv1", "ffvhuff", "huffyuv", "utvideo", "rawvideo",
    // images
    "gif", "bmp", "tiff", "qoi", "targa", "pam", "pbm", "pgm", "pgmyuv", "ppm",
    // audio
    "aac", "mp2", "mp2fixed", "ac3", "eac3", "flac", "alac", "opus", "vorbis", "wavpack",
    "pcm_alaw", "pcm_mulaw", "pcm_u8", "pcm_s16be", "pcm_s16le", "pcm_s24be", "pcm_s24le", "pcm_s32be", "pcm_s32le",
    "pcm_f32be", "pcm_f32le", "pcm_f64be", "pcm_f64le",
    // subtitles
    "ass", "ssa", "srt", "subrip", "webvtt", "movtext",
];
DEMUXERS :: string.[
    "mov", "matroska", "avi", "mpegts", "mpegps", "ogg", "flv", "nut", "wav", "flac", "aac", "mp3", "ac3", "eac3", "aiff", "caf",
    "h264", "hevc", "mpegvideo", "m4v", "mjpeg", "ivf", "yuv4mpegpipe", "rawvideo", "gif", "image2", "image2pipe", "concat", "ass", "srt", "webvtt",
    "pcm_s16le", "pcm_s16be", "pcm_f32le", "pcm_u8",
    "image_bmp_pipe", "image_jpeg_pipe", "image_webp_pipe", "image_tiff_pipe", "image_qoi_pipe", "image_pam_pipe", "image_pgm_pipe", "image_ppm_pipe",
];
MUXERS :: string.[
    "mp4", "mov", "m4v", "ipod", "matroska", "webm", "avi", "mpegts", "mpeg1system", "mpeg2video", "ogg", "opus", "flv", "nut", "wav", "flac", "adts", "mp2", "mp3",
    "ac3", "eac3", "aiff", "caf", "h264", "hevc", "m4v", "mjpeg", "ivf", "yuv4mpegpipe", "rawvideo", "gif", "image2", "image2pipe", "null", "segment",
    "ass", "srt", "webvtt", "pcm_s16le", "pcm_s16be", "pcm_f32le", "pcm_u8", "framecrc", "framemd5", "md5", "crc",
];
PARSERS :: string.[
    "h264", "hevc", "vp8", "vp9", "av1", "mpeg4video", "mpegvideo", "h263", "mjpeg", "aac", "aac_latm", "mpegaudio", "flac", "vorbis", "opus", "ac3", "gif", "bmp", "pnm", "qoi", "webp", "dnxhd",
];
BSFS :: string.[
    "aac_adtstoasc", "extract_extradata", "h264_mp4toannexb", "hevc_mp4toannexb", "h264_metadata", "hevc_metadata", "mpeg4_unpack_bframes",
    "vp9_superframe", "vp9_superframe_split", "dump_extradata", "null", "setts",
];
FILTERS :: string.[
    // plumbing (buffer and buffersink sources and sinks are always built)
    "null", "anull", "format", "aformat", "split", "asplit", "nullsink", "anullsink",
    // video
    "scale", "fps", "setpts", "settb", "trim", "crop", "pad", "hflip", "vflip", "transpose", "rotate", "overlay", "colorspace", "hstack", "vstack",
    "negate", "lut", "gblur", "unsharp", "bwdif", "select", "drawbox", "color", "testsrc", "testsrc2", "setsar", "setdar", "tile", "thumbnail",
    // audio
    "aresample", "asetpts", "asettb", "atrim", "volume", "amix", "amerge", "pan", "channelmap", "channelsplit", "aecho", "loudnorm", "dynaudnorm", "highpass", "lowpass", "equalizer", "atempo", "sine", "anoisesrc", "showwaves",
];
PROTOCOLS :: string.["file", "pipe", "data"];

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);
    root = get_working_directory();

    use_zig := false;
    cross_arm := false;
    jobs := "4";
    msys2 := "C:/msys64";
    for get_command_line_arguments() {
        if it == "zig" use_zig = true;
        if it == "zig-arm64" { use_zig = true; cross_arm = true; }
        if begins_with(it, "jobs=") jobs = slice(it, 5, it.count - 5);
        if begins_with(it, "msys2=") msys2 = slice(it, 6, it.count - 6);
    }

    platform := ifx cross_arm then "linux-arm64" else host_platform();
    #if OS == .WINDOWS name := "ffmpeg.lib"; else name := "libffmpeg.a";
    output := tprint("%/ffmpeg/lib/%/%", root, platform, name);
    if file_exists(output) && !wants_force() { print("% exists, nothing to do\n", output); return; }

    work := ".build";
    source_name := tprint("ffmpeg-%", VERSION);
    source := tprint("%/%", work, source_name);
    if !file_exists(tprint("%/configure", source)) {
        print("unpacking FFmpeg %, which takes a few minutes under -interp\n", VERSION);
        fetch_and_unpack(URL, SHA256, tprint("%/%.tar.gz", work, source_name), work);
    }
    // fetch_and_unpack does not keep file modes, and configure and make run the helper scripts directly.
    #if OS != .WINDOWS run("chmod", "-R", "u+x", source);

    build := tprint("%/build-%", work, platform);
    delete_directory(build);
    make_directory_if_it_does_not_exist(build, recursive = true);

    configure: [..] string;
    array_add(*configure, "--prefix=inst", "--enable-static", "--disable-shared", "--enable-pic");
    array_add(*configure, "--disable-programs", "--disable-doc", "--disable-debug", "--disable-stripping");
    array_add(*configure, "--disable-network", "--disable-avdevice", "--pkg-config=false");
    // Everything off, then the chosen native components. autodetect covers zlib, iconv, xlib, sdl2, vaapi, vdpau, the
    // Apple frameworks and Windows media APIs. The rest of the list says the same thing out loud.
    array_add(*configure, "--disable-everything", "--disable-autodetect", "--disable-hwaccels");
    array_add(*configure, "--disable-xlib", "--disable-sdl2", "--disable-vaapi", "--disable-vdpau", "--disable-zlib", "--disable-bzlib", "--disable-lzma", "--disable-iconv");
    add_list :: (out: *[..] string, kind: string, names: [] string) {
        for names array_add(out, tprint("--enable-%=%", kind, it));
    }
    add_list(*configure, "decoder", DECODERS);
    add_list(*configure, "encoder", ENCODERS);
    add_list(*configure, "demuxer", DEMUXERS);
    add_list(*configure, "muxer", MUXERS);
    add_list(*configure, "parser", PARSERS);
    add_list(*configure, "bsf", BSFS);
    add_list(*configure, "filter", FILTERS);
    add_list(*configure, "protocol", PROTOCOLS);

    if use_zig {
        triple := ifx cross_arm then "aarch64-linux-gnu.2.28" else "x86_64-linux-gnu.2.28";
        array_add(*configure, tprint("--cc=zig cc -target %", triple), "--ar=zig ar", "--ranlib=zig ranlib", "--host-cc=cc");
        array_add(*configure, "--extra-cflags=-fno-sanitize=undefined -fno-stack-protector -g0");
        if cross_arm array_add(*configure, "--enable-cross-compile", "--arch=aarch64", "--target-os=linux");
    }
    #if OS == .MACOS {
        array_add(*configure, "--extra-cflags=-mmacosx-version-min=11.0", "--extra-ldflags=-mmacosx-version-min=11.0");
    }
    #if OS == .WINDOWS {
        // -MD, not /MD: MSYS2 rewrites arguments that look like paths. jaic's MSVC links use the DLL CRT.
        array_add(*configure, "--toolchain=msvc", "--arch=x86_64", "--extra-cflags=-MD");
    }

    #if OS == .WINDOWS {
        // Everything runs in one MSYS2 bash: the inherited PATH has MSVC, and /usr/bin has make and friends. The
        // MSYS2 link.exe does not matter here because FFmpeg's compat/windows/mslink picks the one next to cl.
        command: String_Builder;
        print_to_builder(*command, "set -e; export PATH=\"/usr/bin:$PATH:/mingw64/bin\"; bash ../%/configure", source_name);
        for configure print_to_builder(*command, " '%'", it);
        print_to_builder(*command, " && make -j% && make install", jobs);
        run(tprint("%/usr/bin/bash.exe", msys2), "-c", builder_to_string(*command), cwd = build);
    } else {
        args: [..] string;
        array_add(*args, "bash", tprint("../%/configure", source_name));
        array_add(*args, ..configure);
        run(..args, cwd = build);
        if use_zig {
            // configure's link test finds the old sysctl symbol at this glibc floor, but zig's headers don't have the header.
            config_path := tprint("%/config.h", build);
            config, ok := read_entire_file(config_path);
            if !ok die("cannot read %", config_path);
            write_entire_file(config_path, replace(config, "#define HAVE_SYSCTL 1", "#define HAVE_SYSCTL 0"));
        }
        run("make", tprint("-j%", jobs), cwd = build);
        run("make", "install", cwd = build);
    }

    // Merge into the one archive, since jaic's link line can't order dependent archives (guide 3.3).
    make_directory_if_it_does_not_exist(path_strip_filename(output), recursive = true);
    if file_exists(output) file_delete(output);
    inst := tprint("%/%/inst/lib", root, build);
    #if OS == .WINDOWS {
        merge: [..] string;
        array_add(*merge, "lib", "/nologo", tprint("/OUT:%", output));
        // With MSVC, configure names them avcodec.lib and so on, not libavcodec.a.
        for LIBRARIES array_add(*merge, tprint("%/%.lib", inst, it));
        run(..merge);
    } else #if OS == .MACOS {
        merge: [..] string;
        array_add(*merge, "libtool", "-static", "-no_warning_for_no_symbols", "-o", output);
        for LIBRARIES array_add(*merge, tprint("%/lib%.a", inst, it));
        run(..merge);
    } else {
        // An MRI script, because extracting and re-adding members would lose those with the same base name.
        script: String_Builder;
        print_to_builder(*script, "create %\n", output);
        for LIBRARIES print_to_builder(*script, "addlib %/lib%.a\n", inst, it);
        print_to_builder(*script, "save\nend\n");
        mri := tprint("%/%/merge.mri", root, build);
        write_entire_file(mri, builder_to_string(*script));
        run("sh", "-c", tprint("ar -M < '%'", mri));
        run("ar", "s", output);
    }

    // The vendored headers come from this very build. Only avconfig.h varies by platform and only in constants the
    // binding doesn't use, so linux-x64 alone refreshes them.
    if platform == "linux-x64" {
        delete_directory("vendor/include");
        copy_tree(tprint("%/inst/include", build), "vendor/include");
        copy_file(tprint("%/COPYING.LGPLv2.1", source), "vendor/COPYING.LGPLv2.1");
        copy_file(tprint("%/LICENSE.md", source), "vendor/LICENSE.md");
        write_entire_file("vendor/VERSION", tprint("%\n%\n", VERSION, URL));
    }

    // What the libraries say they need from the system. ffmpeg/c/link.jai has to cover this, so it's worth seeing in CI logs.
    config, config_ok := read_entire_file(tprint("%/ffbuild/config.mak", build));
    if config_ok for line: split(config, "\n") {
        for LIBRARIES if begins_with(line, tprint("EXTRALIBS-%=", it)) print("%\n", line);
    }
    print("wrote %\n", output);
}

copy_tree :: (from: string, to: string) {
    Paths :: struct { from: string; to: string; }
    paths := Paths.{from, to};
    visit :: (info: *File_Visit_Info, p: Paths) {
        rel := slice(info.full_name, p.from.count, info.full_name.count - p.from.count);
        dest := tprint("%/%", p.to, rel);
        make_directory_if_it_does_not_exist(path_strip_filename(dest), recursive = true);
        copy_file(info.full_name, dest);
    }
    if !visit_files(from, true, paths, visit) die("cannot read %", from);
}
