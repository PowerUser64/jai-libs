// The last stage of run_libs.jai: the compiler's own Bindings_Generator on our headers, and what it generates against our
// committed c/module.jai. See README.md, "The generator stage".
//
// The generated files go to .out/generated/ and are never printed. Nothing of the module itself is read or copied.

GENERATED_LIBRARIES :: string.["sherpa-onnx", "ebur128"];

Option :: struct {
    name: string;
    line: string;      // how our scripts set it, with the small test header's names
    present: string;   // text that must be in what's generated with it
    absent: string;    // and text that must not
    rejected: bool;    // asked, and the answer was no
}

options_to_try: [..] Option;

list_options :: () {
    add :: (name: string, line: string, present := "", absent := "") {
        o: Option;
        o.name = name; o.line = line; o.present = present; o.absent = absent;
        array_add(*options_to_try, o);
    }
    add("libraries", "array_add(*o.libraries, .{ filename = \"LIBRARY\", identifier = \"trial_lib\" });", "#foreign trial_lib");
    add("generate_library_declarations", "o.generate_library_declarations = false;", absent = "#library");
    add("strip_prefixes", "array_add(*o.strip_prefixes, \"trial_\");", "\npoint ::", "\ntrial_point ::");
    add("try_to_preserve_comments", "o.try_to_preserve_comments = false;", absent = "TRIAL COMMENT");
    add("extra_clang_arguments", "array_add(*o.extra_clang_arguments, \"-DTRIAL_EXTRA\");", "extra: s32");
    add("footer", "o.footer = \"TRIAL_FOOTER :: 1;\\n\";", "TRIAL_FOOTER :: 1;");
    add("add_generator_command", "o.add_generator_command = false;", absent = "HERE");
}

// ---- What the options do ----

try_the_generator :: (wanted: [] string) {
    list_options();
    work := tprint("%/generated_work", out);
    make_folder(work);
    make_folder(tprint("%/generated", out));
    folder := tprint("%/option_test", work);
    copy_folder(tprint("%generator/option_test", here), folder);
    c := compile("generator test archive", "", tprint("%build_c.jai", here), "-output_path", work_folder("generator test archive"),
        "-exe", "worker", "-", tprint("%/libtrial", folder), tprint("%/trial.c", folder));
    has_library := c.ok && file_exists(tprint("%/libtrial.a", folder));
    if !has_library info("generator: no test archive could be built, so the options that need one are skipped");

    // With nothing but the header. If this fails, the generator itself doesn't work here, and the rest says why no better.
    basic, reason := try_options(folder, "basic", .[], "trial_point ::", "");
    if basic pass("generator: generate_bindings with source_files and include_paths alone, on a small header, %", reason);
    else     fail("generator: generate_bindings with source_files and include_paths alone: %", reason);

    for * options_to_try {
        if it.name == "libraries" && !has_library { skipped_step("generator option %: needs the test archive", it.name); continue; }
        lines: [..] string;
        // With the library known, procedures are in the output, so that the other options have them to act on.
        if it.name != "libraries" && has_library && !options_to_try[0].rejected array_add(*lines, options_to_try[0].line);
        array_add(*lines, it.line);
        works, problem, asked := try_options(folder, it.name, lines, it.present, it.absent);
        // If not even the plain program works, or the failure isn't about our source or the output, nothing was learned about the option.
        if works pass("generator option %, %", it.name, problem);
        else if basic && asked { fail("generator option %: %", it.name, problem); it.rejected = true; }
        else not_asked("generator option %: %", it.name, problem);
    }

    for GENERATED_LIBRARIES {
        if wanted.count && !has(wanted, it) continue;
        if !file_exists(tprint("%generate/%", here, it)) { fail("generator %: its header isn't in the kit", it); continue; }
        generate_for(it);
    }
}

// The body of a program that runs the generator. Each is tried at compile time, and if that fails, as a compiled program.
PROGRAM :: #string END
// Written by run_libs.jai.
#import "Basic";
#import "Bindings_Generator";
#import "File_Utilities";

generate :: () {
    set_working_directory(#filepath);
    o: Generate_Bindings_Options;
%1
    print("@@lib generator started\n");
    if generate_bindings(o, "%2") print("@@lib generator true\n");
    else                          print("@@lib generator false\n");
}
END

AT_COMPILE_TIME :: #string END

#run {
    Trial_Compiler.set_build_options_dc(.{do_output = false});
    generate();
}
Trial_Compiler :: #import "Compiler";
main :: () {}
END

