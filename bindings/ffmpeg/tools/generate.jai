// Regenerates c/module.jai from vendor/include. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as `#align` on a procedure-typed field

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
#scope_export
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
    // Channel masks are uint64_t in C. Without the type, a variable made from them is an s64, which no FFmpeg call takes.
    text = type_channel_masks(text);
    // `((int64_t)UINT64_C(0x8000000000000000))`, which the generator leaves out. In two steps, since the official compiler
    // checks 9223372036854775808 against an s64 before it looks at the minus.
    if contains(text, "\nAV_NOPTS_VALUE ::") {
        print("generate.jai: the generator writes AV_NOPTS_VALUE now, so take it out of here\n");
        exit(1);
    }
    text = expect_replace(text, "\nAV_TIME_BASE ::", "\n// Undefined timestamp value.\nAV_NOPTS_VALUE :: cast(s64) (-9223372036854775807 - 1);\nAV_TIME_BASE ::");
    // The official compiler hasn't been seen to take `*struct { ... }` as a member's type, so this one gets a name.
    text = name_tile_offsets(text);
    // A header's comment names a section of an ASS file in brackets, which `jacket doc` would read as a doc link.
    text = expect_replace(text, "plus the [Events] line and", "plus the `[Events]` line and");
    Translate.write_generated("c/module.jai", text);
}

type_channel_masks :: (text: string) -> string {
    out: String_Builder;
    count := 0;
    for line: split(text, "\n") {
        if it_index append(*out, "\n");
        found, name, rest := split_from_left(line, " :: ");
        ends := find_index_from_left(rest, ";");
        if found && begins_with(name, "AV_CH_") && rest.count && is_digit(rest[0]) && ends > 0 {
            print_to_builder(*out, "% :: cast(u64) (%)%", name, slice(rest, 0, ends), slice(rest, ends, rest.count - ends));
            count += 1;
        } else append(*out, line);
    }
    if count < 30 {
        print("generate.jai: only % channel masks found\n", count);
        exit(1);
    }
    return builder_to_string(*out);
}

name_tile_offsets :: (text: string) -> string {
    MEMBER :: "\n offsets: *struct {";
    begins := find_index_from_left(text, "\nAVStreamGroupTileGrid :: struct {");
    starts := ifx begins < 0 then -1 else find_index_from_left(text, MEMBER, begins);
    ends := ifx starts < 0 then -1 else find_index_from_left(text, "\n };", starts);
    // The first "}" at the start of a line ends the grid, so a member after it is another struct's.
    grid_ends := ifx ends < 0 then -1 else find_index_from_left(text, "\n}", begins);
    if grid_ends < ends || ends < 0 {
        print("generate.jai: AVStreamGroupTileGrid's offsets aren't as expected\n");
        exit(1);
    }
    body := slice(text, starts + MEMBER.count, ends - starts - MEMBER.count);
    after_member := ends + "\n };".count;
    after_grid := grid_ends + "\n}".count;
    return join(slice(text, 0, starts), "\n offsets: *AVStreamGroupTileGrid_Offset;", slice(text, after_member, after_grid - after_member),
        "\nAVStreamGroupTileGrid_Offset :: struct {", body, "\n}", slice(text, after_grid, text.count - after_grid));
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
