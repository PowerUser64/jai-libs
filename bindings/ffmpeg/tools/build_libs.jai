// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp                   does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force          rebuilds
//   jaic tools/build_libs.jai -interp -- jobs=10        make -j10 (default 4)
//   jaic tools/build_libs.jai -interp -- zig            linux-x64 with `zig cc`, glibc 2.28 floor (maintainer convenience)
//   jaic tools/build_libs.jai -interp -- zig-arm64      linux-arm64 cross build with `zig cc`, glibc 2.28 floor
//
// This compiles zlib with `compile_c`, and drives dav1d's own meson and FFmpeg's own ./configure and make, merging all
// three into one archive. Those are the only non-Jai build scripts involved and only maintainers run them; consumers
// need none of it. What each host needs on PATH:
//   Linux    bash, make, a C compiler, meson, ninja, pkg-config, nasm (x64)
//   macOS    Xcode Command Line Tools (bash, make, clang, libtool), meson, ninja, pkg-config, nasm (x64 only)
//   Windows  a Visual Studio developer prompt (cl, link, lib, dumpbin), meson and ninja (`pip install`), plus MSYS2 with
//            `make diffutils pkgconf` and mingw-w64-x86_64-nasm. See .github/actions/setup/action.yml. MSYS2 is looked
//            for at C:/msys64, or at the path given by `-- msys2=<dir>`.
#load "../../../tools/build_common.jai";

VERSION :: "9.1";
URL     :: "https://ffmpeg.org/releases/ffmpeg-9.1.tar.gz";
SHA256  :: "a7a5c7219a9232e2017f7584922b50e96c1d6d7b55737184f94e394a229d13c7";

// For PNG. Its names are made private to this archive: see prefix_zlib_names.
ZLIB_VERSION :: "1.4";
ZLIB_URL     :: "https://github.com/madler/zlib/releases/download/v1.4/zlib-1.4.tar.gz";
ZLIB_SHA256  :: "02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584";
// zlib without gz*, which FFmpeg doesn't call.
ZLIB_SOURCES :: string.["adler32", "compress", "crc32", "deflate", "infback", "inffast", "inflate", "inftrees", "trees", "uncompr", "zutil"];
ZLIB_PREFIX  :: "ffmpeg_z_";

// For AV1 decoding. Upstream publishes this one only as .tar.xz. Keep these three in step with jai-libs.toml's `source`.
DAV1D_VERSION :: "1.5.5";
DAV1D_URL     :: "https://downloads.videolan.org/pub/videolan/dav1d/1.5.5/dav1d-1.5.5.tar.xz";
DAV1D_SHA256  :: "ca96b1d0ba3f01f55de7231d775892b64994ba061aaeeaaa4f662a390b3abf9e";

// The six libraries, merged into one archive.
LIBRARIES :: string.["avformat", "avcodec", "avfilter", "swscale", "swresample", "avutil"];