AS_A_PROGRAM :: #string END

main :: () { generate(); }
END

// Runs a generator both ways until one works. Our scripts don't print a line when they succeed, so `says_so` is false for them. Returns how it ran, or why neither did.
run_generator :: (label: string, at_compile_time: string, as_a_program: string, produces: string, says_so := true) -> how: string, problem: string, about_source: bool {
    if file_exists(produces) file_delete(produces);
    built := compile(label, "", at_compile_time, "-output_path", work_folder(label), "-exe", "worker");
    first := generator_problem(built);
    if !first.count && !file_exists(produces) first = "it ended without an error, but wrote no file";
    if !first.count return "at compile time, in #run", "", false;
    about_source := built.about_source || contains(built.output, "@@lib generator false");

    second_label := tprint("% as a program", label);
    built = compile(second_label, "generator", as_a_program, "-output_path", work_folder(second_label), "-exe", "generator");
    second := "";
    if !built.ok second = built.reason;
    else {
        ran := run_program(second_label, built.program);
        discard_program(built.program);
        built.output = ran.output;
        built.ok = ran.ok;
        built.reason = ran.ended;
        second = generator_problem(built, !says_so && file_exists(produces));
        if !second.count && !file_exists(produces) second = "it ended without an error, but wrote no file";
        if second.count save_messages(second_label, ran.output);
    }
    if !second.count return tprint("as a compiled program (in #run: %)", first), "", false;
    return "", tprint("in #run: %; as a compiled program: %", first, second), about_source;
}

try_options :: (folder: string, name: string, lines: [] string, present: string, absent: string) -> works: bool, problem: string, asked: bool {
    b: String_Builder;
    append(*b, "    array_add(*o.source_files, \"trial.h\");\n    array_add(*o.include_paths, \"include\");\n");
    for lines print_to_builder(*b, "    %\n", with_replaced(it, "LIBRARY", "libtrial"));
    result := tprint("%_out.jai", name);
    body := builder_to_string(*b);  // once: it empties the builder
    how, reason, about_source := run_generator(tprint("generator option %", name), write_program(folder, tprint("%_run", name), body, result, true),
        write_program(folder, tprint("%_program", name), body, result, false), tprint("%/%", folder, result));
    if reason.count return false, reason, about_source;
    text := read_entire_file(tprint("%/%", folder, result));
    if !contains(text, "point :: struct") return false, "accepted, but the output lacks the header's struct", true;
    if present.count && !contains(text, present) return false, tprint("accepted, but the output lacks \"%\"", trimmed_line(present)), true;
    unwanted := ifx absent == "HERE" then here else absent;
    if unwanted.count && contains(text, unwanted) {
        return false, ifx absent == "HERE" then "accepted, but the output still names this machine's folders" else tprint("accepted, but the output has \"%\"", trimmed_line(absent)), true;
    }
    return true, how, true;
}

write_program :: (folder: string, name: string, body: string, result: string, at_compile_time: bool) -> string {
    path := tprint("%/%.jai", folder, name);
    write_entire_file(path, tprint("%%", tprint(PROGRAM, body, result), ifx at_compile_time then AT_COMPILE_TIME else AS_A_PROGRAM));
    return path;
}

trimmed_line :: (s: string) -> string {
    r := s;
    while r.count && r[0] == #char "\n" { r.data += 1; r.count -= 1; }
    return r;
}

// Why a compile that ran the generator failed, or "". Failing to load its native library is told apart from the rest.
generator_problem :: (built: Compile, finished := false) -> string {
    library_failed := false;
    for string.["ynamic library load failed", "cannot open shared object", "libclang", "ibrary not loaded"]
        if contains(built.output, it) library_failed = true;
    started := contains(built.output, "@@lib generator started");
    if (contains(built.output, "@@lib generator true") || finished) && built.ok return "";
    if !built.ok && library_failed return tprint("the generator's own native library didn't load (not our code): %", built.reason);
    if !built.ok && started        return tprint("stopped inside generate_bindings: %", built.reason);
    if !built.ok                   return built.reason;
    if contains(built.output, "@@lib generator false") return "generate_bindings returned false";
    return "the program stopped early";
}

// ---- One library ----

