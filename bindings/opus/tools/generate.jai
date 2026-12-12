// Regenerates c/module.jai from the headers in vendor/include/ and tools/opus_shim.h. Maintainers only; consumers
// never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// Left out: opus's variadic `*_ctl` functions, which module.jai reaches through the fixed-arity ones in
// tools/opus_shim.c, and opusfile's URL functions, which live in libopusurl, not built here.
//
// ogg.h's structs have `long` fields, which are 64 bits on Linux and macOS but 32 on Windows. The generated text names
// them `C_Long` instead, defined per platform at the end. Nothing else that's bound here uses `long`.
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";

visitor :: (decl: *Declaration, parent: *Declaration) -> Declaration_Visit_Result {
    if !parent && decl.kind == .FUNCTION {
        name := decl.name;
        if ends_with(name, "_ctl") || contains(name, "_url") decl.decl_flags |= .OMIT_FROM_OUTPUT;
    }
    return .RECURSE;
}

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/opus";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libopus";
    else #if OS == .LINUX archive := "lib/linux-arm64/libopus";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libopus";
    else archive := "lib/macos-x64/libopus";
    // The name carries a path on purpose: a bare name would also match a system libopus.
    array_add(*o.libraries, .{filename = archive, identifier = "opus_lib"});
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.include_paths, "tools");
    for string.["vendor/include/opus.h", "vendor/include/opus_multistream.h", "vendor/include/opus_projection.h",
                "vendor/include/opusfile.h", "tools/opus_shim.h"]
        array_add(*o.source_files, it);
    o.generate_compile_time_struct_checks = false;
    o.try_to_preserve_comments = false; // The headers' Doxygen comments are long, and on opus-codec.org.
    o.visitor = visitor;
    o.footer = FOOTER;
    #if OS == .WINDOWS #assert false "generate on a 64-bit Unix host: the rewrite of `long` below expects s64";
    if !generate_bindings(o, "c/module.jai") exit(1);
    name_longs("c/module.jai");
}

FOOTER :: #string END
#scope_export
// C's `long`: 32 bits on Windows, 64 elsewhere.
#if OS == .WINDOWS C_Long :: s32; else C_Long :: s64;

#scope_file
#load "link.jai";
END

// The structs of ogg.h with `long` fields, and how many each has. In these, whatever else is 64 bits is an `ogg_int64_t` or a pointer.
OGG_STRUCTS :: string.["oggpack_buffer", "ogg_page", "ogg_stream_state", "ogg_packet"];
OGG_LONGS :: int.[2, 2, 9, 3];

name_longs :: (path: string) {
    text, ok := read_entire_file(path);
    if !ok {
        print("cannot read %\n", path);
        exit(1);
    }
    lines := split(text, "\n");
    for name: OGG_STRUCTS {
        replaced := 0;
        inside := false;
        for * line: lines {
            if line.* == tprint("% :: struct {", name) { inside = true; continue; }
            if !inside continue;
            if line.* == "}" break;
            at := find_index_from_left(line.*, ": s64");
            if at < 0 continue;
            line.* = tprint("%: C_Long%", slice(line.*, 0, at), slice(line.*, at + 5, line.count - at - 5));
            replaced += 1;
        }
        if replaced != OGG_LONGS[it_index] {
            print("expected % longs in %, found %: look at ogg.h\n", OGG_LONGS[it_index], name, replaced);
            exit(1);
        }
    }
    if !write_entire_file(path, join(..lines, separator = "\n")) exit(1);
}