// LGPL native components, plus zlib and dav1d. No --enable-gpl, no --enable-nonfree. Keep README.md in step with this.
DECODERS :: string.[
    // video
    "h264", "hevc", "vp8", "vp9", "mpeg1video", "mpeg2video", "mpeg4", "h263", "mjpeg", "prores", "dnxhd", "theora",
    "ffv1", "ffvhuff", "huffyuv", "utvideo", "rawvideo", "qtrle", "libdav1d",
    // images
    "png", "gif", "bmp", "tiff", "webp", "qoi", "targa", "pam", "pbm", "pgm", "pgmyuv", "ppm",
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
    "png", "gif", "bmp", "tiff", "qoi", "targa", "pam", "pbm", "pgm", "pgmyuv", "ppm",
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
    "image_png_pipe", "image_bmp_pipe", "image_jpeg_pipe", "image_webp_pipe", "image_tiff_pipe", "image_qoi_pipe", "image_pam_pipe", "image_pgm_pipe", "image_ppm_pipe",
];
MUXERS :: string.[
    "mp4", "mov", "m4v", "ipod", "matroska", "webm", "avi", "mpegts", "mpeg1system", "mpeg2video", "ogg", "opus", "flv", "nut", "wav", "flac", "adts", "mp2", "mp3",
    "ac3", "eac3", "aiff", "caf", "h264", "hevc", "m4v", "mjpeg", "ivf", "yuv4mpegpipe", "rawvideo", "gif", "image2", "image2pipe", "null", "segment", "hls",
    "ass", "srt", "webvtt", "pcm_s16le", "pcm_s16be", "pcm_f32le", "pcm_u8", "framecrc", "framemd5", "md5", "crc",
];
PARSERS :: string.[
    "h264", "hevc", "vp8", "vp9", "av1", "mpeg4video", "mpegvideo", "h263", "mjpeg", "aac", "aac_latm", "mpegaudio", "flac", "vorbis", "opus", "ac3", "png", "gif", "bmp", "pnm", "qoi", "webp", "dnxhd",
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
    // With forward slashes on Windows too: it goes into a pkg-config file and through bash, where backslashes are escapes.
    root = replace(get_working_directory(), "\\", "/");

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
    output := tprint("%/lib/%/%", root, platform, name);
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

    triple := ifx cross_arm then "aarch64-linux-gnu.2.28" else "x86_64-linux-gnu.2.28";
    zig_triple := ifx use_zig then triple else "";

    build := tprint("%/build-%", work, platform);
    delete_directory(build);
    make_directory_if_it_does_not_exist(build, recursive = true);

    // zlib and dav1d go here, for FFmpeg's configure to find through pkg-config, looking nowhere else.
    deps := tprint("%/%/deps", root, build);
    zlib_names := build_zlib(work, deps, zig_triple);
    build_dav1d(work, root, build, deps, jobs, msys2, zig_triple, cross_arm);
    pkg_config_dir := tprint("%/lib/pkgconfig", deps);

    configure: [..] string;
    array_add(*configure, "--prefix=inst", "--enable-static", "--disable-shared", "--enable-pic");
    array_add(*configure, "--disable-programs", "--disable-doc", "--disable-debug", "--disable-stripping");
    array_add(*configure, "--disable-network", "--disable-avdevice", "--pkg-config=pkg-config", "--pkg-config-flags=--static");
    // Everything off, then the chosen components. autodetect covers iconv, xlib, sdl2, vaapi, vdpau, the Apple frameworks
    // and Windows media APIs. The rest of the list says the same thing out loud. zlib and dav1d are the only externals.
    array_add(*configure, "--disable-everything", "--disable-autodetect", "--disable-hwaccels");
    array_add(*configure, "--disable-xlib", "--disable-sdl2", "--disable-vaapi", "--disable-vdpau", "--disable-bzlib", "--disable-lzma", "--disable-iconv");
    array_add(*configure, "--enable-zlib", "--enable-libdav1d");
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
        array_add(*configure, tprint("--cc=zig cc -target %", triple), "--ar=zig ar", "--ranlib=zig ranlib", "--host-cc=cc");
        array_add(*configure, "--extra-cflags=-fno-sanitize=undefined -fno-stack-protector -g0");
        if cross_arm array_add(*configure, "--enable-cross-compile", "--arch=aarch64", "--target-os=linux");
    }
    // Windows' MSVC builds don't use ccache. meson finds it by itself.
    #if OS != .WINDOWS if !use_zig && environment_variable("JAI_LIBS_CCACHE") == "1" array_add(*configure, "--cc=ccache cc");
    #if OS == .MACOS {
        array_add(*configure, "--extra-cflags=-mmacosx-version-min=11.0", "--extra-ldflags=-mmacosx-version-min=11.0");
    }
    #if OS == .WINDOWS {
        // -MD, not /MD: MSYS2 rewrites arguments that look like paths. jaic's MSVC links use the DLL CRT.
        array_add(*configure, "--toolchain=msvc", "--arch=x86_64", "--extra-cflags=-MD");
    }

    #if OS == .WINDOWS {
        // pkg-config, being MSYS2's, reads its folder list as colon-separated, so that one takes an MSYS2 path.
        // Everything runs in one MSYS2 bash: the inherited PATH has MSVC, and /usr/bin has make and friends. The
        // MSYS2 link.exe does not matter here because FFmpeg's compat/windows/mslink picks the one next to cl.
        command: String_Builder;
        print_to_builder(*command, "set -e; export PATH=\"/usr/bin:$PATH:/mingw64/bin\"; export PKG_CONFIG_PATH=; export PKG_CONFIG_LIBDIR=\"$(cygpath -u '%')\"; bash ../%/configure", pkg_config_dir, source_name);
        for configure print_to_builder(*command, " '%'", it);
        print_to_builder(*command, " || { tail -n 60 ffbuild/config.log; exit 1; }; make -j% && make install", jobs);
        // From a file: at about 8500 characters, this came through `bash -c` with an unmatched quote. The cause wasn't found.
        if !write_entire_file(tprint("%/build.sh", build), builder_to_string(*command)) die("cannot write %/build.sh", build);
        run(tprint("%/usr/bin/bash.exe", msys2), "build.sh", cwd = build);
    } else {
        args: [..] string;
        array_add(*args, "env", "PKG_CONFIG_PATH=", tprint("PKG_CONFIG_LIBDIR=%", pkg_config_dir), "bash", tprint("../%/configure", source_name));
        array_add(*args, ..configure);
        run(..args, cwd = build);
        if use_zig {
            // configure's link test finds the old sysctl symbol at this glibc floor, but zig's headers don't have the header.
            config_path := tprint("%/config.h", build);
            config, ok := read_entire_file(config_path);
            if !ok die("cannot read %", config_path);
            write_entire_file(config_path, replace(config, "#define HAVE_SYSCTL 1", "#define HAVE_SYSCTL 0"));
        }
        #if OS == .LINUX {
            // Dividing a 128-bit number is a call into libgcc. Without the type, libavutil/int128.h uses FFmpeg's own AVInteger, as it does with
            // MSVC. Only libswscale/rational64.c uses either. See check_needs_no_libgcc. configure has no option for it.
            int128_path := tprint("%/config.h", build);
            int128_config, int128_ok := read_entire_file(int128_path);
            if !int128_ok || !contains(int128_config, "#define HAVE_INT128 ") die("% has no HAVE_INT128: look at libavutil/int128.h for how this version decides", int128_path);
            write_entire_file(int128_path, replace(int128_config, "#define HAVE_INT128 1", "#define HAVE_INT128 0"));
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
        array_add(*merge, tprint("%/lib/z.lib", deps), tprint("%/lib/dav1d.lib", deps));
        run(..merge);
    } else #if OS == .MACOS {
        merge: [..] string;
        array_add(*merge, "libtool", "-static", "-no_warning_for_no_symbols", "-o", output);
        for LIBRARIES array_add(*merge, tprint("%/lib%.a", inst, it));
        array_add(*merge, tprint("%/lib/libz.a", deps), tprint("%/lib/libdav1d.a", deps));
        run(..merge);
    } else {
        // An MRI script, because extracting and re-adding members would lose those with the same base name.
        script: String_Builder;
        print_to_builder(*script, "create %\n", output);
        for LIBRARIES print_to_builder(*script, "addlib %/lib%.a\n", inst, it);
        print_to_builder(*script, "addlib %/lib/libz.a\naddlib %/lib/libdav1d.a\n", deps, deps);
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
        make_directory_if_it_does_not_exist("vendor/licenses", recursive = true);
        copy_file(tprint("%/zlib-%/LICENSE", work, ZLIB_VERSION), "vendor/licenses/zlib-LICENSE");
        dav1d_source := tprint("%/dav1d-%", work, DAV1D_VERSION);
        copy_file(tprint("%/COPYING", dav1d_source), "vendor/licenses/dav1d-COPYING");
        copy_file(tprint("%/doc/PATENTS", dav1d_source), "vendor/licenses/dav1d-PATENTS");
        // The one file in the x64 assembly with its own terms. They're at the top of it, up to the first blank line.
        x86inc, x86inc_ok := read_entire_file(tprint("%/src/ext/x86/x86inc.asm", dav1d_source));
        if !x86inc_ok die("cannot read x86inc.asm");
        found, notice := split_from_left(replace(x86inc, "\r\n", "\n"), "\n\n");
        if !found || !contains(notice, "Permission to use") die("x86inc.asm's notice isn't where it was");
        write_entire_file("vendor/licenses/dav1d-x86inc-ISC.txt", tprint("%\n", notice));
    }

    // What the libraries say they need from the system. c/link.jai has to cover this, so it's worth seeing in CI logs.
    config, config_ok := read_entire_file(tprint("%/ffbuild/config.mak", build));
    if config_ok for line: split(config, "\n") {
        for LIBRARIES if begins_with(line, tprint("EXTRALIBS-%=", it)) print("%\n", line);
    }
    check_build(build);
    check_archive(output, msys2, zlib_names);
    if platform == "linux-x64" check_needs_no_libgcc(output);
    print("wrote %\n", output);
}