generate_for :: (name: string) {
    from := tprint("%generate/%", here, name);
    root := tprint("%/generated_work/%", out, name);
    copy_folder(from, root);
    make_folder(tprint("%/c", root));
    committed := tprint("%libs/%", here, name);
    copy_file_to(tprint("%/c/link.jai", committed), tprint("%/c/link.jai", root));

    // The scripts look the header's procedures up in the archive.
    archive := "lib/linux-x64/libebur128.a";
    if name == "sherpa-onnx" archive = "lib/linux-x64/libsherpa-onnx.a";
    staged := tprint("%/%/%", stage, name, archive);
    if !file_exists(staged) { fail("generator %: its archive isn't in place (was the library left out of this run?)", name); return; }
    make_folder(tprint("%/lib", root));
    make_folder(tprint("%/lib/linux-x64", root));
    copy_file_to(staged, tprint("%/%", root, archive));

    version := read_entire_file(tprint("%/HEADER_VERSION", from));
    info("generator %: header from %", name, one_line_of(version));

    // 1. Our script, unchanged: its main at compile time, and if that fails, the script as a program.
    write_entire_file(tprint("%/run_script.jai", root), #string END
// Written by run_libs.jai: runs the script beside it at compile time.
#load "tools/generate.jai";
Trial_Compiler :: #import "Compiler";
#run {
    Trial_Compiler.set_build_options_dc(.{do_output = false});
    print("@@lib generator started\n");
    main();
    print("@@lib generator true\n");
}
END);
    script := tprint("%/c/module.jai", root);
    how, problem := run_generator(tprint("generator % script", name), tprint("%/run_script.jai", root), tprint("%/tools/generate.jai", root), script, says_so = false);
    by_script := !problem.count;
    if by_script pass("generator %: our tools/generate.jai ran unchanged, %, with %", name, how, options_in_script(root));
    else         fail("generator %: our tools/generate.jai: %", name, problem);
    if file_exists(script) keep_generated(name, "by_our_script", script);

    // 2. A program with only the options that worked above, on their own.
    second := tprint("%/c/by_working_options.jai", root);
    lines, used := working_options(name);
    b: String_Builder;
    for lines print_to_builder(*b, "    %\n", it);
    body := builder_to_string(*b);
    how, problem = run_generator(tprint("generator % options", name), write_program(root, "options_run", body, "c/by_working_options.jai", true),
        write_program(root, "options_program", body, "c/by_working_options.jai", false), second);
    by_options := !problem.count;
    if by_options pass("generator %: a program with only the options that work here ran, %: %", name, how, used);
    else          fail("generator %: a program with only the options that work here (%): %", name, used, problem);
    if by_options keep_generated(name, "by_working_options", second);

    // 3. The library on top of what our script made, or else what the working options made, in place of our committed c/module.jai.
    if !by_script && by_options copy_file_to(second, script);
    if by_script || by_options use_generated(name, root, ifx by_script then "our script's" else "the working options'");

    // 4. Does it compile, and does it agree with ours?
    if by_script  check_generated(name, "by our script", root, script);
    if by_options check_generated(name, "by working options", root, second);
    file_delete(tprint("%/%", root, archive));  // sherpa-onnx's is 77 MB
}

// `root` has the script's c/module.jai, c/link.jai and the archive. With the library's own files beside them it's the library, under
// its name, on the import path generated_work/.
use_generated :: (name: string, root: string, whose: string) {
    committed := tprint("%libs/%", here, name);
    for files_in(committed, ".jai") copy_file_to(tprint("%/%", committed, it), tprint("%/%", root, it));
    copy_folder(tprint("%/examples", committed), tprint("%/examples", root));
    work := tprint("%/generated_work", out);
    label := tprint("% on the generated module", name);
    whole := compile_module(label, name, tprint("%/module.jai", root), work, "all");
    if whole.ok pass("% (%): every procedure type-checks", label, whose);
    else        fail("% (%): %", label, whose, whole.reason);
    names := string.["hello", "transcribe_file"];
    for names {
        if it_index == 1 && name != "sherpa-onnx" break;
        example := tprint("%, example %", label, it);
        built := compile(example, "example", tprint("%/examples/%.jai", root, it), "-import_dir", work, "-output_path", work_folder(example), "-exe", "example");
        if !built.ok { fail("%: %", example, built.reason); continue; }
        ran: Run;
        if it_index == 0 ran = run_program(example, built.program);
        else {
            model := tprint("%/%/%", stage, name, OFFLINE_MODEL);
            if !file_exists(model) { discard_program(built.program); skipped_step("%: compiles and links; its model isn't in the kit", example); continue; }
            ran = run_program(example, built.program, model, tprint("%/%/%", stage, name, CLIP));
            if ran.ok && !contains(ran.output, CLIP_TEXT) { ran.ok = false; ran.ended = "it ran, but without the clip's text"; }
        }
        discard_program(built.program);
        if ran.ok pass("%: ran%", example, ifx it_index == 1 then ", and heard the clip's text" else "");
        else { save_messages(tprint("% run", example), ran.output); fail("%: built, but running it failed (%)", example, ran.ended); }
    }
}

