// The examples in a library's doc comments, which `test` runs too. One is a block that starts with "// ```jai" and ends with "// ```", in a .jai file of the library or of a module inside it, such as
// sqlite's orm/. Examples of the raw modules in c/ aren't ours.
//
//     ```jai             is built and run. It must end well, as a test does, but may leak memory
//     ```jai,no_run      is only type-checked
//     ```jai,ignore      is skipped
//
// All of a library's that are run go into one program, and those that aren't into another that's never linked, each in a file of its own that the program imports, so none sees another's names. Each is run in a process of its own. The file has an example on the lines
// that it has in the library, and its name says which file that is, so a message about zstd-module-line-62.jai:64 is about line 64 of zstd's module.jai.
//
// If such a program doesn't compile, each example is type-checked by itself, to tell which are wrong. The others are then built and run without them.

Doc_Example :: struct {
    line: int;               // of the opening fence, from 1
    options: [..] string;    // after jai
    code: [..] string;       // its lines, without the comment marks
    problem: string;
}

// The examples in the text of a file.
doc_examples_in :: (text: string) -> [..] Doc_Example {
    all: [..] Doc_Example;
    current: Doc_Example;
    inside, counts := false;
    for lines_of(text) {
        is_comment := begins(it, "//");
        line := ifx is_comment then (ifx begins(it, "// ") then from(it, 3) else from(it, 2)) else "";
        if inside {
            if is_comment && trimmed(line) != "```" { array_add(*current.code, line); continue; }
            if !is_comment current.problem = "its comment ends before it does";
            if counts array_add(*all, current);
            inside = false;
            continue;
        }
        if !is_comment || !begins(line, "```") continue;
        inside = true;
        current = .{};
        current.line = it_index + 1;
        words := parts_of(from(line, 3), #char ",");
        counts = words.count > 0 && trimmed(words[0]) == "jai";
        for words if it_index {
            option := trimmed(it);
            if option != "no_run" && option != "ignore" current.problem = tprint("this build doesn't know `%` after ```jai", option);
            array_add(*current.options, option);
        }
    }
    if inside && counts { current.problem = "the file ends before it does"; array_add(*all, current); }
    return all;
}

// The file that an example is compiled in. `module` is what a user would import.
text_of_doc_example :: (e: Doc_Example, module: string) -> string {
    b: String_Builder;
    for 2..e.line append(*b, "\n");
    has_main := false;
    for e.code if declares_main(it) has_main = true;
    for string.["Basic", module] if !imports_module(e.code, it) print_to_builder(*b, "#import \"%\"; ", it);
    append(*b, "Jai_Libs_Testing :: #import \"jai_libs_testing\"; ");
    if !has_main append(*b, "jai_libs_example :: (t: *Jai_Libs_Testing.Test) {");
    append(*b, "\n");
    for e.code print_to_builder(*b, "%\n", ifx !has_main && is_for_file_level(it) then "" else it);
    if has_main append(*b, "jai_libs_example :: (t: *Jai_Libs_Testing.Test) { main(); }\n");
    else {
        append(*b, "}\n");
        for e.code if is_for_file_level(it) print_to_builder(*b, "%\n", it);   // after it, as the lines must stay where they are
    }
    return builder_to_string(*b);
}

// `names[i]` is the file of an example, or "" to leave it out, and `runs[i]` whether it's also run. An example that's only imported would hardly be looked at by the compiler, so the program names each.
text_of_doc_program :: (names: [] string, runs: [] bool) -> string {
    b: String_Builder;
    append(*b, "#import \"Basic\";\nJai_Libs_Testing :: #import \"jai_libs_testing\";\n");
    for names if it.count print_to_builder(*b, "Doc_% :: #import,file \"%\";\n", it_index, it);
    append(*b, "main :: () {\n    name := Jai_Libs_Testing.testing_begin();\n");
    for names if it.count {
        if runs[it_index] print_to_builder(*b, "    if name == \"%1\" Jai_Libs_Testing.testing_example(Doc_%1.jai_libs_example);\n", it_index);
        else              print_to_builder(*b, "    if name == \"not run\" Doc_%.jai_libs_example(null);\n", it_index);
    }
    append(*b, "    Jai_Libs_Testing.testing_no_such_test(name);\n}\n");
    return builder_to_string(*b);
}

#scope_file

is_for_file_level :: (line: string) -> bool { return begins(trimmed(line), "#import") || begins(trimmed(line), "#load"); }

imports_module :: (code: [] string, module: string) -> bool {
    for code if begins(trimmed(it), "#import") && holds(it, tprint("\"%\"", module)) return true;
    return false;
}

declares_main :: (line: string) -> bool { return begins(line, "main") && begins(trimmed(from(line, 4)), "::"); }