// zlib, compiled here into <deps>/lib under names no other library in a program has, with a pkg-config file for FFmpeg.
// Returns the names it would have had, for check_archive. Dies on anything that keeps an ordinary zlib name.
build_zlib :: (work: string, deps: string, zig_triple: string) -> [] string {
    source := tprint("%/zlib-%", work, ZLIB_VERSION);
    if !file_exists(tprint("%/zlib.h", source)) fetch_and_unpack(ZLIB_URL, ZLIB_SHA256, tprint("%/zlib-%.tar.gz", work, ZLIB_VERSION), work);
    names := prefix_zlib_names(source);

    sources: [..] string;
    for ZLIB_SOURCES array_add(*sources, tprint("%/%.c", source, it));
    objects_dir := tprint("%/zlib-objects", deps);
    objects: [] string;
    if zig_triple {
        built: [..] string;
        make_directory_if_it_does_not_exist(objects_dir, recursive = true);
        for sources {
            object := tprint("%/%.o", objects_dir, ZLIB_SOURCES[it_index]);
            run("zig", "cc", "-target", zig_triple, "-c", "-O3", "-fPIC", "-fno-sanitize=undefined", "-fno-stack-protector", "-g0", "-DHAVE_HIDDEN", "-o", object, it);
            array_add(*built, object);
        }
        objects = built;
    } else {
        #if OS == .WINDOWS flags: [] string;
        else flags := string.["-DHAVE_HIDDEN"];   // what zlib's own configure sets: internal functions stay out of a .so
        objects = compile_c(sources, objects_dir, flags);
    }
    #if OS == .WINDOWS archive := tprint("%/lib/z.lib", deps);
    else archive := tprint("%/lib/libz.a", deps);
    archive_objects(objects, archive);

    make_directory_if_it_does_not_exist(tprint("%/include", deps), recursive = true);
    make_directory_if_it_does_not_exist(tprint("%/lib/pkgconfig", deps), recursive = true);
    copy_file(tprint("%/zlib.h", source), tprint("%/include/zlib.h", deps));
    copy_file(tprint("%/zconf.h", source), tprint("%/include/zconf.h", deps));
    write_entire_file(tprint("%/lib/pkgconfig/zlib.pc", deps), tprint("Name: zlib\nDescription: zlib, with private names\nVersion: %\nLibs: -L%/lib -lz\nCflags: -I%/include\n", ZLIB_VERSION, deps, deps));
    return names;
}

