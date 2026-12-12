// Regenerates c/module.jai from vendor/include/rnnoise.h and vendor/include/rnnoise_jai.h. Maintainers only;
// consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai).
//
// Two fixes to the generated text: rnnoise.h declares `rnnoise_get_size()` and `rnnoise_get_frame_size()` with empty
// parentheses, which C reads as "any arguments", and the generator as `..Any`; they take none. And `FILE`, from
// <stdio.h>, is declared here as an opaque struct, since system headers are left out.
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/rnnoise";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/librnnoise";
    else #if OS == .LINUX archive := "lib/linux-arm64/librnnoise";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/librnnoise";
    else archive := "lib/macos-x64/librnnoise";
    // The name carries a path on purpose: a bare name would also match a system librnnoise.
    array_add(*o.libraries, .{ filename = archive, identifier = "rnnoise_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/rnnoise.h");
    array_add(*o.source_files, "vendor/include/rnnoise_jai.h");
    o.footer = "#scope_export\n// C's FILE, from <stdio.h>: pointers only.\nFILE :: struct {}\n\n#scope_file\n#load \"link.jai\";\n";
    output := "c/module.jai";
    if !generate_bindings(o, output) exit(1);

    text, ok := read_entire_file(output);
    if !ok {
        print("cannot read %\n", output);
        exit(1);
    }
    text =, n := replace(text, "(varargs_0: ..Any)", "()");
    if n != 2 {
        print("expected 2 empty parameter lists, replaced %\n", n);
        exit(1);
    }
    write_entire_file(output, text);
}
