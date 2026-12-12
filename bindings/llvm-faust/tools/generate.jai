// Regenerates c/module.jai from vendor/include. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built archive for this host (tools/build_libs.jai). The llvm-c headers
// are identical on all five platforms and use no plain `long` or `wchar_t`, so one generated file serves them all.
#import "Basic";
#import "String";
#import "File";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as offset_of in the layout checks

// llvm-config.h describes the host it was configured on, so its macros must not reach a file shared by all platforms.
// The version macros are the same everywhere and stay.
omit_host_constants :: (decl: *Declaration, parent: *Declaration) -> Declaration_Visit_Result {
    if !parent && begins_with(decl.name, "LLVM_") && !begins_with(decl.name, "LLVM_VERSION_") decl.decl_flags |= .OMIT_FROM_OUTPUT;
    return .RECURSE;
}

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/llvm-faust";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libllvm-faust";
    else #if OS == .LINUX archive := "lib/linux-arm64/libllvm-faust";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libllvm-faust";
    else archive := "lib/macos-x64/libllvm-faust";
    array_add(*o.libraries, .{ filename = archive, identifier = "llvm_faust_lib" });
    o.generate_library_declarations = false; // c/link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    for string.["Analysis", "BitReader", "BitWriter", "Comdat", "Core", "DebugInfo", "Disassembler", "Error", "ErrorHandling",
                "ExecutionEngine", "IRReader", "LLJIT", "LLJITUtils", "Linker", "Object", "Orc", "OrcEE", "Support",
                "Target", "TargetMachine", "Types", "Transforms/PassBuilder"]
        array_add(*o.source_files, tprint("vendor/include/llvm-c/%.h", it));
    array_add(*o.strip_prefixes, "LLVM");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    o.try_to_preserve_comments = false;
    o.visitor = omit_host_constants;
    raw := Translate.raw_output();
    if !generate_bindings(o, raw) exit(1);
    add_short_enum_names(raw);
    rename_parameters(raw, .[
        .["(ContextRef: ContextRef,", "(Context: ContextRef,"], .[", Linkage: Linkage)", ", TheLinkage: Linkage)"], .[", UnnamedAddr: UnnamedAddr)", ", TheUnnamedAddr: UnnamedAddr)"],
        .[", ChecksumKind: ChecksumKind,", ", TheChecksumKind: ChecksumKind,"], .[", CodeModel: CodeModel)", ", TheCodeModel: CodeModel)"],
        // A field keeps its name, which users write, and its type gets a second one.
        .["\n CodeModel: CodeModel;", "\n CodeModel: CodeModel_Type;"], .["\nCodeModel :: enum", "\nCodeModel_Type :: CodeModel;\nCodeModel :: enum"],
    ]);
    Translate.write_generated_from("c/module.jai", raw);
}

// Enum members lose `LLVM` as everything else does, and keep C's name as a second one: `C.Opcode.Ret` and `C.Opcode.LLVMRet`. Jacket 0.45.0's generator no longer
// writes the first for most of them, so it's added here.
add_short_enum_names :: (path: string) {
    text, ok := read_entire_file(path);
    if !ok {
        print("cannot read %\n", path);
        exit(1);
    }
    lines := split(text, "\n");
    out: String_Builder;
    inside := false;
    members: [..] string;   // the names in this enum
    added := 0;
    for line: lines {
        if it_index append(*out, "\n");
        if contains(line, " :: enum") && ends_with(line, "{") {
            inside = true;
            array_reset_keeping_memory(*members);
            for i: it_index + 1..lines.count - 1 {
                if begins_with(trim(lines[i]), "}") break;
                found, name := split_from_left(trim(lines[i]), " :: ");
                if found array_add(*members, name);
            }
        } else if begins_with(trim(line), "}") inside = false;
        found, name, value := split_from_left(trim(line), " :: ");
        if inside && found && begins_with(name, "LLVM") && name.count > 4 && !is_digit(name[4]) {
            short := slice(name, 4, name.count - 4);
            if !array_find(members, short) {
                print_to_builder(*out, " % :: %\n % :: %;", short, value, name, short);
                added += 1;
                continue;
            }
        }
        append(*out, line);
    }
    if added < 400 {
        print("only % enum members got a short name: has the generator changed?\n", added);
        exit(1);
    }
    write_entire_file(path, builder_to_string(*out));
}

// The official Jai compiler refuses a parameter with the name of its own type, `device: *device`: "Attempt to use a value inside its own declaration" (round 9). So those
// get another name. The order of the parameters, and what C is called with, don't change.
rename_parameters :: (path: string, renames: [] [2] string) {
    text, ok := read_entire_file(path);
    if !ok {
        print("cannot read %\n", path);
        exit(1);
    }
    for renames {
        if !contains(text, it[0]) {
            print("expected \"%\" in the output\n", it[0]);
            exit(1);
        }
        text = replace(text, it[0], it[1]);
    }
    if !write_entire_file(path, text) exit(1);
}