// The options in a script, as its own text names them.
options_in_script :: (root: string) -> string {
    text := read_entire_file(tprint("%/tools/generate.jai", root));
    names: [..] string;
    for line: lines_of(text) {
        at := find(line, "o.");
        while at >= 0 && at > 0 && is_name_byte(line[at-1]) {
            next := find(cut(line, at + 2, line.count - at - 2), "o.");
            at = ifx next < 0 then -1 else at + 2 + next;
        }
        if at < 0 || contains(cut(line, 0, at), "//") continue;
        name := c_name(cut(line, at + 2, line.count - at - 2));
        if name.count && !has(names, name) array_add(*names, name);
    }
    return joined(names);
}

joined :: (names: [] string) -> string {
    b: String_Builder;
    for names { if it_index append(*b, ", "); append(*b, it); }
    return builder_to_string(*b);
}

option_works :: (name: string) -> bool {
    for options_to_try if it.name == name return !it.rejected;
    return false;
}

working_options :: (library: string) -> lines: [] string, names: string {
    lines, names: [..] string;
    use :: (name: string, line: string, always := false) #expand {
        if always || option_works(name) {
            array_add(*lines, line);
            if !has(names, name) array_add(*names, name);
        }
    }
    sherpa := library == "sherpa-onnx";
    use("source_files", ifx sherpa then "array_add(*o.source_files, \"vendor/include/c-api.h\");" else "array_add(*o.source_files, \"vendor/include/ebur128.h\");", true);
    use("include_paths", "array_add(*o.include_paths, \"vendor/include\");", true);
    use("libraries", ifx sherpa then "array_add(*o.libraries, .{ filename = \"lib/linux-x64/libsherpa-onnx\", identifier = \"sherpa_lib\" });"
                                else "array_add(*o.libraries, .{ filename = \"lib/linux-x64/libebur128\", identifier = \"ebur128_lib\" });");
    use("generate_library_declarations", "o.generate_library_declarations = false;");
    if sherpa {
        use("strip_prefixes", "array_add(*o.strip_prefixes, \"SherpaOnnx\"); array_add(*o.strip_prefixes, \"Sherpa\");");
        use("try_to_preserve_comments", "o.try_to_preserve_comments = false;");
        use("extra_clang_arguments", "array_add(*o.extra_clang_arguments, \"-std=c2x\");");
    }
    use("add_generator_command", "o.add_generator_command = false;");
    // ebur128's script also defines C_Ulong, and writes it for `unsigned long`, which is 32 bits on Windows.
    use("footer", ifx sherpa then "o.footer = \"#scope_file\\n#load \\\"link.jai\\\";\\n\";"
                             else "o.footer = \"C_Ulong :: u64;\\n#scope_file\\n#load \\\"link.jai\\\";\\n\";");
    return lines, joined(names);
}

// Into .out/generated/<library>/, with a warning if the file names a folder of this machine.
keep_generated :: (name: string, how: string, path: string) {
    make_folder(tprint("%/generated/%", out, name));
    copy_file_to(path, tprint("%/generated/%/%.jai", out, name, how));
    text := read_entire_file(path);
    found := 0;
    for line: lines_of(text) {
        for string.[here, "/home/", "/Users/", "/root/", "/tmp/", "/private/", "/usr/", "/opt/", ":\\"] if contains(line, it) { found += 1; break; }
    }
    if found info("generated/%/%.jai: CHECK BEFORE SHARING: % lines name a folder of this machine", name, how, found);
    else     info("generated/%/%.jai: % bytes, no machine paths found", name, how, text.count);
}

// ---- The comparison ----