// Other libraries in one program can hold a zlib too, and a static link would quietly bind FFmpeg to whichever came first.
// zlib's own Z_PREFIX isn't enough: git2's Windows archive already has z_ names. So this edits the unpacked zconf.h, as zlib's
// `configure --zprefix` does, turning Z_PREFIX on, and adds a second step from each z_ name to ZLIB_PREFIX. It works on every
// compiler, unlike objcopy, and needs nothing from whoever includes zlib.h. The upstream archive stays as it was.
prefix_zlib_names :: (source: string) -> [] string {
    MARKER :: "jai-libs: names private to this archive";
    // Macros in zlib.h taking arguments, for z_ alone. Their _ forms are the linked ones, and are renamed.
    MACROS :: string.["z_deflateInit", "z_deflateInit2", "z_inflateInit", "z_inflateInit2", "z_inflateBackInit", "z_gzgetc"];
    path := tprint("%/zconf.h", source);
    text, ok := read_entire_file(path);
    if !ok die("cannot read %", path);
    if contains(text, MARKER) {
        // Already edited, in an earlier run. The names are still on their lines.
    } else if !contains(text, "#ifdef Z_PREFIX ") die("zconf.h has changed: no #ifdef Z_PREFIX");

    original: [..] string;
    extra: String_Builder;
    print_to_builder(*extra, "#  define Z_PREFIX_SET\n/* % */\n", MARKER);
    in_block := false;
    for line: split(text, "\n") {
        // The block runs from Z_PREFIX_SET to the first #endif in the first column. Later z_ lines, such as z_off_t, are types.
        if contains(line, "define Z_PREFIX_SET") { in_block = true; continue; }
        if !in_block continue;
        if begins_with(line, "#endif") break;
        words: [..] string;
        for split(trim(line), " ") if it array_add(*words, it);
        if words.count < 4 || words[0] != "#" || words[1] != "define" || !begins_with(words[3], "z_") continue;
        array_add(*original, words[2]);
        array_add(*original, words[3]);
        is_macro := false;
        for MACROS if it == words[3] is_macro = true;
        if !is_macro print_to_builder(*extra, "#  define % %\n", words[3], tprint("%0%", ZLIB_PREFIX, slice(words[3], 2, words[3].count - 2)));
    }
    // Linked, and not in zlib's own list.
    print_to_builder(*extra, "#  define z_errmsg %0errmsg\n", ZLIB_PREFIX);
    if original.count < 100 die("zconf.h has changed: only % names found", original.count / 2);
    if !contains(text, MARKER) {
        text = replace(text, "#ifdef Z_PREFIX ", "#if 1 /* was #ifdef Z_PREFIX */ ");
        text = replace(text, "#  define Z_PREFIX_SET\n", builder_to_string(*extra));
        if !write_entire_file(path, text) die("cannot write %", path);
    }
    return original;
}

