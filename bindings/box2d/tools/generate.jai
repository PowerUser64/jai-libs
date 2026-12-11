// Regenerates c/module.jai from vendor/include/box2d/box2d.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// The headers use no `long`, `wchar_t` or platform `#if`s in anything bound, so one file serves every platform; the
// layout asserts in it are checked on each one at compile time.
//
// After generating, b2Vec2 becomes Math's Vector2, which has the same layout (two float32s), so vectors pass straight
// between Jai and Box2D.
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/box2d";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libbox2d";
    else #if OS == .LINUX archive := "lib/linux-arm64/libbox2d";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libbox2d";
    else archive := "lib/macos-x64/libbox2d";
    // The name carries a path on purpose: a bare name would also match a system libbox2d.
    array_add(*o.libraries, .{ filename = archive, identifier = "box2d_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/box2d/box2d.h");
    array_add(*o.strip_prefixes, "b2_");
    array_add(*o.strip_prefixes, "b2");
    array_add(*o.strip_prefixes, "B2_");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    if !generate_bindings(o, "c/module.jai") exit(1);

    // Vec2 -> Vector2.
    text, ok := read_entire_file("c/module.jai");
    if !ok {
        print("cannot read c/module.jai\n");
        exit(1);
    }
    start := find_index_from_left(text, "Vec2 :: struct {");
    if start < 0 {
        print("no Vec2 struct in the output\n");
        exit(1);
    }
    end := find_index_from_left(text, "}\n", start);
    // Its size and offset asserts are left in place: they now check Vector2 against the C layout.
    text = tprint("%Vec2 :: Vector2;%", slice(text, 0, start), slice(text, end + 1, text.count - end - 1));
    // The generator keeps C's names inside initializers of static constants.
    text = replace(text, "b2Vec2.{", "Vec2.{");
    text = replace(text, "b2Rot.{", "Rot.{");
    // `context` is a keyword, and names a parameter of every callback type.
    // The generator already renames it to `_context` elsewhere.
    text = replace(text, ", context: *void", ", _context: *void");
    // An extern global loses #elsewhere and would silently read 0.
    fix_extern(*text, "lengthUnitsPerMeter: float32;", "lengthUnitsPerMeter: float32 #elsewhere box2d_lib \"b2_lengthUnitsPerMeter\";");
    // C's `{0}` zeroes every member: the null ids and the empty simplex cache. With one value for several members it's an
    // error once a compiler looks at the constant.
    text = replace(text, " : .{0};", " : .{};");
    text = tprint("#import \"Math\";\n\n%", text);
    text = drop_align_on_procedure_fields(text);
    write_entire_file("c/module.jai", text);
}

fix_extern :: (text: *string, from: string, to: string) {
    if find_index_from_left(text.*, from) < 0 {
        print("expected \"%\" in the output\n", from);
        exit(1);
    }
    text.* = replace(text.*, from, to);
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