check_generated :: (name: string, how: string, root: string, path: string) {
    label := tprint("generator % module %", name, how);
    check := compile_module(label, name, path, stage, "all");
    if check.ok pass("generator %: the module generated % type-checks", name, how);
    else        fail("generator %: the module generated %: %", name, how, check.reason);

    ours_path := tprint("%/%/c/module.jai", stage, name);
    ours := declarations_in(ours_path);
    theirs := declarations_in(path);
    both: [..] string;
    only_ours, only_theirs: [..] string;
    for ours   if has(theirs, it) array_add(*both, it); else array_add(*only_ours, it);
    for theirs if !has(ours, it) array_add(*only_theirs, it);

    b: String_Builder;
    print_to_builder(*b, "// Written by run_libs.jai.\n#import \"Basic\";\n#import,file \"%generator/compare.jai\";\n", here);
    print_to_builder(*b, "Ours :: #import,file \"%\";\nTheirs :: #import,file \"%\";\nmain :: () {\n", ours_path, path);
    for both print_to_builder(*b, #string END
    #if type_of(Ours.%1) == Type && type_of(Theirs.%1) == Type compare_types("%1", Ours.%1, Theirs.%1);
    else #if type_of(Ours.%1) == Type || type_of(Theirs.%1) == Type different_kinds("%1");
    else #if #run is_procedure(type_of(Ours.%1)) && is_procedure(type_of(Theirs.%1)) compare_procedures("%1", type_of(Ours.%1), type_of(Theirs.%1));
    else #if #run is_procedure(type_of(Ours.%1)) || is_procedure(type_of(Theirs.%1)) different_kinds("%1");
    else compare_constants("%1", Ours.%1, Theirs.%1);
END, it);
    append(*b, "    compare_done();\n}\n");
    label = tprint("generator % comparison %", name, how);
    program := tprint("%/compare_%.jai", root, flat(how));
    write_entire_file(program, builder_to_string(*b));
    built := compile(label, "compare", program, "-output_path", work_folder(label), "-exe", "compare");
    if !built.ok { fail("generator %: the comparison of the module generated %: %", name, how, built.reason); return; }
    ran := run_program(label, built.program);
    discard_program(built.program);
    summary := "";
    differences: [..] string;
    for lines_of(ran.output) {
        if begins(it, "@@lib compared ") summary = cut(it, 15, it.count - 15);
        if begins(it, "@@lib differs ")  array_add(*differences, cut(it, 14, it.count - 14));
    }
    if !ran.ok || !summary.count { fail("generator %: the comparison stopped early (%)", name, ran.ended); return; }
    agree := !differences.count && !only_ours.count && !only_theirs.count;
    if agree pass("generator %: the module generated % agrees with our c/module.jai: %", name, how, summary);
    else     fail("generator %: the module generated % differs from our c/module.jai: %; % names only in ours, % only in the generated one",
        name, how, summary, only_ours.count, only_theirs.count);
    show :: (title: string, list: [] string) {
        for list {
            if it_index == 40 { info("    ... and % more", list.count - 40); break; }
            info("    %: %", title, it);
        }
    }
    show("differs", differences);
    show("only in ours", only_ours);
    show("only in the generated one", only_theirs);
    info("generator %: not compared, as type_info doesn't have them: parameter names, the C symbol each procedure links to, comments, declaration order", name);
}

// The names a module declares at its top level and exports, in order: lines that start with a name and `:`. Only the names are
// taken from the text; everything about them is asked of the compiler.
declarations_in :: (path: string) -> [..] string {
    names: [..] string;
    text := read_entire_file(path);
    exported := true;
    depth := 0;
    in_comment := false;
    for line: lines_of(text) {
        if in_comment { if contains(line, "*/") in_comment = false; continue; }
        if begins(line, "/*") { if !contains(line, "*/") in_comment = true; continue; }
        if begins(line, "#scope_file") || begins(line, "#scope_module") { exported = false; continue; }
        if begins(line, "#scope_export") { exported = true; continue; }
        if !exported || !is_name_byte(line[0]) continue;
        n := 0;
        while n < line.count && is_name_byte(line[n]) n += 1;
        after := cut(line, n, line.count - n);
        while after.count && after[0] == #char " " { after.data += 1; after.count -= 1; }
        if !after.count || after[0] != #char ":" continue;
        name := cut(line, 0, n);
        if contains(after, "#library") || contains(after, "#system_library") || contains(after, "#import") continue;
        if !has(names, name) array_add(*names, name);
    }
    return names;
}

one_line_of :: (s: string) -> string {
    lines := lines_of(s);
    if lines.count return lines[0];
    return "";
}
