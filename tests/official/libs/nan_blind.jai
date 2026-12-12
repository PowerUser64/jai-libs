// Would any of the kit's tests pass on the official compiler if what they measure were a NaN? There `a < b` with a NaN is true as a value or an argument, and inside
// && and ||, so `expect(error < 0.01)` can't fail, and `assert_that(error, less_than(0.01))` can. Names each such test, and fails if there is one. With Jacket, where the
// libraries' archives are in place:
//
//     jaic tests/official/libs/nan_blind.jai
//
// It looks for ordered comparisons of floats that aren't part of an `if`'s or `while`'s condition, in each test and in the procedures of the test files that it names. It
// doesn't look for NaNs that are lost before a check, as `max` may lose one. audio-plugin's tests in the kit are the kit's own, plugin/tests, and aren't looked at.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "String";

Procedure :: struct { name: string; is_test: bool; blind: bool; names: [..] string; }

#run,stallable {
    set_build_options_dc(.{do_output = false});
    here := path_strip_filename(#filepath);
    root := tprint("%/../../..", trim_right(here, "/"));
    total := 0;
    for line: split(read_entire_file(tprint("%/libraries.txt", here)), "\n") if line.count && !begins_with(line, "libs/audio-plugin") {
        library := split(line, " ")[0];
        files: [..] string;
        for file_list(tprint("%/%/tests", root, library)) if ends_with(it, ".jai") && !contains(read_entire_file(it), "\nmain ::") array_add(*files, it);
        if !files.count continue;
        for blind_tests(root, files) { print("%: %\n", library, it); total += 1; }
    }
    print("% tests would pass with a NaN on the official compiler\n", total);
    if total exit(1);
}

blind_tests :: (root: string, files: [] string) -> [..] string {
    w := compiler_create_workspace("nan_blind");
    o := get_build_options(w);
    o.output_type = .NO_OUTPUT;
    o.dead_code_elimination = .MODULES_ONLY;
    paths: [..] string;
    for string.["bindings", "libs", "ports"] array_add(*paths, tprint("%/%", root, it));
    array_add(*paths, ..o.import_path);
    o.import_path = paths;
    set_build_options(o, w);
    compiler_begin_intercept(w);
    for files add_build_file(it, w);
    procedures: [..] Procedure;
    good := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE { good = (cast(*Message_Complete) message).error_code == .NONE; break; }
        if message.kind != .TYPECHECKED continue;
        for (cast(*Message_Typechecked) message).procedure_bodies {
            header := it.expression.header;
            if !header.enclosing_load || !contains(header.enclosing_load.fully_pathed_filename, "/tests/") continue;
            p := array_add(*procedures);
            p.name = copy_string(header.name);
            for header.notes if it.text == "test" p.is_test = true;
            in_condition: [..] *Code_Node;
            for it.subexpressions {
                if it.kind == .IF    add_parts(*in_condition, (cast(*Code_If) it).condition);
                if it.kind == .WHILE add_parts(*in_condition, (cast(*Code_While) it).condition);
                if it.kind == .IDENT array_add(*p.names, copy_string((cast(*Code_Ident) it).name));
            }
            for it.subexpressions if it.kind == .BINARY_OPERATOR {
                c := cast(*Code_Binary_Operator) it;
                op := operator_to_string(c.operator_type);
                if op != "<" && op != ">" && op != "<=" && op != ">=" continue;
                if (is_float(c.left) || is_float(c.right)) && !array_find(in_condition, it) p.blind = true;
            }
        }
    }
    compiler_end_intercept(w);
    if !good { print("FAILED: the tests don't compile\n"); exit(1); }
    changed := true;
    while changed {
        changed = false;
        for * p: procedures if !p.blind for q: procedures if q.blind && !q.is_test && array_find(p.names, q.name) { p.blind = true; changed = true; break; }
    }
    found: [..] string;
    for procedures if it.is_test && it.blind array_add_if_unique(*found, it.name);
    return found;
}

// The condition itself, and the sides of each &&, || and ! in it.
add_parts :: (parts: *[..] *Code_Node, n: *Code_Node) {
    if !n return;
    array_add(parts, n);
    if n.kind == .UNARY_OPERATOR  add_parts(parts, (cast(*Code_Unary_Operator) n).subexpression);
    if n.kind == .BINARY_OPERATOR { b := cast(*Code_Binary_Operator) n; add_parts(parts, b.left); add_parts(parts, b.right); }
}

is_float :: (n: *Code_Node) -> bool { return n && n.type && n.type.type == .FLOAT; }