// dav1d, by its own meson, into <deps>. Assembly is on: x86inc-based NASM on x64 (MSVC too), and .S through the C compiler on ARM.
build_dav1d :: (work: string, root: string, build: string, deps: string, jobs: string, msys2: string, zig_triple: string, cross_arm: bool) {
    name := tprint("dav1d-%", DAV1D_VERSION);
    source := tprint("%/%", work, name);
    if !file_exists(tprint("%/meson.build", source)) {
        file := tprint("%.tar.xz", name);
        cache := tprint("%/%", work, file);
        if !file_exists(cache) download(DAV1D_URL, cache);
        bytes, ok := read_entire_file(cache);
        if !ok die("cannot read %", cache);
        actual := sha256_hex(cast([] u8) bytes);
        if actual != DAV1D_SHA256 {
            if !is_offline() file_delete(cache);
            die("sha256 mismatch for %: expected %, got %", DAV1D_URL, DAV1D_SHA256, actual);
        }
        // Extensions/Archive has no xz.
        #if OS == .WINDOWS run(tprint("%/usr/bin/bash.exe", msys2), "-c", tprint("export PATH=/usr/bin:$PATH; tar xJf %", file), cwd = work);
        else run("tar", "xJf", file, cwd = work);
    }

    meson_build := tprint("%/%/dav1d", root, build);
    setup: [..] string;
    array_add(*setup, "meson", "setup", meson_build, tprint("%/%", root, source), tprint("--prefix=%", deps), "--libdir=lib", "--buildtype=release", "--default-library=static");
    array_add(*setup, "-Denable_asm=true", "-Denable_tools=false", "-Denable_tests=false", "-Denable_examples=false", "-Denable_docs=false", "-Dbitdepths=8,16", "-Dxxhash_muxer=disabled");
    if zig_triple {
        cpu := ifx cross_arm then "aarch64" else "x86_64";
        cross := tprint("%.cross", meson_build);
        make_directory_if_it_does_not_exist(path_strip_filename(cross), recursive = true);
        write_entire_file(cross, tprint(#string END
[binaries]
c = ['zig', 'cc', '-target', '%1']
ar = ['zig', 'ar']
ranlib = ['zig', 'ranlib']
strip = 'strip'
[built-in options]
c_args = ['-fno-sanitize=undefined', '-fno-stack-protector', '-g0']
[host_machine]
system = 'linux'
cpu_family = '%2'
cpu = '%2'
endian = 'little'
END, zig_triple, cpu));
        array_add(*setup, "--cross-file", cross);
    }
    #if OS == .MACOS array_add(*setup, "-Dc_args=-mmacosx-version-min=11.0", "-Dc_link_args=-mmacosx-version-min=11.0");
    #if OS == .WINDOWS {
        // Run from the developer prompt's PATH, not MSYS2's bash, where `link` is the wrong one. nasm is MSYS2's.
        native := tprint("%.native", meson_build);
        make_directory_if_it_does_not_exist(path_strip_filename(native), recursive = true);
        write_entire_file(native, tprint("[binaries]\nc = 'cl'\nnasm = '%/mingw64/bin/nasm.exe'\n", msys2));
        array_add(*setup, "--native-file", native, "-Db_vscrt=md");
    }
    run(..setup);
    run("ninja", "-C", meson_build, tprint("-j%", jobs), "install");
    // FFmpeg's configure asks MSVC's linker for dav1d.lib, and meson names a static library libdav1d.a whatever the compiler.
    #if OS == .WINDOWS copy_file(tprint("%/lib/libdav1d.a", deps), tprint("%/lib/dav1d.lib", deps));
}

