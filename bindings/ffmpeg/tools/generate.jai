// Regenerates c/module.jai from vendor/include. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";

HEADERS :: string.[
    "libavformat/avformat.h", "libavformat/avio.h",
    "libavcodec/avcodec.h", "libavcodec/bsf.h",
    "libavfilter/avfilter.h", "libavfilter/buffersink.h", "libavfilter/buffersrc.h",
    "libswscale/swscale.h", "libswresample/swresample.h",
    "libavutil/avutil.h", "libavutil/audio_fifo.h", "libavutil/channel_layout.h", "libavutil/dict.h", "libavutil/error.h",
    "libavutil/frame.h", "libavutil/imgutils.h", "libavutil/log.h", "libavutil/mathematics.h", "libavutil/mem.h",
    "libavutil/opt.h", "libavutil/pixdesc.h", "libavutil/pixfmt.h", "libavutil/rational.h", "libavutil/samplefmt.h",
];

// Words the generator leaves as parameter names in function-pointer fields but which are keywords here (guide 2.5).
KEYWORDS :: string.["context", "type_info", "is_constant", "size_of", "type_of", "code_of", "initializer_of", "align_of", "offset_of"];

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/ffmpeg";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libffmpeg";
    else #if OS == .LINUX archive := "lib/linux-arm64/libffmpeg";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libffmpeg";
    else archive := "lib/macos-x64/libffmpeg";
    // The name carries a path on purpose: a bare name would also match a system library.
    array_add(*o.libraries, .{ filename = archive, identifier = "ffmpeg_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    for HEADERS array_add(*o.source_files, tprint("vendor/include/%", it));
    o.visitor = visit;
    o.footer = #string END
// `unsigned long` is 32 bits on Windows, which moves AVIOContext's later fields. See tools/generate.jai.
#if OS == .WINDOWS C_ulong :: u32; else C_ulong :: u64;
#if OS == .WINDOWS {
    #assert(size_of(AVIOContext) == 200);
    #assert(offset_of(AVIOContext, "checksum") == 100);
    #assert(offset_of(AVIOContext, "checksum_ptr") == 104);
    #assert(offset_of(AVIOContext, "update_checksum") == 112);
    #assert(offset_of(AVIOContext, "seekable") == 136);
    #assert(offset_of(AVIOContext, "bytes_written") == 192);
}
FILE :: struct {}   // opaque; only used as a pointer
#load "c_extra.jai";
#scope_file
#load "link.jai";
END;
    builder := generate_bindings(o);
    text := builder_to_string(*builder);
    if !text.count {
        print("generation failed\n");
        exit(1);
    }

    for KEYWORDS {
        text = replace(text, tprint("(%:", it), tprint("(%_:", it));
        text = replace(text, tprint(", %:", it), tprint(", %_:", it));
    }
    write_entire_file(".build/c_raw.jai", text); // before the patches below, for looking at when one fails
    // AVIOContext is the only public use of C `long`. It changes the layout on Windows: `checksum` is 4 bytes there,
    // so it fits straight after an int and every later field moves up by 8 (guide 5.4). The generated layout checks are
    // for this host, so they apply off Windows, and the footer has the Windows numbers.
    text = expect_replace(text, " checksum: u64;", " checksum: C_ulong;");
    text = expect_replace(text, "update_checksum: (checksum: u64, buf: *u8, size: u32) -> u64 #c_call;", "update_checksum: (checksum: C_ulong, buf: *u8, size: u32) -> C_ulong #c_call;");
    text = expect_replace(text, "#assert(size_of(AVIOContext)", "#if OS != .WINDOWS #assert(size_of(AVIOContext)");
    text = expect_replace(text, "#assert(offset_of(AVIOContext,", "#if OS != .WINDOWS #assert(offset_of(AVIOContext,");
    // A header's comment names a section of an ASS file in brackets, which `jacket doc` would read as a doc link.
    text = expect_replace(text, "plus the [Events] line and", "plus the `[Events]` line and");
    text = drop_align_on_procedure_fields(text);
    if !write_entire_file("c/module.jai", text) {
        print("cannot write c/module.jai\n");
        exit(1);
    }
}

expect_replace :: (text: string, old: string, new: string) -> string {
    if !contains(text, old) {
        print("generate.jai: expected to find: %\n", old);
        exit(1);
    }
    return replace(text, old, new);
}

visit :: (decl: *Declaration, parent: *Declaration) -> Declaration_Visit_Result {
    return .RECURSE;
}

// The official Jai compiler rejects `#align` on a procedure-typed field ("Invalid directive in procedure header"), which
// Bindings_Generator writes on a struct's first member when the C struct has an explicit alignment. A function pointer is
// 8-byte aligned anyway on every platform this repository targets, so dropping it moves nothing.
drop_align_on_procedure_fields :: (text: string) -> string {
    lines := split(text, "\n");
    for * line: lines {
        at := find_index_from_left(line.*, " #c_call #align ");
        if at < 0 || !ends_with(line.*, ";") continue;
        line.* = tprint("% #c_call;", slice(line.*, 0, at));
    }
    return join(..lines, separator = "\n");
}
