// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
// Needs a C compiler on PATH (cc, or cl + lib from a Visual Studio prompt on Windows).
//
// kb_text_shape is one header. The archive is that header compiled once with KB_TEXT_SHAPE_IMPLEMENTATION defined.
//
// It's a changed copy of the header that is compiled: header_changes.jai has the changes and why. vendor/include keeps upstream's own.
#load "../../../tools/build_common.jai";
#load "header_changes.jai";

VERSION :: "2.33";
COMMIT :: "0432c21056f56b14100ef9dfea96e4c66ed17085"; // "kb_text_shape 2.33" in github.com/JimmyLefevre/kb
URL :: #run tprint("https://raw.githubusercontent.com/JimmyLefevre/kb/%/kb_text_shape.h", COMMIT);
SHA256 :: "445ade728a3195e0abfa2ef3a2e3892ab9980e8d498a48c3baa415c915f4360b"; // of kb_text_shape.h itself

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);
    #if OS == .WINDOWS name := "kbtextshape.lib";
    else name := "libkbtextshape.a";
    output := tprint("lib/%/%", host_platform(), name);
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    header := tprint("%/kb_text_shape-%.h", work, COMMIT);
    if !file_exists(header) download(URL, header);
    bytes, ok := read_entire_file(header);
    if !ok die("cannot read %", header);
    actual := sha256_hex(cast([] u8) bytes);
    if actual != SHA256 {
        if !is_offline() file_delete(header);
        die("sha256 mismatch for %: expected %, got %", URL, SHA256, actual);
    }

    // The pinned header is also what tools/generate.jai reads.
    make_directory_if_it_does_not_exist("vendor/include", recursive = true);
    write_entire_file("vendor/include/kb_text_shape.h", bytes);

    changed := tprint("%/kb_text_shape_changed.h", work);
    if !write_entire_file(changed, change_header(bytes)) die("cannot write %", changed);
    source := tprint("%/kbtextshape.c", work);
    if !write_entire_file(source, "#define KB_TEXT_SHAPE_IMPLEMENTATION\n#include \"kb_text_shape_changed.h\"\n") die("cannot write %", source);

    flags: [..] string;
    #if OS == .WINDOWS array_add(*flags, "/DNDEBUG");
    else array_add(*flags, "-DNDEBUG");
    objects := compile_c(.[source], tprint("%/obj", work), flags);
    archive_objects(objects, output);
    // The official Jai compiler doesn't link the C compiler's own runtime library.
    if host_platform() == "linux-x64" check_needs_no_libgcc(output);
    print("wrote %\n", output);
}