// What was asked for has to be what was configured: no silent loss of a feature, nothing that changes the license.
check_build :: (build: string) {
    path := tprint("%/config.h and config_components.h", build);
    general, ok := read_entire_file(tprint("%/config.h", build));
    components, components_ok := read_entire_file(tprint("%/config_components.h", build));
    if !ok || !components_ok die("cannot read %", path);
    config := tprint("%\n%", general, components);
    for string.["CONFIG_ZLIB 1", "CONFIG_LIBDAV1D 1", "CONFIG_LIBDAV1D_DECODER 1", "CONFIG_HLS_MUXER 1", "CONFIG_PNG_DECODER 1", "CONFIG_PNG_ENCODER 1", "CONFIG_GPL 0", "CONFIG_NONFREE 0", "CONFIG_VERSION3 0", "CONFIG_NETWORK 0"] {
        if !contains(config, tprint("#define %\n", it)) die("configure didn't give %, in %", it, path);
    }
}

// Looks at the finished archive's symbols: nothing may keep a zlib name, and dav1d's assembly has to be there.
check_archive :: (output: string, msys2: string, zlib_names: [] string) {
    names: String_Builder;
    append(*names, "z_[A-Za-z0-9_]+");
    for zlib_names if !begins_with(it, "z_") print_to_builder(*names, "|%", it);
    assembly := ifx CPU == .ARM64 then "neon" else "avx2";
    // Which CPU the archive is for isn't always this machine's: -- zig-arm64.
    if contains(output, "arm64") assembly = "neon";
    #if OS == .WINDOWS symbols := tprint("dumpbin -nologo -linkermember:1 '%'", output);
    else #if OS == .MACOS symbols := tprint("nm -gU '%' 2>/dev/null", output);
    else symbols := tprint("nm -g --defined-only '%' 2>/dev/null", output);
    bad_filter := tprint("grep -E ' _?(%)$' | sort -u", builder_to_string(*names));
    assembly_filter := tprint("grep -cE ' _?dav1d_[a-zA-Z0-9_]+_%$'", assembly);
    private_filter := tprint("grep -cE ' _?%[a-zA-Z0-9_]+$'", ZLIB_PREFIX);

    bad := shell_output(tprint("% | %", symbols, bad_filter), msys2);
    if trim(bad) die("the archive defines names another library's zlib could have:\n%", bad);
    private_count := string_to_int(trim(shell_output(tprint("% | %", symbols, private_filter), msys2)));
    if private_count == 0 die("the archive holds no zlib under %", ZLIB_PREFIX);
    assembly_count := string_to_int(trim(shell_output(tprint("% | %", symbols, assembly_filter), msys2)));
    if assembly_count == 0 die("the archive holds no dav1d assembly (_%)", assembly);
    print("archive: % zlib names, all under %; % dav1d assembly functions (_%)\n", private_count, ZLIB_PREFIX, assembly_count, assembly);
}

shell_output :: (command: string, msys2: string) -> string {
    #if OS == .WINDOWS {
        result, out, err := run_command(tprint("%/usr/bin/bash.exe", msys2), "-c", tprint("export PATH=\"/usr/bin:$PATH\"; %", command), capture_and_return_output = true);
    } else {
        result, out, err := run_command("sh", "-c", command, capture_and_return_output = true);
    }
    if result.type != .EXITED die("% didn't finish: %", command, err);
    return out;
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
