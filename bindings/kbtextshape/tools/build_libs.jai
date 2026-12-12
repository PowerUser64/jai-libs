// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
// Needs a C compiler on PATH (cc, or cl + lib from a Visual Studio prompt on Windows).
//
// kb_text_shape is one header. The archive is that header compiled once with KB_TEXT_SHAPE_IMPLEMENTATION defined.
//
// Two changes to how it finds breaks, in a copy of the header that is compiled instead (`keep_emoji_whole`). vendor/include
// keeps upstream's own. Without them, 1,555 of the 5,225 emoji in Unicode 17's emoji-test.txt got a break inside.
//   Graphemes (UAX #29, GB11). An emoji after a joiner went back to the start state rather than to the one for an emoji, so
//     a second joiner linked nothing. This is the change of upstream's pull request #114, by Kelimion, open on 2026-12-11:
//     https://github.com/JimmyLefevre/kb/pull/114. kb_text_shape is under the zlib license, and so is the change.
//   Lines (UAX #14, LB8a: no break after a joiner). "No break here" was noted for every character, but the breaks themselves
//     only for those that aren't skipped, as joiners and U+FE0F are. So after a skipped character, the note was one
//     place off. This change is ours.
#load "../../../tools/build_common.jai";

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
    if !write_entire_file(changed, keep_emoji_whole(bytes)) die("cannot write %", changed);
    source := tprint("%/kbtextshape.c", work);
    if !write_entire_file(source, "#define KB_TEXT_SHAPE_IMPLEMENTATION\n#include \"kb_text_shape_changed.h\"\n") die("cannot write %", source);

    flags: [..] string;
    #if OS == .WINDOWS array_add(*flags, "/DNDEBUG");
    else array_add(*flags, "-DNDEBUG");
    objects := compile_c(.[source], tprint("%/obj", work), flags);
    archive_objects(objects, output);
    print("wrote %\n", output);
}

// The header with the changes described at the top of this file.
keep_emoji_whole :: (header: string) -> string {
    // The row is for an emoji coming in, and the column that changes for the state "emoji, extends, joiner".
    GRAPHEMES       :: "  /* 16 */ {24,24,24,24,24,24,24,16,24,24, 0,24, 8},\n";
    GRAPHEMES_FIXED :: "  /* 16 */ {24,24,24,24,24,24,24,16,24,24, 8,24, 8}, // jai-libs: upstream's pull request #114; state 10 gave 0\n";
    LINES       :: "      State->LineBreak3PositionOffset += (kbts_s16)(PositionOffset3 - PositionOffset2);\n";
    LINES_FIXED :: #string END
      State->LineBreak3PositionOffset += (kbts_s16)(PositionOffset3 - PositionOffset2);
      // jai-libs: LineBreaks doesn't shift for a skipped character, so this mustn't either. Only the place after it is new.
      LineUnbreaksAsync = (State->LineUnbreaksAsync & ~(kbts_u64)0xFFFF) | (LineUnbreaksAsync & 0xFFFF);
END;
    MARK :: "// Changed by jai-libs: see keep_emoji_whole in its bindings/kbtextshape/tools/build_libs.jai. This isn't the original file.\n";
    text := replace_once(header, GRAPHEMES, GRAPHEMES_FIXED);
    return join(MARK, replace_once(text, LINES, LINES_FIXED));
}

// Stops the build if `before` isn't there exactly once, so that an upgrade can't silently leave a change out.
replace_once :: (text: string, before: string, after: string) -> string {
    found, left, right := split_from_left(text, before);
    if !found || contains(right, before) die("kb_text_shape.h changed upstream: expected this once:\n%", before);
    return join(left, after, right);
}
